//! uru-ledsd: owns the device's LEDs. Applies the saved settings at boot, follows the display
//! backlight, turns the LEDs off across sleep, and serves the settings on the system bus.

use std::collections::HashMap;
use std::env;
use std::path::PathBuf;
use std::process::ExitCode;
use std::sync::{Arc, Mutex, MutexGuard, mpsc};
use std::thread;
use std::time::Duration;

use serde::{Deserialize, Serialize};
use zbus::message::Header;
use zbus::object_server::SignalEmitter;
use zbus::zvariant::{OwnedFd, Type, Value};
use zbus::{Connection, fdo, interface};

use uru_leds::core::{Core, Error, Paths};
use uru_leds::effect::Effect;
use uru_leds::settings::Rgb;
use uru_leds::uevent::{Event, Listener};
use uru_leds::{BUS_NAME, OBJECT_PATH, POLKIT_ACTION};

type Shared = Arc<Mutex<Core>>;

fn lock(core: &Shared) -> MutexGuard<'_, Core> {
    // A panic mid-change leaves Core usable; the LEDs are re-applied from settings anyway.
    core.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
}

#[derive(Serialize, Type)]
struct Subject<'a> {
    kind: &'a str,
    details: HashMap<&'a str, Value<'a>>,
}

#[derive(Deserialize, Type)]
struct AuthorizationResult {
    is_authorized: bool,
    _is_challenge: bool,
    _details: HashMap<String, String>,
}

#[zbus::proxy(
    interface = "org.freedesktop.PolicyKit1.Authority",
    default_service = "org.freedesktop.PolicyKit1",
    default_path = "/org/freedesktop/PolicyKit1/Authority"
)]
trait Authority {
    fn check_authorization(
        &self,
        subject: &Subject<'_>,
        action_id: &str,
        details: HashMap<&str, &str>,
        flags: u32,
        cancellation_id: &str,
    ) -> zbus::Result<AuthorizationResult>;
}

#[zbus::proxy(
    interface = "org.freedesktop.login1.Manager",
    default_service = "org.freedesktop.login1",
    default_path = "/org/freedesktop/login1"
)]
trait Login {
    fn inhibit(&self, what: &str, who: &str, why: &str, mode: &str) -> zbus::Result<OwnedFd>;

    #[zbus(signal)]
    fn prepare_for_sleep(&self, start: bool) -> zbus::Result<()>;
}

struct Leds {
    core: Shared,
    /// Wakes the animation loop after a change.
    kick: Kick,
}

/// Nudges the animation loop to re-check whether anything is moving.
type Kick = mpsc::Sender<()>;

fn to_fdo(err: Error) -> fdo::Error {
    match err {
        Error::Unsupported => fdo::Error::NotSupported(err.to_string()),
        Error::UnknownZone(_) | Error::InvalidEffect(_) => fdo::Error::InvalidArgs(err.to_string()),
        Error::Io(_) => fdo::Error::Failed(err.to_string()),
    }
}

impl Leds {
    /// Root may always change the LEDs; anyone else needs the polkit action (granted to the
    /// active local session without a prompt).
    async fn authorize(conn: &Connection, hdr: &Header<'_>) -> fdo::Result<()> {
        let sender = hdr
            .sender()
            .ok_or_else(|| fdo::Error::AccessDenied("no sender".into()))?;
        let dbus = fdo::DBusProxy::new(conn).await?;
        if dbus.get_connection_unix_user(sender.clone().into()).await? == 0 {
            return Ok(());
        }
        let subject = Subject {
            kind: "system-bus-name",
            details: HashMap::from([("name", Value::from(sender.as_str()))]),
        };
        const ALLOW_USER_INTERACTION: u32 = 1;
        let result = AuthorityProxy::new(conn)
            .await?
            .check_authorization(
                &subject,
                POLKIT_ACTION,
                HashMap::new(),
                ALLOW_USER_INTERACTION,
                "",
            )
            .await?;
        if result.is_authorized {
            Ok(())
        } else {
            Err(fdo::Error::AccessDenied(format!(
                "{POLKIT_ACTION} not granted"
            )))
        }
    }

    async fn change(
        &self,
        conn: &Connection,
        hdr: &Header<'_>,
        emitter: &SignalEmitter<'_>,
        edit: impl FnOnce(&mut Core) -> Result<(), Error>,
    ) -> fdo::Result<()> {
        Self::authorize(conn, hdr).await?;
        edit(&mut lock(&self.core)).map_err(to_fdo)?;
        let _ = self.kick.send(());
        // Any change can touch several properties (linking rewrites zones); send them all.
        self.enabled_changed(emitter).await?;
        self.linked_changed(emitter).await?;
        self.follow_display_changed(emitter).await?;
        self.zones_changed(emitter).await?;
        self.effects_changed(emitter).await?;
        Ok(())
    }
}

#[interface(name = "dev.mufeed.Uru.Leds1")]
impl Leds {
    /// Whether the device's LEDs exist (a profile matched and the driver is loaded).
    #[zbus(property)]
    fn available(&self) -> bool {
        lock(&self.core).available()
    }

    /// The matched device profile's name, empty if none.
    #[zbus(property)]
    fn device(&self) -> String {
        lock(&self.core).device().to_string()
    }

    #[zbus(property)]
    fn enabled(&self) -> bool {
        lock(&self.core).settings().enabled
    }

    /// Every zone shares the first zone's colour and brightness.
    #[zbus(property)]
    fn linked(&self) -> bool {
        lock(&self.core).settings().linked
    }

    /// The LEDs scale with the display backlight.
    #[zbus(property)]
    fn follow_display(&self) -> bool {
        lock(&self.core).settings().follow_display
    }

    /// (id, label, colour 0xRRGGBB, brightness 0-255) per zone.
    #[zbus(property)]
    fn zones(&self) -> Vec<(String, String, u32, u8)> {
        lock(&self.core)
            .zones()
            .into_iter()
            .map(|(id, label, rgb, b)| (id, label, rgb.to_u32(), b))
            .collect()
    }

    /// Zone id → its effect as JSON (see the README for the shapes).
    #[zbus(property)]
    fn effects(&self) -> HashMap<String, String> {
        lock(&self.core)
            .effects()
            .into_iter()
            .map(|(id, e)| (id, serde_json::to_string(&e).unwrap_or_default()))
            .collect()
    }

    /// Zone id → how many separately coloured segments it has.
    #[zbus(property)]
    fn segments(&self) -> HashMap<String, u32> {
        lock(&self.core)
            .segments()
            .into_iter()
            .map(|(id, n)| (id, n as u32))
            .collect()
    }

    /// Zone id → where its segments sit, 0.0-1.0 clockwise from the top, in the order colour
    /// lists use.
    #[zbus(property)]
    fn segment_positions(&self) -> HashMap<String, Vec<f64>> {
        lock(&self.core).segment_positions().into_iter().collect()
    }

    async fn set_enabled(
        &self,
        enabled: bool,
        #[zbus(header)] hdr: Header<'_>,
        #[zbus(connection)] conn: &Connection,
        #[zbus(signal_emitter)] emitter: SignalEmitter<'_>,
    ) -> fdo::Result<()> {
        self.change(conn, &hdr, &emitter, |c| c.set_enabled(enabled))
            .await
    }

    async fn set_linked(
        &self,
        linked: bool,
        #[zbus(header)] hdr: Header<'_>,
        #[zbus(connection)] conn: &Connection,
        #[zbus(signal_emitter)] emitter: SignalEmitter<'_>,
    ) -> fdo::Result<()> {
        self.change(conn, &hdr, &emitter, |c| c.set_linked(linked))
            .await
    }

    async fn set_follow_display(
        &self,
        follow: bool,
        #[zbus(header)] hdr: Header<'_>,
        #[zbus(connection)] conn: &Connection,
        #[zbus(signal_emitter)] emitter: SignalEmitter<'_>,
    ) -> fdo::Result<()> {
        self.change(conn, &hdr, &emitter, |c| c.set_follow_display(follow))
            .await
    }

    /// Sets a zone's colour (0xRRGGBB) and brightness; while linked, every zone's.
    async fn set_zone(
        &self,
        zone: String,
        color: u32,
        brightness: u8,
        #[zbus(header)] hdr: Header<'_>,
        #[zbus(connection)] conn: &Connection,
        #[zbus(signal_emitter)] emitter: SignalEmitter<'_>,
    ) -> fdo::Result<()> {
        if color > 0xFF_FFFF {
            return Err(fdo::Error::InvalidArgs(format!(
                "colour {color:#x} is not 0xRRGGBB"
            )));
        }
        self.change(conn, &hdr, &emitter, |c| {
            c.set_zone(&zone, Rgb::from_u32(color), brightness)
        })
        .await
    }

    /// Sets a zone's effect from JSON; while linked, every zone's. Keeps its brightness.
    async fn set_effect(
        &self,
        zone: String,
        effect: String,
        #[zbus(header)] hdr: Header<'_>,
        #[zbus(connection)] conn: &Connection,
        #[zbus(signal_emitter)] emitter: SignalEmitter<'_>,
    ) -> fdo::Result<()> {
        let effect: Effect = serde_json::from_str(&effect)
            .map_err(|e| fdo::Error::InvalidArgs(format!("invalid effect: {e}")))?;
        self.change(conn, &hdr, &emitter, |c| c.set_effect(&zone, effect))
            .await
    }

    /// Sets a zone's brightness (0-255); while linked, every zone's. Keeps its effect.
    async fn set_brightness(
        &self,
        zone: String,
        brightness: u8,
        #[zbus(header)] hdr: Header<'_>,
        #[zbus(connection)] conn: &Connection,
        #[zbus(signal_emitter)] emitter: SignalEmitter<'_>,
    ) -> fdo::Result<()> {
        self.change(conn, &hdr, &emitter, |c| {
            c.set_brightness(&zone, brightness)
        })
        .await
    }
}

/// Renders animated effects at about 25 frames a second while something moves, and sleeps
/// until the next change otherwise (no wakeups for static lighting or a dark display).
fn animate(core: Shared, kicks: mpsc::Receiver<()>) {
    const FRAME: Duration = Duration::from_millis(40);
    loop {
        let moving = {
            let mut core = lock(&core);
            let moving = core.animating();
            if moving {
                core.apply();
            }
            moving
        };
        let next = if moving {
            kicks
                .recv_timeout(FRAME)
                .map_err(|e| e == mpsc::RecvTimeoutError::Disconnected)
        } else {
            kicks.recv().map_err(|_| true)
        };
        if next == Err(true) {
            return;
        }
    }
}

/// LEDs off before sleep (a delay inhibitor holds sleep until they are), back on after wake.
/// Wake runs after systemd-sleep has thawed everything, so it never delays the resume.
fn watch_sleep(conn: zbus::blocking::Connection, core: Shared, kick: Kick) -> zbus::Result<()> {
    let login = LoginProxyBlocking::new(&conn)?;
    let signals = login.receive_prepare_for_sleep()?;
    let inhibit = || {
        login
            .inhibit(
                "sleep",
                "uru-ledsd",
                "Turn the LEDs off before sleep",
                "delay",
            )
            .map_err(|err| eprintln!("uru-ledsd: no sleep inhibitor: {err}"))
            .ok()
    };
    let mut inhibitor = inhibit();
    for signal in signals {
        if signal.args()?.start {
            lock(&core).sleep();
            drop(inhibitor.take());
        } else {
            lock(&core).wake();
            inhibitor = inhibit();
        }
        let _ = kick.send(());
    }
    Ok(())
}

fn relevant(event: &Event, backlight: Option<&str>) -> bool {
    match event.subsystem.as_str() {
        "backlight" => backlight == Some(event.name()),
        "leds" => event.action == "add",
        _ => false,
    }
}

/// Follows the backlight and LED drivers appearing. Brightness slider drags send a burst of
/// events; they are gathered for a moment and applied once.
fn watch_uevents(
    conn: &zbus::blocking::Connection,
    core: &Shared,
    kick: &Kick,
) -> std::io::Result<()> {
    let listener = Listener::open()?;
    let backlight = lock(core).backlight_name().map(str::to_string);
    loop {
        let event = listener.next()?;
        if !relevant(&event, backlight.as_deref()) {
            continue;
        }
        thread::sleep(Duration::from_millis(15));
        let mut leds_added = event.subsystem == "leds";
        let mut backlight_changed = event.subsystem == "backlight";
        while let Some(more) = listener.try_next()? {
            if relevant(&more, backlight.as_deref()) {
                leds_added |= more.subsystem == "leds";
                backlight_changed |= more.subsystem == "backlight";
            }
        }
        let mut core = lock(core);
        if leds_added {
            core.invalidate();
        }
        if backlight_changed {
            core.refresh_display();
        }
        core.apply();
        drop(core);
        let _ = kick.send(());
        if leds_added && let Ok(iface) = conn.object_server().interface::<_, Leds>(OBJECT_PATH) {
            let _ = zbus::block_on(iface.get().available_changed(iface.signal_emitter()));
        }
    }
}

fn path_env(name: &str, default: &str) -> PathBuf {
    env::var_os(name).map_or_else(|| PathBuf::from(default), PathBuf::from)
}

fn main() -> ExitCode {
    let state_dir = env::var_os("STATE_DIRECTORY")
        .map_or_else(|| PathBuf::from("/var/lib/uru-leds"), PathBuf::from);
    let paths = Paths {
        sysfs: path_env("URU_LEDS_SYSFS", "/sys"),
        profiles: path_env("URU_LEDS_PROFILES", "/usr/share/uru-leds/devices"),
        state: state_dir.join("state.json"),
    };
    let core: Shared = Arc::new(Mutex::new(Core::new(&paths)));
    lock(&core).apply();
    let (kick, kicks) = mpsc::channel();
    {
        let core = core.clone();
        thread::spawn(move || animate(core, kicks));
    }

    let conn = match zbus::blocking::connection::Builder::system()
        .and_then(|b| b.name(BUS_NAME))
        .and_then(|b| {
            b.serve_at(
                OBJECT_PATH,
                Leds {
                    core: core.clone(),
                    kick: kick.clone(),
                },
            )
        })
        .and_then(|b| b.build())
    {
        Ok(conn) => conn,
        Err(err) => {
            eprintln!("uru-ledsd: cannot serve {BUS_NAME}: {err}");
            return ExitCode::FAILURE;
        }
    };

    {
        let (conn, core, kick) = (conn.clone(), core.clone(), kick.clone());
        thread::spawn(move || {
            if let Err(err) = watch_sleep(conn, core, kick) {
                eprintln!("uru-ledsd: lost logind's sleep signal: {err}");
                std::process::exit(1);
            }
        });
    }

    match watch_uevents(&conn, &core, &kick) {
        Ok(()) => ExitCode::SUCCESS,
        Err(err) => {
            eprintln!("uru-ledsd: uevents: {err}");
            ExitCode::FAILURE
        }
    }
}

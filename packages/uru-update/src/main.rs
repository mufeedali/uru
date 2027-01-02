//! uru-updated: the update service on the system bus. D-Bus starts it; it
//! exits once idle.

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::sync::{Arc, Mutex, MutexGuard};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};
use zbus::message::Header;
use zbus::object_server::{InterfaceRef, SignalEmitter};
use zbus::zvariant::{Type, Value};
use zbus::{Connection, fdo, interface};

use uru_update::channels::{self, Channel};
use uru_update::status::Host;
use uru_update::tools::{Cancel, Tools};
use uru_update::{
    BUS_NAME, OBJECT_PATH, POLKIT_ACTION, current_channel, followed, switch_target,
    update_available, valid_channel,
};

/// How long the service stays after its last call, unless working.
const IDLE: Duration = Duration::from_secs(60);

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

/// What the service last knew, as its properties show it.
#[derive(Default)]
struct Snapshot {
    /// `idle`, `checking`, `updating` or `rolling-back`.
    state: &'static str,
    progress: f64,
    phase: &'static str,
    host: Host,
    channel: String,
    available_version: String,
    update_available: bool,
    last_checked: u64,
    last_error: String,
    last_call: Option<Instant>,
}

struct Shared {
    tools: Tools,
    /// Stops a running update.
    cancel: Cancel,
    channels: Vec<Channel>,
    /// Where the chosen channel is kept.
    state_dir: PathBuf,
    snapshot: Mutex<Snapshot>,
}

impl Snapshot {
    /// An update can stop until it stages: nothing the next boot runs has changed before then.
    fn can_cancel(&self) -> bool {
        self.state == "updating" && matches!(self.phase, "" | "downloading" | "importing")
    }
}

impl Shared {
    fn lock(&self) -> MutexGuard<'_, Snapshot> {
        self.snapshot.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn saved_channel(&self) -> Option<String> {
        std::fs::read_to_string(self.state_dir.join("channel"))
            .ok()
            .map(|s| s.trim().to_string())
    }

    /// Read the host again; the channel too, on the first read.
    fn refresh(&self) -> Result<(), String> {
        let host = self.tools.status()?;
        let saved = self.saved_channel();
        let mut s = self.lock();
        s.channel = current_channel(&host, saved.as_deref()).to_string();
        s.host = host;
        Ok(())
    }
}

fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs())
}

struct Update {
    shared: Arc<Shared>,
}

impl Update {
    fn begin(&self, state: &'static str) -> fdo::Result<()> {
        let mut s = self.shared.lock();
        s.last_call = Some(Instant::now());
        if s.state != "idle" {
            return Err(fdo::Error::Failed(format!("busy: {}", s.state)));
        }
        s.state = state;
        // Under the same lock as Cancel, so a new update never drops a request meant for it.
        self.shared.cancel.reset();
        s.progress = 0.0;
        s.phase = "";
        s.last_error.clear();
        Ok(())
    }

    fn end(&self, result: Result<(), String>) {
        let mut s = self.shared.lock();
        s.state = "idle";
        s.last_call = Some(Instant::now());
        if let Err(e) = result {
            s.last_error = e;
        }
    }

    /// Root may always; anyone else needs the polkit action.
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

    async fn emit_all(&self, e: &SignalEmitter<'_>) -> zbus::Result<()> {
        self.state_changed(e).await?;
        self.progress_changed(e).await?;
        self.phase_changed(e).await?;
        self.can_cancel_changed(e).await?;
        self.channel_changed(e).await?;
        self.image_changed(e).await?;
        self.booted_version_changed(e).await?;
        self.staged_version_changed(e).await?;
        self.rollback_version_changed(e).await?;
        self.rollback_queued_changed(e).await?;
        self.update_available_changed(e).await?;
        self.available_version_changed(e).await?;
        self.last_checked_changed(e).await?;
        self.last_error_changed(e).await?;
        Ok(())
    }

    /// Check the channel's published image against what the next boot runs.
    fn check_now(shared: &Shared) -> Result<(bool, String), String> {
        shared.refresh()?;
        let (host, channel) = {
            let s = shared.lock();
            (s.host.clone(), s.channel.clone())
        };
        let (repository, _) = followed(&host);
        let remote = shared.tools.remote(&format!("{repository}:{channel}"))?;
        let available = update_available(&host, &channel, &remote);
        let mut s = shared.lock();
        s.update_available = available;
        s.available_version = if available {
            remote.version
        } else {
            String::new()
        };
        s.last_checked = now();
        Ok((available, s.available_version.clone()))
    }
}

async fn emit(iface: &InterfaceRef<Update>) {
    let _ = iface.get().await.emit_all(iface.signal_emitter()).await;
}

#[interface(name = "dev.mufeed.Uru.Update1")]
impl Update {
    /// `idle`, `checking`, `updating` or `rolling-back`.
    #[zbus(property)]
    fn state(&self) -> String {
        self.shared.lock().state.to_string()
    }

    /// An update's progress, 0 to 1.
    #[zbus(property)]
    fn progress(&self) -> f64 {
        self.shared.lock().progress
    }

    /// An update's phase: `downloading`, `importing` or `staging`.
    /// Whether `Cancel` can stop the running update: until it stages.
    #[zbus(property)]
    fn can_cancel(&self) -> bool {
        self.shared.lock().can_cancel()
    }

    #[zbus(property)]
    fn phase(&self) -> String {
        self.shared.lock().phase.to_string()
    }

    /// The image repository the host follows.
    #[zbus(property)]
    fn image(&self) -> String {
        followed(&self.shared.lock().host).0.to_string()
    }

    /// The tag the next update follows.
    #[zbus(property)]
    fn channel(&self) -> String {
        self.shared.lock().channel.clone()
    }

    /// The channels offered: tag and name.
    #[zbus(property)]
    fn channels(&self) -> Vec<(String, String)> {
        self.shared
            .channels
            .iter()
            .map(|c| (c.tag.clone(), c.name.clone()))
            .collect()
    }

    #[zbus(property)]
    fn booted_version(&self) -> String {
        let s = self.shared.lock();
        s.host
            .booted
            .as_ref()
            .map(|d| d.version.clone())
            .unwrap_or_default()
    }

    /// Downloaded, taking over at the next boot; empty if none.
    #[zbus(property)]
    fn staged_version(&self) -> String {
        let s = self.shared.lock();
        s.host
            .staged
            .as_ref()
            .map(|d| d.version.clone())
            .unwrap_or_default()
    }

    /// What a rollback goes back to; empty if none. While a rollback is
    /// queued, the version the next boot runs.
    #[zbus(property)]
    fn rollback_version(&self) -> String {
        let s = self.shared.lock();
        s.host
            .rollback
            .as_ref()
            .map(|d| d.version.clone())
            .unwrap_or_default()
    }

    /// The next boot goes back to the rollback version.
    #[zbus(property)]
    fn rollback_queued(&self) -> bool {
        self.shared.lock().host.rollback_queued
    }

    /// As of the last check.
    #[zbus(property)]
    fn update_available(&self) -> bool {
        self.shared.lock().update_available
    }

    #[zbus(property)]
    fn available_version(&self) -> String {
        self.shared.lock().available_version.clone()
    }

    /// The last check, in seconds since the epoch; 0 for none.
    #[zbus(property)]
    fn last_checked(&self) -> u64 {
        self.shared.lock().last_checked
    }

    /// Why the last operation failed; empty if it didn't.
    #[zbus(property)]
    fn last_error(&self) -> String {
        self.shared.lock().last_error.clone()
    }

    /// Whether the channel has an image the next boot doesn't run, and its
    /// version. Needs no authorization: it only asks the registry.
    async fn check(
        &self,
        #[zbus(signal_emitter)] emitter: SignalEmitter<'_>,
    ) -> fdo::Result<(bool, String)> {
        self.begin("checking")?;
        self.emit_all(&emitter).await?;
        let shared = self.shared.clone();
        let result = blocking::unblock(move || Update::check_now(&shared)).await;
        self.end(result.as_ref().map(|_| ()).map_err(Clone::clone));
        self.emit_all(&emitter).await?;
        result.map_err(fdo::Error::Failed)
    }

    /// Download and stage the channel's image, for the next boot. Returns at
    /// once; `Progress` follows it and `Finished` ends it.
    async fn update(
        &self,
        #[zbus(connection)] conn: &Connection,
        #[zbus(header)] hdr: Header<'_>,
        #[zbus(signal_emitter)] emitter: SignalEmitter<'_>,
    ) -> fdo::Result<()> {
        Self::authorize(conn, &hdr).await?;
        self.begin("updating")?;
        self.emit_all(&emitter).await?;
        let shared = self.shared.clone();
        let conn = conn.clone();
        thread::spawn(move || {
            let iface = zbus::block_on(conn.object_server().interface::<_, Update>(OBJECT_PATH));
            let Ok(iface) = iface else { return };
            let result = (|| {
                shared.refresh()?;
                let target = {
                    let s = shared.lock();
                    switch_target(&s.host, &s.channel)
                };
                shared
                    .tools
                    .update(target.as_deref(), &shared.cancel, |fraction, phase| {
                        {
                            let mut s = shared.lock();
                            s.progress = fraction;
                            s.phase = phase.as_str();
                        }
                        zbus::block_on(async {
                            let me = iface.get().await;
                            let _ = me.progress_changed(iface.signal_emitter()).await;
                            let _ = me.phase_changed(iface.signal_emitter()).await;
                            let _ = me.can_cancel_changed(iface.signal_emitter()).await;
                        });
                    })?;
                shared.refresh()?;
                let mut s = shared.lock();
                s.update_available = false;
                s.available_version.clear();
                Ok(())
            })();
            // A cancelled update is no failure: the page goes back to offering it.
            let cancelled = result.is_err() && shared.cancel.requested();
            let result = if cancelled {
                Err("cancelled".to_string())
            } else {
                result
            };
            zbus::block_on(async {
                let ok = result.is_ok();
                let message = result.as_ref().err().cloned().unwrap_or_default();
                iface
                    .get()
                    .await
                    .end(if cancelled { Ok(()) } else { result });
                emit(&iface).await;
                let _ = Update::finished(iface.signal_emitter(), "update", ok, &message).await;
            });
        });
        Ok(())
    }

    /// Stop the running update before it stages; `Finished` then reports it
    /// as `cancelled`.
    async fn cancel(
        &self,
        #[zbus(connection)] conn: &Connection,
        #[zbus(header)] hdr: Header<'_>,
    ) -> fdo::Result<()> {
        Self::authorize(conn, &hdr).await?;
        let s = self.shared.lock();
        if !s.can_cancel() {
            return Err(fdo::Error::Failed("no update to cancel".into()));
        }
        self.shared.cancel.request();
        Ok(())
    }

    /// Follow `tag` from the next update on.
    async fn set_channel(
        &self,
        tag: String,
        #[zbus(connection)] conn: &Connection,
        #[zbus(header)] hdr: Header<'_>,
        #[zbus(signal_emitter)] emitter: SignalEmitter<'_>,
    ) -> fdo::Result<()> {
        Self::authorize(conn, &hdr).await?;
        if !valid_channel(&self.shared.lock().host, &self.shared.channels, &tag) {
            return Err(fdo::Error::InvalidArgs(format!("unknown channel {tag}")));
        }
        let path = self.shared.state_dir.join("channel");
        std::fs::write(&path, format!("{tag}\n"))
            .map_err(|e| fdo::Error::Failed(format!("{}: {e}", path.display())))?;
        {
            let mut s = self.shared.lock();
            s.last_call = Some(Instant::now());
            s.channel = tag;
            s.update_available = false;
            s.available_version.clear();
        }
        self.emit_all(&emitter).await?;
        Ok(())
    }

    /// Boot the previous version next time.
    async fn rollback(
        &self,
        #[zbus(connection)] conn: &Connection,
        #[zbus(header)] hdr: Header<'_>,
        #[zbus(signal_emitter)] emitter: SignalEmitter<'_>,
    ) -> fdo::Result<()> {
        Self::authorize(conn, &hdr).await?;
        self.begin("rolling-back")?;
        self.emit_all(&emitter).await?;
        let shared = self.shared.clone();
        let result = blocking::unblock(move || {
            shared.tools.rollback()?;
            shared.refresh()
        })
        .await;
        self.end(result.clone());
        self.emit_all(&emitter).await?;
        Self::finished(
            &emitter,
            "rollback",
            result.is_ok(),
            result.as_ref().err().map_or("", |e| e),
        )
        .await?;
        result.map_err(fdo::Error::Failed)
    }

    /// An operation (`update`, `rollback`) ended; `message` says why it failed.
    #[zbus(signal)]
    async fn finished(
        emitter: &SignalEmitter<'_>,
        operation: &str,
        ok: bool,
        message: &str,
    ) -> zbus::Result<()>;
}

fn main() -> ExitCode {
    let state_dir = std::env::var_os("STATE_DIRECTORY")
        .map_or_else(|| PathBuf::from("/var/lib/uru-update"), PathBuf::from);
    let channels = channels::load(&[
        Path::new("/etc/uru-update/channels.toml"),
        Path::new("/usr/share/uru-update/channels.toml"),
    ]);
    let shared = Arc::new(Shared {
        tools: Tools::default(),
        cancel: Cancel::default(),
        channels,
        state_dir,
        snapshot: Mutex::new(Snapshot {
            state: "idle",
            last_call: Some(Instant::now()),
            ..Snapshot::default()
        }),
    });
    if let Err(e) = shared.refresh() {
        eprintln!("uru-updated: {e}");
        shared.lock().last_error = e;
    }
    let conn = match zbus::blocking::connection::Builder::system()
        .and_then(|b| {
            b.serve_at(
                OBJECT_PATH,
                Update {
                    shared: shared.clone(),
                },
            )
        })
        .and_then(|b| b.name(BUS_NAME))
        .and_then(|b| b.build())
    {
        Ok(conn) => conn,
        Err(e) => {
            eprintln!("uru-updated: {e}");
            return ExitCode::FAILURE;
        }
    };
    loop {
        thread::sleep(Duration::from_secs(5));
        let s = shared.lock();
        let idle = s.last_call.is_none_or(|t| t.elapsed() >= IDLE);
        if s.state == "idle" && idle {
            drop(s);
            drop(conn);
            return ExitCode::SUCCESS;
        }
    }
}

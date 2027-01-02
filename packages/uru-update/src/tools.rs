//! The commands the service runs: `bootc` for the host, `skopeo` for the
//! registry.

use std::io::{BufRead, BufReader};
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};
use std::os::unix::process::CommandExt;
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, AtomicI32, Ordering};

use crate::progress::{Phase, Progress};
use crate::status::Host;

/// A published image, as the registry has it for this host's platform.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Remote {
    pub digest: String,
    pub version: String,
}

impl Remote {
    /// From `skopeo inspect` JSON.
    pub fn parse(json: &str) -> Option<Remote> {
        let v: serde_json::Value = serde_json::from_str(json).ok()?;
        let digest = v.get("Digest")?.as_str()?.to_string();
        let version = v
            .get("Labels")
            .and_then(|l| l.get("org.opencontainers.image.version"))
            .and_then(|s| s.as_str())
            .unwrap_or_default()
            .to_string();
        Some(Remote { digest, version })
    }
}

/// Lets another thread stop a running update.
#[derive(Debug, Default)]
pub struct Cancel {
    /// The running bootc's process group; 0 when none.
    pgid: AtomicI32,
    requested: AtomicBool,
}

impl Cancel {
    /// Stop the running update: bootc and the image proxy it started.
    pub fn request(&self) {
        self.requested.store(true, Ordering::SeqCst);
        self.signal();
    }

    /// Forget an earlier request, for a new update.
    pub fn reset(&self) {
        self.requested.store(false, Ordering::SeqCst);
    }

    /// Whether the last update was asked to stop.
    pub fn requested(&self) -> bool {
        self.requested.load(Ordering::SeqCst)
    }

    fn signal(&self) {
        let pgid = self.pgid.load(Ordering::SeqCst);
        if pgid > 0 {
            // SAFETY: signals a process group this service started.
            unsafe { libc::kill(-pgid, libc::SIGTERM) };
        }
    }
}

pub struct Tools {
    pub bootc: PathBuf,
    pub skopeo: PathBuf,
}

impl Default for Tools {
    fn default() -> Self {
        Tools {
            bootc: "bootc".into(),
            skopeo: "skopeo".into(),
        }
    }
}

/// What a command said on stderr, last lines first, for an error message.
fn failure(what: &str, stderr: &[u8]) -> String {
    let text = String::from_utf8_lossy(stderr);
    let tail: Vec<&str> = text.lines().filter(|l| !l.trim().is_empty()).collect();
    match tail.last() {
        Some(line) => format!("{what}: {}", line.trim()),
        None => format!("{what} failed"),
    }
}

impl Tools {
    pub fn status(&self) -> Result<Host, String> {
        let out = Command::new(&self.bootc)
            .args(["status", "--format=json", "--format-version=1"])
            .stdin(Stdio::null())
            .output()
            .map_err(|e| format!("bootc: {e}"))?;
        if !out.status.success() {
            return Err(failure("bootc status", &out.stderr));
        }
        Host::parse(&String::from_utf8_lossy(&out.stdout)).map_err(|e| format!("bootc status: {e}"))
    }

    /// The published image `image` (`registry/repository:tag`) points at.
    pub fn remote(&self, image: &str) -> Result<Remote, String> {
        let out = Command::new(&self.skopeo)
            .args(["inspect", &format!("docker://{image}")])
            .stdin(Stdio::null())
            .output()
            .map_err(|e| format!("skopeo: {e}"))?;
        if !out.status.success() {
            return Err(failure("checking for updates", &out.stderr));
        }
        Remote::parse(&String::from_utf8_lossy(&out.stdout))
            .ok_or_else(|| "checking for updates: unexpected answer from the registry".into())
    }

    /// Download and stage the update: the followed image, or `switch_to`.
    /// `cancel` stops it; the result is then an error, and `cancel.requested()` says why.
    pub fn update(
        &self,
        switch_to: Option<&str>,
        cancel: &Cancel,
        mut on_progress: impl FnMut(f64, Phase),
    ) -> Result<(), String> {
        if cancel.requested() {
            return Err("cancelled".into());
        }
        let mut fds = [0; 2];
        // SAFETY: pipe2 fills both fds; the read end is closed on exec, the
        // write end is meant for the child.
        if unsafe { libc::pipe2(fds.as_mut_ptr(), 0) } != 0 {
            return Err(format!("pipe: {}", std::io::Error::last_os_error()));
        }
        // SAFETY: freshly created, owned here.
        let (read, write) = unsafe { (OwnedFd::from_raw_fd(fds[0]), OwnedFd::from_raw_fd(fds[1])) };
        // SAFETY: setting FD_CLOEXEC on an fd we own.
        unsafe { libc::fcntl(read.as_raw_fd(), libc::F_SETFD, libc::FD_CLOEXEC) };

        let mut cmd = Command::new(&self.bootc);
        match switch_to {
            Some(image) => cmd.args(["switch", image]),
            None => cmd.arg("upgrade"),
        };
        // Its own process group, so a cancel also stops the image proxy bootc starts.
        let child = cmd
            .arg(format!("--progress-fd={}", write.as_raw_fd()))
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .process_group(0)
            .spawn()
            .map_err(|e| format!("bootc: {e}"))?;
        cancel.pgid.store(child.id() as i32, Ordering::SeqCst);
        // A cancel that came before the group existed had nothing to signal.
        if cancel.requested() {
            cancel.signal();
        }
        // Only the child holds the write end now, so the read ends with it.
        drop(write);
        let mut progress = Progress::default();
        for line in BufReader::new(std::fs::File::from(read)).lines() {
            let Ok(line) = line else { break };
            if let Some((fraction, phase)) = progress.feed(&line) {
                on_progress(fraction, phase);
            }
        }
        let out = child.wait_with_output();
        cancel.pgid.store(0, Ordering::SeqCst);
        let out = out.map_err(|e| format!("bootc: {e}"))?;
        if out.status.success() {
            Ok(())
        } else {
            Err(failure("updating", &out.stderr))
        }
    }

    /// Boot the previous deployment next time.
    pub fn rollback(&self) -> Result<(), String> {
        let out = Command::new(&self.bootc)
            .arg("rollback")
            .stdin(Stdio::null())
            .output()
            .map_err(|e| format!("bootc: {e}"))?;
        if out.status.success() {
            Ok(())
        } else {
            Err(failure("rolling back", &out.stderr))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_skopeo_inspect() {
        let r = Remote::parse(
            r#"{"Digest":"sha256:ab","Labels":{"org.opencontainers.image.version":"20261231.4e745cb"}}"#,
        )
        .unwrap();
        assert_eq!(
            r,
            Remote {
                digest: "sha256:ab".into(),
                version: "20261231.4e745cb".into()
            }
        );
        assert_eq!(
            Remote::parse(r#"{"Digest":"sha256:ab"}"#).unwrap().version,
            ""
        );
        assert!(Remote::parse("{}").is_none());
    }

    /// A stand-in bootc that writes progress to the fd it's given, logs its
    /// arguments, and exits with `code`.
    fn fake_bootc(dir: &std::path::Path, code: i32) -> Tools {
        let log = dir.join("args");
        let script = format!(
            "#!/bin/sh\necho \"$@\" > {log}\nfd=${{3#--progress-fd=}}\nfor a in \"$@\"; do case $a in --progress-fd=*) fd=${{a#--progress-fd=}};; esac; done\n\
                 eval \"exec 9>&$fd\"\n\
                 echo '{{\"type\":\"ProgressBytes\",\"task\":\"pulling\",\"bytes\":5,\"bytesTotal\":10}}' >&9\n\
                 echo '{{\"type\":\"ProgressSteps\",\"task\":\"staging\",\"steps\":3,\"stepsTotal\":3}}' >&9\n\
                 echo 'error: disk full' >&2\nexit {code}\n",
            log = log.display()
        );
        fake_tool(dir, &script)
    }

    /// A `bootc` running `script`.
    fn fake_tool(dir: &std::path::Path, script: &str) -> Tools {
        use std::io::Write;
        let path = dir.join("bootc");
        // A child writes the script: a write fd held by this process would be inherited by a
        // concurrent test's fork, and exec'ing the script then fails with ETXTBSY.
        let mut child = Command::new("sh")
            .args(["-c", "cat > \"$0\" && chmod 755 \"$0\""])
            .arg(&path)
            .stdin(Stdio::piped())
            .spawn()
            .unwrap();
        child
            .stdin
            .take()
            .unwrap()
            .write_all(script.as_bytes())
            .unwrap();
        assert!(child.wait().unwrap().success());
        Tools {
            bootc: path,
            skopeo: "false".into(),
        }
    }

    #[test]
    fn update_reports_progress_from_the_child() {
        let dir = tempfile::tempdir().unwrap();
        let tools = fake_bootc(dir.path(), 0);
        let mut seen = Vec::new();
        tools
            .update(Some("ghcr.io/o/os:stable"), &Cancel::default(), |f, p| {
                seen.push((f, p))
            })
            .unwrap();
        assert_eq!(seen.len(), 2);
        assert!((seen[0].0 - 0.3).abs() < 1e-9 && seen[0].1 == Phase::Downloading);
        assert!((seen[1].0 - 1.0).abs() < 1e-9 && seen[1].1 == Phase::Staging);
        let args = std::fs::read_to_string(dir.path().join("args")).unwrap();
        assert!(
            args.starts_with("switch ghcr.io/o/os:stable --progress-fd="),
            "{args}"
        );
    }

    #[test]
    fn cancel_stops_bootc_and_what_it_started() {
        let dir = tempfile::tempdir().unwrap();
        let started = dir.path().join("started");
        // Like bootc with its image proxy: a child of its own, then a long wait.
        let tools = fake_tool(
            dir.path(),
            &format!(
                "#!/bin/sh
sleep 30 &
echo $! > {started}.tmp && mv {started}.tmp {started}
wait
",
                started = started.display()
            ),
        );
        let cancel = Cancel::default();
        let begun = std::time::Instant::now();
        let result = std::thread::scope(|scope| {
            let run = scope.spawn(|| tools.update(None, &cancel, |_, _| {}));
            while !started.exists() {
                std::thread::sleep(std::time::Duration::from_millis(10));
            }
            cancel.request();
            run.join().unwrap()
        });
        assert!(result.is_err() && cancel.requested());
        assert!(begun.elapsed() < std::time::Duration::from_secs(10));
        let sleeper: i32 = std::fs::read_to_string(&started)
            .unwrap()
            .trim()
            .parse()
            .unwrap();
        // Killed means gone, or a zombie its new parent hasn't reaped yet.
        let running = || {
            std::fs::read_to_string(format!("/proc/{sleeper}/stat")).is_ok_and(|stat| {
                !stat
                    .rsplit(')')
                    .next()
                    .unwrap_or("")
                    .trim_start()
                    .starts_with('Z')
            })
        };
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(5);
        while running() && std::time::Instant::now() < deadline {
            std::thread::sleep(std::time::Duration::from_millis(20));
        }
        assert!(!running(), "bootc's child survived the cancel");
    }

    #[test]
    fn a_cancelled_update_never_starts_bootc() {
        let dir = tempfile::tempdir().unwrap();
        let tools = fake_bootc(dir.path(), 0);
        let cancel = Cancel::default();
        cancel.request();
        assert!(tools.update(None, &cancel, |_, _| {}).is_err());
        assert!(!dir.path().join("args").exists());
    }

    #[test]
    fn a_failed_update_says_why() {
        let dir = tempfile::tempdir().unwrap();
        let tools = fake_bootc(dir.path(), 1);
        let err = tools
            .update(None, &Cancel::default(), |_, _| {})
            .unwrap_err();
        assert_eq!(err, "updating: error: disk full");
        let args = std::fs::read_to_string(dir.path().join("args")).unwrap();
        assert!(args.starts_with("upgrade --progress-fd="), "{args}");
    }

    #[test]
    fn errors_say_the_last_line() {
        assert_eq!(
            failure("updating", b"a\nb: no space\n\n"),
            "updating: b: no space"
        );
        assert_eq!(failure("updating", b""), "updating failed");
    }
}

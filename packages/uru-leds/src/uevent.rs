//! Kernel uevents: the backlight changing, LED devices appearing.
//!
//! Every backlight write (mxbrightnessd, Steam, anything) makes the kernel send a `change`
//! uevent, so following the display needs no polling and no session bus.

use std::io;
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};

#[derive(Debug, PartialEq, Eq)]
pub struct Event {
    pub action: String,
    pub devpath: String,
    pub subsystem: String,
}

impl Event {
    /// The device's sysfs name (the last path component).
    pub fn name(&self) -> &str {
        self.devpath.rsplit('/').next().unwrap_or("")
    }
}

/// Parses one kernel uevent datagram (`action@devpath\0KEY=value\0...`). Messages re-broadcast by
/// udev (they start with `libudev`) are not on the kernel group and are ignored anyway.
pub fn parse(buf: &[u8]) -> Option<Event> {
    let mut fields = buf
        .split(|b| *b == 0)
        .filter(|f| !f.is_empty())
        .map(String::from_utf8_lossy);
    let header = fields.next()?;
    let (action, devpath) = header.split_once('@')?;
    let mut subsystem = None;
    for field in fields {
        if let Some(value) = field.strip_prefix("SUBSYSTEM=") {
            subsystem = Some(value.to_string());
        }
    }
    Some(Event {
        action: action.to_string(),
        devpath: devpath.to_string(),
        subsystem: subsystem?,
    })
}

/// A socket on the kernel's uevent multicast group.
pub struct Listener {
    fd: OwnedFd,
}

impl Listener {
    pub fn open() -> io::Result<Self> {
        // SAFETY: plain socket(2)/bind(2) calls; the fd is owned immediately and the address
        // struct is fully initialised.
        unsafe {
            let raw = libc::socket(
                libc::AF_NETLINK,
                libc::SOCK_DGRAM | libc::SOCK_CLOEXEC,
                libc::NETLINK_KOBJECT_UEVENT,
            );
            if raw < 0 {
                return Err(io::Error::last_os_error());
            }
            let fd = OwnedFd::from_raw_fd(raw);
            let mut addr: libc::sockaddr_nl = std::mem::zeroed();
            addr.nl_family = libc::AF_NETLINK as libc::sa_family_t;
            addr.nl_groups = 1;
            let len = std::mem::size_of::<libc::sockaddr_nl>() as libc::socklen_t;
            if libc::bind(fd.as_raw_fd(), (&raw const addr).cast(), len) < 0 {
                return Err(io::Error::last_os_error());
            }
            Ok(Listener { fd })
        }
    }

    /// Blocks for the next event that parses.
    pub fn next(&self) -> io::Result<Event> {
        loop {
            if let Some(event) = self.recv(0)? {
                return Ok(event);
            }
        }
    }

    /// The next queued event, without waiting; `None` once the queue is empty.
    pub fn try_next(&self) -> io::Result<Option<Event>> {
        loop {
            match self.recv(libc::MSG_DONTWAIT) {
                Ok(Some(event)) => return Ok(Some(event)),
                Ok(None) => continue,
                Err(err) if err.kind() == io::ErrorKind::WouldBlock => return Ok(None),
                Err(err) => return Err(err),
            }
        }
    }

    /// One datagram; `Ok(None)` if it didn't parse.
    fn recv(&self, flags: libc::c_int) -> io::Result<Option<Event>> {
        let mut buf = [0u8; 8192];
        loop {
            // SAFETY: recv(2) into a buffer we own, bounded by its length.
            let n = unsafe {
                libc::recv(
                    self.fd.as_raw_fd(),
                    buf.as_mut_ptr().cast(),
                    buf.len(),
                    flags,
                )
            };
            if n >= 0 {
                return Ok(parse(&buf[..n as usize]));
            }
            let err = io::Error::last_os_error();
            match err.raw_os_error() {
                Some(libc::EINTR) => continue,
                // Events were dropped under load; whatever comes next still applies the current state.
                Some(libc::ENOBUFS) => return Ok(None),
                _ => return Err(err),
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_a_backlight_change() {
        let raw =
            b"change@/devices/platform/soc@0/ae94000.dsi/ae94000.dsi.0/backlight/ae94000.dsi.0\0\
ACTION=change\0DEVPATH=/devices/platform/soc@0/ae94000.dsi/ae94000.dsi.0/backlight/ae94000.dsi.0\0\
SUBSYSTEM=backlight\0SOURCE=sysfs\0SEQNUM=8915\0";
        let event = parse(raw).unwrap();
        assert_eq!(event.action, "change");
        assert_eq!(event.subsystem, "backlight");
        assert_eq!(event.name(), "ae94000.dsi.0");
    }

    #[test]
    fn ignores_garbage() {
        assert_eq!(parse(b""), None);
        assert_eq!(parse(b"libudev\0\xfe\xed"), None);
        assert_eq!(parse(b"add@/devices/x\0ACTION=add\0"), None, "no subsystem");
    }
}

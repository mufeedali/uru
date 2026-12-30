//! OS image updates for a bootc host, as a D-Bus service: check, download and
//! stage, switch channel, roll back. The work is `bootc` and `skopeo`'s; this
//! decides what to run and reports it.

pub mod channels;
pub mod progress;
pub mod status;
pub mod tools;

use status::{Host, split_image};
use tools::Remote;

pub const BUS_NAME: &str = "dev.mufeed.Uru.Update1";
pub const OBJECT_PATH: &str = "/dev/mufeed/Uru/Update1";
pub const POLKIT_ACTION: &str = "dev.mufeed.Uru.update";

/// The repository the host follows and the tag it follows there.
pub fn followed(host: &Host) -> (&str, &str) {
    split_image(&host.image)
}

/// The channel to follow: the saved one, else the followed tag.
pub fn current_channel<'a>(host: &'a Host, saved: Option<&'a str>) -> &'a str {
    saved
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| followed(host).1)
}

/// The image to switch to for `channel`, if it isn't the one followed.
pub fn switch_target(host: &Host, channel: &str) -> Option<String> {
    let (repository, tag) = followed(host);
    (tag != channel).then(|| format!("{repository}:{channel}"))
}

/// Whether `remote`, the channel's published image, is something the next
/// boot doesn't already run. Another channel always is.
pub fn update_available(host: &Host, channel: &str, remote: &Remote) -> bool {
    if switch_target(host, channel).is_some() {
        return true;
    }
    host.next().is_none_or(|next| next.digest != remote.digest)
}

/// A tag the service accepts: one of `channels`, or the followed one.
pub fn valid_channel(host: &Host, channels: &[channels::Channel], tag: &str) -> bool {
    channels.iter().any(|c| c.tag == tag) || followed(host).1 == tag
}

#[cfg(test)]
mod tests {
    use super::*;
    use status::Deployment;

    fn host(staged: Option<&str>) -> Host {
        let d = |digest: &str| Deployment {
            image: "ghcr.io/o/os:testing".into(),
            digest: digest.into(),
            version: String::new(),
        };
        Host {
            image: "ghcr.io/o/os:testing".into(),
            booted: Some(d("sha256:old")),
            staged: staged.map(d),
            rollback: None,
            rollback_queued: false,
        }
    }

    fn remote(digest: &str) -> Remote {
        Remote {
            digest: digest.into(),
            version: "v".into(),
        }
    }

    #[test]
    fn a_new_digest_is_an_update() {
        assert!(update_available(
            &host(None),
            "testing",
            &remote("sha256:new")
        ));
        assert!(!update_available(
            &host(None),
            "testing",
            &remote("sha256:old")
        ));
    }

    #[test]
    fn a_staged_update_counts_as_had() {
        assert!(!update_available(
            &host(Some("sha256:new")),
            "testing",
            &remote("sha256:new")
        ));
    }

    #[test]
    fn another_channel_is_a_switch() {
        let h = host(None);
        assert_eq!(
            switch_target(&h, "stable").as_deref(),
            Some("ghcr.io/o/os:stable")
        );
        assert_eq!(switch_target(&h, "testing"), None);
        assert!(update_available(&h, "stable", &remote("sha256:old")));
    }

    #[test]
    fn channels_default_to_the_followed_tag() {
        let h = host(None);
        assert_eq!(current_channel(&h, None), "testing");
        assert_eq!(current_channel(&h, Some("")), "testing");
        assert_eq!(current_channel(&h, Some("stable")), "stable");
        let listed = [channels::Channel {
            tag: "stable".into(),
            name: "Stable".into(),
        }];
        assert!(valid_channel(&h, &listed, "stable"));
        assert!(valid_channel(&h, &listed, "testing"));
        assert!(!valid_channel(&h, &listed, "../etc"));
    }
}

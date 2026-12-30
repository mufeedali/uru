//! The channels a host may follow: tags of the image it runs, with names.
//! `/etc/uru-update/channels.toml` replaces the OS's
//! `/usr/share/uru-update/channels.toml`.

use std::path::Path;

use serde::Deserialize;

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
pub struct Channel {
    pub tag: String,
    pub name: String,
}

#[derive(Deserialize)]
struct File {
    #[serde(default)]
    channel: Vec<Channel>,
}

pub fn parse(text: &str) -> Result<Vec<Channel>, toml::de::Error> {
    Ok(toml::from_str::<File>(text)?.channel)
}

/// The first readable file's channels; none if neither is there.
pub fn load(paths: &[&Path]) -> Vec<Channel> {
    for path in paths {
        let Ok(text) = std::fs::read_to_string(path) else {
            continue;
        };
        match parse(&text) {
            Ok(channels) => return channels,
            Err(e) => eprintln!("uru-updated: {}: {e}", path.display()),
        }
    }
    Vec::new()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_channels() {
        let c = parse("[[channel]]\ntag = \"stable\"\nname = \"Stable\"\n\n[[channel]]\ntag = \"testing\"\nname = \"Testing\"\n").unwrap();
        assert_eq!(c.len(), 2);
        assert_eq!(
            c[1],
            Channel {
                tag: "testing".into(),
                name: "Testing".into()
            }
        );
        assert!(parse("").unwrap().is_empty());
    }

    #[test]
    fn the_first_readable_file_wins() {
        let dir = tempfile::tempdir().unwrap();
        let admin = dir.path().join("admin.toml");
        let vendor = dir.path().join("vendor.toml");
        std::fs::write(
            &vendor,
            "[[channel]]\ntag = \"testing\"\nname = \"Testing\"\n",
        )
        .unwrap();
        assert_eq!(load(&[&admin, &vendor])[0].tag, "testing");
        std::fs::write(&admin, "[[channel]]\ntag = \"beta\"\nname = \"Beta\"\n").unwrap();
        assert_eq!(load(&[&admin, &vendor])[0].tag, "beta");
    }
}

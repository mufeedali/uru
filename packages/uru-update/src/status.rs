//! The host's deployments, from `bootc status --format=json --format-version=1`.

use serde::Deserialize;

/// One deployment's image.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Deployment {
    /// `registry/repository:tag`.
    pub image: String,
    pub digest: String,
    /// The image's `org.opencontainers.image.version`, if it has one.
    pub version: String,
}

/// What `bootc status` says, as far as updates go.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Host {
    /// The image the host follows (`spec.image.image`).
    pub image: String,
    pub booted: Option<Deployment>,
    /// Downloaded, taking over at the next boot.
    pub staged: Option<Deployment>,
    pub rollback: Option<Deployment>,
    /// The next boot goes back to `rollback`.
    pub rollback_queued: bool,
}

#[derive(Deserialize)]
struct Raw {
    spec: RawSpec,
    status: RawStatus,
}

#[derive(Deserialize)]
struct RawSpec {
    image: Option<RawImageRef>,
}

#[derive(Deserialize)]
struct RawImageRef {
    image: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawStatus {
    booted: Option<RawEntry>,
    staged: Option<RawEntry>,
    rollback: Option<RawEntry>,
    #[serde(default)]
    rollback_queued: bool,
}

#[derive(Deserialize)]
struct RawEntry {
    image: Option<RawImage>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawImage {
    image: RawImageRef,
    image_digest: String,
    version: Option<String>,
}

fn deployment(entry: Option<RawEntry>) -> Option<Deployment> {
    let image = entry?.image?;
    Some(Deployment {
        image: image.image.image,
        digest: image.image_digest,
        version: image.version.unwrap_or_default(),
    })
}

impl Host {
    pub fn parse(json: &str) -> Result<Host, serde_json::Error> {
        let raw: Raw = serde_json::from_str(json)?;
        Ok(Host {
            image: raw.spec.image.map(|i| i.image).unwrap_or_default(),
            booted: deployment(raw.status.booted),
            staged: deployment(raw.status.staged),
            rollback: deployment(raw.status.rollback),
            rollback_queued: raw.status.rollback_queued,
        })
    }

    /// The deployment the next boot uses: staged, else the rollback if
    /// queued, else the booted one.
    pub fn next(&self) -> Option<&Deployment> {
        if self.staged.is_some() {
            return self.staged.as_ref();
        }
        if self.rollback_queued {
            return self.rollback.as_ref();
        }
        self.booted.as_ref()
    }
}

/// `registry/repository` and `tag` of an image reference (a digest is dropped).
pub fn split_image(image: &str) -> (&str, &str) {
    let image = image.split('@').next().unwrap_or(image);
    // The tag follows the last ':' after the last '/', so a registry port stays.
    let slash = image.rfind('/').map_or(0, |i| i + 1);
    match image[slash..].rfind(':') {
        Some(i) => (&image[..slash + i], &image[slash + i + 1..]),
        None => (image, "latest"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_a_real_status() {
        let host = Host::parse(include_str!(
            "../tests/fixtures/status-booted-rollback.json"
        ))
        .unwrap();
        assert_eq!(host.image, "ghcr.io/mufeedali/uru:testing");
        let booted = host.booted.as_ref().unwrap();
        assert_eq!(booted.version, "20261226.1525588");
        assert!(booted.digest.starts_with("sha256:abac628a"));
        assert_eq!(host.rollback.as_ref().unwrap().version, "20261226.3a72408");
        assert!(host.staged.is_none());
        assert!(!host.rollback_queued);
        assert_eq!(host.next(), host.booted.as_ref());
    }

    #[test]
    fn splits_image_references() {
        assert_eq!(
            split_image("ghcr.io/o/os:testing"),
            ("ghcr.io/o/os", "testing")
        );
        assert_eq!(
            split_image("localhost:5000/os:beta"),
            ("localhost:5000/os", "beta")
        );
        assert_eq!(
            split_image("localhost:5000/os"),
            ("localhost:5000/os", "latest")
        );
        assert_eq!(
            split_image("ghcr.io/o/os:t@sha256:ab"),
            ("ghcr.io/o/os", "t")
        );
    }
}

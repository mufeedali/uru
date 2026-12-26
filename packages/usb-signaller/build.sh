#!/bin/bash
# Build usb-signaller at the pin with uru/patches. Output: /work/out/*.rpm.
set -euxo pipefail

stage=/build/packages/usb-signaller
# shellcheck source=/dev/null
source "${stage}/PIN.env"

dnf -y install --setopt=install_weak_deps=False systemd-devel

src=/work/src
rm -rf /work
mkdir -p "${src}" /work/out
git init -q "${src}"
for attempt in 1 2 3 4 5; do
    git -C "${src}" fetch -q --depth 1 "${REPO}" "${COMMIT}" && break
    [[ "${attempt}" -lt 5 ]] || { echo "ERROR: failed to fetch ${REPO} @ ${COMMIT}" >&2; exit 1; }
    sleep $((attempt * 3))
done
git -C "${src}" checkout -q FETCH_HEAD
cd "${src}"
for p in "${stage}"/uru/patches/*.patch; do
    git apply --index "${p}"
done

export CARGO_INCREMENTAL=0 CARGO_NET_RETRY=10
cargo test --locked --release
cargo build --locked --release --target aarch64-unknown-linux-gnu

PKG_VERSION="${VERSION}" PKG_RELEASE="1.uru.fc44" PKG_ARCH=aarch64 \
    nfpm pkg --config "${stage}/nfpm.yaml" --packager rpm --target /work/out
ls -lh /work/out

cd /
find /work -mindepth 1 -maxdepth 1 ! -name out -exec rm -rf {} +
rm -rf /root/.cargo/registry /root/.cargo/git /var/cache/dnf /var/cache/libdnf5

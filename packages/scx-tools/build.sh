#!/bin/bash
# Build scx-tools (scx_loader, scxctl) from the pinned upstream commit. Output: /work/out/*.rpm.
set -euxo pipefail

stage=/build/packages/scx-tools
# shellcheck source=/dev/null
source "${stage}/PIN.env"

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

# The files upstream's xtask installs: fail if that list changes, so nfpm.yaml follows it.
expected='configs/org.scx.Loader.conf configs/org.scx.Loader.policy configs/org.scx.Loader.xml configs/scx_loader.toml services/org.scx.Loader.service services/scx_loader.service'
actual=$(grep -v '^[[:space:]]*#' crates/scx_loader/Cargo.toml |
    sed -n 's/.*target = "\([^"]*\)".*/\1/p' | LC_ALL=C sort | xargs)
[[ "${actual}" == "${expected}" ]] || { echo "ERROR: scx_loader installs ${actual}" >&2; exit 1; }

export CARGO_INCREMENTAL=0 CARGO_NET_RETRY=10
cargo build --locked --release --target aarch64-unknown-linux-gnu -p scx_loader -p scxctl

PKG_VERSION="${VERSION}" PKG_RELEASE="1.git${COMMIT:0:7}.fc45" PKG_ARCH=aarch64 \
    nfpm pkg --config "${stage}/nfpm.yaml" --packager rpm --target /work/out
ls -lh /work/out

find /work -mindepth 1 -maxdepth 1 ! -name out -exec rm -rf {} +
rm -rf /root/.cargo/registry /root/.cargo/git

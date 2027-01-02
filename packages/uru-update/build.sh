#!/bin/bash
# Build uru-update from its in-tree source. Output: /work/out/*.rpm.
set -euxo pipefail

src=/build/packages/uru-update
work=/work/src
rm -rf /work
mkdir -p "${work}" /work/out
cp -a "${src}/." "${work}/"
cd "${work}"

export CARGO_INCREMENTAL=0 CARGO_NET_RETRY=10
cargo test --locked --release
cargo build --locked --release --target aarch64-unknown-linux-gnu

version=$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)
PKG_VERSION="${version}" PKG_RELEASE="1.fc45" PKG_ARCH=aarch64 \
    nfpm pkg --config packaging/nfpm.yaml --packager rpm --target /work/out
ls -lh /work/out

find /work -mindepth 1 -maxdepth 1 ! -name out -exec rm -rf {} +
rm -rf /root/.cargo/registry /root/.cargo/git

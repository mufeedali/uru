#!/bin/bash
# Build mechanix-flutter-engine at the pin: flutter-elinux's prebuilt engine plus the Wayland
# embedder rebuilt with the pin's patches. Output: /work/out/*.rpm (the -data package stays Mecha's).
set -euxo pipefail

stage=/build/packages/mechanix-flutter-engine
# shellcheck source=/dev/null
source "${stage}/PIN.env"
# Flutter unpacks its downloads with tar as root; in a rootless build it can't keep their owners.
export TAR_OPTIONS=--no-same-owner

dnf -y install --setopt=install_weak_deps=False \
    clang cmake make pkgconf-pkg-config unzip \
    wayland-devel wayland-protocols-devel libxkbcommon-devel \
    mesa-libEGL-devel mesa-libGLES-devel libdrm-devel

fetch() { # <dir> <repo> <ref>
    git init -q "$1"
    for attempt in 1 2 3 4 5; do
        git -C "$1" fetch -q --depth 1 "$2" "$3" && break
        [[ "${attempt}" -lt 5 ]] || { echo "ERROR: failed to fetch $2 @ $3" >&2; exit 1; }
        sleep $((attempt * 3))
    done
    git -C "$1" checkout -q FETCH_HEAD
}

rm -rf /work /opt/flutter-elinux
mkdir -p /work/out
fetch /opt/flutter-elinux https://github.com/flutter-elinux/flutter-elinux.git "refs/tags/${FLUTTER_ELINUX_VERSION}"
git config --global --add safe.directory '*'
export PATH="/opt/flutter-elinux/bin:${PATH}"
flutter-elinux precache --elinux

src=/work/src
fetch "${src}" "${REPO}" "${COMMIT}"
cd "${src}"

engine_dir=/opt/flutter-elinux/flutter/bin/cache/artifacts/engine/elinux-arm64-release
mkdir -p artifacts
cp "${engine_dir}/libflutter_engine.so" artifacts/
./scripts/build-embedder.sh /opt/flutter-elinux artifacts/libflutter_engine.so artifacts

PKG_VERSION="${FLUTTER_ELINUX_VERSION}" PKG_RELEASE="1.uru.git${COMMIT:0:7}.fc44" PKG_ARCH=aarch64 \
    nfpm pkg --config packaging/nfpm/nfpm.yaml --packager rpm --target /work/out
ls -lh /work/out

cd /
find /work -mindepth 1 -maxdepth 1 ! -name out -exec rm -rf {} +
rm -rf /opt/flutter-elinux /root/.cache /root/.config /var/cache/dnf /var/cache/libdnf5
find /tmp -mindepth 1 -delete 2>/dev/null || true

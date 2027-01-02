#!/bin/bash
# Build mechanix-settings at the pin with uru/patches. Output: /work/out/*.rpm.
set -euxo pipefail

stage=/build/packages/mechanix-settings
# shellcheck source=/dev/null
source "${stage}/PIN.env"
export ELINUX_ENGINE_BASE_URL
# Flutter unpacks its downloads with tar as root; in a rootless build it can't keep their owners.
export TAR_OPTIONS=--no-same-owner

dnf -y install --setopt=install_weak_deps=False \
    clang cmake ninja-build gcc-c++ pkgconf-pkg-config unzip file python3 \
    wayland-devel libxkbcommon-devel mesa-libEGL-devel mesa-libGLES-devel \
    gstreamer1-devel gstreamer1-plugins-base-devel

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

src=/work/src
fetch "${src}" "${REPO}" "${COMMIT}"
cd "${src}"
for p in "${stage}"/uru/patches/*.patch; do
    git apply --index "${p}"
done

flutter-elinux --version
flutter-elinux pub get --enforce-lockfile
# The patched features' own tests (upstream's suite is not ours to gate on).
# Display's repository test opens libmxconfig, which this image lacks; the rest needs none.
flutter-elinux test --no-pub test/features/lighting test/features/display/blocs \
    test/features/display/presentation test/core/utils/helper_test.dart \
    test/features/battery/presentation \
    test/features/bluetooth/presentation/screens/about_device_screen_test.dart \
    test/features/lock_screen/blocs test/features/lock_screen/presentation \
    test/features/performance test/features/controller/controller_test.dart \
    test/features/developer test/features/sleep/sleep_test.dart \
    test/features/display/data/panel_modes_test.dart test/features/updates \
    test/features/vpn
flutter-elinux build elinux --release

bundle=
for dir in build/elinux/arm64/release/bundle build/elinux/aarch64/release/bundle; do
    [[ -x "${dir}/mechanix_settings" ]] && { bundle=${dir}; break; }
done
[[ -n "${bundle}" ]] || { echo "ERROR: no bundle built" >&2; exit 1; }
rm -rf stage && mkdir stage && cp -a "${bundle}" stage/bundle

version=$(sed -n 's/^version:[[:space:]]*\([^+[:space:]]*\).*/\1/p' pubspec.yaml)
PKG_VERSION="${version}" PKG_RELEASE="1.uru.git${COMMIT:0:7}.fc45" PKG_ARCH=aarch64 \
    nfpm pkg --config packaging/nfpm/nfpm.yaml --packager rpm --target /work/out
ls -lh /work/out

cd /
find /work -mindepth 1 -maxdepth 1 ! -name out -exec rm -rf {} +
rm -rf /opt/flutter-elinux /root/.pub-cache /root/.cache /root/.config /var/cache/dnf /var/cache/libdnf5
find /tmp -mindepth 1 -delete 2>/dev/null || true

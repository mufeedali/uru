#!/bin/bash
set -euo pipefail

# Resolve Armada's prebuilt non-KDE OCI package stage refs from the pinned
# build/armada-src checkout using Armada's own packages/package-hash.sh.
#
# Usage:
#   scripts/resolve-armada-refs.sh [--verify]
#
# Outputs <PKG>_REF=<registry>/<pkg>:<hash> lines suitable for --build-arg-file.

script_dir=$(cd "$(dirname "$0")" && pwd)
repo_root=$(cd "${script_dir}/.." && pwd)
# shellcheck source=../armada.env
source "${repo_root}/armada.env"

verify=0
if [[ "${1:-}" == "--verify" ]]; then
    verify=1
fi

armada_src="${ARMADA_SRC:-${repo_root}/build/armada-src}"
hasher="${armada_src}/packages/package-hash.sh"

if [[ ! -x "${hasher}" ]]; then
    echo "ERROR: ${hasher} not found; run scripts/fetch-armada.sh first" >&2
    exit 1
fi

# All Armada image package stages except KDE-only packages (kwin, powerdevil).
armada_pkgs=(
    steam-bootstrap
    fex
    fex-rootfs-archlinux
    mesa
    mangohud
    gamescope
    gamescope-session
    gamescope-session-steam
    proton-cachyos
    protontricks
    kernel
    inputplumber
    libssc
    hexagonrpc
    fastrpc
    steamos-manager
    networkmanager
    wpa_supplicant
    wireplumber
    scx-scheds
    jupiter-hw-support
    mesa-android
    lepton
    mesa-x86
    extest
    qcom-va-driver
    armada-aurora
    armada-splash
    armada-logos
    openabl-updater
    armada-rgb
    armada-ssc
    dtbloader
    umtp-responder
)

for pkg in "${armada_pkgs[@]}"; do
    hash=$("${hasher}" "${pkg}")
    ref="${ARMADA_PKG_REGISTRY}/${pkg}:${hash}"
    if [[ "${verify}" -eq 1 ]]; then
        skopeo inspect --no-creds --raw "docker://${ref}" >/dev/null \
            || { echo "ERROR: missing Armada package stage: ${ref}" >&2; exit 1; }
    fi
    var=$(printf '%s' "${pkg}" | tr '[:lower:]-' '[:upper:]_')_REF
    printf '%s=%s\n' "${var}" "${ref}"
done

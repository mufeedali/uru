#!/bin/bash
set -euxo pipefail

# Build a single Mechanix package RPM from packages/<pkg>/PIN.env using the
# upstream repo's own packaging/nfpm/nfpm.yaml.

pkg=${1:?usage: build.sh <package>}
# shellcheck source=/dev/null
source "/build/packages/${pkg}/PIN.env"

export CARGO_INCREMENTAL=0
export CARGO_NET_RETRY=10
export CARGO_NET_GIT_FETCH_WITH_CLI=true
export RUST_BACKTRACE=short

src=/build/src
rm -rf "${src}"
mkdir -p "${src}"
git init -q "${src}"
git -C "${src}" remote add origin "${REPO}"

for attempt in 1 2 3 4 5; do
    if git -C "${src}" fetch --depth 1 origin "${COMMIT}"; then
        break
    fi
    [[ "${attempt}" -lt 5 ]] || { echo "ERROR: failed to fetch ${REPO} @ ${COMMIT}" >&2; exit 1; }
    sleep $((attempt * 3))
done

git -C "${src}" checkout -q FETCH_HEAD
git config --global --add safe.directory "${src}"
cd "${src}"

# Uru's patches on the pin, developed on the `uru` branch of the RP6 fork.
patched=
for p in "/build/packages/${pkg}/uru/patches"/*.patch; do
    [[ -e "${p}" ]] || continue
    git apply --index "${p}"
    patched=.uru
done

if [[ "${BUILD:-rust}" == "rust" ]]; then
    # shellcheck disable=SC2086
    cargo build --release --target aarch64-unknown-linux-gnu ${CARGO_ARGS:-}
fi

if [[ -f "/build/packages/${pkg}/post-build.sh" ]]; then
    bash "/build/packages/${pkg}/post-build.sh" "${src}"
fi

export PKG_VERSION="${VERSION}"
export PKG_RELEASE="1${patched}.git${COMMIT:0:7}.fc44"
export PKG_ARCH="aarch64"

mkdir -p /rpms
nfpm pkg \
    --config "${NFPM_CONFIG:-packaging/nfpm/nfpm.yaml}" \
    --packager rpm \
    --target /rpms

ls -lh /rpms/*.rpm

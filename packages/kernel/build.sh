#!/bin/bash
# Uru kernel stage: Armada's kernel recipe at the pin plus Uru's layer (uru/), built with
# Armada's own build-kernel.sh. Output: /work/out/armada-kernel-<kver>.tar.zst (+ .sha256).
set -euxo pipefail

stage=/build/packages/kernel
# shellcheck source=/dev/null
source "${stage}/PIN.env"

dnf -y install git
src=/build/armada
rm -rf "${src}"
git init -q "${src}"
git -C "${src}" remote add origin "${REPO}"
git -C "${src}" sparse-checkout set --no-cone /packages/kernel/
for attempt in 1 2 3 4 5; do
    git -C "${src}" fetch --depth 1 --filter=blob:none origin "${COMMIT}" && break
    [[ "${attempt}" -lt 5 ]] || { echo "ERROR: failed to fetch ${REPO} @ ${COMMIT}" >&2; exit 1; }
    sleep $((attempt * 3))
done
git -C "${src}" checkout -q FETCH_HEAD

rm -rf /work
cp -a "${src}/packages/kernel" /work
uru="${stage}/uru"
series=/work/patches/series

# Drops first, so a dropped Armada patch cannot be re-listed by accident.
while read -r name _; do
    [[ -z "${name}" || "${name}" == \#* ]] && continue
    grep -qx "${name}" <(sed 's/#.*//; s/[[:space:]]*$//' "${series}") \
        || { echo "ERROR: uru/drop names ${name}, not in Armada's series" >&2; exit 1; }
    sed -i "s|^${name}\([[:space:]#].*\)\?$|# dropped by uru/drop: ${name}|" "${series}"
done < "${uru}/drop"

# Uru patches live in patches/uru/ so their names never collide with Armada's.
mkdir -p /work/patches/uru
cp "${uru}"/patches/*.patch /work/patches/uru/ 2>/dev/null || true
{
    echo
    echo "# ============== Uru (packages/kernel/uru/series) =============="
    sed -E 's/#.*//; s/[[:space:]]+$//; /^$/d; s|^|uru/|' "${uru}/series"
} >> "${series}"

# DTS files and DT edit patches: build-kernel.sh applies dts/*.patch in glob order, Armada's first.
for f in "${uru}"/dts/*.dts "${uru}"/dts/*.dtsi; do
    [[ -e "${f}" ]] && cp "${f}" /work/dts/
done
for f in "${uru}"/dts/*.patch; do
    [[ -e "${f}" ]] && cp "${f}" "/work/dts/zz-uru-$(basename "${f}")"
done

cat "${uru}/config.overrides" >> /work/config/armada-kernel.config.overrides

cd /work
export KBUILD_BUILD_USER=uru
# CI mounts a ccache it keeps between runs here; local builds use the stage's cache mount.
[[ -d /ccache-ci ]] && export CCACHE_DIR=/ccache-ci
./build.sh

# A RUN commits its whole diff: keep only the artifacts, not the build tree (as Armada's scrub).
find /work -mindepth 1 -maxdepth 1 ! -name out -exec rm -rf {} +
rm -rf /build/armada /root/.cache /var/cache/dnf /var/cache/libdnf5
find /tmp -mindepth 1 -delete 2>/dev/null || true

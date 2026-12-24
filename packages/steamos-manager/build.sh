#!/bin/bash
# Armada's steamos-manager recipe at the pin, with uru/patches replacing Armada's patch of the same
# number. Output: /work/out/steamos-manager-*.rpm.
set -euxo pipefail

stage=/build/packages/steamos-manager
# shellcheck source=/dev/null
source "${stage}/PIN.env"
bash /build/packages/lib/fetch-armada-recipe.sh "${REPO}" "${COMMIT}" steamos-manager /work

for p in "${stage}"/uru/patches/*.patch; do
    name=$(basename "${p}")
    old=(/work/patches/"${name%%-*}"-*.patch)
    [[ ${#old[@]} -eq 1 && -e "${old[0]}" ]] || { echo "ERROR: no Armada patch numbered like ${name}" >&2; exit 1; }
    grep -q "^Patch[0-9]*:[[:space:]]*$(basename "${old[0]}")$" /work/steamos-manager.spec \
        || { echo "ERROR: $(basename "${old[0]}") is not in Armada's spec" >&2; exit 1; }
    sed -i "s|^\(Patch[0-9]*:[[:space:]]*\)$(basename "${old[0]}")$|\1${name}|" /work/steamos-manager.spec
    rm "${old[0]}"
    cp "${p}" /work/patches/
done

# GitLab 403s archive downloads from CI; spectool keeps a Source0 that is already there.
commit=$(source /work/BASE.env && echo "${COMMIT}")
src=$(mktemp -d)
git init -q "${src}"
for attempt in 1 2 3 4 5; do
    git -C "${src}" fetch --depth 1 https://gitlab.steamos.cloud/holo/steamos-manager.git "${commit}" && break
    [[ "${attempt}" -lt 5 ]] || { echo "ERROR: failed to fetch steamos-manager @ ${commit}" >&2; exit 1; }
    sleep $((attempt * 3))
done
mkdir -p /tmp/rpmbuild/SOURCES
git -C "${src}" archive --format=tar.gz --prefix="steamos-manager-${commit}/" \
    -o "/tmp/rpmbuild/SOURCES/steamos-manager-${commit}.tar.gz" FETCH_HEAD
rm -rf "${src}"

cd /work
./build.sh

find /work -mindepth 1 -maxdepth 1 ! -name out -exec rm -rf {} +
rm -rf /root/.cache /root/.cargo /var/cache/dnf /var/cache/libdnf5
find /tmp -mindepth 1 -delete 2>/dev/null || true

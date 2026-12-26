#!/bin/bash
# Armada's libssc recipe at the pin, with uru/patches added. Output: /work/out/libssc-*.rpm and
# libssc-devel (for building iio-sensor-proxy; the image installs only libssc).
set -euxo pipefail

stage=/build/packages/libssc
# shellcheck source=/dev/null
source "${stage}/PIN.env"
bash /build/packages/lib/fetch-armada-recipe.sh "${REPO}" "${COMMIT}" libssc /work

for p in "${stage}"/uru/patches/*.patch; do
    name=$(basename "${p}")
    # Armada's recipe applies every NNNN-*.patch in patches/; a clash would silently replace one.
    if compgen -G "/work/patches/${name%%-*}-*.patch" >/dev/null; then
        echo "ERROR: Armada already has a patch numbered like ${name}" >&2
        exit 1
    fi
    cp "${p}" /work/patches/
done

cd /work
./build.sh
cp /tmp/packages/anda-build/rpm/rpms/libssc-devel-[0-9]*.rpm /work/out/
ls -l /work/out

find /work -mindepth 1 -maxdepth 1 ! -name out -exec rm -rf {} +
rm -rf /tmp/packages /root/.cache /var/cache/dnf /var/cache/libdnf5

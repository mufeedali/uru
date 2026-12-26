#!/bin/bash
# Armada's InputPlumber recipe at the pin, with uru/patches added after Armada's.
# Output: /work/out/*.rpm.
set -euxo pipefail

stage=/build/packages/inputplumber
# shellcheck source=/dev/null
source "${stage}/PIN.env"
bash /build/packages/lib/fetch-armada-recipe.sh "${REPO}" "${COMMIT}" inputplumber /work

spec=/work/inputplumber.spec
last=$(grep -n '^Patch[0-9]*:' "${spec}" | tail -1 | cut -d: -f1)
[[ -n "${last}" ]] || { echo "ERROR: Armada's spec lists no patches" >&2; exit 1; }
for p in "${stage}"/uru/patches/*.patch; do
    name=$(basename "${p}")
    num=$((10#${name%%-*}))
    if grep -q "^Patch${num}:" "${spec}"; then
        echo "ERROR: Armada's spec already has Patch${num}" >&2
        exit 1
    fi
    cp "${p}" /work/patches/
    sed -i "${last}a Patch${num}:        ${name}" "${spec}"
    last=$((last + 1))
done
grep '^Patch' "${spec}"

cd /work
./build.sh

find /work -mindepth 1 -maxdepth 1 ! -name out -exec rm -rf {} +
rm -rf /root/.cache /root/.cargo /var/cache/dnf /var/cache/libdnf5
find /tmp -mindepth 1 -delete 2>/dev/null || true

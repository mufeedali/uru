#!/bin/bash
# Rebuild the pinned Fedora iwd SRPM with patches/. Output: /work/out/*.rpm.
set -euxo pipefail

stage=/build/packages/iwd
# shellcheck source=/dev/null
source "${stage}/PIN.env"

dnf -y install rpm-build rpmdevtools koji "dnf-command(builddep)"
export HOME=/tmp
rpmdev-setuptree
cd /tmp
koji download-build --arch=src "${SRPM}"
printf '%s  %s.src.rpm\n' "${SRPM_SHA256}" "${SRPM}" | sha256sum -c -
rpm -i "${SRPM}.src.rpm"
spec="${HOME}/rpmbuild/SPECS/iwd.spec"

grep -qE '^%autosetup.*-p1' "${spec}" || { echo "ERROR: iwd.spec no longer auto-applies patches" >&2; exit 1; }
cp "${stage}"/patches/*.patch "${HOME}/rpmbuild/SOURCES/"
# Each lands right after Source0, so insert last first to keep file-name order.
mapfile -t patches < <(cd "${stage}/patches" && ls -1 *.patch | LC_ALL=C sort -r)
n=$((9000 + ${#patches[@]}))
for p in "${patches[@]}"; do
    sed -i "/^Source0:/a Patch${n}: ${p}" "${spec}"
    n=$((n - 1))
done

dnf -y builddep "${spec}"
rpmbuild -bb --define "dist .fc44.uru" "${spec}"

mkdir -p /work/out
cp "${HOME}"/rpmbuild/RPMS/*/iwd-[0-9]*.rpm /work/out/
rm -rf /tmp/* /var/cache/dnf /var/cache/libdnf5 2>/dev/null || true

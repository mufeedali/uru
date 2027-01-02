#!/bin/bash
# Fedora's iio-sensor-proxy with sensor core (libssc) support and patches/.
# Output: /work/out/iio-sensor-proxy-*.rpm.
set -euxo pipefail

stage=/build/packages/iio-sensor-proxy
# shellcheck source=/dev/null
source "${stage}/PIN.env"

dnf -y install rpm-build rpmdevtools koji "dnf-command(builddep)"
dnf -y install /libssc/libssc-[0-9]*.rpm /libssc/libssc-devel-[0-9]*.rpm
export HOME=/tmp
rpmdev-setuptree
cd /tmp
koji download-build --arch=src "${SRPM}"
printf '%s  %s.src.rpm\n' "${SRPM_SHA256}" "${SRPM}" | sha256sum -c -
rpm -i "${SRPM}.src.rpm"
spec="${HOME}/rpmbuild/SPECS/iio-sensor-proxy.spec"

grep -qE '^%autosetup' "${spec}" || { echo "ERROR: spec no longer uses %autosetup" >&2; exit 1; }
grep -qE '^%meson .*-Dssc-support=disabled' "${spec}" \
    || { echo "ERROR: spec's %meson no longer sets -Dssc-support=disabled" >&2; exit 1; }
release=${SRPM##*-}
sed -i \
    -e "s/^Release:.*/Release:        ${release%%.*}.uru%{?dist}/" \
    -e 's/-Dssc-support=disabled/-Dssc-support=enabled/' \
    -e '0,/^BuildRequires:/s//BuildRequires:  pkgconfig(libssc)\nBuildRequires:/' \
    "${spec}"
n=9000
for p in "${stage}"/patches/*.patch; do
    cp "${p}" "${HOME}/rpmbuild/SOURCES/"
    sed -i "/^Source0:/a Patch${n}:      $(basename "${p}")" "${spec}"
    n=$((n + 1))
done
rpmspec -P "${spec}" | grep -E '^(Version|Release|Patch|BuildRequires: *pkgconfig\(libssc)|^%meson|meson setup' | head -20

dnf -y builddep "${spec}"
rpmbuild -bb "${spec}"
mkdir -p /work/out
cp "${HOME}"/rpmbuild/RPMS/*/iio-sensor-proxy-[0-9]*.rpm /work/out/
ls -l /work/out
rm -rf "${HOME}/rpmbuild" /tmp/*.src.rpm /var/cache/dnf /var/cache/libdnf5

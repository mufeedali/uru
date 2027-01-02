#!/bin/bash
# Build steam-notif-daemon from the pinned upstream commit with the stage's spec.
# Output: /work/out/*.rpm.
set -euxo pipefail

stage=/build/packages/steam-notif-daemon
# shellcheck source=/dev/null
source "${stage}/PIN.env"

dnf -y install rpm-build rpmdevtools git-core "dnf-command(builddep)"
export HOME=/tmp
rpmdev-setuptree

src=/tmp/src
git init -q "${src}"
for attempt in 1 2 3 4 5; do
    git -C "${src}" fetch -q --depth 1 "${REPO}" "${COMMIT}" && break
    [[ "${attempt}" -lt 5 ]] || { echo "ERROR: failed to fetch ${REPO} @ ${COMMIT}" >&2; exit 1; }
    sleep $((attempt * 3))
done
git -C "${src}" archive --format=tar.gz --prefix="steam_notif_daemon-${VERSION}/" FETCH_HEAD \
    >"${HOME}/rpmbuild/SOURCES/steam_notif_daemon-${VERSION}.tar.gz"

spec="${HOME}/rpmbuild/SPECS/steam-notif-daemon.spec"
cp "${stage}/steam-notif-daemon.spec" "${spec}"
dnf -y builddep --define "pkg_version ${VERSION}" "${spec}"
rpmbuild -bb --define "pkg_version ${VERSION}" --define "dist .fc45.uru" "${spec}"
mkdir -p /work/out
cp "${HOME}"/rpmbuild/RPMS/*/steam-notif-daemon-[0-9]*.rpm /work/out/
ls -l /work/out

rm -rf "${HOME}/rpmbuild" "${src}" /var/cache/dnf /var/cache/libdnf5

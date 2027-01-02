#!/bin/bash
# libssc as Armada builds it (Terra's spec at the recipe's TERRA_COMMIT, plus Armada's patches), with
# uru/patches added, built with plain rpmbuild. Terra's spec and libssc's source come from git, so
# nothing depends on Terra's package servers or build tooling.
# Output: /work/out/libssc-*.rpm and libssc-devel (for building iio-sensor-proxy; the image installs
# only libssc).
set -euxo pipefail

stage=/build/packages/libssc
# shellcheck source=/dev/null
source "${stage}/PIN.env"
mkdir -p /work
bash /build/packages/lib/fetch-armada-recipe.sh "${REPO}" "${COMMIT}" libssc /work/recipe
# shellcheck source=/dev/null
source /work/recipe/BASE.env

dnf -y install rpm-build rpmdevtools git-core "dnf-command(builddep)"

fetch() { # <dir> <repo> <ref> [sparse path]
    git init -q "$1"
    [[ -n "${4:-}" ]] && git -C "$1" sparse-checkout set --no-cone "/$4/"
    for attempt in 1 2 3 4 5; do
        git -C "$1" fetch -q --depth 1 --filter=blob:none "$2" "$3" && break
        [[ "${attempt}" -lt 5 ]] || { echo "ERROR: failed to fetch $2 @ $3" >&2; exit 1; }
        sleep $((attempt * 3))
    done
    git -C "$1" checkout -q FETCH_HEAD
}

export HOME=/tmp
rpmdev-setuptree
sources="${HOME}/rpmbuild/SOURCES"
spec="${HOME}/rpmbuild/SPECS/libssc.spec"

fetch /tmp/terra https://github.com/terrapkg/packages.git "${TERRA_COMMIT}" anda/lib/libssc
cp /tmp/terra/anda/lib/libssc/*.patch "${sources}/"
cp /tmp/terra/anda/lib/libssc/libssc.spec "${spec}"

# The spec's Source0 is a forge archive of the version tag; pack the same tree from git.
version=$(rpmspec -q --srpm --qf '%{version}\n' "${spec}")
url=$(rpmspec -q --srpm --qf '%{url}\n' "${spec}")
fetch /tmp/libssc "${url}.git" "refs/tags/v${version}"
git -C /tmp/libssc archive --format=tar.gz --prefix=libssc/ FETCH_HEAD >"${sources}/v${version}.tar.gz"

# Armada's patches, then Uru's, after the spec's own (as Armada's recipe adds them).
for p in "${stage}"/uru/patches/*.patch; do
    name=$(basename "${p}")
    # Both sets are NNNN-*.patch in one directory; a clash would silently replace one.
    if compgen -G "/work/recipe/patches/${name%%-*}-*.patch" >/dev/null; then
        echo "ERROR: Armada already has a patch numbered like ${name}" >&2
        exit 1
    fi
    cp "${p}" /work/recipe/patches/
done
mapfile -t patches < <(cd /work/recipe/patches && ls -1 [0-9][0-9][0-9][0-9]-*.patch | sort -V)
last=$(grep -n '^Patch[0-9]*:' "${spec}" | tail -1 | cut -d: -f1)
[[ -n "${last}" ]] || { echo "ERROR: libssc.spec has no Patch line to add after" >&2; exit 1; }
for p in $(printf '%s\n' "${patches[@]}" | tac); do
    cp "/work/recipe/patches/${p}" "${sources}/"
    sed -i "${last}a Patch:          ${p}" "${spec}"
done
grep -qE '^%autosetup.*-p1' "${spec}" || { echo "ERROR: libssc.spec no longer auto-applies patches" >&2; exit 1; }
rpmspec -P --define 'evr %{?epoch:%{epoch}:}%{version}-%{release}' "${spec}" | grep -E '^(Version|Release|Source|Patch)'

# Terra's spec uses %evr, which its own macro package defines and Fedora's doesn't.
defs=(--define 'evr %{?epoch:%{epoch}:}%{version}-%{release}' --define "dist .fc45.uru")
dnf -y builddep "${defs[@]}" "${spec}"
rpmbuild -bb "${defs[@]}" "${spec}"
if rpm -qp --requires "${HOME}"/rpmbuild/RPMS/*/libssc-*.rpm | grep -F '%{'; then
    echo "ERROR: unexpanded macro in the packages' requirements" >&2
    exit 1
fi
mkdir -p /work/out
cp "${HOME}"/rpmbuild/RPMS/*/libssc-[0-9]*.rpm "${HOME}"/rpmbuild/RPMS/*/libssc-devel-[0-9]*.rpm /work/out/
ls -l /work/out

find /work -mindepth 1 -maxdepth 1 ! -name out -exec rm -rf {} +
rm -rf "${HOME}/rpmbuild" /tmp/terra /tmp/libssc /var/cache/dnf /var/cache/libdnf5

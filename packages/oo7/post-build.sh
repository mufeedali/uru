#!/bin/bash
set -euxo pipefail

# Render upstream oo7 systemd units, D-Bus service, portal metadata, and
# gettext catalogs into _stage/ so nfpm packages the exact upstream templates.

src=${1:?usage: post-build.sh <src-dir>}
stage="${src}/_stage"
rm -rf "${stage}"
mkdir -p "${stage}"

sed \
    -e 's|@binary@|oo7-daemon|g' \
    -e 's|@libexecdir@|/usr/libexec|g' \
    -e 's|@dbus_known_name@|org.freedesktop.secrets|g' \
    "${src}/server/data/oo7-daemon.service.in" > "${stage}/oo7-daemon.service"

sed \
    -e 's|@libexecdir@|/usr/libexec|g' \
    -e 's|@bin_name@|oo7-portal|g' \
    "${src}/portal/data/oo7-portal.desktop.in" > "${stage}/oo7-portal.desktop"

sed \
    -e 's|@dbus_name@|org.freedesktop.impl.portal.desktop.oo7|g' \
    "${src}/portal/data/oo7-portal.portal.in" > "${stage}/oo7-portal.portal"

sed \
    -e 's|@dbus_name@|org.freedesktop.impl.portal.desktop.oo7|g' \
    -e 's|@libexecdir@|/usr/libexec|g' \
    -e 's|@bin_name@|oo7-portal|g' \
    "${src}/portal/data/oo7-portal.service.in" > "${stage}/oo7-portal.service"

sed \
    -e 's|@dbus_name@|org.freedesktop.impl.portal.desktop.oo7|g' \
    "${src}/portal/data/org.freedesktop.impl.portal.desktop.oo7.service.in" \
    > "${stage}/org.freedesktop.impl.portal.desktop.oo7.service"

if grep -rnE '@[A-Za-z0-9_]+@' "${stage}"; then
    echo "ERROR: unexpanded meson placeholder in staged oo7 data files" >&2
    exit 1
fi

while IFS= read -r lang; do
    [[ -n "${lang}" && "${lang}" != \#* ]] || continue
    out_dir="${stage}/locale/${lang}/LC_MESSAGES"
    install -d -m 0755 "${out_dir}"
    msgfmt -o "${out_dir}/oo7-daemon.mo" "${src}/server/po/${lang}.po"
    chmod 0644 "${out_dir}/oo7-daemon.mo"
done < "${src}/server/po/LINGUAS"

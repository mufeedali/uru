#!/usr/bin/env bash
# Validate an assembled Uru rootfs: ELF dependencies, relevant systemd units,
# Uru udev rules, sysusers and tmpfiles syntax. Usage: validate-rootfs.sh [root]
set -euo pipefail

root="${1:-/}"
root="${root%/}"
[ -n "${root}" ] || root=""
script_dir=$(cd "$(dirname "$0")" && pwd)

echo "==> ELF dependency scan"
python3 - "${root}" "${script_dir}/known-elf-gaps.txt" <<'PY'
import glob
import os
import re
import struct
import subprocess
import sys
from pathlib import Path

root = Path(sys.argv[1] or '/')
known_path = Path(sys.argv[2])
scan_roots = [
    'usr/bin', 'usr/sbin', 'usr/libexec', 'usr/share/mechanix',
    'usr/share/decky-loader', 'usr/lib/armada', 'usr/lib/decky-loader',
    'usr/lib64/security', 'usr/lib64/fex-emu',
]
scan_globs = ['usr/lib64/libflutter_*.so*', 'usr/lib64/libmechanix*.so*']

known = {}
if known_path.is_file():
    for raw in known_path.read_text().splitlines():
        line = raw.strip()
        if not line or line.startswith('#'):
            continue
        parts = line.split()
        known[parts[0]] = set(parts[1:])

def is_aarch64_elf(path):
    try:
        with open(path, 'rb') as f:
            h = f.read(20)
    except OSError:
        return False
    if len(h) < 20 or h[:4] != b'\x7fELF' or h[4] != 2 or h[5] != 1:
        return False
    e_type = struct.unpack_from('<H', h, 16)[0]
    e_machine = struct.unpack_from('<H', h, 18)[0]
    return e_type in (2, 3) and e_machine == 183

files = []
for rel_root in scan_roots:
    base = root / rel_root
    if not base.is_dir():
        continue
    for base_dir, dirs, names in os.walk(base, followlinks=False):
        for name in names:
            p = Path(base_dir) / name
            if not p.is_symlink() and p.is_file():
                files.append(p)
for pattern in scan_globs:
    for p in glob.glob(str(root / pattern)):
        path = Path(p)
        if not path.is_symlink() and path.is_file():
            files.append(path)

failures = []
used_known = set()
scanned = 0
for path in sorted(set(files)):
    if not is_aarch64_elf(path):
        continue
    scanned += 1
    try:
        result = subprocess.run(['ldd', str(path)], capture_output=True, text=True, timeout=15)
    except Exception as error:
        failures.append((str(path), [f'ldd failed: {error}']))
        continue
    missing = sorted(set(re.findall(r'(\S+) => not found', result.stdout + '\n' + result.stderr)))
    if not missing:
        continue
    rel = path.relative_to(root).as_posix()
    if rel in known and set(missing) == known[rel]:
        used_known.add(rel)
        print(f"WARN: known unresolved ELF dependencies (tracked): {rel}: {', '.join(missing)}")
    else:
        failures.append((rel, missing))

if failures:
    for rel, missing in failures:
        print(f"ERROR: unresolved ELF dependencies in {rel}: {', '.join(missing)}", file=sys.stderr)
    print(f"ELF dependency scan failed: {len(failures)} file(s)", file=sys.stderr)
    raise SystemExit(1)
print(f"ELF dependency scan OK: {scanned} files checked, {len(used_known)} known gap file(s)")
PY

echo "==> systemd unit verification"
is_masked_unit() {
    local name=$1 dir
    for dir in "${root}/etc/systemd/system" "${root}/run/systemd/system" \
        "${root}/etc/systemd/user" "${root}/run/systemd/user"; do
        if [ -L "${dir}/${name}" ] && [ "$(readlink "${dir}/${name}")" = /dev/null ]; then
            return 0
        fi
    done
    return 1
}
system_units=()
while IFS= read -r file; do
    [ -n "${file}" ] || continue
    name=$(basename "${file}")
    is_masked_unit "${name}" && continue
    # ExecStart under /var/home is provisioned at runtime by armada-decky-loader.
    [ "${name}" = "plugin_loader.service" ] && continue
    system_units+=("${file}")
done < <(
    find ${root}/usr/lib/systemd/system ${root}/etc/systemd/system \
        -maxdepth 1 -type f \( -name '*.service' -o -name '*.socket' -o -name '*.path' -o -name '*.mount' -o -name '*.timer' \) \
        2>/dev/null |
        grep -E 'armada|mechanix|mx|greetd|steamos|inputplumber|cdsprpcd|plugin_loader|oo7|gamescope|scx|bluetooth|bootc-generic-growpart|ostree-finalize-staged|systemd-fsck|systemd-suspend|grep|waydroid|openabl' |
        sort -u || true
)
if [ "${#system_units[@]}" -gt 0 ]; then
    systemd-analyze verify "${system_units[@]}"
fi
user_units=()
while IFS= read -r file; do
    [ -n "${file}" ] || continue
    is_masked_unit "$(basename "${file}")" && continue
    user_units+=("${file}")
done < <(
    find ${root}/usr/lib/systemd/user ${root}/etc/systemd/user \
        -maxdepth 1 -type f \( -name '*.service' -o -name '*.socket' -o -name '*.path' -o -name '*.mount' -o -name '*.timer' \) \
        2>/dev/null |
        grep -E 'armada|mechanix|mx|greetd|steamos|inputplumber|oo7|gamescope' |
        sort -u || true
)
if [ "${#user_units[@]}" -gt 0 ]; then
    systemd-analyze verify "${user_units[@]}"
fi
echo "systemd unit verification OK: ${#system_units[@]} system, ${#user_units[@]} user units"

echo "==> udev rule verification"
mapfile -t udev_rules < <(
    find ${root}/usr/lib/udev/rules.d ${root}/etc/udev/rules.d \
        -maxdepth 1 -type f -name '*-uru-*.rules' 2>/dev/null | sort -u || true
)
if [ "${#udev_rules[@]}" -eq 0 ]; then
    echo "ERROR: no Uru udev rules found" >&2
    exit 1
fi
udevadm verify "${udev_rules[@]}"
echo "udev rule verification OK: ${#udev_rules[@]} rules"

echo "==> sysusers and tmpfiles syntax"
tmp_err=$(mktemp)
trap 'rm -f "${tmp_err}"' EXIT
if ! systemd-sysusers --root="${root:-/}" --dry-run >/dev/null 2>"${tmp_err}"; then
    echo "ERROR: systemd-sysusers validation failed:" >&2
    cat "${tmp_err}" >&2
    exit 1
fi
if ! systemd-tmpfiles --root="${root:-/}" --create --dry-run >/dev/null 2>"${tmp_err}"; then
    echo "ERROR: systemd-tmpfiles validation failed:" >&2
    cat "${tmp_err}" >&2
    exit 1
fi
echo "sysusers and tmpfiles checks OK"

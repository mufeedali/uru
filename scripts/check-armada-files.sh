#!/usr/bin/env bash
# Validate integrations/armada/files.manifest and overrides against the pinned
# Armada checkout. Usage: scripts/check-armada-files.sh [armada-src]
set -euo pipefail

script_dir=$(cd "$(dirname "$0")" && pwd)
repo_root=$(cd "${script_dir}/.." && pwd)
# shellcheck source=../armada.env
source "${repo_root}/armada.env"

armada_src="${1:-${ARMADA_SRC:-${repo_root}/build/armada-src}}"

python3 - "${repo_root}" "${armada_src}" "${ARMADA_COMMIT}" <<'PY'
import subprocess
import sys
from pathlib import Path, PurePosixPath

repo = Path(sys.argv[1])
src = Path(sys.argv[2])
commit = sys.argv[3]
errors = []


def error(message):
    errors.append(message)


def tree_entries(root):
    """Regular files and symlinks under root, as POSIX relative paths."""
    entries = set()
    if not root.is_dir():
        return entries
    for path in root.rglob('*'):
        if path.is_file() or path.is_symlink():
            entries.add(path.relative_to(root).as_posix())
    return entries


def check_rel(path, label):
    p = PurePosixPath(path)
    if (
        not path
        or path.startswith('/')
        or path.endswith('/')
        or '\\' in path
        or any(part in ('', '.', '..') for part in p.parts)
        or p.as_posix() != path
        or any(ch in path for ch in '*?[]')
    ):
        error(f"{label}: invalid manifest path: {path!r}")
        return False
    return True


# Verify the checkout is exactly the pinned Armada commit.
if not (src / 'system_files').is_dir():
    error(f"Armada source tree not found at {src}/system_files; run scripts/fetch-armada.sh")
else:
    if not (src / '.git').exists():
        error(f"Armada source at {src} is not a git checkout; cannot verify ARMADA_COMMIT")
    else:
        head = subprocess.check_output(
            ['git', '-C', str(src), 'rev-parse', 'HEAD'], text=True
        ).strip()
        if head != commit:
            error(f"Armada source HEAD {head} != ARMADA_COMMIT {commit}; run scripts/fetch-armada.sh")

armada_files = tree_entries(src / 'system_files')
manifest_path = repo / 'integrations/armada/files.manifest'
manifest = []
seen = set()
if not manifest_path.is_file():
    error(f"missing manifest: {manifest_path}")
else:
    for lineno, raw in enumerate(manifest_path.read_text().splitlines(), 1):
        line = raw.rstrip('\r')
        if not line.strip() or line.lstrip().startswith('#'):
            continue
        rel = line.strip()
        if rel != line:
            error(f"manifest line {lineno}: leading/trailing whitespace: {line!r}")
            continue
        if not check_rel(rel, f"manifest line {lineno}"):
            continue
        if rel in seen:
            error(f"manifest line {lineno}: duplicate entry: {rel}")
            continue
        seen.add(rel)
        manifest.append(rel)
        if rel not in armada_files:
            error(f"manifest line {lineno}: not a file/symlink in Armada system_files: {rel}")

forbidden_substrings = (
    'armada-nested-desktop',
    'armada-plasma-session',
    'armada-steam-default-session',
    'armada-session-default',
    'armada-return-to-gamemode.desktop',
    'sddm',
    'plasma',
    'krunnerrc',
    'kscreenlockerrc',
    'kwinrulesrc',
    'kde-settings',
    'backlight-acl',
    'save-devcoredump',
    'armada-save-devcoredump@.service',
    'armada-devcoredump.conf',
    'modules-load.d/armada-handheld.conf',
)
for rel in manifest:
    if rel.startswith('etc/pki/containers/armada') and rel.endswith('.pub'):
        error(f"manifest contains removed Armada signing key: {rel}")
    if rel.startswith('usr/lib/udev/rules.d/') and 'armada' in rel:
        error(f"manifest contains removed Armada udev rule: {rel}")
    if any(part in rel for part in forbidden_substrings):
        error(f"manifest contains forbidden desktop/removed path: {rel}")

overrides_root = repo / 'integrations/armada/overrides'
overrides = tree_entries(overrides_root)
for rel in sorted(overrides):
    if not check_rel(rel, 'override'):
        continue
    if rel in seen:
        error(f"override also listed in files.manifest: {rel}")
    if rel not in armada_files:
        error(f"override does not replace a pinned Armada file: {rel}")

uru_files = tree_entries(repo / 'system_files')
for rel in sorted(uru_files):
    if rel in seen:
        error(f"Uru system_files collides with Armada manifest entry: {rel}")
    if rel in overrides:
        error(f"Uru system_files collides with Armada override: {rel}")

if errors:
    for message in errors:
        print(f"ERROR: {message}", file=sys.stderr)
    print(f"Armada integration check failed with {len(errors)} error(s)", file=sys.stderr)
    raise SystemExit(1)

print(
    f"Armada integration OK: {len(manifest)} manifest files, "
    f"{len(overrides)} overrides at {commit[:12]}"
)
PY

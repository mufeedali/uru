#!/bin/bash
set -euo pipefail

# Shallow-fetch the pinned upstream Armada commit into build/armada-src so
# Containerfile, build_files, and post_process consume upstream files without
# vendoring them into this repository.

script_dir=$(cd "$(dirname "$0")" && pwd)
repo_root=$(cd "${script_dir}/.." && pwd)
# shellcheck source=../armada.env
source "${repo_root}/armada.env"

dest="${1:-${repo_root}/build/armada-src}"

if [[ -d "${dest}/.git" ]]; then
    current=$(git -C "${dest}" rev-parse HEAD 2>/dev/null || true)
    if [[ "${current}" == "${ARMADA_COMMIT}" ]]; then
        echo "armada-src already at ${ARMADA_COMMIT}"
        exit 0
    fi
fi

rm -rf "${dest}"
mkdir -p "${dest}"
git init -q "${dest}"
git -C "${dest}" remote add origin "${ARMADA_REPO}"
git -C "${dest}" fetch --depth 1 origin "${ARMADA_COMMIT}"
git -C "${dest}" checkout -q FETCH_HEAD
echo "fetched armada-src at ${ARMADA_COMMIT} into ${dest}"

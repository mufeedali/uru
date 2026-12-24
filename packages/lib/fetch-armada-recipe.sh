#!/bin/bash
# Copy one Armada package recipe (packages/<name>) at a pinned commit to <dest>.
# Usage: fetch-armada-recipe.sh <repo> <commit> <recipe> <dest>
set -euo pipefail

repo=$1 commit=$2 recipe=$3 dest=$4
command -v git >/dev/null || dnf -y install git-core
src=$(mktemp -d)
git init -q "${src}"
git -C "${src}" remote add origin "${repo}"
git -C "${src}" sparse-checkout set --no-cone "/packages/${recipe}/"
for attempt in 1 2 3 4 5; do
    git -C "${src}" fetch --depth 1 --filter=blob:none origin "${commit}" && break
    [[ "${attempt}" -lt 5 ]] || { echo "ERROR: failed to fetch ${repo} @ ${commit}" >&2; exit 1; }
    sleep $((attempt * 3))
done
git -C "${src}" checkout -q FETCH_HEAD
rm -rf "${dest}"
cp -a "${src}/packages/${recipe}" "${dest}"
rm -rf "${src}"

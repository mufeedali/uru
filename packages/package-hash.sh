#!/bin/bash
set -euo pipefail

# Deterministic content hash for Uru's own OCI package stages (packages/*).
# Usage:
#   packages/package-hash.sh <pkg>
#   packages/package-hash.sh --all

packages_dir=$(cd "$(dirname "$0")" && pwd)

list_packages() {
    local d
    for d in "${packages_dir}"/*/; do
        [[ -f "${d}PIN.env" ]] || continue
        basename "${d}"
    done | LC_ALL=C sort
}

hash_package() {
    local pkg=$1
    local pkg_dir="${packages_dir}/${pkg}"
    if [[ ! -d "${pkg_dir}" || ! -f "${pkg_dir}/PIN.env" ]]; then
        echo "ERROR: unknown package: ${pkg}" >&2
        return 1
    fi

    {
        for shared in toolchain.env Containerfile build.sh; do
            printf 'FILE %s\n' "${shared}"
            sha256sum "${packages_dir}/${shared}" | awk '{print $1}'
        done
        while IFS= read -r rel; do
            printf 'FILE %s/%s\n' "${pkg}" "${rel}"
            sha256sum "${pkg_dir}/${rel}" | awk '{print $1}'
        done < <(cd "${pkg_dir}" && find . -type f -printf '%P\n' | LC_ALL=C sort)
    } | sha256sum | cut -c1-12
}

if [[ $# -ne 1 ]]; then
    echo "Usage: $0 <package|--all>" >&2
    exit 1
fi

if [[ "$1" == "--all" ]]; then
    while IFS= read -r pkg; do
        printf '%s %s\n' "${pkg}" "$(hash_package "${pkg}")"
    done < <(list_packages)
else
    hash_package "$1"
fi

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

    local closure
    closure=$(python3 "${packages_dir}/containerfile-closure.py" "${packages_dir}/Containerfile" "${pkg}") || return 1
    {
        # Only this package's stages, the ones they build on, and the context files they COPY.
        printf 'FILE toolchain.env\n'
        sha256sum "${packages_dir}/toolchain.env" | awk '{print $1}'
        printf 'CONTAINERFILE\n'
        grep -v '^CONTEXT ' <<<"${closure}" | sha256sum | awk '{print $1}'
        while IFS= read -r rel; do
            printf 'FILE %s\n' "${rel}"
            sha256sum "${packages_dir}/${rel}" | awk '{print $1}'
        done < <(sed -n 's/^CONTEXT //p' <<<"${closure}" | while IFS= read -r ctx; do
                     (cd "${packages_dir}" && find "${ctx}" -type f) done | LC_ALL=C sort -u)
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

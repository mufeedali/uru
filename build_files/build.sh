#!/bin/bash
set -euxo pipefail

cd /ctx/build_files

mkdir -p /etc/dnf/libdnf5.conf.d
keepcache=/etc/dnf/libdnf5.conf.d/90-uru-build-keepcache.conf
printf '[main]\nkeepcache=True\n' > "${keepcache}"
trap 'rm -f "${keepcache}"' EXIT

run_step() {
    local step="${1#./}"
    local start="${SECONDS}"

    "$@"
    printf '%s completed in %d seconds\n' "${step}" "$((SECONDS - start))"
}

run_step ./10-base.sh
run_step ./20-armada-packages.sh
run_step ./25-armada-files.sh
run_step ./30-mechanix.sh
run_step ./40-uru.sh
run_step ./50-finalize.sh
run_step ./55-validate.sh

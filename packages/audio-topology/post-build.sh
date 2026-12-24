#!/bin/bash
# Builds each topology in topologies from its m4 source (as the upstream CMakeLists does) into
# ./firmware/<path>, and checks it against the pinned hash.
set -euo pipefail
src=${1:?usage: post-build.sh <src>}
cd "${src}"
rm -rf firmware
while read -r name path sha; do
    [[ -z "${name}" || "${name}" == \#* ]] && continue
    m4 -I . "${name}.m4" > "${name}.conf"
    mkdir -p "firmware/$(dirname "${path}")"
    alsatplg -c "${name}.conf" -o "firmware/${path}"
    echo "${sha}  firmware/${path}" | sha256sum -c -
done < /build/packages/audio-topology/topologies

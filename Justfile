export image_name := env("IMAGE_NAME", "uru")
export default_tag := env("DEFAULT_TAG", "testing")
export bib_image := env("BIB_IMAGE", "quay.io/centos-bootc/bootc-image-builder@sha256:2b52843ea2bfda73b0a08d97e76b734393b1d3a804681b9fabb26723bd3a2f0b")

[private]
default:
    @just --list

# Validate shell scripts, JSON configs, and package hash tooling
[group('Check')]
check:
    #!/usr/bin/env bash
    set -euo pipefail
    while IFS= read -r -d '' f; do
        bash -n "$f"
    done < <(find scripts build_files packages .github/scripts -type f -name '*.sh' -print0)
    for f in \
        system_files/usr/libexec/os-session-select \
        integrations/armada/overrides/usr/libexec/armada/session-control \
        integrations/armada/overrides/usr/libexec/armada/steam-oobe-marker \
        system_files/usr/libexec/uru/uru-mechanix-display \
        system_files/usr/libexec/uru/uru-session-stop \
        system_files/usr/libexec/uru/uru-gamepad-target \
        system_files/usr/libexec/uru/uru-gamemode-session \
        system_files/usr/libexec/uru/uru-pwrkey-guard; do
        bash -n "$f"
    done
    ./scripts/check-armada-files.sh
    # Stages built from an Armada recipe follow the Armada pin.
    for pin in packages/*/PIN.env; do
      ( source armada.env; armada="${ARMADA_COMMIT}"; source "${pin}"
        [[ "${REPO:-}" != *armada-os/armada* || "${COMMIT}" == "${armada}" ]] \
          || { echo "${pin} COMMIT ${COMMIT} != ARMADA_COMMIT ${armada}" >&2; exit 1; } )
    done
    # Apps' AOT snapshots only run on the engine they were built against.
    ( source packages/mechanix-flutter-engine/PIN.env; engine="${FLUTTER_ELINUX_VERSION}"
      source packages/mechanix-settings/PIN.env
      [[ "${FLUTTER_ELINUX_VERSION}" == "${engine}" ]] \
        || { echo "mechanix-settings FLUTTER_ELINUX_VERSION ${FLUTTER_ELINUX_VERSION} != engine ${engine}" >&2; exit 1; } )
    jq . system_files/etc/containers/policy.json >/dev/null
    packages/package-hash.sh --all
    echo "All checks passed."

# Run host-side unit and policy tests (includes check)
[group('Test')]
test: check
    #!/usr/bin/env bash
    set -euo pipefail
    for test_file in tests/test_*.py; do
        echo "==> ${test_file}"
        python3 -B "${test_file}"
    done

# Run RP6 device smoke checks over SSH (safe by default; --full switches sessions)
[group('Dev')]
smoke target *flags:
    ./scripts/device-smoke.sh "{{ target }}" {{ flags }}

# Fetch the pinned upstream Armada commit into build/armada-src
[group('Upstream')]
fetch-armada:
    ./scripts/fetch-armada.sh

# Resolve all 28 non-KDE Armada package OCI refs from build/armada-src
[group('Upstream')]
resolve-refs verify="":
    ./scripts/resolve-armada-refs.sh {{ verify }}

# Show Uru's Mechanix package content hashes
[group('Packages')]
packages-status:
    packages/package-hash.sh --all

# Overlay Uru system_files plus Armada overrides onto a device via systemd-sysext
[group('Dev')]
sysext-sync target *flags:
    #!/usr/bin/env bash
    set -euo pipefail
    tmp=$(mktemp -d)
    trap 'rm -rf "${tmp}"' EXIT
    cp -a integrations/armada/overrides/. "${tmp}/"
    cp -a system_files/. "${tmp}/"
    ./scripts/sysext.sh install "{{ target }}" "${tmp}" uru-sys {{ flags }}

# Build a local Mechanix checkout via its Cross.toml + nfpm.yaml and overlay it
[group('Dev')]
sysext-local target repo_dir *flags:
    ./scripts/sysext.sh local "{{ target }}" "{{ repo_dir }}" {{ flags }}

# Overlay an RPM or <dir>/usr tree onto a device via systemd-sysext
[group('Dev')]
sysext-install target src *args:
    ./scripts/sysext.sh install "{{ target }}" "{{ src }}" {{ args }}

# Show booted Uru version and active systemd-sysext overlays
[group('Dev')]
sysext-status target:
    ./scripts/sysext.sh status "{{ target }}"

# Remove one or all uru-* sysext overlays and restore stock /usr
[group('Dev')]
sysext-clear target ext_name="":
    ./scripts/sysext.sh clear "{{ target }}" {{ ext_name }}

# Build a flashable output/uru-<version>.img.gz from a published container image
[group('Disk Image')]
disk $target_image=("ghcr.io/mufeedali/" + image_name) $tag=default_tag:
    #!/usr/bin/env bash
    set -euo pipefail
    ./scripts/fetch-armada.sh
    sudo podman pull "${target_image}:${tag}"

    sudo rm -rf /var/tmp/podman[0-9]* /var/tmp/buildah-cache-[0-9]* || true
    sudo rm -rf "${PWD}"/_build-bib.* || true
    BUILDTMP=$(mktemp -p "${PWD}" -d -t _build-bib.XXXXXXXXXX)

    tty_args=()
    if [[ -t 0 ]]; then
        tty_args+=("-it")
    fi

    sudo podman run \
        --rm \
        "${tty_args[@]}" \
        --privileged \
        --pull=newer \
        --net=host \
        --platform linux/arm64 \
        --security-opt label=type:unconfined_t \
        --security-opt apparmor=unconfined \
        --cap-add=CAP_MKNOD \
        -v "${PWD}/disk_config/disk.toml:/config.toml:ro" \
        -v "${BUILDTMP}:/output" \
        -v /var/lib/containers/storage:/var/lib/containers/storage \
        "${bib_image}" \
        --type raw \
        --use-librepo=True \
        --rootfs=btrfs \
        --target-arch arm64 \
        "${target_image}:${tag}"

    sudo chown -R "$(id -u):$(id -g)" "${BUILDTMP}"
    mkdir -p output
    rm -rf output/image
    mv -f "${BUILDTMP}"/* output/
    rmdir "${BUILDTMP}"

    version=$(sudo podman inspect -t image "${target_image}:${tag}" \
        | jq -r '.[0].Config.Labels["org.opencontainers.image.version"] // empty')
    if [[ -z "${version}" || "${version}" == unknown ]]; then
        version="$(date -u +%Y%m%d)"
    fi

    ./build/armada-src/post_process/make-bootimg.sh output/image/disk.raw
    OUT="output/uru-${version}.img.gz" \
        ./build/armada-src/post_process/finalize-armada-image.sh output/image/disk.raw "${target_image}:${tag}"

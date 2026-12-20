#!/bin/bash
set -euo pipefail

# Manage systemd-sysext overlays on a device running Uru without mutating the
# immutable OSTree /usr tree. Extensions are pinned to the booted image via
# SYSEXT_LEVEL so they stop merging after the next `bootc upgrade`.
#
# Usage:
#   scripts/sysext.sh install <host> <pkg.rpm | dir-with-usr> [ext-name] [--sticky]
#   scripts/sysext.sh local   <host> <repo-dir> [--no-build] [--sticky]
#   scripts/sysext.sh status  <host>
#   scripts/sysext.sh clear   <host> [ext-name]

usage() {
    sed -n '8,13p' "$0" | sed 's/^# \{0,1\}//'
    exit 1
}

die() {
    echo "ERROR: $*" >&2
    exit 1
}

validate_ext_name() {
    local name=$1
    [[ -n "${name}" && "${name}" != *[!a-zA-Z0-9._-]* ]] || die "invalid extension name: ${name}"
}

run_remote_tty() {
    local host=$1
    local script=$2
    shift 2
    local cmd
    cmd=$(printf 'bash -c %q _' "${script}")
    local arg
    for arg in "$@"; do
        cmd+=$(printf ' %q' "${arg}")
    done
    ssh -t "${host}" "${cmd}"
}

# Upload a payload (kind=rpm or kind=tar) and install its /usr tree as a
# systemd-sysext extension on the target device.
install_payload() {
    local host=$1
    local kind=$2
    local local_file=$3
    local ext_name=$4
    local sticky=$5

    [[ -z "${ext_name}" ]] || validate_ext_name "${ext_name}"

    local remote_file="/tmp/uru-sysext-$$.${kind}"
    scp "${local_file}" "${host}:${remote_file}"

    local remote_script
    remote_script=$(cat <<'REMOTE'
set -euo pipefail
kind=$1
remote_file=$2
ext_name=$3
sticky=$4

work=$(mktemp -d)
trap 'rm -rf "${work}" "${remote_file}"' EXIT

if [[ "${kind}" == "rpm" ]]; then
    if [[ -z "${ext_name}" ]]; then
        ext_name="uru-$(rpm -qp --qf '%{NAME}' "${remote_file}")"
    fi
    (cd "${work}" && rpm2cpio "${remote_file}" | cpio -id --quiet)
    if [[ -d "${work}/etc" ]]; then
        echo "NOTE: /etc files in RPM are not applied by systemd-sysext"
    fi
else
    tar -xzf "${remote_file}" -C "${work}"
fi

[[ -d "${work}/usr" ]] || { echo "ERROR: payload contains no /usr files" >&2; exit 1; }

os_id=$(. /usr/lib/os-release && printf '%s' "${ID:-}")
version_id=$(. /usr/lib/os-release && printf '%s' "${VERSION_ID:-}")
sysext_level=$(. /usr/lib/os-release && printf '%s' "${SYSEXT_LEVEL:-${IMAGE_VERSION:-}}")

ext_dir="/var/lib/extensions/${ext_name}"
sudo rm -rf "${ext_dir}"
sudo install -d -m 0755 "${ext_dir}"
sudo cp -a "${work}/usr" "${ext_dir}/usr"

rel_file="${ext_dir}/usr/lib/extension-release.d/extension-release.${ext_name}"
sudo install -d -m 0755 "$(dirname "${rel_file}")"
if [[ "${sticky}" -eq 1 || -z "${os_id}" || -z "${version_id}" || -z "${sysext_level}" ]]; then
    printf 'ID=_any\n' | sudo tee "${rel_file}" >/dev/null
else
    printf 'ID=%s\nVERSION_ID=%s\nSYSEXT_LEVEL=%s\n' \
        "${os_id}" "${version_id}" "${sysext_level}" | sudo tee "${rel_file}" >/dev/null
fi

if [[ -f "${ext_dir}/usr/libexec/mechanix/mxpin" ]]; then
    sudo chown mxpin:root "${ext_dir}/usr/libexec/mechanix/mxpin"
    sudo chmod 04555 "${ext_dir}/usr/libexec/mechanix/mxpin"
fi

sudo systemd-sysext refresh
sudo systemctl daemon-reload
systemd-sysext status || true
REMOTE
)

    run_remote_tty "${host}" "${remote_script}" "${kind}" "${remote_file}" "${ext_name}" "${sticky}"
}

cmd=${1:-}
[[ -n "${cmd}" ]] || usage
shift

case "${cmd}" in
    install)
        host=${1:-}
        src=${2:-}
        [[ -n "${host}" && -n "${src}" ]] || usage
        shift 2
        ext_name=""
        sticky=0
        for arg in "$@"; do
            case "${arg}" in
                --sticky) sticky=1 ;;
                --*)      die "unknown option: ${arg}" ;;
                *)        ext_name="${arg}" ;;
            esac
        done
        if [[ -d "${src}" ]]; then
            [[ -d "${src}/usr" ]] || die "${src}/usr does not exist"
            tarball=$(mktemp --suffix=.tar.gz)
            trap 'rm -f "${tarball}"' EXIT
            tar -C "${src}" -czf "${tarball}" usr
            install_payload "${host}" tar "${tarball}" "${ext_name:-uru-dev}" "${sticky}"
        elif [[ "${src}" == *.rpm ]]; then
            [[ -f "${src}" ]] || die "RPM not found: ${src}"
            install_payload "${host}" rpm "${src}" "${ext_name}" "${sticky}"
        else
            die "expected a .rpm file or directory containing usr/: ${src}"
        fi
        ;;

    local)
        host=${1:-}
        repo_dir=${2:-}
        [[ -n "${host}" && -n "${repo_dir}" ]] || usage
        shift 2
        no_build=0
        sticky=0
        for arg in "$@"; do
            case "${arg}" in
                --no-build) no_build=1 ;;
                --sticky)   sticky=1 ;;
                *)          die "unknown option: ${arg}" ;;
            esac
        done

        [[ -f "${repo_dir}/packaging/nfpm/nfpm.yaml" ]] \
            || die "${repo_dir}/packaging/nfpm/nfpm.yaml not found"
        command -v nfpm >/dev/null 2>&1 || die "nfpm is required on PATH"

        if [[ -f "${repo_dir}/Cargo.toml" && "${no_build}" -eq 0 ]]; then
            command -v cross >/dev/null 2>&1 || die "cross is required to cross-build Rust crates"
            (cd "${repo_dir}" && cross build --release --target aarch64-unknown-linux-gnu)
        fi

        out_dir=$(mktemp -d)
        trap 'rm -rf "${out_dir}"' EXIT
        (
            cd "${repo_dir}"
            PKG_VERSION=0.0.0 PKG_RELEASE=dev PKG_ARCH=aarch64 \
                nfpm pkg --config packaging/nfpm/nfpm.yaml --packager rpm --target "${out_dir}"
        )
        rpm_file=$(find "${out_dir}" -maxdepth 1 -name '*.rpm' -type f | head -n1)
        [[ -n "${rpm_file}" ]] || die "nfpm did not produce an RPM"
        install_payload "${host}" rpm "${rpm_file}" "" "${sticky}"
        ;;

    status)
        host=${1:-}
        [[ -n "${host}" ]] || usage
        ssh "${host}" '
            set -euo pipefail
            grep -E "^(PRETTY_NAME|IMAGE_ID|IMAGE_VERSION|SYSEXT_LEVEL)=" /usr/lib/os-release || true
            systemd-sysext status || true
            host_level=$(. /usr/lib/os-release && printf "%s" "${SYSEXT_LEVEL:-}")
            shopt -s nullglob
            for rel in /var/lib/extensions/uru-*/usr/lib/extension-release.d/extension-release.*; do
                [ -f "${rel}" ] || continue
                ext=${rel#/var/lib/extensions/}; ext=${ext%%/*}
                id=$(sed -n "s/^ID=//p" "${rel}" | head -n1)
                level=$(sed -n "s/^SYSEXT_LEVEL=//p" "${rel}" | head -n1)
                if [ "${id}" != "_any" ] && [ "${level}" != "${host_level}" ]; then
                    echo "STALE ${ext}: SYSEXT_LEVEL=${level:-unset}, host=${host_level:-unset}" >&2
                fi
            done
        '
        ;;

    clear)
        host=${1:-}
        [[ -n "${host}" ]] || usage
        ext_name=${2:-}
        [[ -z "${ext_name}" ]] || validate_ext_name "${ext_name}"
        remote_script=$(cat <<'REMOTE'
set -euo pipefail
ext_name=$1
if [[ -n "${ext_name}" ]]; then
    sudo rm -rf "/var/lib/extensions/${ext_name}"
else
    sudo rm -rf /var/lib/extensions/uru-*
fi
sudo systemd-sysext refresh
sudo systemctl daemon-reload
systemd-sysext status || true
REMOTE
)
        run_remote_tty "${host}" "${remote_script}" "${ext_name}"
        ;;

    *)
        usage
        ;;
esac

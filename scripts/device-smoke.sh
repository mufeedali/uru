#!/usr/bin/env bash
# Safe RP6 smoke checks over SSH. Pass --full to also exercise Desktop<->Game
# Mode switching (disruptive: restarts the graphical session).
set -euo pipefail

usage() {
    echo "usage: $0 <user@host> [--full]" >&2
    exit 2
}

[ $# -ge 1 ] || usage
host=$1
shift
full=0
for arg in "$@"; do
    case "${arg}" in
        --full) full=1 ;;
        -h|--help) usage ;;
        *) echo "unknown option: ${arg}" >&2; usage ;;
    esac
done

ssh -o ConnectTimeout=10 "${host}" "URU_SMOKE_FULL=${full} bash -s" <<'REMOTE'
set -u

pass=0
fail=0
skip=0

pass_msg() { printf 'PASS  %s\n' "$1"; pass=$((pass + 1)); }
fail_msg() { printf 'FAIL  %s%s\n' "$1" "${2:+: $2}"; fail=$((fail + 1)); }
skip_msg() { printf 'SKIP  %s%s\n' "$1" "${2:+: $2}"; skip=$((skip + 1)); }

run_check() {
    local name=$1
    shift
    local output
    if output=$("$@" 2>&1); then
        pass_msg "${name}"
    else
        fail_msg "${name}" "$(printf '%s\n' "${output}" | tail -n 1)"
    fi
}

uid=$(id -u)
export XDG_RUNTIME_DIR="/run/user/${uid}"
export DBUS_SESSION_BUS_ADDRESS="unix:path=${XDG_RUNTIME_DIR}/bus"

check_no_failed_system_units() {
    local failed
    failed=$(systemctl --failed --no-legend --plain 2>/dev/null || true)
    if [ -n "${failed}" ]; then
        echo "${failed}"
        return 1
    fi
}

check_no_failed_user_units() {
    local failed
    failed=$(systemctl --user --failed --no-legend --plain 2>/dev/null || true)
    if [ -n "${failed}" ]; then
        echo "${failed}"
        return 1
    fi
}

check_system_services() {
    local unit result=0
    for unit in greetd.service inputplumber.service cdsprpcd.service armada-powerd.service armada-control.service; do
        if ! systemctl is-active --quiet "${unit}"; then
            echo "inactive: ${unit}"
            result=1
        fi
    done
    return "${result}"
}

check_user_services() {
    local unit result=0
    for unit in \
        mechanix-compositor.service mechanix-shell.service \
        mxbrightnessd.service mxclockd.service mxpowerd.service \
        steamos-manager.service oo7-daemon.service \
        pipewire.service pipewire-pulse.service wireplumber.service; do
        if ! systemctl --user is-active --quiet "${unit}"; then
            echo "inactive: ${unit}"
            result=1
        fi
    done
    return "${result}"
}

check_greetd_config() {
    grep -Eq '^vt = "current"$' /etc/greetd/config.toml || { echo "vt is not current"; return 1; }
    grep -Eq '^user = "armada"$' /etc/greetd/config.toml || { echo "armada user missing"; return 1; }
    grep -Eq '^command = "/usr/bin/mechanix-session"$' /etc/greetd/config.toml || { echo "mechanix session not initial"; return 1; }
}

check_session_helpers() {
    local path
    for path in \
        /usr/libexec/os-session-select \
        /usr/libexec/armada/session-control \
        /usr/libexec/uru/uru-session-stop; do
        [ -x "${path}" ] || { echo "not executable: ${path}"; return 1; }
    done
}

check_processes() {
    pgrep -u "${uid}" -f '^/usr/bin/mechanix-compositor' >/dev/null || { echo "mechanix-compositor not running"; return 1; }
    pgrep -u "${uid}" -f '^/usr/bin/mechanix-launcher' >/dev/null || { echo "mechanix-launcher not running"; return 1; }
}

check_mx_bus_names() {
    local name
    for name in org.mechanix.Brightness org.mechanix.services.Clock org.mechanix.Power; do
        busctl --user status "${name}" >/dev/null 2>&1 || { echo "missing bus name: ${name}"; return 1; }
    done
}

check_brightness() {
    local dev=/sys/class/backlight/ae94000.dsi.0/brightness
    local orig_raw orig_prop perm0 target mid after errors_before errors_after
    [ -r "${dev}" ] || { echo "missing ${dev}"; return 1; }
    orig_raw=$(cat "${dev}") || return 1
    perm0=$(stat -c '%U:%G %a' "${dev}") || return 1
    if [ "${perm0}" != "root:video 664" ]; then
        echo "unexpected permissions: ${perm0}"
        return 1
    fi
    orig_prop=$(busctl --user get-property org.mechanix.Brightness /org/mechanix/Brightness org.mechanix.Brightness Brightness 2>/dev/null | awk '{print $2}')
    [ -n "${orig_prop}" ] || { echo "could not read Brightness property"; return 1; }
    errors_before=$(journalctl -b --no-pager 2>/dev/null | grep -cE 'SYSTEMD_WANTS.*masked|mxbrightnessd.*Permission denied' || true)
    target=$(awk -v p="${orig_prop}" 'BEGIN { v = (p > 0.7 && p < 0.8) ? 0.5 : 0.75; printf "%.2f", v }')

    if ! busctl --user set-property org.mechanix.Brightness /org/mechanix/Brightness org.mechanix.Brightness Brightness d "${target}" >/dev/null 2>&1; then
        echo "${orig_raw}" > "${dev}" 2>/dev/null || true
        echo "set-property failed"
        return 1
    fi
    sleep 1
    mid=$(cat "${dev}") || { echo "${orig_raw}" > "${dev}" 2>/dev/null || true; return 1; }
    busctl --user set-property org.mechanix.Brightness /org/mechanix/Brightness org.mechanix.Brightness Brightness d "${orig_prop}" >/dev/null 2>&1 || true
    sleep 1
    after=$(cat "${dev}") || return 1
    errors_after=$(journalctl -b --no-pager 2>/dev/null | grep -cE 'SYSTEMD_WANTS.*masked|mxbrightnessd.*Permission denied' || true)

    if [ "${mid}" = "${orig_raw}" ]; then
        echo "brightness did not change (${orig_raw})"
        return 1
    fi
    if [ "${after}" != "${orig_raw}" ]; then
        echo "brightness not restored (${after} != ${orig_raw})"
        return 1
    fi
    if [ "$(stat -c '%U:%G %a' "${dev}")" != "${perm0}" ]; then
        echo "permissions changed after brightness test"
        return 1
    fi
    if [ "${errors_after}" -gt "${errors_before}" ]; then
        echo "new brightness journal errors: ${errors_before} -> ${errors_after}"
        return 1
    fi
    printf 'raw %s -> %s -> %s, permissions %s\n' "${orig_raw}" "${mid}" "${after}" "${perm0}"
}

check_direct_writes() {
    local dev=/sys/class/backlight/ae94000.dsi.0/brightness
    local orig perm0 i val
    orig=$(cat "${dev}") || return 1
    perm0=$(stat -c '%U:%G %a' "${dev}") || return 1
    for i in $(seq 1 20); do
        if [ $((i % 2)) -eq 0 ]; then
            val=${orig}
        elif [ "${orig}" -gt 100 ]; then
            val=$((orig - 1))
        else
            val=$((orig + 1))
        fi
        if ! echo "${val}" > "${dev}" 2>/dev/null; then
            echo "${orig}" > "${dev}" 2>/dev/null || true
            echo "direct write failed at step ${i}"
            return 1
        fi
        if [ "$(stat -c '%U:%G %a' "${dev}")" != "${perm0}" ]; then
            echo "${orig}" > "${dev}" 2>/dev/null || true
            echo "permissions changed at step ${i}"
            return 1
        fi
    done
    echo "${orig}" > "${dev}" 2>/dev/null || return 1
    echo "20 direct writes as $(id -un) succeeded with ${perm0}"
}

check_systemd_backlight() {
    [ "$(systemctl is-enabled systemd-backlight@.service 2>/dev/null || true)" != "masked" ] || {
        echo "systemd-backlight@.service is masked"
        return 1
    }
}

check_audio() {
    pactl info 2>/dev/null | grep -q 'PulseAudio (on PipeWire' || { echo "pactl/PipeWire unavailable"; return 1; }
    pactl list short sinks 2>/dev/null | grep -q . || { echo "no audio sink"; return 1; }
}

check_wifi() {
    nmcli -t -f DEVICE,TYPE,STATE device status 2>/dev/null |
        awk -F: '$2 == "wifi" && $3 == "connected" { found=1 } END { exit !found }'
}

check_wifi_backend() {
    systemctl is-active --quiet iwd.service || { echo "iwd not running"; return 1; }
    ! systemctl is-active --quiet wpa_supplicant.service || { echo "wpa_supplicant running"; return 1; }
}

check_leds() {
    systemctl is-active --quiet uru-leds.service || { echo "uru-leds not running"; return 1; }
    [ "$(busctl get-property dev.mufeed.Uru.Leds1 /dev/mufeed/Uru/Leds1 \
        dev.mufeed.Uru.Leds1 Available 2>/dev/null)" = "b true" ] || { echo "LEDs not available"; return 1; }
}

check_inputs() {
    local names missing=""
    names=$(for f in /sys/class/input/event*/device/name; do cat "${f}" 2>/dev/null; echo; done)
    local expected
    for expected in ft5x06 pwrkey Gamepad qcom-hv-haptics 'InputPlumber'; do
        printf '%s\n' "${names}" | grep -qi "${expected}" || missing="${missing} ${expected}"
    done
    [ -z "${missing}" ] || { echo "missing input devices:${missing}"; return 1; }
}

check_kernel_policy() {
    lsmod | grep -q '^rsinput ' || { echo "rsinput module not loaded"; return 1; }
    lsmod | grep -q '^cpufreq_conservative ' || { echo "cpufreq_conservative not loaded"; return 1; }
    [ -f /usr/lib/modules-load.d/uru-handheld.conf ] || { echo "missing uru-handheld.conf"; return 1; }
}

check_sleep_hooks() {
    local path
    for path in \
        /usr/lib/systemd/system-sleep/50-armada-powerbutton-suspend \
        /usr/libexec/armada/fake-suspend; do
        [ -f "${path}" ] || { echo "missing ${path}"; return 1; }
    done
}

run_check "no failed system units" check_no_failed_system_units
run_check "no failed user units" check_no_failed_user_units
run_check "system services active" check_system_services
run_check "user services active" check_user_services
run_check "greetd VT/session config" check_greetd_config
run_check "session switching helpers" check_session_helpers
run_check "compositor/launcher running" check_processes
run_check "mx daemons on D-Bus" check_mx_bus_names
run_check "brightness D-Bus round trip" check_brightness
run_check "brightness direct writes" check_direct_writes
run_check "systemd-backlight available" check_systemd_backlight
run_check "PipeWire audio sink" check_audio
run_check "Wi-Fi connected" check_wifi
run_check "Wi-Fi backend is iwd" check_wifi_backend
run_check "stick LEDs served" check_leds
run_check "required input devices" check_inputs
run_check "RP6 kernel module policy" check_kernel_policy
run_check "suspend hooks present" check_sleep_hooks

if [ "${URU_SMOKE_FULL:-0}" = "1" ]; then
    if sudo -n /usr/libexec/armada/session-control switch-gamemode; then
        switched=0
        for _ in $(seq 1 40); do
            if pgrep -u "${uid}" -f '/usr/bin/gamescope' >/dev/null 2>&1 ||
                systemctl --user is-active --quiet gamescope-session-plus@steam.service; then
                switched=1
                break
            fi
            sleep 1
        done
        if [ "${switched}" = "1" ]; then
            pass_msg "switch to Game Mode"
        else
            fail_msg "switch to Game Mode" "gamescope session did not start"
        fi
        if sudo -n /usr/libexec/armada/session-control switch-desktop; then
            switched=0
            for _ in $(seq 1 40); do
                if systemctl --user is-active --quiet mechanix-compositor.service; then
                    switched=1
                    break
                fi
                sleep 1
            done
            if [ "${switched}" = "1" ]; then
                pass_msg "switch back to Desktop Mode"
            else
                fail_msg "switch back to Desktop Mode" "mechanix-compositor did not start"
            fi
        else
            fail_msg "switch back to Desktop Mode" "session-control failed"
        fi
    else
        fail_msg "switch to Game Mode" "session-control failed"
    fi
else
    skip_msg "session switch" "use --full (restarts graphical session)"
fi
skip_msg "suspend/resume" "requires physical wake; test manually"

printf '\nSummary: %d passed, %d failed, %d skipped\n' "${pass}" "${fail}" "${skip}"
[ "${fail}" -eq 0 ]
REMOTE

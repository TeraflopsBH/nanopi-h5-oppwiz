#!/usr/bin/env bash

################################################################################
#                                                                              #
#   DietPi NanoPi Neo Plus2 (Allwinner H5) OPP Wizard v1.0                     #
#                                                                              #
#   by TeraflopsBH - https://github.com/TeraflopsBH/nanopi-h5-oppwiz           #
#                                                                              #
#   Originally made for DietPi based NanoPi Neo Plus2 (Allwinner H5 ARM CPU)   #
#   but should probably work on similar NanoPi devices with H5 CPU. I didn't   #
#   have tested this OPP overlay wizard on other boards.                       #
#                                                                              #
################################################################################

set -euo pipefail

OVERLAY_NAME="h5-1300mv-opp"
OVERLAY_DIR="/boot/overlay-user"
DTBO_OUT="${OVERLAY_DIR}/${OVERLAY_NAME}.dtbo"
ALT_OVERLAY_DIR="/boot/dtb/allwinner/overlay"
ALT_DTBO_OUT="${ALT_OVERLAY_DIR}/${OVERLAY_NAME}.dtbo"
ENV_FILE="/boot/dietpiEnv.txt"
CPUFREQ_DIR="/sys/devices/system/cpu/cpu0/cpufreq"
FREQ_MAX_FILE="${CPUFREQ_DIR}/scaling_max_freq"
FREQ_CUR_FILE="${CPUFREQ_DIR}/scaling_cur_freq"
FREQ_AVAIL_FILE="${CPUFREQ_DIR}/scaling_available_frequencies"
TEMP_FILE="/sys/class/thermal/thermal_zone0/temp"

UI_HEADER="DietPi NanoPi Neo Plus2 (Allwinner H5) OPP Wizard"
UI_FOOTER="by TeraflopsBH (https://github.com/TeraflopsBH/nanopi-h5-oppwiz)"
UI_FOOTER_STYLE="37;44"   # ANSI SGR: white on blue; use "7" for reverse video

# whiptail dialogs

UI_RESULT=""
UI_ROWS=24
UI_COLS=80
UI_MIN_COLS=40
UI_MIN_ROWS=12
_UI_PID=""
_UI_OUT=""
_UI_STTY=""
_UI_RESIZED=0

ui_term_size() {
    local size=""
    size="$( { stty size < /dev/tty; } 2>/dev/null || true )"
    UI_ROWS="${size%% *}"
    UI_COLS="${size##* }"
    [[ "${UI_ROWS}" =~ ^[1-9][0-9]*$ ]] || UI_ROWS=24
    [[ "${UI_COLS}" =~ ^[1-9][0-9]*$ ]] || UI_COLS=80
}

_ui_restore_tty() {
    [[ -n "${_UI_STTY}" ]] || return 0
    { stty "${_UI_STTY}" < /dev/tty; } 2>/dev/null || true
    { tput sgr0; tput cnorm; tput rmkx; tput rmcup; } > /dev/tty 2>/dev/null || true
}

ui_cleanup() {
    if [[ -n "${_UI_PID}" ]]; then
        kill "${_UI_PID}" 2>/dev/null || true
        wait "${_UI_PID}" 2>/dev/null || true
        _UI_PID=""
        _ui_restore_tty
    fi
    [[ -z "${_UI_OUT}" ]] || rm -f "${_UI_OUT}"
    _UI_OUT=""
}

_ui_longest_line() {
    local line max=0
    while IFS= read -r line || [[ -n "${line}" ]]; do
        (( ${#line} > max )) && max=${#line}
    done <<< "$1"
    printf '%d' "${max}"
}

_ui_line_count() {
    local line n=0
    while IFS= read -r line || [[ -n "${line}" ]]; do
        n=$(( n + 1 ))
    done <<< "$1"
    printf '%d' "${n}"
}

_ui_wait_for_room() {
    local key=""
    while true; do
        ui_term_size
        (( UI_COLS >= UI_MIN_COLS && UI_ROWS >= UI_MIN_ROWS )) && return 0
        printf '\033[H\033[2JTerminal too small (%sx%s).\nNeed %sx%s. Resize, or press q.\n' \
            "${UI_COLS}" "${UI_ROWS}" "${UI_MIN_COLS}" "${UI_MIN_ROWS}" > /dev/tty
        key=""
        read -r -s -n 1 -t 0.5 key < /dev/tty || true
        [[ "${key}" == "q" ]] && return 1
    done
}

_ui_footer() {
    local text="${UI_FOOTER:0:$(( UI_COLS - 1 ))}" col
    col=$(( (UI_COLS - ${#text}) / 2 + 1 ))
    printf '\0337\033[%d;%dH\033[%sm%s\033[0m\0338' \
        "${UI_ROWS}" "${col}" "${UI_FOOTER_STYLE}" "${text}" > /dev/tty
}

_ui_dialog() {
    local type="$1" title="$2" text="$3" default="$4"
    shift 4
    local -a items=("$@") args shown
    local width height list_h max_w max_h inner body lines need i len
    local line hint
    local tag_w desc_w rc

    UI_RESULT=""
    _UI_OUT="$(mktemp)"
    _UI_STTY="$( { stty -g < /dev/tty; } 2>/dev/null || true )"
    trap '_UI_RESIZED=1' WINCH

    while true; do
        if ! _ui_wait_for_room; then
            rc=255
            break
        fi
        _UI_RESIZED=0
        max_w=$(( UI_COLS - 4 ))     # room for the shadow
        max_h=$(( UI_ROWS - 4 ))     # room for backtitle and shadow

        # Width: widest of text, title and menu rows.
        need=$(( $(_ui_longest_line "${text}") + 6 ))
        (( ${#title} + 8 > need )) && need=$(( ${#title} + 8 ))
        tag_w=0
        desc_w=0
        for (( i = 0; i < ${#items[@]}; i += 2 )); do
            (( ${#items[i]} > tag_w )) && tag_w=${#items[i]}
            (( ${#items[i+1]} > desc_w )) && desc_w=${#items[i+1]}
        done
        (( ${#items[@]} && tag_w + desc_w + 12 > need )) && need=$(( tag_w + desc_w + 12 ))
        [[ "${type}" == "input" ]] && (( ${#default} + 8 > need )) && need=$(( ${#default} + 8 ))
        width=$(( need < UI_MIN_COLS - 4 ? UI_MIN_COLS - 4 : need ))
        (( width > max_w )) && width=${max_w}

        # Height: pre-wrap the text so the line count is exact.
        inner=$(( width - 6 ))
        body="$(printf '%s\n' "${text}" | fold -s -w "${inner}")"
        lines=$(_ui_line_count "${body}")

        args=(--backtitle "${UI_HEADER:0:$(( UI_COLS - 2 ))}"
              --title "${title:0:$(( width - 6 ))}" --output-fd 3)
        list_h=0
        case "${type}" in
            msg|yesno)
                height=$(( lines + 6 ))
                if [[ "${type}" == "yesno" ]]; then
                    (( height > max_h )) && height=${max_h}
                    args+=(--defaultno --yesno -- "${body}" "${height}" "${width}")
                elif (( height <= max_h )); then
                    args+=(--ok-button "Back" --msgbox -- "${body}" "${height}" "${width}")
                else
                    # whiptail's textbox list scrollbar
                    height=${max_h}
                    hint="Up/Down, PgUp/PgDn: scroll  Enter: back"
                    list_h=$(( height - 8 ))
                    if (( max_h < 12 )); then
                        hint=""
                        list_h=$(( height - 6 ))
                    fi
                    len=$(( width - 8 ))
                    shown=()
                    i=0
                    while IFS= read -r line || [[ -n "${line}" ]]; do
                        i=$(( i + 1 ))
                        printf -v line '%-*s' "${len}" "${line}"
                        shown+=("${i}" "${line}")
                    done < <(printf '%s\n' "${text}" | fold -s -w "${len}")
                    args+=(--notags --nocancel --ok-button "Back"
                           --menu -- "${hint:0:$(( width - 4 ))}" "${height}" "${width}" "${list_h}" "${shown[@]}")
                fi
                ;;
            input)
                height=$(( lines + 7 ))
                (( height > max_h )) && height=${max_h}
                args+=(--inputbox -- "${body}" "${height}" "${width}" "${default}")
                ;;
            menu)
                list_h=$(( ${#items[@]} / 2 ))
                height=$(( lines + list_h + 7 ))
                if (( height > max_h )); then
                    height=${max_h}
                    list_h=$(( height - lines - 7 ))
                    (( list_h < 2 )) && list_h=2
                fi
                shown=()
                len=$(( width - tag_w - 10 ))
                for (( i = 0; i < ${#items[@]}; i += 2 )); do
                    shown+=("${items[i]}" "${items[i+1]:0:len}")
                done
                [[ -n "${default}" ]] && args+=(--default-item "${default}")
                args+=(--ok-button "Select" --cancel-button "Exit"
                       --menu -- "${body}" "${height}" "${width}" "${list_h}" "${shown[@]}")
                ;;
        esac

        : > "${_UI_OUT}"
        whiptail "${args[@]}" 3> "${_UI_OUT}" < /dev/tty > /dev/tty &
        _UI_PID=$!

        for i in 0.1 0.3; do
            sleep "${i}"
            (( _UI_RESIZED )) && break
            kill -0 "${_UI_PID}" 2>/dev/null || break
            _ui_footer
        done

        rc=0
        if (( ! _UI_RESIZED )); then
            wait "${_UI_PID}" 2>/dev/null || rc=$?
        fi
        if (( _UI_RESIZED )); then
            if kill -0 "${_UI_PID}" 2>/dev/null; then
                kill "${_UI_PID}" 2>/dev/null || true
                wait "${_UI_PID}" 2>/dev/null || true
                _UI_PID=""
                _ui_restore_tty
                sleep 0.15      # debounce while the window is being dragged
                continue
            fi
            rc=0
            wait "${_UI_PID}" 2>/dev/null || rc=$?
        fi
        _UI_PID=""
        break
    done

    trap - WINCH
    [[ -s "${_UI_OUT}" ]] && UI_RESULT="$(< "${_UI_OUT}")"
    rm -f "${_UI_OUT}"
    _UI_OUT=""
    return "${rc}"
}

ui_msg()   { _ui_dialog msg   "$1" "$2" "" || true; }
ui_yesno() { _ui_dialog yesno "$1" "$2" ""; }
ui_input() { _ui_dialog input "$1" "$2" "${3:-}"; }

ui_menu() {
    local title="$1" text="$2" default="$3"
    shift 3
    _ui_dialog menu "${title}" "${text}" "${default}" "$@"
}

# Wizard 

DTS_OVERRIDE=""
DTS_SRC=""
DRY_RUN=0
FORCE_CLEAN_ALT=0
FORCE_ACTION=0
USE_WHIPTAIL=0
LAST_DTC_ERR=""
ACTION_RC=0

log()  { printf '[INFO] %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*" >&2; }
die()  { printf '[ERR]  %s\n' "$*" >&2; exit 1; }

trap ui_cleanup EXIT

detect_whiptail() {
    if [[ -t 0 && -t 1 ]] && command -v whiptail >/dev/null 2>&1; then
        USE_WHIPTAIL=1
    else
        USE_WHIPTAIL=0
    fi
}

require_root_for_mutation() {
    if (( DRY_RUN == 1 )); then
        return 0
    fi
    if [[ "${EUID}" -ne 0 ]]; then
        die "Run as root (e.g. sudo $0), or use --dry-run to preview."
    fi
}

check_sudo_pwd() {
    local effective_pwd sudo_home
    effective_pwd="$(pwd -P)"

    if [[ -n "${SUDO_USER:-}" ]]; then
        sudo_home="$(getent passwd "${SUDO_USER}" 2>/dev/null | cut -d: -f6 || true)"
        if [[ "${effective_pwd}" == "/root" || "${effective_pwd}" == "/" ]]; then
            warn "Running under sudo as ${SUDO_USER}, PWD is '${effective_pwd}'."
            if [[ -n "${sudo_home}" ]]; then
                warn "Invoking user's home is '${sudo_home}'; pass --dts-file <path> if your .dts is there."
            fi
        else
            log "sudo PWD check OK: '${effective_pwd}' (invoked by ${SUDO_USER})."
        fi
    else
        log "PWD check: '${effective_pwd}'."
    fi
}

build_instructions_text() {
    cat << 'EOF'
DietPi NanoPi Neo Plus2 (Allwinner H5) OPP Wizard

Switches:
  --dry-run          Preview changes without applying them.
  --force            Skip the already-applied/reverted checks.
  --force-clean-alt  Also remove the copy in
                     /boot/dtb/allwinner/overlay/.
  --dts-file <path>  Use this .dts (overrides PWD -> /root lookup).
  -h, --help         Print usage summary.

Subcommands:
  wizard             Interactive menu (default on a TTY).
  install            Validate DTS, compile .dtbo, update dietpiEnv.txt.
  revert             Remove the overlay (keeps other overlays).
  status             Show state (exit 0=applied, 2=stock, 3=partial).
  check-dts          Validate DTS syntax and H5/OPP target markers.
  verify             Check freqs, vdd-cpux and dmesg.
  guide              Show this reference.

Without a TTY and without a subcommand, only 'status' runs.

Notes:
  - Install at /usr/local/sbin/h5-1400mhz-wizard.sh with mode 0755.
  - dietpiEnv.txt is backed up (.bak.*) before it is modified.
  - In long boxes: arrows or PgUp/PgDn scroll; Enter or ESC
    goes back.
EOF
}

show_instructions() {
    local text
    text="$(build_instructions_text)"
    if (( USE_WHIPTAIL == 1 )); then
        ui_msg "Instructions" "${text}"
        return 0
    fi
    printf '\n%s\n%s\n' "${UI_HEADER}" "${text}"
}

validate_dts_syntax() {
    local dts_path="$1"
    local err_file

    LAST_DTC_ERR=""
    [[ -f "${dts_path}" ]] || { LAST_DTC_ERR="File not found: ${dts_path}"; warn "DTS file not found: ${dts_path}"; return 1; }
    [[ -s "${dts_path}" ]] || { LAST_DTC_ERR="File is empty: ${dts_path}"; warn "DTS file is empty: ${dts_path}"; return 1; }

    if ! grep -q 'allwinner,sun50i-h5' "${dts_path}"; then
        LAST_DTC_ERR="Missing expected compatible string: allwinner,sun50i-h5"
        warn "DTS target check failed for ${dts_path}: ${LAST_DTC_ERR}"
        return 1
    fi

    if ! grep -q '/opp-table-cpu' "${dts_path}"; then
        LAST_DTC_ERR="Missing expected overlay target-path: /opp-table-cpu"
        warn "DTS target check failed for ${dts_path}: ${LAST_DTC_ERR}"
        return 1
    fi

    if ! command -v dtc >/dev/null 2>&1; then
        warn "dtc not installed; compiler syntax check skipped for ${dts_path}."
        return 0
    fi

    err_file="$(mktemp)"
    if dtc -q -I dts -O dtb -o /dev/null "${dts_path}" 2>"${err_file}"; then
        rm -f "${err_file}"
        log "DTS syntax and H5/OPP target checks passed: ${dts_path}"
        return 0
    fi

    LAST_DTC_ERR="$(cat "${err_file}")"
    rm -f "${err_file}"
    warn "DTS syntax check failed for ${dts_path}: ${LAST_DTC_ERR}"
    return 1
}

write_default_dts() {
    local target="$1"
    if (( DRY_RUN == 1 )); then
        log "[DRY-RUN] Would write default DTS source to ${target}"
        return 0
    fi
    cat << 'EOF' > "${target}" || die "Cannot write ${target}"
/dts-v1/;
/plugin/;

/ {
    compatible = "allwinner,sun50i-h5";

    fragment@0 {
        target-path = "/opp-table-cpu";
        __overlay__ {
            opp-1104000000 {
                opp-microvolt = <1300000>;
            };
            opp-1200000000 {
                opp-microvolt = <1300000>;
            };
            opp-1296000000 {
                opp-microvolt = <1300000>;
            };
            opp-1368000000 {
                opp-microvolt = <1300000>;
            };
        };
    };
};
EOF
}

resolve_dts_src() {
    local pwd_dts root_dts effective_pwd
    effective_pwd="$(pwd -P)"
    pwd_dts="${effective_pwd}/${OVERLAY_NAME}.dts"
    root_dts="/root/${OVERLAY_NAME}.dts"

    if [[ -n "${DTS_OVERRIDE}" ]]; then
        validate_dts_syntax "${DTS_OVERRIDE}" || die "Invalid DTS in ${DTS_OVERRIDE}: ${LAST_DTC_ERR}"
        DTS_SRC="${DTS_OVERRIDE}"
        log "Using explicit DTS file: ${DTS_SRC}"
        return 0
    fi

    if [[ -f "${pwd_dts}" ]]; then
        validate_dts_syntax "${pwd_dts}" || die "Invalid DTS in ${pwd_dts}: ${LAST_DTC_ERR}"
        DTS_SRC="${pwd_dts}"
        log "Using existing DTS from PWD: ${DTS_SRC}"
        return 0
    fi

    if [[ -f "${root_dts}" ]]; then
        validate_dts_syntax "${root_dts}" || die "Invalid DTS in ${root_dts}: ${LAST_DTC_ERR}"
        DTS_SRC="${root_dts}"
        log "Using existing DTS from /root: ${DTS_SRC}"
        return 0
    fi

    if [[ -w "${effective_pwd}" ]]; then
        DTS_SRC="${pwd_dts}"
    else
        DTS_SRC="${root_dts}"
    fi

    log "No existing DTS found; writing new source to ${DTS_SRC}..."
    write_default_dts "${DTS_SRC}"
}

check_dts_cmd() {
    local target
    if [[ -n "${DTS_OVERRIDE}" ]]; then
        target="${DTS_OVERRIDE}"
    elif [[ -f "${PWD}/${OVERLAY_NAME}.dts" ]]; then
        target="${PWD}/${OVERLAY_NAME}.dts"
    elif [[ -f "/root/${OVERLAY_NAME}.dts" ]]; then
        target="/root/${OVERLAY_NAME}.dts"
    else
        die "No DTS file found to check (pass --dts-file <path>)."
    fi

    validate_dts_syntax "${target}"
}

get_current_user_overlays() {
    if [[ ! -f "${ENV_FILE}" ]]; then
        printf ''
        return 0
    fi
    local line
    line="$(grep -E '^user_overlays=' "${ENV_FILE}" | tail -n 1 || true)"
    printf '%s' "${line#user_overlays=}"
}

overlay_in_env() {
    local tok current
    current="$(get_current_user_overlays)"
    for tok in ${current}; do
        [[ "${tok}" == "${OVERLAY_NAME}" ]] && return 0
    done
    return 1
}

compute_overlays_with_added() {
    local current="$1"
    local result="" seen=0 tok

    for tok in ${current}; do
        if [[ "${tok}" == "${OVERLAY_NAME}" ]]; then
            seen=1
        fi
        result="${result:+${result} }${tok}"
    done

    if (( seen == 0 )); then
        result="${result:+${result} }${OVERLAY_NAME}"
    fi
    printf '%s' "${result}"
}

compute_overlays_without_target() {
    local current="$1"
    local result="" tok

    for tok in ${current}; do
        if [[ "${tok}" != "${OVERLAY_NAME}" ]]; then
            result="${result:+${result} }${tok}"
        fi
    done
    printf '%s' "${result}"
}

render_env_to_file() {
    local new_vals="$1"
    local out_file="$2"
    local line line_num=0 replaced=0

    : > "${out_file}"

    while IFS= read -r line || [[ -n "${line}" ]]; do
        line_num=$((line_num + 1))
        if [[ "${line}" == user_overlays=* ]]; then
            if (( replaced == 0 )); then
                printf 'user_overlays=%s\n' "${new_vals}" >> "${out_file}"
                replaced=1
            elif (( DRY_RUN == 0 )); then
                warn "Skipping duplicate user_overlays= at line ${line_num} (consolidated into first occurrence)."
            fi
        else
            printf '%s\n' "${line}" >> "${out_file}"
        fi
    done < "${ENV_FILE}"

    if (( replaced == 0 )); then
        printf 'user_overlays=%s\n' "${new_vals}" >> "${out_file}"
    fi
}

write_user_overlays_to_env() {
    local new_vals="$1"
    local backup_env tmp_env

    if (( DRY_RUN == 1 )); then
        tmp_env="$(mktemp)"
        render_env_to_file "${new_vals}" "${tmp_env}"
        log "[DRY-RUN] Proposed diff for ${ENV_FILE}:"
        if command -v diff >/dev/null 2>&1; then
            diff -u "${ENV_FILE}" "${tmp_env}" || true
        else
            printf 'proposed: user_overlays=%s\n' "${new_vals}"
        fi
        rm -f "${tmp_env}"
        return 0
    fi

    tmp_env="$(mktemp "${ENV_FILE}.tmp.XXXXXX")" || die "Cannot create temp file next to ${ENV_FILE}"
    render_env_to_file "${new_vals}" "${tmp_env}" || { rm -f "${tmp_env}"; die "Failed to render ${ENV_FILE}"; }

    backup_env="${ENV_FILE}.bak.$(date +%Y%m%d%H%M%S)"
    cp -p "${ENV_FILE}" "${backup_env}" || { rm -f "${tmp_env}"; die "Backup failed; ${ENV_FILE} left untouched."; }
    log "Backed up ${ENV_FILE} to ${backup_env}"

    chmod --reference="${ENV_FILE}" "${tmp_env}" 2>/dev/null || chmod 0644 "${tmp_env}"
    mv -f "${tmp_env}" "${ENV_FILE}" || { rm -f "${tmp_env}"; die "Could not replace ${ENV_FILE}"; }
    sync
}

decode_dt_u32_be() {
    local path="$1"
    local b0="" b1="" b2="" b3=""

    if [[ -r "${path}" ]] && command -v od >/dev/null 2>&1; then
        read -r b0 b1 b2 b3 < <(od -An -tu1 -N 4 "${path}" 2>/dev/null) || true
        if [[ -n "${b3}" ]]; then
            printf '%u' "$(( (b0 << 24) | (b1 << 16) | (b2 << 8) | b3 ))"
            return 0
        fi
    fi
    printf 'unreadable'
}

find_cpux_regulator() {
    local dir name
    for dir in /sys/class/regulator/regulator.*; do
        [[ -r "${dir}/name" ]] || continue
        name="$(< "${dir}/name")"
        if [[ "${name}" == "vdd-cpux" ]]; then
            printf '%s/microvolts' "${dir}"
            return 0
        fi
    done
    printf '/sys/class/regulator/regulator.4/microvolts'
}

read_or_na() {
    if [[ -r "$1" ]]; then
        cat "$1" 2>/dev/null || printf 'n/a'
    else
        printf 'n/a'
    fi
}

get_state_badge() {
    local in_env=0
    overlay_in_env && in_env=1

    if (( in_env == 1 )) && [[ -f "${DTBO_OUT}" ]]; then
        printf 'APPLIED'
    elif (( in_env == 0 )) && [[ ! -f "${DTBO_OUT}" ]]; then
        printf 'STOCK'
    else
        printf 'PARTIAL'
    fi
}

build_status_report() {
    local effective_pwd pwd_dts root_dts current_vals env_count=0 bak_matches dt_uv temp
    effective_pwd="$(pwd -P)"
    pwd_dts="${effective_pwd}/${OVERLAY_NAME}.dts"
    root_dts="/root/${OVERLAY_NAME}.dts"
    current_vals="$(get_current_user_overlays)"

    env_count="$(grep -c '^user_overlays=' "${ENV_FILE}" 2>/dev/null || true)"
    bak_matches="$(compgen -G "${ENV_FILE}.bak.*" || true)"
    dt_uv="$(decode_dt_u32_be "/proc/device-tree/opp-table-cpu/opp-1368000000/opp-microvolt")"
    temp="$(read_or_na "${TEMP_FILE}")"
    [[ "${temp}" =~ ^[0-9]+$ ]] && temp="$(( temp / 1000 )) C"

    printf 'user_overlays      : %s\n' "${current_vals:-<empty>}"
    printf 'In dietpiEnv.txt   : %s (lines: %s)\n' "$(overlay_in_env && printf 'YES' || printf 'NO')" "${env_count:-0}"
    printf 'Primary DTBO       : %s (%s)\n' "$( [[ -f "${DTBO_OUT}" ]] && printf 'PRESENT' || printf 'MISSING' )" "${DTBO_OUT}"
    printf 'Alt DTBO           : %s (%s)\n' "$( [[ -f "${ALT_DTBO_OUT}" ]] && printf 'PRESENT' || printf 'absent' )" "${ALT_DTBO_OUT}"
    printf 'DTS override       : %s\n' "${DTS_OVERRIDE:-<auto: PWD -> /root>}"
    printf 'DTS in PWD         : %s (%s)\n' "$( [[ -f "${pwd_dts}" ]] && printf 'yes' || printf 'no' )" "${pwd_dts}"
    printf 'DTS in /root       : %s (%s)\n' "$( [[ -f "${root_dts}" ]] && printf 'yes' || printf 'no' )" "${root_dts}"
    printf 'Env backups        : %s\n' "$( [[ -n "${bak_matches}" ]] && printf 'YES' || printf 'none' )"
    printf 'Available freqs    : %s\n' "$(read_or_na "${FREQ_AVAIL_FILE}")"
    printf 'Scaling max        : %s\n' "$(read_or_na "${FREQ_MAX_FILE}")"
    printf 'vdd-cpux (uV)      : %s\n' "$(read_or_na "$(find_cpux_regulator)")"
    printf 'SoC temperature    : %s\n' "${temp}"
    printf 'DT opp-1368 uV     : %s\n' "${dt_uv}"
    printf 'Disk state         : %s\n' "$(get_state_badge)"
}

status_overlay() {
    local report badge rc
    check_sudo_pwd
    report="$(build_status_report)"
    badge="$(get_state_badge)"

    printf '\n=== NanoPi Neo Plus2 OPP Status [%s] ===\n' "${badge}"
    printf '%s\n' "${report}"

    case "${badge}" in
        APPLIED) rc=0 ;;
        STOCK)   rc=2 ;;
        *)       rc=3 ;;
    esac

    if (( rc == 0 )); then
        log "State: APPLIED on disk (reboot required if live freqs still cap at 1008000)."
    elif (( rc == 2 )); then
        log "State: NOT APPLIED (clean stock state)."
    else
        warn "State: PARTIAL / INCONSISTENT."
    fi
    return "${rc}"
}

install_overlay() {
    require_root_for_mutation
    [[ -f "${ENV_FILE}" ]] || die "Missing ${ENV_FILE}; cannot configure user_overlays."

    local state_rc=0
    status_overlay || state_rc=$?
    if (( state_rc == 0 && FORCE_ACTION == 0 )); then
        log "Patch is already applied. Skipping reinstall (use --force to recompile/reapply)."
        return 10
    elif (( state_rc == 3 )); then
        warn "Partial state detected; continuing to reconcile dietpiEnv.txt and ${DTBO_OUT}."
    fi

    resolve_dts_src
    if (( DRY_RUN == 0 )); then
        [[ -s "${DTS_SRC}" ]] || die "DTS source ${DTS_SRC} is missing or empty."
    fi

    if command -v dtc >/dev/null 2>&1; then
        log "dtc already installed."
    elif (( DRY_RUN == 1 )); then
        log "[DRY-RUN] Would install device-tree-compiler via apt-get."
    else
        log "Installing device-tree-compiler..."
        apt-get update -qq || warn "apt-get update failed; trying install anyway."
        DEBIAN_FRONTEND=noninteractive apt-get install -y -qq device-tree-compiler \
            || die "Could not install device-tree-compiler."
        command -v dtc >/dev/null 2>&1 || die "dtc not found after installation."
    fi

    if [[ -f "${DTS_SRC}" ]]; then
        validate_dts_syntax "${DTS_SRC}" || die "DTS syntax check failed before compiling ${DTS_SRC}: ${LAST_DTC_ERR}"
    fi

    if (( DRY_RUN == 1 )); then
        log "[DRY-RUN] Would compile ${DTS_SRC} -> ${DTBO_OUT}"
    else
        log "Compiling ${DTBO_OUT} from ${DTS_SRC}..."
        mkdir -p "${OVERLAY_DIR}" || die "Cannot create ${OVERLAY_DIR}"
        local tmp_dtbo
        tmp_dtbo="$(mktemp "${OVERLAY_DIR}/.${OVERLAY_NAME}.XXXXXX.dtbo")" || die "mktemp failed in ${OVERLAY_DIR}"
        dtc -q -I dts -O dtb -o "${tmp_dtbo}" "${DTS_SRC}" || { rm -f "${tmp_dtbo}"; die "dtc compile failed."; }
        chmod 0644 "${tmp_dtbo}"
        mv -f "${tmp_dtbo}" "${DTBO_OUT}" || { rm -f "${tmp_dtbo}"; die "Could not write ${DTBO_OUT}"; }
    fi

    local current_vals next_vals
    current_vals="$(get_current_user_overlays)"
    next_vals="$(compute_overlays_with_added "${current_vals}")"

    if [[ "${current_vals}" == "${next_vals}" ]]; then
        log "${OVERLAY_NAME} is already present in user_overlays=${current_vals}"
    else
        log "user_overlays: '${current_vals}' -> '${next_vals}'"
        write_user_overlays_to_env "${next_vals}"
    fi

    if (( DRY_RUN == 0 )); then
        sync
        grep -E '^user_overlays=' "${ENV_FILE}"
        log "Overlay installed. Reboot to apply: sudo reboot"
    fi
    return 0
}

revert_overlay() {
    require_root_for_mutation
    [[ -f "${ENV_FILE}" ]] || die "Missing ${ENV_FILE}; cannot revert user_overlays."

    local state_rc=0
    status_overlay || state_rc=$?
    if (( state_rc == 2 && FORCE_CLEAN_ALT == 0 && FORCE_ACTION == 0 )); then
        log "Patch is already reverted (clean stock state). Nothing to do."
        return 10
    fi

    local current_vals next_vals
    current_vals="$(get_current_user_overlays)"
    next_vals="$(compute_overlays_without_target "${current_vals}")"

    if [[ "${current_vals}" == "${next_vals}" ]]; then
        log "${OVERLAY_NAME} not present in user_overlays=${current_vals}"
    else
        log "user_overlays: '${current_vals}' -> '${next_vals}'"
        write_user_overlays_to_env "${next_vals}"
    fi

    if [[ -f "${DTBO_OUT}" ]]; then
        if (( DRY_RUN == 1 )); then
            log "[DRY-RUN] Would remove ${DTBO_OUT}"
        else
            rm -f "${DTBO_OUT}"
            log "Removed ${DTBO_OUT}"
        fi
    else
        log "Overlay file ${DTBO_OUT} already absent."
    fi

    if [[ -f "${ALT_DTBO_OUT}" ]]; then
        if (( FORCE_CLEAN_ALT == 1 )); then
            if (( DRY_RUN == 1 )); then
                log "[DRY-RUN] Would remove secondary copy ${ALT_DTBO_OUT} (--force-clean-alt)"
            else
                rm -f "${ALT_DTBO_OUT}"
                log "Removed secondary copy ${ALT_DTBO_OUT} (--force-clean-alt)"
            fi
        else
            warn "Found secondary copy at ${ALT_DTBO_OUT} (pass --force-clean-alt to remove)."
        fi
    fi

    if (( DRY_RUN == 0 )); then
        sync
        grep -E '^user_overlays=' "${ENV_FILE}"
        log "Revert complete. Reboot to return to stock OPPs: sudo reboot"
    fi
    return 0
}

verify_overlay() {
    local failures=0 avail uv cur reg kmsg

    if [[ -f "${DTBO_OUT}" ]]; then
        log "DTBO present: ${DTBO_OUT}"
    else
        warn "Missing ${DTBO_OUT}"
        failures=$((failures + 1))
    fi

    if overlay_in_env; then
        log "user_overlays includes ${OVERLAY_NAME}"
    else
        warn "${OVERLAY_NAME} not found in ${ENV_FILE}"
        failures=$((failures + 1))
    fi

    if [[ -r "${FREQ_AVAIL_FILE}" ]]; then
        avail="$(cat "${FREQ_AVAIL_FILE}")"
        log "Available freqs: ${avail}"
        if [[ "${avail}" != *"1368000"* ]]; then
            warn "1368000 kHz not active"
            failures=$((failures + 1))
        fi
    else
        warn "Cannot read ${FREQ_AVAIL_FILE}"
        failures=$((failures + 1))
    fi

    log "Scaling max freq: $(read_or_na "${FREQ_MAX_FILE}")"

    # The regulator drops to a lower voltage at low clocks, so 1.3 V is only
    # expected while the CPU is running at 1104 MHz or above.
    reg="$(find_cpux_regulator)"
    uv="$(read_or_na "${reg}")"
    cur="$(read_or_na "${FREQ_CUR_FILE}")"
    log "Current freq: ${cur} kHz, vdd-cpux: ${uv} uV"
    if [[ "${cur}" =~ ^[0-9]+$ && "${uv}" =~ ^[0-9]+$ ]]; then
        if (( cur >= 1104000 && uv != 1300000 )); then
            warn "vdd-cpux is ${uv} at ${cur} kHz, expected 1300000"
            failures=$((failures + 1))
        fi
    fi

    if kmsg="$(dmesg 2>/dev/null)"; then
        if grep -qi 'OPP not supported by regulators' <<< "${kmsg}"; then
            warn "dmesg still reports unsupported OPP entries"
            failures=$((failures + 1))
        else
            log "dmesg: no unsupported OPP warnings"
        fi
    else
        warn "dmesg not readable (run as root); OPP warning check skipped."
    fi

    if (( failures > 0 )); then
        die "Verification failed with ${failures} issue(s)."
    fi
    log "Verification passed."
}

run_action() {
    local title="$1" func="$2" log_file output
    log_file="$(mktemp)"

    if (( USE_WHIPTAIL == 1 )); then
        printf '\033[H\033[2J'
    fi

    set +e
    ( set -e; "${func}" ) 2>&1 | tee "${log_file}"
    ACTION_RC=${PIPESTATUS[0]}
    set -e

    output="$(< "${log_file}")"
    rm -f "${log_file}"

    if (( USE_WHIPTAIL == 1 )); then
        ui_msg "${title} (exit ${ACTION_RC})" "${output}"
    fi
}

pick_dts_file() {
    local default_path="${DTS_OVERRIDE}" chosen

    if [[ -z "${default_path}" && -f "${PWD}/${OVERLAY_NAME}.dts" ]]; then
        default_path="${PWD}/${OVERLAY_NAME}.dts"
    fi

    if (( USE_WHIPTAIL == 1 )); then
        if ! ui_input "Select Custom DTS Source" \
            "Path to a .dts file (blank = auto-detect PWD -> /root):" "${default_path}"; then
            log "DTS selection cancelled."
            return 0
        fi
        chosen="${UI_RESULT}"
    else
        printf 'Path to .dts file (blank = auto-detect): '
        read -r chosen
    fi

    if [[ -z "${chosen}" ]]; then
        DTS_OVERRIDE=""
        log "Cleared custom DTS override; will auto-detect PWD -> /root."
        return 0
    fi

    if ! validate_dts_syntax "${chosen}" >/dev/null 2>&1; then
        if (( USE_WHIPTAIL == 1 )); then
            ui_msg "DTS Validation Error" "File: ${chosen}"$'\n\n'"${LAST_DTC_ERR}"
        else
            warn "${LAST_DTC_ERR}"
        fi
        return 1
    fi

    DTS_OVERRIDE="${chosen}"
    log "Custom DTS override set and validated: ${DTS_OVERRIDE}"
    if (( USE_WHIPTAIL == 1 )); then
        ui_msg "DTS Selected" "Valid DTS file selected:"$'\n'"${DTS_OVERRIDE}"
    fi
}

prompt_reboot() {
    if (( DRY_RUN == 1 )); then
        log "[DRY-RUN] Skipping reboot prompt."
        return 0
    fi

    local ans="n"
    if (( USE_WHIPTAIL == 1 )); then
        if ui_yesno "Reboot Required" "Reboot now to apply changes?"; then
            ans="y"
        fi
    else
        printf 'Reboot now to apply changes? [y/N]: '
        read -r ans
    fi

    case "${ans}" in
        [yY]|[yY][eE][sS])
            log "Rebooting..."
            reboot
            ;;
        *)
            log "Reboot skipped. Run 'sudo reboot' when ready."
            ;;
    esac
}

run_wizard() {
    detect_whiptail
    local badge dry_label force_label dts_label choice="1" header

    while true; do
        badge="$(get_state_badge)"
        dry_label=$( (( DRY_RUN == 1 )) && printf 'ON' || printf 'OFF' )
        force_label=$( (( FORCE_ACTION == 1 )) && printf 'ON' || printf 'OFF' )
        dts_label="${DTS_OVERRIDE:-auto}"

        if (( USE_WHIPTAIL == 1 )); then
            header="State: ${badge} | Dry-run: ${dry_label} | Force: ${force_label}"$'\n'"DTS: ${dts_label}"
            if ui_menu "NanoPi Neo Plus2 OPP Overlay" "${header}" "${choice}" \
                "1" "Apply / install overlay (auto-checks first)" \
                "2" "Revert to stock (keeps other overlays)" \
                "3" "Recheck patch status" \
                "4" "Verify runtime cpufreq & regulator" \
                "5" "Toggle dry-run preview" \
                "6" "Pick & validate custom DTS file" \
                "7" "Toggle --force recompile/reapply" \
                "8" "Instructions & CLI switches" \
                "9" "Exit"; then
                choice="${UI_RESULT}"
            else
                choice="9"
            fi
        else
            printf '\n=== NanoPi Neo Plus2 OPP Overlay [State: %s | Dry-Run: %s | DTS: %s] ===\n' "${badge}" "${dry_label}" "${dts_label}"
            printf '1) Apply / install overlay\n2) Revert overlay to stock\n3) Recheck status\n4) Verify runtime\n5) Toggle dry-run\n6) Pick & validate custom DTS file\n7) Toggle --force\n8) Show instructions\n9) Exit\n'
            printf 'Select [1-9]: '
            read -r choice || choice="9"
        fi

        case "${choice}" in
            1)
                run_action "Install" install_overlay
                if (( ACTION_RC == 0 && DRY_RUN == 0 )); then
                    prompt_reboot
                    return 0
                fi
                ;;
            2)
                run_action "Revert" revert_overlay
                if (( ACTION_RC == 0 && DRY_RUN == 0 )); then
                    prompt_reboot
                    return 0
                fi
                ;;
            3)
                run_action "Status" status_overlay
                ;;
            4)
                run_action "Verify" verify_overlay
                ;;
            5)
                DRY_RUN=$(( 1 - DRY_RUN ))
                ;;
            6)
                pick_dts_file || true
                ;;
            7)
                FORCE_ACTION=$(( 1 - FORCE_ACTION ))
                ;;
            8)
                show_instructions
                ;;
            9)
                log "Exiting."
                return 0
                ;;
            *)
                warn "Invalid option: ${choice}"
                ;;
        esac
    done
}

parse_args_and_run() {
    local subcmd=""

    while [[ "$#" -gt 0 ]]; do
        case "$1" in
            --dts-file)
                [[ "$#" -ge 2 ]] || die "--dts-file requires a path argument."
                DTS_OVERRIDE="$2"
                shift 2
                ;;
            --dry-run)
                DRY_RUN=1
                shift
                ;;
            --force)
                FORCE_ACTION=1
                shift
                ;;
            --force-clean-alt)
                FORCE_CLEAN_ALT=1
                shift
                ;;
            install|revert|status|verify|check-dts|guide|wizard)
                if [[ -n "${subcmd}" ]]; then
                    die "Multiple subcommands specified: ${subcmd} and $1"
                fi
                subcmd="$1"
                shift
                ;;
            -h|--help)
                show_instructions
                return 0
                ;;
            *)
                die "Unknown argument: $1"
                ;;
        esac
    done

    if [[ -z "${subcmd}" ]]; then
        if [[ -t 0 ]]; then
            subcmd="wizard"
        else
            warn "No TTY and no subcommand; showing status only (use 'install' to apply)."
            subcmd="status"
        fi
    fi

    case "${subcmd}" in
        install)   install_overlay ;;
        revert)    revert_overlay ;;
        status)    status_overlay ;;
        verify)    verify_overlay ;;
        check-dts) check_dts_cmd ;;
        guide)     show_instructions ;;
        wizard)    run_wizard ;;
    esac
}

parse_args_and_run "$@"

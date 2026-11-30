#!/usr/bin/env bash
# shellcheck shell=bash
# =============================================================================
#  GTA VI (Xbox Series X|S retail, v1.0.2.1) -- Linux launcher
# =============================================================================
#
#  WHAT THIS DOES
#    Starts the retail title `game_scarlett_master.exe` on Linux with
#    Proton "Wineland" 11.0-20261127 and a Wine prefix kept in ./prefix.
#
#  WHY THERE IS A "VIctory" STEP
#    The retail exe is an Xbox GDK title. It imports console-only system
#    libraries that Wine does not provide and never will:
#
#        xmem.dll  d3d12_xs.dll  chad.dll  xg_xs.dll  xapu.dll
#        XCRDAPI.dll  AcpHal.dll  XboxBvhBuilder.dll ...
#
#    VIctory (https://github.com/DoubleGhosty/cool_fox) is the host that supplies
#    those libraries and runs the title's x86-64 code. Its D3D12 calls are
#    translated by vkd3d-proton into Vulkan. Without victory.exe this script
#    can only run the raw exe, which fails immediately with "import_dll
#    Library xmem.dll ... not found" (Wine exit status 53).
#
#  QUICK START
#    1. ./build-host.sh       build the host into ./victory/victory.exe
#    2. ./play.sh --check     validate paths, print the plan
#    3. ./play.sh             launch
#
#    First launch after a build translates shaders and builds pipelines: the
#    loading screen can sit still, with sound, for minutes. Later launches are
#    faster because state/cache is reused.
#
#  PREFIX AND STATE
#    PREFIX_DIR is Proton's "compatdata" folder. Proton always puts the real
#    Wine prefix one level down, in $PREFIX_DIR/pfx -- so the default ./prefix
#    contains the Wine prefix ./prefix/pfx. A missing prefix is created once,
#    and Microsoft's d3dcompiler_47 is installed with winetricks if available.
#
#    STATE_DIR holds VIctory's shader cache, vkd3d-proton's shader cache and
#    the title's saves/settings, so all of them survive deleting the prefix.
#    The game folder is immutable (chattr +i); nothing is written there.
#
#  LOGGING
#    The title runs with `proton runinprefix`, not `proton run`: `run` hands
#    the exe to Proton's steam.exe shim, which detaches stdio into a separate
#    Wine console. runinprefix keeps this terminal's stdio, so Proton, Wine
#    and victory.exe share the terminal and logs/run-<date>.log.
#
#    victory.exe keeps its ANSI colors in both. The log therefore contains
#    escape codes; read it with `less -R`. The script `exec`s the title at the
#    end, so the exit status is the title's and there is no teardown code.
#
#  EDITING
#    Everything you are likely to change is in the CONFIG block below. Each
#    value can also be overridden from the environment, e.g.
#
#        MANGOHUD=0 ./play.sh
#        VICTORY_EXE=/path/to/victory.exe ./play.sh
#
#  COMMAND LINE
#    ./play.sh                 launch
#    ./play.sh --check         validate paths and print the plan, do not launch
#    ./play.sh --dry-run       print the exact command that would be run
#    ./play.sh --winecfg       open winecfg in the prefix
#    ./play.sh --direct        run the title exe without VIctory (will fail)
#    ./play.sh --victory PATH  use a specific victory.exe
#    ./play.sh --debug         verbose GPU/loader diagnostics (see below)
#    ./play.sh --record        record the pipelines this run makes (for --warm)
#    ./play.sh --safe          turn off the newer, faster write paths
#    ./play.sh -- ARGS...      pass ARGS to victory.exe, e.g. -- --console series-s
#
#  OFFLINE SHADER WORK (the title is not started)
#    ./play.sh --shaders       translate every shader in shaders.rpf into the cache
#    ./play.sh --shaders PATH  ... from PATH instead (a file or a folder, repeatable)
#    ./play.sh --warm          make the host pipelines earlier runs recorded
#
#    `--shaders` runs `victory shaders`, the same translator the title uses at
#    pipeline creation, on the processor only. It takes a few minutes once and
#    writes state/cache/shaders, so the first launch does not translate as it
#    plays. The cache is keyed on the translator, so a new host build that does
#    not touch it starts warm.
#
#    `--warm` runs `victory warm --used`, which builds the host pipelines that
#    earlier runs recorded. It needs at least one run with `--record`, because
#    the pipeline state comes from the title:
#
#        ./play.sh --record                    # once, records pipelines
#        ./play.sh --warm                      # then, no title
#
#  TROUBLESHOOTING
#    --safe turns off the newer, faster write paths (port guard/journal,
#    under-wide and land echo) without touching the rest of the profile. Try
#    it first when a frame looks wrong.
#
#  DEBUGGING
#    --debug exports VKD3D_DEBUG=warn, VKD3D_CONFIG=breadcrumbs,
#    VICTORY_D3D12_DEBUG=1 and VICTORY_LOG=debug. The last two need the
#    diagnostics build:
#
#        ./build-host.sh diag
#        VICTORY_EXE=./victory/victory-diag.exe ./play.sh --debug
#
#    Proton's own environment dump is separate: PROTON_LOG=1 ./play.sh writes
#    it to logs/steam-0.log. VIctory's failure reports stay in
#    state/data/<title id>/crashes.log and state/data/<title id>/temp/.
#
# =============================================================================

set -Eeuo pipefail

# Folder this script lives in (also the default home for prefix/, state/, logs/).
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# -----------------------------------------------------------------------------
# CONFIG -- edit me
# -----------------------------------------------------------------------------

# Proton build to use. Empty => auto-pick the newest proton-wineland-*.
PROTON_DIR="${PROTON_DIR:-$HOME/.local/share/Steam/compatibilitytools.d/proton-wineland-11.0-20261127-x86_64_v3}"

# A Steam installation (Proton uses it to find its runtime).
STEAM_DIR="${STEAM_DIR:-$HOME/.local/share/Steam}"

# The retail game folder (immutable on this machine).
GAME_DIR="${GAME_DIR:-$HOME/Games/GTA6.Xbox.v1.0.2.1}"

# The title executable inside GAME_DIR.
GAME_EXE="${GAME_EXE:-game_scarlett_master.exe}"

# VIctory host executable. Missing => direct mode (diagnostic only).
VICTORY_EXE="${VICTORY_EXE:-$SCRIPT_DIR/victory/victory.exe}"

# Proton "compatdata" folder; the Wine prefix is $PREFIX_DIR/pfx.
# Relative paths are resolved against the current directory.
PREFIX_DIR="${PREFIX_DIR:-$SCRIPT_DIR/prefix}"

# VIctory's shader cache, vkd3d-proton's shader cache, saves/settings.
STATE_DIR="${STATE_DIR:-$SCRIPT_DIR/state}"

# One log per launch.
LOG_DIR="${LOG_DIR:-$SCRIPT_DIR/logs}"

# ---- VIctory settings (CGBJ "pareto residency" profile) ---------------------
# The values from Play-VIctory.cmd and scripts/play-proton.sh, so a Linux run
# asks for the same thing as the Windows launcher, plus the switches
# play-proton.sh adds for Wine. A variable already set in the environment wins.
#
# Every switch is described where CGBJ reads it; the important ones:
#   VICTORY_AMBIENT_AIR / VICTORY_AMBIENT   stand-in indirect light (1.5 / 0.8)
#   VICTORY_TEXTURE_GUARD / VICTORY_PORT_*  how the title's writes are caught
#   VICTORY_RELAY / VICTORY_RELAY_COPY      write results back beside the guards
#   VICTORY_CARD_STEPS / VICTORY_UPLOAD_AHEAD  GPU-side fills and uploads
#   VICTORY_COMMITTED_QUERY / GUARD_REST    cheaper memory queries under Wine
#   VICTORY_HAIR                            draw the hair strands' pipelines
declare -A VICTORY_SETTINGS=(
    [VICTORY_AMBIENT_AIR]='1.5'
    [VICTORY_AMBIENT]='0.8'
    [VICTORY_TEXTURE_NO_WAIT]='1'
    [VICTORY_RELAY]='2'
    [VICTORY_WIDE_BACK]='1'
    [VICTORY_CARD_REHASH_RUNS]='1'
    [VICTORY_JOIN_COPIES]='1'
    [VICTORY_INDIRECT_WINDOW]='1'
    [VICTORY_RELAY_COPY]='1'
    [VICTORY_CARD_STEPS]='2'
    [VICTORY_INDIRECT_BATCH]='2'
    [VICTORY_MAP_THREADS]='1'
    [VICTORY_CARD_AWAKE]='1'
    [VICTORY_SHOW_AFTER]='1'
    [VICTORY_TEXTURE_GUARD]='0'
    [VICTORY_THIN]='0'
    [VICTORY_JOIN_PARTS]='0'
    [VICTORY_PORT_GUARD]='1'
    [VICTORY_PORT_JOURNAL]='1'
    [VICTORY_PORT_CONSTANTS]='0'
    [VICTORY_PORT_CBV]='0'
    [VICTORY_LIBRARY_STORE_LATER]='1'
    [VICTORY_PIPELINE_WAIT_MS]='0'
    [VICTORY_UPLOAD_AHEAD]='1'
    [VICTORY_LEVELS_ON_DEMAND]='1'
    [VICTORY_CARD_BUFFERS_MIN_KB]='64'
    [VICTORY_COMMITTED_QUERY]='1'
    [VICTORY_HAIR]='1'
    [VICTORY_GUARD_REST]='50000'
    [VICTORY_POKE]='b99f876b74d4a77f@71b6330:1'
)

# VIctory log filter. CGBJ falls back to RUST_LOG when this is unset; a plain
# release build logs info and above whatever the filter asks for.
VICTORY_LOG_GIVEN=${VICTORY_LOG+1}
VICTORY_LOG="${VICTORY_LOG:-${RUST_LOG:-warn}}"

# -----------------------------------------------------------------------------
# Implementation (you normally do not need to touch anything below)
# -----------------------------------------------------------------------------

MODE=auto
ACTION=run
DRY_RUN=0
CHECK_ONLY=0
WINE_CFG=0
DEBUG_MODE=0
SAFE_MODE=0
RECORD_PIPELINES=0
EXTRA_ARGS=()

log()  { printf '\033[1;34m[run]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[run] WARNING:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[run] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

trap 'die "failed at line $LINENO (command: $BASH_COMMAND)"' ERR

usage() {
    trap - ERR   # `--help | head` closes the pipe early; that is not a failure
    awk 'NR > 1 { if ($0 ~ /^set -Eeuo pipefail/) exit; if ($0 ~ /shellcheck shell=bash/) next; sub(/^# ?/, ""); print }' \
        "${BASH_SOURCE[0]}"
    exit 0
}

# Convert an absolute Unix path to a Windows path Wine understands (Z:\...).
winpath() {
    local p=$1
    [[ $p == /* ]] || p="$PWD/$p"
    printf 'Z:%s' "${p//\//\\}"
}

# Microsoft's d3dcompiler_47.dll (about 4 MB) is what CGBJ compiles the
# title's host shaders with. Wine's own builtin is about 390 KB; it lacks
# shader model 6 support, so forcing it produces black cinematics.
ms_d3dcompiler_present() {
    local dll=$PREFIX_DIR/pfx/drive_c/windows/system32/d3dcompiler_47.dll
    [[ -f $dll ]] && (( $(stat -c %s "$dll") > 1000000 ))
}

enable_ms_d3dcompiler() {
    ms_d3dcompiler_present || return 0
    [[ ${WINEDLLOVERRIDES:-} == *d3dcompiler_47=* ]] && return 0
    export WINEDLLOVERRIDES="$WINEDLLOVERRIDES;d3dcompiler_47=n"
}

# `victory warm --used` needs the pipelines a recorded run made and the ones
# it drew with early; without both lists it has nothing to build.
warm_inputs_present() {
    local dir=$STATE_DIR/cache/pipelines
    [[ -s $dir/known-pipelines.bin && -s $dir/early-pipelines.txt ]]
}

parse_args() {
    while (( $# )); do
        case $1 in
            -h|--help)     usage ;;
            --check)       CHECK_ONLY=1 ;;
            --dry-run)     DRY_RUN=1 ;;
            --winecfg)     WINE_CFG=1 ;;
            --debug)       DEBUG_MODE=1 ;;
            --safe)        SAFE_MODE=1 ;;
            --record)      RECORD_PIPELINES=1 ;;
            --direct)      MODE=direct ;;
            --shaders)     ACTION=shaders ;;
            --warm)        ACTION=warm ;;
            --victory)     shift; [[ ${1:-} ]] || die "--victory needs a path"; VICTORY_EXE=$1 ;;
            --)            shift; EXTRA_ARGS+=("$@"); break ;;
            *)             EXTRA_ARGS+=("$1") ;;
        esac
        shift
    done
}

find_proton() {
    if [[ -z $PROTON_DIR ]]; then
        PROTON_DIR=$(find "$HOME/.local/share/Steam/compatibilitytools.d" \
            -maxdepth 1 -type d -name 'proton-wineland-*' 2>/dev/null \
            | sort -V | tail -n 1)
        [[ -n $PROTON_DIR ]] || die "no proton-wineland-* found; set PROTON_DIR"
    fi
    [[ -x $PROTON_DIR/proton ]] || die "no executable proton at $PROTON_DIR/proton"
}

prepare_prefix() {
    [[ $PREFIX_DIR == /* ]] || PREFIX_DIR="$PWD/$PREFIX_DIR"
    [[ $STATE_DIR == /* ]]  || STATE_DIR="$PWD/$STATE_DIR"
    [[ $LOG_DIR == /* ]]    || LOG_DIR="$PWD/$LOG_DIR"
    mkdir -p -- "$PREFIX_DIR" "$STATE_DIR/cache/vkd3d" "$LOG_DIR" \
        || die "cannot create $PREFIX_DIR, $STATE_DIR or $LOG_DIR"
}

resolve_mode() {
    if [[ $ACTION != run ]]; then
        [[ -f $VICTORY_EXE ]] || die "$ACTION needs victory.exe; not found: $VICTORY_EXE"
        MODE=victory
        return
    fi
    if [[ $MODE == direct ]]; then
        return
    fi
    if [[ -f $VICTORY_EXE ]]; then
        MODE=victory
    else
        MODE=direct
        warn "victory.exe not found at: $VICTORY_EXE"
        warn "the raw Xbox exe cannot start under Wine; it will fail with"
        warn "\"import_dll Library xmem.dll ... not found\" (exit 53)."
        warn "run ./build-host.sh or set VICTORY_EXE to enable the real path."
    fi
}

setup_environment() {
    # --- Proton ---
    export STEAM_COMPAT_CLIENT_INSTALL_PATH="$STEAM_DIR"
    export STEAM_COMPAT_DATA_PATH="$PREFIX_DIR"
    export STEAM_COMPAT_TOOL_PATHS="$PROTON_DIR"
    export STEAM_COMPAT_APP_ID=0
    export SteamAppId=0
    export SteamGameId=0
    export PROTON_LOG_DIR="$LOG_DIR"   # keep steam-<appid>.log in ./logs
    # MangoHud's Vulkan layer is for the title only; main() exports it at launch.
    MANGOHUD_VALUE="${MANGOHUD:-1}"

    # --- VIctory: Windows paths, then the pareto profile ---
    VICTORY_GAME_DIR=$(winpath "$GAME_DIR")
    VICTORY_CACHE_DIR=$(winpath "$STATE_DIR/cache")
    VICTORY_DATA_DIR=$(winpath "$STATE_DIR/data")
    VKD3D_SHADER_CACHE_PATH=$(winpath "$STATE_DIR/cache/vkd3d")
    export VICTORY_STREAMLINE_DIR="${VICTORY_STREAMLINE_DIR:-C:\windows\system32\umu\OptiScaler\streamline}"
    export VICTORY_GAME_DIR VICTORY_CACHE_DIR VICTORY_DATA_DIR
    export VKD3D_SHADER_CACHE_PATH VICTORY_LOG

    local name value
    for name in "${!VICTORY_SETTINGS[@]}"; do
        value=${!name-}
        export "$name=${value:-${VICTORY_SETTINGS[$name]}}"
    done

    # The title's own upscaler is much cheaper than FidelityFX on NVIDIA.
    if [[ -z ${VICTORY_UPSCALER:-} && -e /proc/driver/nvidia/version ]]; then
        export VICTORY_UPSCALER=6
    fi

    # --safe: the profile without the newer write paths (play.ps1's -Safe).
    if [[ $SAFE_MODE == 1 ]]; then
        export VICTORY_UNDER_WIDE=0 VICTORY_LAND_ECHO=0
        export VICTORY_PORT_GUARD=0 VICTORY_PORT_JOURNAL=0
    fi
    if [[ $RECORD_PIPELINES == 1 ]]; then
        export VICTORY_PIPELINE_BOOK=1
    fi

    # Proton's `run` sets these in setup_prefix(), which `runinprefix` skips.
    # Without them Wine loads its own builtin d3d12/dxgi, D3D12CreateDevice
    # fails with E_INVALIDARG ("no host D3D12 device") and the title renders
    # nothing. The native DLLs are already installed in the prefix.
    export WINEDLLOVERRIDES="${WINEDLLOVERRIDES:+$WINEDLLOVERRIDES;}d3d12=n;d3d12core=n;dxgi=n;d3d11=n;d3d10core=n;d3d9=n;d3d8=n"
    enable_ms_d3dcompiler

    # --- --debug: name the command behind a GPU fault -----------------------
    if [[ $DEBUG_MODE == 1 ]]; then
        export VKD3D_DEBUG="${VKD3D_DEBUG:-warn}"
        export VKD3D_CONFIG="${VKD3D_CONFIG:+$VKD3D_CONFIG,}breadcrumbs"
        export VICTORY_D3D12_DEBUG=1
        # Raise the filter unless you set one (or RUST_LOG) yourself.
        if [[ -z $VICTORY_LOG_GIVEN && -z ${RUST_LOG:-} ]]; then
            VICTORY_LOG=debug
        fi
        export VICTORY_LOG
    fi
}

build_command() {
    # runinprefix (not run): `run` hands the exe to Proton's steam.exe shim,
    # which detaches stdio into a separate Wine console. Here Proton, Wine and
    # the title share this terminal, so everything lands in the tee'd log.
    if [[ $WINE_CFG == 1 ]]; then
        CMD=("$PROTON_DIR/proton" runinprefix winecfg)
        return
    fi

    if [[ $ACTION == shaders ]]; then
        # EXTRA_ARGS are shader archives or folders; default: the title's own.
        local arg
        local -a paths=()
        for arg in "${EXTRA_ARGS[@]}"; do paths+=("$(winpath "$arg")"); done
        if (( ${#paths[@]} == 0 )); then
            [[ -f $GAME_DIR/shaders.rpf ]] || die "no shaders.rpf in $GAME_DIR; pass PATH"
            paths=("$(winpath "$GAME_DIR/shaders.rpf")")
        fi
        CMD=("$PROTON_DIR/proton" runinprefix "$VICTORY_EXE" shaders "${paths[@]}")
        return
    fi

    if [[ $ACTION == warm ]]; then
        CMD=("$PROTON_DIR/proton" runinprefix "$VICTORY_EXE" warm --used)
        if (( ${#EXTRA_ARGS[@]} )); then CMD+=("${EXTRA_ARGS[@]}"); fi
        return
    fi

    if [[ $MODE == victory ]]; then
        CMD=("$PROTON_DIR/proton" runinprefix "$VICTORY_EXE" \
             run "$(winpath "$GAME_DIR/$GAME_EXE")" --execute)
    else
        CMD=("$PROTON_DIR/proton" runinprefix \
             "$(winpath "$GAME_DIR/$GAME_EXE")")
    fi
    if (( ${#EXTRA_ARGS[@]} )); then CMD+=("${EXTRA_ARGS[@]}"); fi
}

print_plan() {
    log "Proton     : $PROTON_DIR ($(cat "$PROTON_DIR/version" 2>/dev/null || echo 'version unknown'))"
    if [[ $ACTION == warm ]]; then
        log "Game       : (not started)"
    else
        log "Game       : $GAME_DIR/$GAME_EXE"
    fi
    log "Prefix     : $PREFIX_DIR  (Wine prefix: $PREFIX_DIR/pfx)"
    log "VIctory    : $([[ $MODE == victory ]] && echo "$VICTORY_EXE" || echo 'not used (direct mode)')"
    log "Action     : $ACTION"
    log "Safe       : $([[ $SAFE_MODE == 1 ]] && echo 'on (port guard/journal, under-wide, land echo off)' || echo off)"
    log "Record     : $([[ $RECORD_PIPELINES == 1 ]] && echo 'on (VICTORY_PIPELINE_BOOK=1)' || echo off)"
    log "Debug      : $([[ $DEBUG_MODE == 1 ]] && echo "on (VKD3D_DEBUG=${VKD3D_DEBUG:-warn}, VKD3D_CONFIG=${VKD3D_CONFIG:-}, VICTORY_D3D12_DEBUG=1)" || echo 'off')"
    log "State      : $STATE_DIR"
    log "Log        : $LOG_FILE"
    printf '\033[1;34m[run]\033[0m Command    :'
    printf ' %q' "${CMD[@]}"
    printf '\n'

    if (( CHECK_ONLY || DRY_RUN )); then
        printf '[run] VIctory env:\n'
        for name in $(printf '%s\n' "${!VICTORY_SETTINGS[@]}" | sort); do
            printf '[run]   %-30s %s\n' "$name" "${!name}"
        done
        printf '[run]   %-30s %s\n' VICTORY_LOG "$VICTORY_LOG"
        printf '[run]   %-30s %s\n' VICTORY_UPSCALER "${VICTORY_UPSCALER:-(exe default)}"
        printf '[run]   %-30s %s\n' VICTORY_GAME_DIR "$VICTORY_GAME_DIR"
        printf '[run]   %-30s %s\n' VICTORY_CACHE_DIR "$VICTORY_CACHE_DIR"
        printf '[run]   %-30s %s\n' VICTORY_DATA_DIR "$VICTORY_DATA_DIR"
        printf '[run]   %-30s %s\n' VKD3D_SHADER_CACHE_PATH "$VKD3D_SHADER_CACHE_PATH"
    fi
}

check_environment() {
    if [[ ! -d $PREFIX_DIR/pfx ]]; then
        warn "no Wine prefix yet; the first launch creates $PREFIX_DIR/pfx"
    elif [[ $ACTION == run ]] && ! ms_d3dcompiler_present; then
        warn "Microsoft's d3dcompiler_47.dll is not in the prefix; CGBJ will"
        warn "fall back to Wine's builtin, which cannot compile its host shaders"
        warn "(black cinematics). Install it with:"
        warn "  WINEPREFIX=\"$PREFIX_DIR/pfx\" winetricks -q d3dcompiler_47"
    fi
    if [[ $ACTION == run && $MODE == direct && $WINE_CFG == 0 ]]; then
        warn "direct mode cannot work; see the note at the top of this script"
    fi
    if [[ $ACTION == warm ]] && ! warm_inputs_present; then
        warn "no recorded pipelines in $STATE_DIR/cache/pipelines;"
        warn "--warm has nothing to build. Run ./play.sh --record once, then"
        warn "./play.sh --warm."
    fi
    # Wine can raise thread priorities only if the hard RLIMIT_NICE allows it
    # (play-proton.sh). Without, every thread shares one niceness.
    if [[ $ACTION == run ]]; then
        local nice
        nice=$(ulimit -He)
        if [[ $nice != unlimited ]] && (( nice <= 20 )); then
            warn "thread priorities are capped (RLIMIT_NICE hard = $nice); Wine"
            warn "cannot raise the title's threads. Raise the hard limit above 20"
            warn "(limits.conf or systemd LimitNICE=), then log in again."
        fi
    fi
}

# A missing prefix is the only thing `runinprefix` cannot do itself: create it
# once with Proton's `run` verb, which installs vkd3d-proton and DXVK too.
ensure_prefix() {
    [[ -d $PREFIX_DIR/pfx ]] && return
    log "no Wine prefix in $PREFIX_DIR; creating it (one-time)"
    "$PROTON_DIR/proton" run wineboot -u || die "could not create the prefix"

    if command -v winetricks >/dev/null 2>&1; then
        log "installing Microsoft's d3dcompiler_47 with winetricks"
        if PATH="$PROTON_DIR/files/bin:$PATH" WINEPREFIX="$PREFIX_DIR/pfx" \
            winetricks -q d3dcompiler_47; then
            enable_ms_d3dcompiler
        else
            warn "winetricks could not install d3dcompiler_47"
        fi
    else
        warn "winetricks not found; install Microsoft's d3dcompiler_47:"
        warn "  WINEPREFIX=\"$PREFIX_DIR/pfx\" winetricks -q d3dcompiler_47"
    fi

    ms_d3dcompiler_present || warn "continuing with Wine's builtin d3dcompiler_47"
}

main() {
    parse_args "$@"

    if [[ $ACTION == run ]]; then
        [[ -f $GAME_DIR/$GAME_EXE ]] || die "title not found: $GAME_DIR/$GAME_EXE"
    fi
    find_proton
    prepare_prefix
    resolve_mode

    LOG_FILE="$LOG_DIR/run-$(date +%Y%m%d-%H%M%S).log"

    setup_environment
    build_command
    print_plan
    check_environment

    if (( CHECK_ONLY )); then
        log "check only; not launching"
        exit 0
    fi
    if (( DRY_RUN )); then
        log "dry run; not launching"
        exit 0
    fi
    if [[ $ACTION == warm ]] && ! warm_inputs_present; then
        exit 0
    fi

    case $ACTION in
        run)     log "launching (Ctrl-C to stop) -- log: $LOG_FILE" ;;
        shaders) log "translating shaders (no title) -- log: $LOG_FILE" ;;
        warm)    log "warming pipelines (no title) -- log: $LOG_FILE" ;;
    esac
    [[ $ACTION == run ]] && cd -- "$GAME_DIR"

    # Everything from here on goes to the terminal and the log. The last
    # `exec` replaces this shell with the title: the exit status is the
    # title's, and there is no post-run code to keep in sync.
    exec > >(tee -a "$LOG_FILE") 2>&1

    ensure_prefix
    if [[ $ACTION == run && $WINE_CFG == 0 ]]; then
        export MANGOHUD="$MANGOHUD_VALUE"
    fi
    exec "${CMD[@]}"
}

main "$@"

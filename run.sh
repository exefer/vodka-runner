#!/usr/bin/env bash
# shellcheck shell=bash
# =============================================================================
#  GTA VI (Xbox Series X|S retail, v1.0.2.1) -- Linux launcher
# =============================================================================
#
#  WHAT THIS DOES
#    Starts the retail title `game_scarlett_master.exe` on Linux with
#    Proton "Wineland" 11.0-20261124 and a Wine prefix kept in ./pfx.
#
#  WHY THERE IS A "VIctory" STEP
#    The retail exe is an Xbox GDK title. It imports console-only system
#    libraries that Wine does not provide and never will:
#
#        xmem.dll  d3d12_xs.dll  chad.dll  xg_xs.dll  xapu.dll
#        XCRDAPI.dll  AcpHal.dll  XboxBvhBuilder.dll ...
#
#    VIctory (https://github.com/Belobug/VIctory-Belobug-AMD) is the host
#    that supplies those libraries and runs the title's x86-64 code. So the
#    real command line is:
#
#        proton run victory.exe run <game exe> --execute --console series-x
#
#    and the D3D12 calls VIctory makes are translated by vkd3d-proton into
#    Vulkan. Without victory.exe this script can only run the raw exe, which
#    fails immediately with "import_dll Library xmem.dll ... not found"
#    (Wine exit status 53). That mode is kept for diagnostics only.
#
#  QUICK START
#    1. Put victory.exe in ./victory/victory.exe (or set VICTORY_EXE below).
#    2. Run:  ./run.sh
#    3. Everything is logged to ./logs/run-<date>.log
#
#    First launch after a build translates shaders and builds ~2,500
#    pipelines: the loading screen can sit still, with sound, for minutes.
#    Later launches are faster because the shader cache is reused.
#
#  NOTE ABOUT THIS MACHINE
#    The game folder is marked immutable (chattr +i) on every file and on the
#    folder itself, so nothing can be created inside it -- not ./pfx, not a
#    log. By default the prefix therefore lives in ./pfx next to *this*
#    script. To put it literally in the game folder instead:
#
#        sudo chattr -i "/home/exefer/Games/GTA6.Xbox.v1.0.2.1-CYBERLEEK"
#        PREFIX_DIR="/home/exefer/Games/GTA6.Xbox.v1.0.2.1-CYBERLEEK/pfx" ./run.sh
#
#    (Proton always creates the actual Wine prefix one level down, so a
#    PREFIX_DIR of .../pfx becomes .../pfx/pfx. See PREFIX_DIR below.)
#
#  EDITING
#    Everything you are likely to change is in the CONFIG block below.
#    Each value can also be overridden from the environment, e.g.
#
#        ENABLE_MANGOHUD=1 ./run.sh
#        VICTORY_EXE=/path/to/victory.exe ./run.sh
#
#  COMMAND LINE
#    ./run.sh                 launch
#    ./run.sh --check         validate paths and print the plan, do not launch
#    ./run.sh --dry-run       print the exact command that would be run
#    ./run.sh --winecfg       open winecfg in the prefix (driver/overrides)
#    ./run.sh --direct        run the title exe without VIctory (will fail)
#    ./run.sh --victory PATH  use a specific victory.exe
#    ./run.sh --debug         verbose GPU/loader diagnostics (see below)
#    ./run.sh -- ARGS...      pass ARGS to the title
#
#  DEBUGGING
#    Proton keeps its own log off unless PROTON_LOG=1; this script sets
#    PROTON_LOG=0 by default, so ~/steam-<appid>.log is not written. --debug
#    turns it on and also exports VKD3D_DEBUG=warn,
#    VKD3D_CONFIG=breadcrumbs and VICTORY_D3D12_DEBUG=1 (the last one needs
#    the diagnostics build: cargo xwin build --profile diag -p victory
#    --features diagnostics).
#
#    victory.exe is a Windows console program: its stdout does not reach this
#    terminal. Wine's own stderr (VKD3D_DEBUG, err:/warn: lines) does.
#    VIctory writes failures to state/data/<title id>/crashes.log and its
#    per-frame dump to state/data/<title id>/temp/.
#
# =============================================================================

set -Eeuo pipefail

# Folder this script lives in (also the default home for ./pfx and ./logs).
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# -----------------------------------------------------------------------------
# CONFIG -- edit me
# -----------------------------------------------------------------------------

# Proton build to use. Leave empty to auto-pick the newest proton-wineland-*.
PROTON_DIR="${PROTON_DIR:-$HOME/.local/share/Steam/compatibilitytools.d/proton-wineland-11.0-20261124-x86_64_v3}"

# A Steam installation (Proton uses it to find its runtime).
STEAM_DIR="${STEAM_DIR:-$HOME/.local/share/Steam}"

# The retail game folder (read-only on this machine).
GAME_DIR="${GAME_DIR:-/home/exefer/Games/GTA6.Xbox.v1.0.2.1-CYBERLEEK}"

# The title executable inside GAME_DIR.
GAME_EXE="${GAME_EXE:-game_scarlett_master.exe}"

# VIctory host executable. Empty or missing => direct mode (diagnostic only).
# Default: ./victory/victory.exe next to this script.
VICTORY_EXE="${VICTORY_EXE:-$SCRIPT_DIR/victory/victory.exe}"

# Proton "compatdata" folder. Proton puts the real Wine prefix in $PREFIX_DIR/pfx.
# Empty => $GAME_DIR/pfx if the game folder is writable, else ./pfx next to
# this script. Relative paths are resolved against the current directory.
PREFIX_DIR="${PREFIX_DIR:-}"

# Console profile passed to VIctory: "series-x" (full) or "series-s".
CONSOLE="${CONSOLE:-series-x}"

# Where VIctory keeps its shader cache and the title's saves/settings.
STATE_DIR="${STATE_DIR:-$SCRIPT_DIR/state}"

# Where this script writes its logs.
LOG_DIR="${LOG_DIR:-$SCRIPT_DIR/logs}"

# ---- Proton / Wine toggles --------------------------------------------------
# Wayland window driver (this desktop is niri/Wayland). Set 0 to use XWayland.
USE_WAYLAND="${USE_WAYLAND:-1}"

# Proton's own log (~/steam-<appid>.log). Off by default: it is verbose and
# grows quickly. --debug forces it on. Set 1 here to always keep it.
PROTON_LOG="${PROTON_LOG:-0}"

# MangoHud overlay (needs the `mangohud` package). On by default.
# MangoHud ships a Vulkan implicit layer that switches itself on when the
# MANGOHUD=1 environment variable is set; Wine/vkd3d-proton inherit it, so
# the overlay also appears over the game. Set 0 to turn it off.
ENABLE_MANGOHUD="${ENABLE_MANGOHUD:-1}"

# Extra MangoHud settings, e.g. "fps,gpu_temp,cpu_temp,position=top-left".
# Empty = use ~/.config/MangoHud/MangoHud.conf (or MangoHud's defaults).
MANGOHUD_CONFIG="${MANGOHUD_CONFIG:-}"

# Feral GameMode (needs gamemode installed).
ENABLE_GAMEMODE="${ENABLE_GAMEMODE:-0}"

# Enable DXR ray tracing in vkd3d-proton. The fork replaces the title's
# ray-traced indirect light with a constant, so this is normally not useful.
VKD3D_DXR="${VKD3D_DXR:-0}"

# Force the D3D12 feature level reported by vkd3d-proton (e.g. 12_2).
# Empty = let vkd3d-proton decide.
VKD3D_FEATURE_LEVEL_OVERRIDE="${VKD3D_FEATURE_LEVEL_OVERRIDE:-}"

# ---- VIctory toggles (see the fork's README) --------------------------------
# Ambient light standing in for the missing ray-traced indirect light
# (0.6 default; 0 = none; "off" = keep the title's own output).
VICTORY_AMBIENT="${VICTORY_AMBIENT:-0.6}"

# Run the hair strands pipelines (1 = on).
VICTORY_HAIR="${VICTORY_HAIR:-1}"

# How many indirect draws are clamped ahead of time (7 default, 0 = off).
VICTORY_HOIST_CLAMPS="${VICTORY_HOIST_CLAMPS:-7}"

# VIctory log filter, e.g. "victory_loader=trace,info".
VICTORY_LOG="${VICTORY_LOG:-info}"

# -----------------------------------------------------------------------------
# Implementation (you normally do not need to touch anything below)
# -----------------------------------------------------------------------------

MODE=auto
DRY_RUN=0
CHECK_ONLY=0
WINE_CFG=0
DEBUG_MODE=0
TITLE_ARGS=()

log()  { printf '\033[1;34m[run]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[run] WARNING:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[run] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

trap 'die "failed at line $LINENO (command: $BASH_COMMAND)"' ERR

usage() {
    awk 'NR > 1 { if ($0 ~ /^set -Eeuo pipefail/) exit; sub(/^# ?/, ""); print }' \
        "${BASH_SOURCE[0]}"
    exit 0
}

# Convert an absolute Unix path to a Windows path Wine understands (Z:\...).
winpath() {
    local p=$1
    [[ $p == /* ]] || p="$PWD/$p"
    printf 'Z:%s' "${p//\//\\}"
}

parse_args() {
    while (( $# )); do
        case $1 in
            -h|--help)     usage ;;
            --check)       CHECK_ONLY=1 ;;
            --dry-run)     DRY_RUN=1 ;;
            --winecfg)     WINE_CFG=1 ;;
            --debug)       DEBUG_MODE=1 ;;
            --direct)      MODE=direct ;;
            --victory)     shift; [[ ${1:-} ]] || die "--victory needs a path"; VICTORY_EXE=$1 ;;
            --)            shift; TITLE_ARGS+=("$@"); break ;;
            *)             TITLE_ARGS+=("$1") ;;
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
    if [[ -z $PREFIX_DIR ]]; then
        if [[ -w $GAME_DIR ]]; then
            PREFIX_DIR="$GAME_DIR/pfx"
        else
            PREFIX_DIR="$SCRIPT_DIR/pfx"
            warn "game folder is not writable (immutable); using prefix $PREFIX_DIR"
            warn "to use the game folder: sudo chattr -i \"$GAME_DIR\" and set PREFIX_DIR=$GAME_DIR/pfx"
        fi
    fi
    [[ $PREFIX_DIR == /* ]] || PREFIX_DIR="$PWD/$PREFIX_DIR"
    mkdir -p -- "$PREFIX_DIR" || die "cannot create prefix folder $PREFIX_DIR"
    mkdir -p -- "$STATE_DIR" "$LOG_DIR"
}

resolve_mode() {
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
        warn "build/copy victory.exe or set VICTORY_EXE to enable the real path."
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
    export PROTON_ENABLE_WAYLAND="$USE_WAYLAND"
    export PROTON_LOG="$PROTON_LOG"

    # vkd3d-proton (D3D12 -> Vulkan)
    if [[ $VKD3D_DXR == 1 ]]; then
        export VKD3D_CONFIG="${VKD3D_CONFIG:+$VKD3D_CONFIG,}dxr"
    fi
    if [[ -n $VKD3D_FEATURE_LEVEL_OVERRIDE ]]; then
        export VKD3D_FEATURE_LEVEL="$VKD3D_FEATURE_LEVEL_OVERRIDE"
    fi

    # --- VIctory ---
    VICTORY_GAME_DIR=$(winpath "$GAME_DIR")
    VICTORY_CACHE_DIR=$(winpath "$STATE_DIR/cache")
    VICTORY_DATA_DIR=$(winpath "$STATE_DIR/data")
    export VICTORY_GAME_DIR VICTORY_CACHE_DIR VICTORY_DATA_DIR
    export VICTORY_AMBIENT VICTORY_HAIR VICTORY_HOIST_CLAMPS VICTORY_LOG

    if [[ $ENABLE_MANGOHUD == 1 ]]; then
        if [[ -e /usr/lib/mangohud/libMangoHud.so ]] || command -v mangohud >/dev/null 2>&1; then
            export MANGOHUD=1
            if [[ -n $MANGOHUD_CONFIG ]]; then export MANGOHUD_CONFIG; fi
        else
            warn "ENABLE_MANGOHUD=1 but MangoHud is not installed; continuing without it"
            ENABLE_MANGOHUD=0
        fi
    fi

    # --- --debug: name the command behind a GPU fault -----------------------
    if [[ $DEBUG_MODE == 1 ]]; then
        export PROTON_LOG=1
        export VKD3D_DEBUG="${VKD3D_DEBUG:-warn}"
        export VKD3D_CONFIG="${VKD3D_CONFIG:+$VKD3D_CONFIG,}breadcrumbs"
        export VICTORY_D3D12_DEBUG=1
        export VICTORY_LOG="${VICTORY_LOG:-debug}"
    fi
}

build_command() {
    RUNNER=()
    if [[ $ENABLE_GAMEMODE == 1 ]] && command -v gamemoderun >/dev/null 2>&1; then
        RUNNER=(gamemoderun)
    fi

    if [[ $WINE_CFG == 1 ]]; then
        CMD=("${RUNNER[@]}" "$PROTON_DIR/proton" run winecfg)
        return
    fi

    if [[ $MODE == victory ]]; then
        CMD=("${RUNNER[@]}" "$PROTON_DIR/proton" run "$VICTORY_EXE" \
             run "$(winpath "$GAME_DIR/$GAME_EXE")" --execute --console "$CONSOLE")
        if (( ${#TITLE_ARGS[@]} )); then CMD+=(-- "${TITLE_ARGS[@]}"); fi
    else
        CMD=("${RUNNER[@]}" "$PROTON_DIR/proton" run "$GAME_EXE")
        if (( ${#TITLE_ARGS[@]} )); then CMD+=("${TITLE_ARGS[@]}"); fi
    fi
}

print_plan() {
    log "Proton     : $PROTON_DIR ($(cat "$PROTON_DIR/version" 2>/dev/null || echo 'version unknown'))"
    log "Game       : $GAME_DIR/$GAME_EXE"
    log "Prefix     : $PREFIX_DIR  (Wine prefix: $PREFIX_DIR/pfx)"
    log "VIctory    : $([[ $MODE == victory ]] && echo "$VICTORY_EXE" || echo 'not used (direct mode)')"
    log "Console    : $CONSOLE"
    log "MangoHud   : $([[ $ENABLE_MANGOHUD == 1 ]] && echo 'on' || echo 'off')"
    log "Debug      : $([[ $DEBUG_MODE == 1 ]] && echo "on (PROTON_LOG=1, VKD3D_DEBUG=${VKD3D_DEBUG:-warn}, VKD3D_CONFIG=${VKD3D_CONFIG:-}, VICTORY_D3D12_DEBUG=1)" || echo 'off')"
    log "State      : $STATE_DIR"
    log "Log        : $LOG_FILE"
    printf '[run] Command  :'
    printf ' %q' "${CMD[@]}"
    printf '\n'
}

main() {
    parse_args "$@"

    [[ -f $GAME_DIR/$GAME_EXE ]] || die "title not found: $GAME_DIR/$GAME_EXE"
    find_proton
    prepare_prefix
    resolve_mode

    mkdir -p -- "$LOG_DIR"
    LOG_FILE="$LOG_DIR/run-$(date +%Y%m%d-%H%M%S).log"

    setup_environment
    build_command
    print_plan

    if (( CHECK_ONLY )); then
        log "check only; not launching"
        exit 0
    fi
    if (( DRY_RUN )); then
        log "dry run; not launching"
        exit 0
    fi

    log "launching (Ctrl-C to stop) -- log: $LOG_FILE"
    cd -- "$GAME_DIR"

    # Mirror everything to the log while keeping the real exit status.
    exec > >(tee -a "$LOG_FILE") 2>&1
    trap - ERR
    set +e
    "${CMD[@]}"
    status=$?
    set -e
    log "exit status: $status"
    exit "$status"
}

main "$@"

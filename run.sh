#!/usr/bin/env bash
# shellcheck shell=bash
# =============================================================================
#  GTA VI (Xbox Series X|S retail, v1.0.2.1) -- Linux launcher
# =============================================================================
#
#  WHAT THIS DOES
#    Starts the retail title `game_scarlett_master.exe` on Linux with
#    Proton "Wineland" 11.0-20261124 and a Wine prefix kept in ./prefix.
#
#  WHY THERE IS A "VIctory" STEP
#    The retail exe is an Xbox GDK title. It imports console-only system
#    libraries that Wine does not provide and never will:
#
#        xmem.dll  d3d12_xs.dll  chad.dll  xg_xs.dll  xapu.dll
#        XCRDAPI.dll  AcpHal.dll  XboxBvhBuilder.dll ...
#
#    VIctory (https://git.exefer.xyz/archive/CGBJ) is the host that supplies
#    those libraries and runs the title's x86-64 code. So the real command
#    line is:
#
#        proton runinprefix victory.exe run <game exe> --console series-x --execute
#
#    and the D3D12 calls VIctory makes are translated by vkd3d-proton into
#    Vulkan. Without victory.exe this script can only run the raw exe, which
#    fails immediately with "import_dll Library xmem.dll ... not found"
#    (Wine exit status 53). That mode is kept for diagnostics only.
#
#  QUICK START
#    1. Put the CGBJ host in ./victory/victory.exe (./build-victory.sh
#       builds it; see README.md).
#    2. ./run.sh --check     validate paths, print the plan
#    3. ./run.sh             launch
#
#    First launch after a build translates shaders and builds pipelines: the
#    loading screen can sit still, with sound, for minutes. Later launches are
#    faster because state/cache is reused.
#
#  PREFIX AND STATE
#    PREFIX_DIR is Proton's "compatdata" folder. Proton always puts the real
#    Wine prefix one level down, in $PREFIX_DIR/pfx -- so this script's
#    default ./prefix contains the Wine prefix ./prefix/pfx. The game folder
#    is immutable (chattr +i), so nothing is written there.
#
#    STATE_DIR holds VIctory's shader cache and the title's saves/settings,
#    so both survive deleting the prefix.
#
#  LOGGING
#    The title is started with `proton runinprefix`, not `proton run`:
#    `run` hands the exe to Proton's steam.exe shim, which detaches stdio
#    into a separate Wine console. runinprefix keeps this terminal's stdio,
#    so Proton, Wine and victory.exe all write to the same place --
#    logs/run-<date>.log and the terminal. NO_COLOR=1 keeps the log plain.
#
#    The script `exec`s the title at the end. That replaces this shell, so
#    the exit status is the title's and there is no teardown code to keep in
#    sync with anything.
#
#  EDITING
#    Everything you are likely to change is in the CONFIG block below.
#    Each value can also be overridden from the environment, e.g.
#
#        ENABLE_MANGOHUD=0 ./run.sh
#        CONSOLE=series-x ./run.sh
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
#    --debug exports VKD3D_DEBUG=warn, VKD3D_CONFIG=breadcrumbs,
#    VICTORY_D3D12_DEBUG=1 and VICTORY_LOG=debug. The last two need the
#    diagnostics build:
#
#        cargo xwin build --profile diag -p victory --features diagnostics \
#            --target x86_64-pc-windows-msvc
#
#    Proton's own environment dump is separate: PROTON_LOG=1 ./run.sh writes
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
PROTON_DIR="${PROTON_DIR:-$HOME/.local/share/Steam/compatibilitytools.d/proton-wineland-11.0-20261124-x86_64_v3}"

# A Steam installation (Proton uses it to find its runtime).
STEAM_DIR="${STEAM_DIR:-$HOME/.local/share/Steam}"

# The retail game folder (immutable on this machine).
GAME_DIR="${GAME_DIR:-/home/exefer/Games/GTA6.Xbox.v1.0.2.1}"

# The title executable inside GAME_DIR.
GAME_EXE="${GAME_EXE:-game_scarlett_master.exe}"

# VIctory host executable. Empty or missing => direct mode (diagnostic only).
VICTORY_EXE="${VICTORY_EXE:-$SCRIPT_DIR/victory/victory.exe}"

# Proton "compatdata" folder; the Wine prefix is $PREFIX_DIR/pfx.
# Relative paths are resolved against the current directory.
PREFIX_DIR="${PREFIX_DIR:-$SCRIPT_DIR/prefix}"

# VIctory's shader cache and the title's saves/settings.
STATE_DIR="${STATE_DIR:-$SCRIPT_DIR/state}"

# One log per launch.
LOG_DIR="${LOG_DIR:-$SCRIPT_DIR/logs}"

# Console profile the title sees: "series-x" (works here) or "series-s" (what
# Play-VIctory.cmd uses). Series S presents two planes; its composer fails
# under vkd3d-proton on this machine (D3DERR_INVALIDCALL 0x8876086C) and the
# window stays black, so the default is Series X.
CONSOLE="${CONSOLE:-series-x}"

# ---- Proton / Wine toggles --------------------------------------------------
# Wayland window driver (this desktop is niri/Wayland). Set 0 to use XWayland.
USE_WAYLAND="${USE_WAYLAND:-1}"

# Proton's own verbose log (logs/steam-<appid>.log). Off by default: it is
# large and only repeats the environment. Set 1 to keep it.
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

# Enable DXR ray tracing in vkd3d-proton. CGBJ normally stands in for the
# title's ray-traced indirect light, so this is off.
VKD3D_DXR="${VKD3D_DXR:-0}"

# Force the D3D12 feature level reported by vkd3d-proton (e.g. 12_2).
# Empty = let vkd3d-proton decide.
VKD3D_FEATURE_LEVEL_OVERRIDE="${VKD3D_FEATURE_LEVEL_OVERRIDE:-}"

# ---- VIctory settings (CGBJ "pareto residency" profile) ---------------------
# These are the values from Play-VIctory.cmd in the CGBJ checkout, so a Linux
# run asks for the same thing as the Windows launcher. They are exported only
# when you have not already set the same variable in the environment.
#
# Every switch is described where CGBJ reads it; the important ones:
#   VICTORY_AMBIENT_AIR / VICTORY_AMBIENT   stand-in indirect light (1.5 / 0.8)
#   VICTORY_THIN / VICTORY_JOIN_PARTS       list calls off the title's threads
#   VICTORY_RELAY / VICTORY_RELAY_COPY      write results back beside the guards
#   VICTORY_CARD_STEPS / VICTORY_UPLOAD_AHEAD  GPU-side fills and uploads
#   VICTORY_LEVELS_ON_DEMAND                mip levels as the title asks for them
#   VICTORY_TEXTURE_GUARD                   0 = hash textures at every check (no write guard)
#   VICTORY_PORT_CONSTANTS / VICTORY_PORT_CBV  constants, and constant buffers read in place
declare -A VICTORY_SETTINGS=(
    [VICTORY_AMBIENT_AIR]=1.5
    [VICTORY_AMBIENT]=0.8
    [VICTORY_TEXTURE_NO_WAIT]=1
    [VICTORY_RELAY]=2
    [VICTORY_WIDE_BACK]=1
    [VICTORY_CARD_REHASH_RUNS]=1
    [VICTORY_JOIN_COPIES]=1
    [VICTORY_INDIRECT_WINDOW]=1
    [VICTORY_RELAY_COPY]=1
    [VICTORY_CARD_STEPS]=2
    [VICTORY_INDIRECT_BATCH]=2
    [VICTORY_MAP_THREADS]=1
    [VICTORY_CARD_AWAKE]=1
    [VICTORY_SHOW_AFTER]=1
    [VICTORY_TEXTURE_GUARD]=0
    [VICTORY_THIN]=0
    [VICTORY_JOIN_PARTS]=0
    [VICTORY_PORT_GUARD]=1
    [VICTORY_PORT_JOURNAL]=1
    [VICTORY_PORT_CONSTANTS]=0
    [VICTORY_PORT_CBV]=0
    [VICTORY_LIBRARY_STORE_LATER]=1
    [VICTORY_PIPELINE_WAIT_MS]=0
    [VICTORY_UPLOAD_AHEAD]=1
    [VICTORY_LEVELS_ON_DEMAND]=1
    [VICTORY_CARD_BUFFERS_MIN_KB]=64
)

# VIctory log filter. CGBJ falls back to RUST_LOG when this is unset; a plain
# release build logs info and above whatever the filter asks for.
VICTORY_LOG_GIVEN=${VICTORY_LOG+1}
VICTORY_LOG="${VICTORY_LOG:-${RUST_LOG:-warn}}"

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

# Microsoft's d3dcompiler_47.dll (about 4 MB) is what CGBJ compiles the
# title's host shaders with. Wine's own builtin is about 390 KB; it lacks
# shader model 6 support, so forcing it produces black cinematics.
ms_d3dcompiler_present() {
    local dll=$PREFIX_DIR/pfx/drive_c/windows/system32/d3dcompiler_47.dll
    [[ -f $dll ]] && (( $(stat -c %s "$dll") > 1000000 ))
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
    [[ $PREFIX_DIR == /* ]] || PREFIX_DIR="$PWD/$PREFIX_DIR"
    [[ $STATE_DIR == /* ]]  || STATE_DIR="$PWD/$STATE_DIR"
    [[ $LOG_DIR == /* ]]    || LOG_DIR="$PWD/$LOG_DIR"
    mkdir -p -- "$PREFIX_DIR" "$STATE_DIR" "$LOG_DIR" \
        || die "cannot create $PREFIX_DIR, $STATE_DIR or $LOG_DIR"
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
    export PROTON_LOG_DIR="$LOG_DIR"   # keep steam-<appid>.log in ./logs
    export NO_COLOR=1                  # plain text in the captured log

    # vkd3d-proton (D3D12 -> Vulkan)
    if [[ $VKD3D_DXR == 1 ]]; then
        export VKD3D_CONFIG="${VKD3D_CONFIG:+$VKD3D_CONFIG,}dxr"
    fi
    if [[ -n $VKD3D_FEATURE_LEVEL_OVERRIDE ]]; then
        export VKD3D_FEATURE_LEVEL="$VKD3D_FEATURE_LEVEL_OVERRIDE"
    fi

    # --- VIctory: Windows paths, then the pareto profile ---
    VICTORY_GAME_DIR=$(winpath "$GAME_DIR")
    VICTORY_CACHE_DIR=$(winpath "$STATE_DIR/cache")
    VICTORY_DATA_DIR=$(winpath "$STATE_DIR/data")
    export VICTORY_GAME_DIR VICTORY_CACHE_DIR VICTORY_DATA_DIR VICTORY_LOG

    local name value
    for name in "${!VICTORY_SETTINGS[@]}"; do
        value=${!name-}
        export "$name=${value:-${VICTORY_SETTINGS[$name]}}"
    done

    # Proton's `run` sets these in setup_prefix(), which `runinprefix` skips.
    # Without them Wine loads its own builtin d3d12/dxgi, D3D12CreateDevice
    # fails with E_INVALIDARG ("no host D3D12 device") and the title renders
    # nothing. The native DLLs are already installed in the prefix.
    export WINEDLLOVERRIDES="${WINEDLLOVERRIDES:+$WINEDLLOVERRIDES;}d3d12=n;d3d12core=n;dxgi=n;d3d11=n;d3d10core=n;d3d9=n;d3d8=n"

    # Use Microsoft's d3dcompiler_47 when it is there; otherwise stay with
    # Wine's builtin rather than failing to load a native DLL that is absent.
    if ms_d3dcompiler_present; then
        export WINEDLLOVERRIDES="$WINEDLLOVERRIDES;d3dcompiler_47=n"
    fi

    # --- MangoHud ---
    if [[ $ENABLE_MANGOHUD == 1 ]]; then
        if command -v mangohud >/dev/null 2>&1 \
            || [[ -e /usr/lib/mangohud/libMangoHud.so ]] \
            || compgen -G '/usr/share/vulkan/implicit_layer.d/MangoHud*.json' >/dev/null; then
            export MANGOHUD=1
            if [[ -n $MANGOHUD_CONFIG ]]; then export MANGOHUD_CONFIG; fi
        else
            warn "ENABLE_MANGOHUD=1 but MangoHud is not installed; continuing without it"
            ENABLE_MANGOHUD=0
        fi
    fi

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
    RUNNER=()
    if [[ $ENABLE_GAMEMODE == 1 ]] && command -v gamemoderun >/dev/null 2>&1; then
        RUNNER=(gamemoderun)
    fi

    # runinprefix (not run): `run` hands the exe to Proton's steam.exe shim,
    # which detaches stdio into a separate Wine console. Here Proton, Wine and
    # the title share this terminal, so everything lands in the tee'd log.
    if [[ $WINE_CFG == 1 ]]; then
        CMD=("${RUNNER[@]}" "$PROTON_DIR/proton" runinprefix winecfg)
        return
    fi

    if [[ $MODE == victory ]]; then
        CMD=("${RUNNER[@]}" "$PROTON_DIR/proton" runinprefix "$VICTORY_EXE" \
             run "$(winpath "$GAME_DIR/$GAME_EXE")" --console "$CONSOLE" --execute)
        if (( ${#TITLE_ARGS[@]} )); then CMD+=(-- "${TITLE_ARGS[@]}"); fi
    else
        CMD=("${RUNNER[@]}" "$PROTON_DIR/proton" runinprefix \
             "$(winpath "$GAME_DIR/$GAME_EXE")")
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
    log "Debug      : $([[ $DEBUG_MODE == 1 ]] && echo "on (VKD3D_DEBUG=${VKD3D_DEBUG:-warn}, VKD3D_CONFIG=${VKD3D_CONFIG:-}, VICTORY_D3D12_DEBUG=1)" || echo 'off')"
    log "State      : $STATE_DIR"
    log "Log        : $LOG_FILE"
    printf '[run] Command  :'
    printf ' %q' "${CMD[@]}"
    printf '\n'

    if (( CHECK_ONLY || DRY_RUN )); then
        printf '[run] VIctory env:\n'
        for name in $(printf '%s\n' "${!VICTORY_SETTINGS[@]}" | sort); do
            printf '[run]   %-30s %s\n' "$name" "${!name}"
        done
        printf '[run]   %-30s %s\n' VICTORY_LOG "$VICTORY_LOG"
        printf '[run]   %-30s %s\n' VICTORY_GAME_DIR "$VICTORY_GAME_DIR"
        printf '[run]   %-30s %s\n' VICTORY_CACHE_DIR "$VICTORY_CACHE_DIR"
        printf '[run]   %-30s %s\n' VICTORY_DATA_DIR "$VICTORY_DATA_DIR"
    fi
}

check_environment() {
    if [[ ! -d $PREFIX_DIR/pfx ]]; then
        warn "no Wine prefix yet; the first launch creates $PREFIX_DIR/pfx"
    elif ! ms_d3dcompiler_present; then
        warn "Microsoft's d3dcompiler_47.dll is not in the prefix; CGBJ will"
        warn "fall back to Wine's builtin, which cannot compile its host shaders"
        warn "(black cinematics). Install it with:"
        warn "  WINEPREFIX=\"$PREFIX_DIR/pfx\" winetricks -q d3dcompiler_47"
    fi
    if [[ $USE_WAYLAND == 1 && -z ${WAYLAND_DISPLAY:-} ]]; then
        warn "USE_WAYLAND=1 but WAYLAND_DISPLAY is unset; is this a Wayland session?"
    fi
    if [[ $MODE == direct && $WINE_CFG == 0 ]]; then
        warn "direct mode cannot work; see the note at the top of this script"
    fi
}

# A missing prefix is the only thing `runinprefix` cannot do itself: create
# it once with Proton's `run` verb, which installs vkd3d-proton and DXVK too.
ensure_prefix() {
    [[ -d $PREFIX_DIR/pfx ]] && return
    log "no Wine prefix in $PREFIX_DIR; creating it (one-time)"
    "$PROTON_DIR/proton" run wineboot -u || die "could not create the prefix"
    if ! ms_d3dcompiler_present; then
        warn "the new prefix has Wine's builtin d3dcompiler_47; install Microsoft's:"
        warn "  WINEPREFIX=\"$PREFIX_DIR/pfx\" winetricks -q d3dcompiler_47"
    fi
}

main() {
    parse_args "$@"

    [[ -f $GAME_DIR/$GAME_EXE ]] || die "title not found: $GAME_DIR/$GAME_EXE"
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

    log "launching (Ctrl-C to stop) -- log: $LOG_FILE"
    cd -- "$GAME_DIR"

    # Everything from here on goes to the terminal and the log. The last
    # `exec` replaces this shell with the title: the exit status is the
    # title's, and there is no post-run code to keep in sync.
    exec > >(tee -a "$LOG_FILE") 2>&1

    ensure_prefix
    exec "${CMD[@]}"
}

main "$@"

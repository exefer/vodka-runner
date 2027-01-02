#!/usr/bin/env bash
# tequila-runner: run GTA VI (Xbox Series X|S retail) on Linux.
#
# Downloads a pinned Tequila release (prebuilt tequila.exe) and
# runs it under Proton with a Wine prefix in ./prefix. Tequila 2.0 is Native
# only: it builds a PC program from your game files and runs it; vkd3d-proton
# translates D3D12 to Vulkan.
#
#   ./run.sh              interactive menu
#   ./run.sh --play       launch
#   ./run.sh --check      validate paths and print the plan
#   ./run.sh --prebuild-cache fill the Fast-Stream Cache
#   ./run.sh --help       every option
#
# Values below CONFIG can be overridden from the environment.

set -Eeuo pipefail

SCRIPT_DIR=${BASH_SOURCE[0]%/*}
if [[ $SCRIPT_DIR == "${BASH_SOURCE[0]}" ]]; then
    SCRIPT_DIR=.
elif [[ -z $SCRIPT_DIR ]]; then
    SCRIPT_DIR=/
fi
SCRIPT_DIR=$(cd -- "$SCRIPT_DIR" && pwd)

TEQUILA_VERSION="${TEQUILA_VERSION:-2.0.1}"
TEQUILA_REPO="${TEQUILA_REPO:-recompdev/tequila}"
TEQUILA_ARCHIVE='tequila-win64.zip'
TEQUILA_DIR="${TEQUILA_DIR:-$SCRIPT_DIR/tequila}"

PROTON_DIR="${PROTON_DIR:-}"
STEAM_DIR="${STEAM_DIR:-$HOME/.steam/root}"

GAME_NAME="${GAME_NAME:-GTA6.Xbox.v1.0.2.1}"
GAME_DIR="${GAME_DIR:-}"
if [[ -z $GAME_DIR ]]; then
    GAME_DIR=${SCRIPT_DIR%/*}/$GAME_NAME
    [[ -d $GAME_DIR ]] || GAME_DIR=$HOME/Games/$GAME_NAME
fi
GAME_EXE="${GAME_EXE:-game_scarlett_master.exe}"
CONSOLE="${CONSOLE:-series-x}"
FAST_CACHE="${FAST_CACHE:-off}"

PREFIX_DIR="${PREFIX_DIR:-$SCRIPT_DIR/prefix}"
STATE_DIR="${STATE_DIR:-$SCRIPT_DIR/state}"
LOG_DIR="${LOG_DIR:-$SCRIPT_DIR/logs}"

MODE=play
DEBUG=0
INTERACTIVE=0
TUI_ACTIVE=0
TUI_SEL=0
CLEANUP=
CMD=()
LOG_FILE=
EXTRA_ARGS=()

log() {
    local tag='[tequila]'
    if [[ -t 1 ]]; then tag=$'\033[1;34m[tequila]\033[0m'; fi
    printf '%s %s\n' "$tag" "$*"
}
warn() {
    local tag='[tequila] warning:'
    if [[ -t 2 ]]; then tag=$'\033[1;33m[tequila] warning:\033[0m'; fi
    printf '%s %s\n' "$tag" "$*" >&2
}
die() {
    local tag='[tequila] error:'
    if [[ -t 2 ]]; then tag=$'\033[1;31m[tequila] error:\033[0m'; fi
    printf '%s %s\n' "$tag" "$*" >&2
    exit 1
}

# Keep log files plain even when the terminal output is colored.
strip_ansi() {
    local esc=$'\033' bel=$'\007'
    LC_ALL=C sed -u -E \
        -e "s#${esc}\\[[0-9:;<=>?]*[ -/]*[@-~]##g" \
        -e "s#${esc}\\][^${bel}${esc}]*(${bel}|${esc}\\\\)##g" \
        -e "s#${esc}[@-Z\\\\-_]##g"
}

on_exit() {
    if (( TUI_ACTIVE )) && [[ -t 1 ]]; then
        printf '\033[?25h'
        tput rmcup 2>/dev/null || true
    fi
    [[ -z $CLEANUP ]] || rm -rf -- "$CLEANUP"
}
trap on_exit EXIT
trap 'die "failed at line $LINENO (command: $BASH_COMMAND)"' ERR

usage() {
    cat <<'EOF'
Usage: ./run.sh [OPTION]... [GAME_DIR_OR_EXE] [-- TEQUILA_ARGS...]

  (no options)           interactive menu in a terminal
  --play                 launch the title (default outside the menu)
  --check                validate paths and print the plan
  --dry-run              print the command without starting anything
  --prepare              precompile Native shaders and pipelines
  --prebuild-cache       fill the Fast-Stream Cache without starting the game
  --config               print Tequila's data and cache paths
  --winecfg              open the prefix's Wine settings
  --update               download the pinned Tequila release again
  --shortcut             install a desktop entry and the game icon
  --log                  show the newest launch log
  --console PROFILE      series-x (default) or series-s
  --debug                VKD3D diagnostics (warn + breadcrumbs)
  -- ARGS...             pass ARGS to tequila.exe

Environment: TEQUILA_VERSION, TEQUILA_DIR, PROTON_DIR, STEAM_DIR, GAME_NAME,
GAME_DIR, GAME_EXE, CONSOLE, FAST_CACHE, PREFIX_DIR, STATE_DIR, LOG_DIR,
VKD3D_CONFIG.
See README.md for details.
EOF
    exit 0
}

abs_path() {
    if [[ $1 == /* ]]; then printf '%s\n' "$1"; else printf '%s\n' "$PWD/$1"; fi
}

winpath() {
    printf 'Z:%s\n' "${1//\//\\}"
}

set_game() {
    local path=$1 dir
    if [[ -d $path ]]; then
        GAME_DIR=${ abs_path "$path"; }
        if [[ ! -f $GAME_DIR/$GAME_EXE && -f $GAME_DIR/game/$GAME_EXE ]]; then
            GAME_DIR=$GAME_DIR/game
        fi
    elif [[ -f $path ]]; then
        dir=${path%/*}
        if [[ $dir == "$path" ]]; then
            dir=.
        elif [[ -z $dir ]]; then
            dir=/
        fi
        GAME_DIR=$(cd -- "$dir" && pwd)
        GAME_EXE=${path##*/}
    else
        die "no such game file or folder: $path"
    fi
    [[ -f $GAME_DIR/$GAME_EXE ]] || die "no $GAME_EXE in $GAME_DIR"
}

parse_args() {
    local positional=
    while (( $# )); do
        case $1 in
            -h|--help)    usage ;;
            --play)       MODE=play ;;
            --check)      MODE=check ;;
            --dry-run)    MODE=dry-run ;;
            --prepare)    MODE=prepare ;;
            --prebuild-cache) MODE=prebuild-cache ;;
            --config)     MODE=config ;;
            --winecfg)    MODE=winecfg ;;
            --update)     MODE=update ;;
            --shortcut)   MODE=shortcut ;;
            --log)        MODE=log ;;
            --debug)      DEBUG=1 ;;
            --console)
                shift
                [[ ${1:-} =~ ^series-[xs]$ ]] ||
                    die "--console needs series-x or series-s"
                CONSOLE=$1 ;;
            --)
                shift
                EXTRA_ARGS=("$@")
                break ;;
            -*)           die "unknown option: $1 (see --help)" ;;
            *)
                [[ -z $positional ]] || die "pass one game path"
                positional=$1 ;;
        esac
        shift
    done
    [[ -z $positional ]] || set_game "$positional"
}

normalize_paths() {
    local key
    for key in TEQUILA_DIR PREFIX_DIR STATE_DIR LOG_DIR GAME_DIR STEAM_DIR; do
        local -n path=$key
        path=${ abs_path "$path"; }
    done
    [[ -z $PROTON_DIR ]] || PROTON_DIR=${ abs_path "$PROTON_DIR"; }
}

find_proton() {
    if [[ -z $PROTON_DIR ]]; then
        PROTON_DIR=${ find "$STEAM_DIR/compatibilitytools.d" -maxdepth 1 \
            -type d -name 'proton-wineland-*' 2>/dev/null | sort -V | tail -n 1; }
        [[ -n $PROTON_DIR ]] ||
            die "no proton-wineland-* in $STEAM_DIR/compatibilitytools.d; set PROTON_DIR"
    fi
    [[ -x $PROTON_DIR/proton ]] || die "no executable proton in $PROTON_DIR"
}

native_compiler() {
    local dll=$PREFIX_DIR/pfx/drive_c/windows/system32/d3dcompiler_47.dll size
    [[ -f $dll ]] || return 1
    size=${ stat -c %s -- "$dll"; }
    (( size > 1000000 ))
}

tequila_complete() {
    local dir=$1 need
    for need in tequila.exe \
        native/dstorage.dll native/dstoragecore.dll \
        native/tequila-modhost.dll native/tequila_native.dll \
        native/tequila-native.exe native/D3D12/D3D12Core.dll; do
        [[ -f $dir/$need ]] || return 1
    done
}

tequila_installed() {
    local version=
    tequila_complete "$TEQUILA_DIR" || return 1
    [[ -f $TEQUILA_DIR/.version ]] && version=$(<"$TEQUILA_DIR/.version")
    [[ $version == "$TEQUILA_VERSION" ]]
}

preserve_user_files() {
    local old=$1 new=$2 entry name dest
    for entry in "$old"/* "$old"/.[!.]* "$old"/..?*; do
        [[ -e $entry || -L $entry ]] || continue
        name=${entry##*/}
        case $name in
            .version|tequila.exe|tequila-launcher.exe|LICENSE|ATTRIBUTION.md|README.md|CHANGELOG.md|licenses|scripts|shader-replace|benchmark|tools)
                continue ;;
        esac
        dest=$new/$name
        if [[ -d $entry && ! -L $entry ]]; then
            if [[ -d $dest && ! -L $dest ]]; then
                cp -a -n -- "$entry/." "$dest/" ||
                    die "could not preserve $entry"
            elif [[ ! -e $dest && ! -L $dest ]]; then
                cp -a -- "$entry" "$new/" ||
                    die "could not preserve $entry"
            fi
        elif [[ ! -e $dest && ! -L $dest ]]; then
            cp -a -- "$entry" "$new/" ||
                die "could not preserve $entry"
        fi
    done
}

download_tequila() {
    local base tmp expected actual old line name
    base="https://github.com/$TEQUILA_REPO/releases/download/v$TEQUILA_VERSION"
    for tool in curl unzip sha256sum; do
        command -v "$tool" >/dev/null || die "$tool is required to download Tequila"
    done

    tmp=${ mktemp -d -- "$SCRIPT_DIR/.tequila-download.XXXXXX"; }
    CLEANUP=$tmp
    log "downloading Tequila $TEQUILA_VERSION"
    curl -q --proto '=https' --proto-redir '=https' -fsSL --retry 2 \
        -o "$tmp/$TEQUILA_ARCHIVE" "$base/$TEQUILA_ARCHIVE" ||
        die "could not download $base/$TEQUILA_ARCHIVE"
    curl -q --proto '=https' --proto-redir '=https' -fsSL --retry 2 \
        -o "$tmp/SHA256SUMS.txt" "$base/SHA256SUMS.txt" ||
        die "could not download $base/SHA256SUMS.txt"

    while IFS= read -r line || [[ -n $line ]]; do
        line=${line%$'\r'}
        read -r hash name <<< "$line"
        if [[ $name == "$TEQUILA_ARCHIVE" ]]; then
            expected=$hash
            break
        fi
    done < "$tmp/SHA256SUMS.txt"
    [[ -n $expected ]] || die "SHA256SUMS.txt has no entry for $TEQUILA_ARCHIVE"
    actual=${ sha256sum "$tmp/$TEQUILA_ARCHIVE"; }
    actual=${actual%% *}
    [[ $actual == "$expected" ]] || die "checksum mismatch for $TEQUILA_ARCHIVE"

    unzip -q "$tmp/$TEQUILA_ARCHIVE" -d "$tmp/tequila" ||
        die "could not extract $TEQUILA_ARCHIVE"
    tequila_complete "$tmp/tequila" ||
        die "the archive does not contain a complete Tequila folder"

    if [[ -e $TEQUILA_DIR ]]; then
        if [[ -e $TEQUILA_DIR/mods || -L $TEQUILA_DIR/mods ]]; then
            log "preserving mods and local files from the previous install"
        fi
        preserve_user_files "$TEQUILA_DIR" "$tmp/tequila"
        old="$TEQUILA_DIR.old.$$"
        mv -- "$TEQUILA_DIR" "$old"
    fi
    mv -- "$tmp/tequila" "$TEQUILA_DIR"
    printf '%s\n' "$TEQUILA_VERSION" > "$TEQUILA_DIR/.version"
    [[ -z ${old:-} ]] || rm -rf -- "$old"
    rm -rf -- "$tmp"
    CLEANUP=
    log "Tequila $TEQUILA_VERSION installed in $TEQUILA_DIR"
}

ensure_tequila() {
    if tequila_installed; then
        return
    fi
    if [[ -f $TEQUILA_DIR/tequila.exe ]]; then
        warn "installed Tequila is not $TEQUILA_VERSION; updating"
    fi
    download_tequila
}

prepare_dirs() {
    mkdir -p -- "$PREFIX_DIR" "$STATE_DIR/data" "$LOG_DIR"
}

setup_env() {
    export STEAM_COMPAT_CLIENT_INSTALL_PATH="$STEAM_DIR"
    export STEAM_COMPAT_DATA_PATH="$PREFIX_DIR"
    export STEAM_COMPAT_TOOL_PATHS="$PROTON_DIR"
    export STEAM_COMPAT_APP_ID=0 SteamAppId=0 SteamGameId=0
    export PROTON_LOG_DIR="$LOG_DIR"
    # Native Steam mode bypasses the steam.exe helper so Tequila keeps this
    # terminal's stdio and exit code.
    export PROTON_NATIVE_STEAM=1

    LARP_GAME_DIR=${ winpath "$GAME_DIR"; }
    LARP_DATA_DIR=${ winpath "$STATE_DIR/data"; }
    LARP_CACHE_DIR=${ winpath "$STATE_DIR/cache"; }
    export LARP_GAME_DIR LARP_DATA_DIR LARP_CACHE_DIR
    export LARP_OWNED="${LARP_OWNED:-9PN4LLBR8RCH,9PLVSSH8849X}"
    export VKD3D_CONFIG="${VKD3D_CONFIG:-pipeline_library_app_cache}"

    [[ $FAST_CACHE =~ ^(off|full|[1-9][0-9]*)$ ]] ||
        die "FAST_CACHE must be off, full or a size in GiB"
    if [[ $FAST_CACHE == off ]]; then
        export LARP_PC_GDEFLATE_CACHE=0
    else
        export LARP_PC_GDEFLATE_CACHE=1 LARP_PC_GDEFLATE_ENCODE=1
        export LARP_PC_GDEFLATE_GB=$FAST_CACHE
    fi

    export WINEDLLOVERRIDES="${WINEDLLOVERRIDES:+$WINEDLLOVERRIDES;}d3d12=n;d3d12core=n;dxgi=n"
    native_compiler && WINEDLLOVERRIDES+=";d3dcompiler_47=n"

    if (( DEBUG )); then
        export VKD3D_DEBUG="${VKD3D_DEBUG:-warn}"
        VKD3D_CONFIG+=",breadcrumbs"
    fi

    # Optional runtime folders and files: accept Linux paths, hand Tequila
    # Windows paths. Values already in Windows form pass through.
    export LARP_DLSS_PATH="${LARP_DLSS_PATH:-${XDG_DATA_HOME:-$HOME/.local/share}/proton/components/dlss/310.9.16}"
    export LARP_FSR_PATH="${LARP_FSR_PATH:-C:\windows\system32\umu\OptiScaler}"
    export LARP_STREAMLINE_DIR="${LARP_STREAMLINE_DIR:-C:\windows\system32\umu\OptiScaler\streamline}"
    export LARP_XESS_PATH="${LARP_XESS_PATH:-C:\windows\system32\umu\OptiScaler}"
    local key
    for key in LARP_FSR_PATH LARP_DLSS_PATH LARP_DLSS_INT8_DIR \
        LARP_STREAMLINE_DIR LARP_XESS_PATH LARP_SDL_PATH LARP_MODS_DIR \
        LARP_MNK_BINDINGS LARP_MFG_UNLOCKER LARP_LOG_FILE \
        LARP_PC_GDEFLATE_DIR; do
        local -n value=$key
        [[ -n ${value:-} ]] || continue
        case $value in
            [A-Za-z]:[\\/]*|\\\\*) continue ;;
            /*) value=${ winpath "$value"; }; export "${key?}" ;;
            *) die "$key needs an absolute Linux or Windows path" ;;
        esac
    done
}

build_cmd() {
    local run_mode=$MODE
    local tequila=$TEQUILA_DIR/tequila.exe
    [[ $run_mode == check || $run_mode == dry-run ]] && run_mode=play

    case $run_mode in
        play)
            CMD=("$PROTON_DIR/proton" run "$tequila" \
                run "${ winpath "$GAME_DIR/$GAME_EXE"; }" --execute)
            [[ -z $CONSOLE ]] || CMD+=(--console "$CONSOLE")
            CMD+=("${EXTRA_ARGS[@]}") ;;
        prepare)
            CMD=("$PROTON_DIR/proton" run "$tequila" \
                prepare-shaders "${ winpath "$GAME_DIR"; }")
            CMD+=("${EXTRA_ARGS[@]}") ;;
        prebuild-cache)
            CMD=("$PROTON_DIR/proton" run "$tequila" \
                prebuild-fast-stream "${ winpath "$GAME_DIR"; }")
            CMD+=("${EXTRA_ARGS[@]}") ;;
        config)
            CMD=("$PROTON_DIR/proton" run "$tequila" config) ;;
        winecfg)
            CMD=("$PROTON_DIR/proton" run winecfg) ;;
    esac
}

print_plan() {
    local version=
    [[ -f $PROTON_DIR/version ]] && version=" ($(<"$PROTON_DIR/version"))"
    log "Tequila    $TEQUILA_VERSION  ($TEQUILA_DIR)"
    log "Proton     $PROTON_DIR$version"
    log "Game       $GAME_DIR/$GAME_EXE"
    log "Prefix     $PREFIX_DIR  (Wine prefix: $PREFIX_DIR/pfx)"
    log "State      $STATE_DIR"
    log "Log        $LOG_FILE"
    [[ $MODE == play || $MODE == dry-run ]] && log "Console    $CONSOLE"
    log "Fast cache $FAST_CACHE"
    local tag='[tequila]'
    if [[ -t 1 ]]; then tag=$'\033[1;34m[tequila]\033[0m'; fi
    printf '%s Command   ' "$tag"
    printf ' %q' "${CMD[@]}"
    printf '\n'
}

check_env() {
    if [[ ! -d $PREFIX_DIR/pfx ]]; then
        warn "no Wine prefix yet; it is created on the first run"
    elif ! wine_links_ok; then
        warn "the prefix points at a different Proton build; it is refreshed on the next run"
    elif ! native_compiler; then
        warn "Microsoft's d3dcompiler_47.dll is not in the prefix"
        warn "  WINEPREFIX=\"$PREFIX_DIR/pfx\" winetricks -q d3dcompiler_47"
    fi
    if ! tequila_installed && [[ $MODE != winecfg ]]; then
        warn "Tequila $TEQUILA_VERSION is not installed; run ./run.sh --update"
    fi
    if [[ $MODE == play || $MODE == prepare || $MODE == prebuild-cache ]]; then
        [[ -f $GAME_DIR/$GAME_EXE ]] || die "title not found: $GAME_DIR/$GAME_EXE"
    elif [[ ! -f $GAME_DIR/$GAME_EXE ]]; then
        warn "title not found: $GAME_DIR/$GAME_EXE (set GAME_DIR or pass a path)"
    fi
    if [[ $MODE == check ]]; then
        local nice
        nice=${ ulimit -He; }
        if [[ $nice != unlimited ]] && (( nice <= 20 )); then
            warn "thread priorities are capped (RLIMIT_NICE hard = $nice)"
        fi
    fi
}

wine_links_ok() {
    local dir=$PREFIX_DIR/pfx/drive_c/windows/system32
    [[ -d $dir ]] &&
        [[ -z ${ find "$dir" -maxdepth 1 -xtype l -print -quit 2>/dev/null; } ]]
}

ensure_prefix() {
    # `proton run` refreshes the prefix on every launch. Create it up front on
    # the first run so winetricks can install the native compiler before Tequila.
    if [[ ! -d $PREFIX_DIR/pfx ]]; then
        log "creating the Wine prefix (one time)"
        "$PROTON_DIR/proton" run wineboot -u ||
            die "could not create $PREFIX_DIR/pfx"
    fi

    native_compiler && return
    if command -v winetricks >/dev/null 2>&1; then
        log "installing Microsoft's d3dcompiler_47"
        if ! PATH="$PROTON_DIR/files/bin:$PATH" WINEPREFIX="$PREFIX_DIR/pfx" \
            winetricks -q d3dcompiler_47; then
            warn "winetricks could not install d3dcompiler_47"
        fi
    else
        warn "winetricks not found; install Microsoft's d3dcompiler_47 later:"
        warn "  WINEPREFIX=\"$PREFIX_DIR/pfx\" winetricks -q d3dcompiler_47"
    fi
}

run_action() {
    find_proton
    prepare_dirs
    case $MODE in
        prebuild-cache)
            [[ $FAST_CACHE != off ]] ||
                die "set FAST_CACHE=full or a size in GiB to pre-build the cache"
            ensure_tequila ;;
        play|prepare|config) ensure_tequila ;;
    esac

    local stamp
    printf -v stamp '%(%Y-%m-%d_%H-%M-%S)T' -1
    LOG_FILE=$LOG_DIR/$stamp.log
    setup_env
    build_cmd
    print_plan
    check_env

    if [[ $MODE == check || $MODE == dry-run ]]; then
        if [[ $MODE == check ]]; then
            log "check only; not launching"
        else
            log "dry run; not launching"
        fi
        return 0
    fi

    ensure_prefix

    # Stable path for tail -F and the menu; relative so the repo can move.
    ln -sfn -- "${LOG_FILE##*/}" "$LOG_DIR/latest.log" ||
        warn "could not update $LOG_DIR/latest.log"

    case $MODE in
        play)      log "launching (Ctrl-C to stop) -- log: $LOG_FILE" ;;
        prepare)   log "preparing Native shaders and pipelines -- log: $LOG_FILE" ;;
        prebuild-cache)  log "pre-building the Fast-Stream Cache (Ctrl-C to stop) -- log: $LOG_FILE" ;;
        config)    log "Tequila config -- log: $LOG_FILE" ;;
        winecfg)   log "winecfg -- log: $LOG_FILE" ;;
    esac

    if (( INTERACTIVE )); then
        # Keep colors on the terminal, but strip them from the log copy.
        exec 3>&1
        "${CMD[@]}" 2>&1 | tee /dev/fd/3 | strip_ansi >> "$LOG_FILE"
        local status=${PIPESTATUS[0]}
        exec 3>&-
        return "$status"
    fi

    # The title keeps this terminal's stdio, so the tee'd log has everything.
    if [[ -t 1 ]]; then
        exec 3>&1
        exec > >(tee /dev/fd/3 | strip_ansi >> "$LOG_FILE") 2>&1
        exec 3>&-
    else
        exec > >(strip_ansi | tee -a "$LOG_FILE") 2>&1
    fi
    exec "${CMD[@]}"
}

show_log() {
    local file=$LOG_DIR/latest.log candidate
    if [[ ! -f $file ]]; then
        file=
        for candidate in "$LOG_DIR"/*.log; do
            [[ -f $candidate ]] || continue
            if [[ -z $file || $candidate -nt $file ]]; then
                file=$candidate
            fi
        done
    fi
    if [[ -z $file ]]; then
        warn "no logs in $LOG_DIR yet"
        return 1
    fi
    log "$file"
    if [[ -t 1 ]] && command -v less >/dev/null 2>&1; then
        less -R "$file"
    elif [[ -t 1 ]]; then
        cat -- "$file"
    else
        strip_ansi < "$file"
    fi
}

install_shortcut() {
    local apps=${XDG_DATA_HOME:-$HOME/.local/share}/applications
    local icons=${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor
    local entry=$apps/tequila-runner.desktop
    local icon=$GAME_DIR/xbs_logo_480.png
    local icon_name=tequila-runner
    local size

    if [[ ! -f $icon ]]; then
        icon=${ find "$GAME_DIR" -maxdepth 1 -type f -name 'xbs_logo_*.png' \
            -printf '%s %p\n' 2>/dev/null | sort -nr | head -n 1; }
        icon=${icon#* }
    fi
    mkdir -p -- "$apps"
    if [[ -n $icon ]]; then
        mkdir -p -- "$icons/480x480/apps"
        cp -- "$icon" "$icons/480x480/apps/tequila-runner.png"
        if command -v magick >/dev/null 2>&1; then
            for size in 256 128 64; do
                mkdir -p -- "$icons/${size}x${size}/apps"
                magick "$icon" -resize "${size}x${size}" \
                    "$icons/${size}x${size}/apps/tequila-runner.png"
            done
        fi
    else
        icon_name=applications-games
        warn "no game icon in $GAME_DIR; using the applications-games icon"
    fi

    cat > "$entry" <<EOF
[Desktop Entry]
Type=Application
Version=1.0
Name=Grand Theft Auto VI
GenericName=GTA VI
Comment=Run with Tequila and Proton
Exec="$SCRIPT_DIR/run.sh" --play
Path=$SCRIPT_DIR
Icon=$icon_name
Terminal=false
Categories=Game;
StartupNotify=false
StartupWMClass=game_scarlett_master.exe
EOF
    chmod +x -- "$entry"
    if command -v desktop-file-validate >/dev/null 2>&1; then
        desktop-file-validate "$entry" || warn "desktop-file-validate reported problems"
    fi
    if command -v gtk-update-icon-cache >/dev/null 2>&1; then
        gtk-update-icon-cache -f -t "$icons" >/dev/null 2>&1 || true
    fi
    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database "$apps" >/dev/null 2>&1 || true
    fi
    log "shortcut installed: $entry"
}

tui_enter() {
    TUI_ACTIVE=1
    if [[ -t 1 ]]; then
        tput smcup 2>/dev/null || true
        printf '\033[?25l'
    fi
}

tui_leave() {
    if [[ -t 1 ]]; then
        printf '\033[?25h'
        tput rmcup 2>/dev/null || true
    fi
    TUI_ACTIVE=0
}

tui_header() {
    local v=missing p=auto x=missing g=missing
    if [[ -f $TEQUILA_DIR/tequila.exe ]]; then
        [[ -r $TEQUILA_DIR/.version ]] && v=$(<"$TEQUILA_DIR/.version")
        v=${v:-installed}
    fi
    [[ -n $PROTON_DIR ]] && p=${PROTON_DIR##*/}
    [[ -d $PREFIX_DIR/pfx ]] && x=ready
    [[ -f $GAME_DIR/$GAME_EXE ]] && g=found
    printf '  tequila-runner   Tequila %s (%s)   Proton %s\n' "$TEQUILA_VERSION" "$v" "$p"
    printf '  game %s   prefix %s\n\n' "$g" "$x"
}

tui_menu() {
    local title=$1
    shift
    local -a items=("$@")
    local n=${#items[@]} sel=0 i key
    while :; do
        tui_clear
        tui_header
        printf '  %s\n\n' "$title"
        for ((i = 0; i < n; i++)); do
            if (( i == sel )) && [[ -t 1 ]]; then
                printf '  \033[7m > %s \033[0m\n' "${items[i]}"
            elif (( i == sel )); then
                printf '  > %s\n' "${items[i]}"
            else
                printf '     %s\n' "${items[i]}"
            fi
        done
        printf '\n  up/down move   enter select   q quit\n'
        IFS= read -rsn1 key || return 1
        case $key in
            $'\e')
                IFS= read -rsn2 -t 0.05 key || key=
                case $key in
                    '[A') sel=$(( (sel + n - 1) % n )) ;;
                    '[B') sel=$(( (sel + 1) % n )) ;;
                esac ;;
            k) sel=$(( (sel + n - 1) % n )) ;;
            j) sel=$(( (sel + 1) % n )) ;;
            ''|$'\n') TUI_SEL=$sel; return 0 ;;
            q|Q) return 1 ;;
        esac
    done
}

tui_pause() {
    printf '\n  %s. Press Enter to return.' "$1"
    read -r _ || true
}

tui_clear() {
    [[ -t 1 ]] || return 0
    printf '\033[H\033[2J'
}

tui_task() {
    local show_status=$1 status=0
    shift
    tui_leave
    tui_clear
    ( "$@" ) || status=$?
    if (( status == 0 )); then
        tui_pause "done"
    elif (( show_status )); then
        tui_pause "exit status $status"
    else
        tui_pause "failed"
    fi
    tui_enter
}

tui_run() { tui_task 1 run_action; }

tui_update() { tui_task 0 download_tequila; }

tui_shortcut() { tui_task 0 install_shortcut; }

tui() {
    INTERACTIVE=1
    normalize_paths
    tui_enter
    while :; do
        tui_menu "GTA VI on Linux" \
            "Play" "Prepare shaders" "Pre-build cache" "Check setup" \
            "Show command" "Wine settings" "Latest log" "Update Tequila" \
            "Create shortcut" "Quit" ||
            break
        case $TUI_SEL in
            0) MODE=play; tui_run ;;
            1) MODE=prepare; tui_run ;;
            2) MODE=prebuild-cache; tui_run ;;
            3) MODE=check; tui_run ;;
            4) MODE=dry-run; tui_run ;;
            5) MODE=winecfg; tui_run ;;
            6) tui_leave; show_log || true; tui_enter ;;
            7) tui_update ;;
            8) tui_shortcut ;;
            9) break ;;
        esac
    done
    tui_leave
}

main() {
    if (( $# == 0 )); then
        if [[ -t 0 && -t 1 ]]; then
            tui
            return
        fi
        usage
    fi

    parse_args "$@"
    normalize_paths

    case $MODE in
        update) download_tequila ;;
        shortcut) install_shortcut ;;
        log)    show_log ;;
        *)      run_action ;;
    esac
}

main "$@"

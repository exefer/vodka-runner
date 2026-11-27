#!/usr/bin/env bash
# shellcheck shell=bash
# =============================================================================
#  Build the CGBJ VIctory host (Windows x64) on Linux
# =============================================================================
#
#  USAGE
#    ./build-host.sh          release build  -> victory/victory.exe
#    ./build-host.sh diag     diagnostics    -> victory/victory-diag.exe
#
#    ./play.sh                                  uses victory.exe
#    VICTORY_EXE=./victory/victory-diag.exe ./play.sh --debug
#
#  WHY MSVC (cargo-xwin) AND NOT x86_64-pc-windows-gnu
#    - CGBJ's Windows releases and its rust-toolchain.toml are MSVC; building
#      the same target keeps the Linux binary close to what the fork tests.
#    - cargo-xwin needs clang/lld and downloads the MSVC CRT + Windows SDK
#      (~2 GB in ~/.cache/cargo-xwin). No Windows install, no mingw.
#    - The GNU target works too (it is what victory-linux's linux/build.sh
#      uses), but it needs mingw-w64-gcc, and nothing in CGBJ requires it.
#
#  WHAT IT DOES
#    Clones (or updates) CGBJ into ./.build/CGBJ, installs the toolchain the
#    checkout pins, builds the `victory` package with cargo-xwin, and copies
#    the result into ./victory/. The game files are never touched.
#
#  ENV
#    SRC_DIR   checkout to build (default: ./.build/CGBJ)
#    REPO      git URL to clone (default: https://github.com/DoubleGhosty/cool_fox)
#    JOBS      passed to cargo as -j
# =============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
SRC_DIR="${SRC_DIR:-$SCRIPT_DIR/.build/CGBJ}"
REPO="${REPO:-https://github.com/DoubleGhosty/cool_fox}"
TARGET=x86_64-pc-windows-msvc

log()  { printf '\033[1;34m[build]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[build] WARNING:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[build] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

trap 'die "failed at line $LINENO (command: $BASH_COMMAND)"' ERR

case ${1:-release} in
    release) cargo_args=(--release);                 profile=release; dest=$SCRIPT_DIR/victory/victory.exe ;;
    diag)    cargo_args=(--profile diag --features diagnostics); profile=diag; dest=$SCRIPT_DIR/victory/victory-diag.exe ;;
    -h|--help) trap - ERR; sed -n '3,/^set -Eeuo pipefail/p' "${BASH_SOURCE[0]}" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
    *)       die "unknown build '$1' (use release or diag)" ;;
esac

command -v cargo >/dev/null 2>&1 || die "cargo not found; install Rust (https://rustup.rs)"
cargo xwin --version >/dev/null 2>&1 \
    || die "cargo-xwin not found; install it with: cargo install cargo-xwin --locked"

if [[ -d $SRC_DIR/.git ]]; then
    log "updating $SRC_DIR"
    git -C "$SRC_DIR" pull --ff-only \
        || die "cannot update $SRC_DIR (local changes?); commit, stash or remove it"
elif [[ -e $SRC_DIR ]]; then
    die "$SRC_DIR exists but is not a git checkout; remove it or set SRC_DIR"
else
    log "cloning $REPO"
    mkdir -p -- "$(dirname -- "$SRC_DIR")"
    git clone --depth 1 "$REPO" "$SRC_DIR"
fi

# The checkout pins its toolchain (rust-toolchain.toml). Install exactly that
# one with the MSVC target so cargo does not stop at "toolchain not installed".
toolchain=$(sed -n 's/^channel = "\(.*\)"/\1/p' "$SRC_DIR/rust-toolchain.toml")
[[ -n $toolchain ]] || die "no channel in $SRC_DIR/rust-toolchain.toml"
log "toolchain $toolchain + $TARGET"
rustup toolchain install "$toolchain" --profile minimal \
    --component rustfmt --component clippy --target "$TARGET" >/dev/null

log "building ($profile)"
cargo_jobs=()
if [[ -n ${JOBS:-} ]]; then cargo_jobs=(-j "$JOBS"); fi
(
    cd -- "$SRC_DIR"
    cargo xwin build "${cargo_args[@]}" --locked -p victory \
        --target "$TARGET" "${cargo_jobs[@]}"
)

built=$SRC_DIR/target/$TARGET/$profile/victory.exe
[[ -f $built ]] || die "build finished but $built is missing"
mkdir -p -- "$SCRIPT_DIR/victory"
install -m 0755 -- "$built" "$dest"
log "installed $dest ($(du -h "$dest" | cut -f1))"
log "source $(git -C "$SRC_DIR" rev-parse --short HEAD) ($(git -C "$SRC_DIR" log -1 --format=%s))"

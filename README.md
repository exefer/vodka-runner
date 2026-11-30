# GTA VI (Xbox Series X|S) on Linux — Proton "Wineland" launcher

Runs the retail Xbox build `game_scarlett_master.exe` (v1.0.2.1) with Proton
`wineland-11.0-20261127-x86_64_v3` and the
[CGBJ](https://github.com/DoubleGhosty/cool_fox) VIctory host. The Wine prefix
lives in `./prefix` (Proton's real prefix is `./prefix/pfx`).

```
GTA6-Xbox-launch/
├── play.sh                 # the launcher (settings at the top, commented)
├── build-host.sh           # builds the host with cargo-xwin (MSVC target)
├── victory/victory.exe    # the host (build output)
├── prefix/                # Proton compatdata; Wine prefix is prefix/pfx
├── state/                 # VIctory + vkd3d caches, saves/settings
├── logs/                  # one log per launch
└── .build/                # CGBJ checkout made by build-host.sh
```

## Why the game needs VIctory

`game_scarlett_master.exe` is an Xbox GDK title. It imports console-only
system libraries that Wine does not implement:

```
xmem.dll  d3d12_xs.dll  chad.dll  xg_xs.dll  xapu.dll
XCRDAPI.dll  AcpHal.dll  XboxBvhBuilder.dll ...
```

Running the exe directly therefore fails before the first window:

```
err:module:import_dll Library xmem.dll ... not found
err:module:loader_init Importing dlls ... failed, status c0000135
exit status 53
```

VIctory supplies those libraries and runs the title's x86-64 code. Its D3D12
calls go through vkd3d-proton to Vulkan.

## Quick start

```bash
cd ~/Games/GTA6-Xbox-launch
./build-host.sh     # once; clones and builds the host
./play.sh --check       # validate paths, print the plan and the VIctory env
./play.sh               # launch
```

`./play.sh --help` lists the switches (`--dry-run`, `--winecfg`, `--debug`,
`--safe`, `--record`, `--direct`, `--victory PATH`, `--shaders`, `--warm`,
`-- ARGS`). Arguments after `--` go straight to `victory.exe`, e.g.
`./play.sh -- --console series-s`.

## Precompiling shaders (no title)

The first launch translates the title's shaders as it plays, which is why the
loading screen can sit still for minutes. The translator is also a command, so
that work can be done ahead of time on the processor:

```bash
./play.sh --shaders            # every shader in shaders.rpf -> state/cache/shaders
./play.sh --shaders PATH...    # other archives/folders instead
```

It runs `victory shaders`, the same translator the title uses, and writes the
cache the run reads. A new host build that does not change the translator
starts warm; a change of translator invalidates it. This does not create host
D3D12 pipelines, because their state (blend, formats, views) comes from the
title.

Pipelines can be made ahead too, but only after a run has recorded them:

```bash
./play.sh --record                  # once: writes down the pipelines it makes
./play.sh --warm                    # then: victory warm --used, no title
```

`--warm` needs the recorded pipeline book; without one it reports that nothing
is known and does nothing.

## Building the host (MSVC via cargo-xwin)

`build-host.sh` builds `x86_64-pc-windows-msvc` with
[cargo-xwin](https://github.com/rust-cross/cargo-xwin):

- CGBJ's releases and `rust-toolchain.toml` are MSVC, so the Linux build
  targets the ABI the fork is tested with.
- cargo-xwin needs only `clang`/`lld` and downloads the MSVC CRT + Windows SDK
  into `~/.cache/cargo-xwin`. No Windows install.
- `x86_64-pc-windows-gnu` also works (victory-linux's `linux/build.sh` uses
  it), but it needs `mingw-w64-gcc`, and nothing in CGBJ requires it.

```bash
cargo install cargo-xwin --locked
./build-host.sh          # -> victory/victory.exe
./build-host.sh diag     # -> victory/victory-diag.exe (for --debug)
```

The script installs the pinned toolchain, builds with `--locked`, and copies
the result into `victory/`.

## Prefix, state, and the immutable game folder

The game folder is immutable (`chattr +i`), so nothing is written there. All
runtime data stays next to this script:

| Path | Contents |
| --- | --- |
| `prefix/` | Proton compatdata; **the Wine prefix is `prefix/pfx`** |
| `state/cache/` | VIctory shader/pipeline cache (safe to delete) |
| `state/cache/vkd3d/` | vkd3d-proton's shader cache |
| `state/data/` | the title's saves/settings and crash reports (keep) |
| `logs/` | one log per launch |

Proton always creates the Wine prefix one level below the compatdata folder,
hence the double `pfx` in the path. `./play.sh --winecfg` opens the prefix's
settings.

A missing prefix is created once with `proton run wineboot -u`, and Microsoft's
`d3dcompiler_47` is installed with `winetricks -q d3dcompiler_47` when
winetricks is available. If it is not, the launcher says so and carries on with
Wine's builtin (black cinematics). To start over:

```bash
rm -rf prefix state/cache      # keeps saves in state/data
```

## Settings

The `CONFIG` block at the top of `play.sh` is the whole interface. Every value
can also come from the environment:

```bash
MANGOHUD=0 ./play.sh
VICTORY_EXE=./victory/victory-diag.exe ./play.sh
```

| Variable | Default | Meaning |
| --- | --- | --- |
| `PROTON_DIR` | `.../proton-wineland-11.0-20261127-x86_64_v3` | Proton build |
| `GAME_DIR` | `~/Games/GTA6.Xbox.v1.0.2.1` | read-only game folder |
| `PREFIX_DIR` | `./prefix` | compatdata (Wine prefix in `prefix/pfx`) |
| `STATE_DIR` | `./state` | caches, saves and crash reports |
| `VICTORY_EXE` | `./victory/victory.exe` | host; missing ⇒ direct mode |
| `MANGOHUD` | `1` | MangoHud's Vulkan layer (set `0` to hide) |

MangoHud is enabled only when the title launches, not for `--shaders`,
`--warm` or `--winecfg`; the overlay layout is
`~/.config/MangoHud/MangoHud.conf`.

### VIctory profile

`VICTORY_SETTINGS` mirrors `Play-VIctory.cmd` and the Wine additions from
CGBJ's `scripts/play-proton.sh`. An environment value wins over the default.

| Setting | Default | Meaning |
| --- | --- | --- |
| `VICTORY_AMBIENT_AIR` / `VICTORY_AMBIENT` | `1.5` / `0.8` | stand-in indirect light |
| `VICTORY_TEXTURE_GUARD` | `0` | hash textures instead of a write guard |
| `VICTORY_PORT_GUARD` / `VICTORY_PORT_JOURNAL` | `1` / `1` | cheap write catching |
| `VICTORY_RELAY` / `VICTORY_RELAY_COPY` | `2` / `1` | write results back beside the guards |
| `VICTORY_CARD_STEPS` / `VICTORY_UPLOAD_AHEAD` | `2` / `1` | GPU-side fills and uploads |
| `VICTORY_COMMITTED_QUERY` | `1` | `VirtualQuery` instead of Wine's slow working-set call |
| `VICTORY_GUARD_REST` | `50000` | how long a just-written block rests (µs) |
| `VICTORY_HAIR` | `1` | draw the hair strands' pipelines |
| `VICTORY_POKE` | `b99f876b74d4a77f@71b6330:1` | keep the title's 30 s watchdog from ending slow frames |
| `VICTORY_UPSCALER` | `6` on NVIDIA | the title's own upscaler, not FidelityFX |
| `VICTORY_LOG` | `warn` (or `RUST_LOG`) | log filter |

The launcher also points `VKD3D_SHADER_CACHE_PATH` at `state/cache/vkd3d`, so
vkd3d-proton's cache does not land in the game folder.

The console profile is the exe's own default (Series X). Series S presents two
planes and its composer is rejected by vkd3d-proton here (`0x8876086C`), which
leaves the window black; pass `-- --console series-s` only to reproduce that.

## Logging and diagnostics

The title runs with `proton runinprefix`, so its stdio stays attached: Proton,
Wine and `victory.exe` all write to the terminal and `logs/run-<date>.log`.
`play.sh` ends with `exec`, so the exit status is the title's.

`victory.exe` keeps its ANSI colors in the terminal and the log. Read the log
with `less -R`.

`./play.sh --debug` adds:

| Variable | Value | Purpose |
| --- | --- | --- |
| `VKD3D_DEBUG` | `warn` | vkd3d-proton diagnostics |
| `VKD3D_CONFIG` | `breadcrumbs` | name the command that faulted |
| `VICTORY_D3D12_DEBUG` | `1` | host debug layer (diagnostics build) |
| `VICTORY_LOG` | `debug` | VIctory log filter (diagnostics build) |

Proton's environment dump is opt-in: `PROTON_LOG=1 ./play.sh` writes
`logs/steam-0.log`. VIctory's failure reports are in
`state/data/<title id>/crashes.log`.

## Current state

Tested on 2026-11-27 (RTX 3060 Ti, i5-12400, 31 GB RAM, niri) with the
CGBJ host and Series X: the title presents frames, reaches the intro and keeps
drawing (frame 1024, ~3,300 draws). Long-run stability is not measured yet.
CGBJ is tuned for an RX 7900 XTX on Windows and recommends 64 GB of RAM, so
this machine is outside its target.

## Troubleshooting

- **exit 53, `xmem.dll not found`** — direct mode; `victory.exe` is missing.
- **A frame looks wrong or corrupted** — try `./play.sh --safe`, which turns
  off the newer write paths (port guard/journal, under-wide, land echo).
- **Black window with sound** — a Series S run (`-- --console series-s`); use
  the default Series X profile.
- **Black cinematics / shader compile failures** — Microsoft's
  `d3dcompiler_47` is missing. Run `./play.sh --check`; install it with
  `WINEPREFIX="$PWD/prefix/pfx" winetricks -q d3dcompiler_47`.
- **First launch seems frozen** — shader translation and pipeline building;
  the loading screen can sit still, with sound, for minutes.
- **Prefix lock error** — the compatdata folder did not exist; `play.sh`
  creates it, or run `mkdir -p prefix`.

# GTA VI (Xbox Series X|S) on Linux — Proton "Wineland" launcher

Launches the retail Xbox build `game_scarlett_master.exe` (v1.0.2.1) with
Proton `wineland-11.0-20261124-x86_64_v3` and the
[CGBJ](https://git.exefer.xyz/archive/CGBJ) VIctory host. The Wine prefix
lives in `./prefix` (Proton's real prefix is `./prefix/pfx`).

```
GTA6-Xbox-launch/
├── run.sh                 # the launcher (all settings at the top, commented)
├── build-victory.sh       # builds the host with cargo-xwin (MSVC target)
├── victory/victory.exe    # the host (build output; old-belobug/ kept aside)
├── prefix/                # Proton compatdata; Wine prefix is prefix/pfx
├── state/                 # VIctory shader cache + the title's saves/settings
├── logs/                  # one log per launch
└── .build/                # CGBJ checkout made by build-victory.sh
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

VIctory is the host that supplies those libraries and runs the title's x86-64
code. Under Proton its D3D12 calls go through vkd3d-proton to Vulkan.
`run.sh` launches:

```
proton runinprefix victory.exe run <game exe> --console series-s --execute
```

`runinprefix`, not `run`: Proton's `run` hands the exe to its `steam.exe`
shim, which detaches stdio into a separate Wine console. `runinprefix` keeps
this terminal's stdio, so the title's own output reaches the log.

## Quick start

```bash
cd ~/Games/GTA6-Xbox-launch
./build-victory.sh     # once; clones and builds the host (~5 minutes cold)
./run.sh --check       # validate paths, print the plan and the VIctory env
./run.sh               # launch
```

`./run.sh --help` lists the other switches (`--dry-run`, `--winecfg`,
`--debug`, `--direct`, `--victory PATH`, `-- ARGS`).

## Building the host (MSVC via cargo-xwin)

`build-victory.sh` builds `x86_64-pc-windows-msvc` with
[cargo-xwin](https://github.com/rust-cross/cargo-xwin). That choice is
deliberate:

- CGBJ's Windows releases and its `rust-toolchain.toml` are MSVC, so the Linux
  build targets the same ABI the fork is tested with.
- cargo-xwin needs only `clang`/`lld` and downloads the MSVC CRT + Windows SDK
  into `~/.cache/cargo-xwin` (~2 GB). No Windows install.
- `x86_64-pc-windows-gnu` also works (it is what victory-linux's
  `linux/build.sh` uses), but it needs `mingw-w64-gcc`, and nothing in CGBJ
  requires it.

Requirements: Rust (rustup), `clang`/`lld`, `cargo-xwin`:

```bash
cargo install cargo-xwin --locked
./build-victory.sh
```

The script installs the toolchain the checkout pins, builds with `--locked`,
and installs the result as `victory/victory.exe`. The diagnostics build
(needed for `VICTORY_D3D12_DEBUG` and frame capture) is:

```bash
./build-victory.sh diag    # -> victory/victory-diag.exe
VICTORY_EXE=./victory/victory-diag.exe ./run.sh --debug
```

## Prefix, state, and the immutable game folder

The game folder is marked immutable on this machine (`chattr +i` on every file
and on the folder), so nothing can be created inside it — not a prefix, not a
log. Everything lives next to this script:

| Path | Contents |
| --- | --- |
| `prefix/` | Proton compatdata; **the Wine prefix is `prefix/pfx`** |
| `state/cache/` | VIctory shader/pipeline cache (safe to delete) |
| `state/data/` | the title's saves/settings and crash reports (keep) |
| `logs/` | one log per launch |

Proton always creates the Wine prefix one level below the compatdata folder,
which is why the path has `pfx` twice in it. `./run.sh --winecfg` opens the
prefix's settings.

A fresh prefix is created once with `proton run wineboot -u`; every later
launch uses `runinprefix`. To start completely over:

```bash
rm -rf prefix state/cache      # keeps saves in state/data
```

### Microsoft's d3dcompiler_47.dll

CGBJ compiles its host shaders at runtime with Microsoft's `d3dcompiler_47`.
Wine's builtin (~390 KB) cannot compile shader model 6 and leaves cinematics
black. The launcher detects Microsoft's DLL (~4 MB) in the prefix and only
forces the native DLL when it is present. Install it with:

```bash
WINEPREFIX="$PWD/prefix/pfx" winetricks -q d3dcompiler_47
```

or copy `d3dcompiler_47.dll` from a Steam game that ships it (for example
`StellarBlade/Engine/Binaries/ThirdParty/CEF3/Win64/`) into
`prefix/pfx/drive_c/windows/system32/`.

## Settings

Everything is at the top of `run.sh` in the `CONFIG` block, and every value
can also be set from the environment, e.g.:

```bash
ENABLE_MANGOHUD=0 ./run.sh
CONSOLE=series-x ./run.sh
VICTORY_AMBIENT=1.0 ./run.sh
```

### Proton / launcher

| Variable | Default | Meaning |
| --- | --- | --- |
| `PROTON_DIR` | `.../proton-wineland-11.0-20261124-x86_64_v3` | Proton build |
| `GAME_DIR` | `~/Games/GTA6.Xbox.v1.0.2.1` | read-only game folder |
| `PREFIX_DIR` | `./prefix` | compatdata (Wine prefix in `prefix/pfx`) |
| `VICTORY_EXE` | `./victory/victory.exe` | host; missing ⇒ direct mode |
| `CONSOLE` | `series-s` | `series-s` (Play-VIctory.cmd) or `series-x` |
| `ENABLE_MANGOHUD` | `1` | Vulkan overlay (`MANGOHUD=1`) |
| `ENABLE_GAMEMODE` | `0` | wrap in `gamemoderun` |
| `VKD3D_DXR` | `0` | enable DXR in vkd3d-proton |
| `VKD3D_FEATURE_LEVEL_OVERRIDE` | empty | force the reported feature level |

MangoHud works through its Vulkan implicit layer: `run.sh` exports
`MANGOHUD=1`, which Wine/vkd3d-proton inherit. Put your layout in
`~/.config/MangoHud/MangoHud.conf` or set `MANGOHUD_CONFIG`.

### VIctory profile

The `VICTORY_SETTINGS` block mirrors `Play-VIctory.cmd` from the CGBJ
checkout, so a Linux run asks for the same thing as the Windows launcher.
Environment values win over the defaults in the script.

| Variable | Default | Meaning |
| --- | --- | --- |
| `VICTORY_AMBIENT_AIR` | `1.5` | ambient fill for the missing indirect light |
| `VICTORY_AMBIENT` | `0.8` | the older ambient stand-in |
| `VICTORY_THIN` / `VICTORY_JOIN_PARTS` | `1` / `8` | list calls off the title's threads |
| `VICTORY_RELAY` / `VICTORY_RELAY_COPY` | `2` / `1` | write results back beside the guards |
| `VICTORY_CARD_STEPS` / `VICTORY_UPLOAD_AHEAD` | `2` / `1` | GPU-side fills and uploads |
| `VICTORY_INDIRECT_WINDOW` / `VICTORY_INDIRECT_BATCH` | `1` / `2` | indirect-draw batching |
| `VICTORY_CARD_BUFFERS_MIN_KB` | `64` | card-buffer floor |
| `VICTORY_LOG` | `warn` (or `RUST_LOG`) | log filter |

`VICTORY_GAME_DIR`, `VICTORY_CACHE_DIR` and `VICTORY_DATA_DIR` are computed
from `GAME_DIR` and `STATE_DIR`; `--check` prints all of them.

## Logging and debugging

One file per launch, `logs/run-<date>.log`, contains Proton's messages, Wine's
`err:`/`warn:` lines and the title's own stdout. `NO_COLOR=1` keeps it plain
text. `run.sh` ends with `exec`, so the launcher's exit status is the title's
and there is no teardown code.

`./run.sh --debug` adds, in one go:

| Variable | Value | Purpose |
| --- | --- | --- |
| `VKD3D_DEBUG` | `warn` | vkd3d-proton diagnostics on stderr |
| `VKD3D_CONFIG` | `breadcrumbs` | name the command that faulted (VK_EXT_device_fault) |
| `VICTORY_D3D12_DEBUG` | `1` | host debug layer (diagnostics build) |
| `VICTORY_LOG` | `debug` | VIctory log filter (diagnostics build) |

Proton's own environment dump is separate and off by default:
`PROTON_LOG=1 ./run.sh` writes `logs/steam-0.log`.

VIctory's failure reports are in `state/data/<title id>/crashes.log`; the
per-frame dump is `state/data/<title id>/temp/victory-*.crash.log`.

## Current state on this machine

Hardware: NVIDIA RTX 3060 Ti, i5-12400, 31 GB RAM, niri/Wayland. CGBJ is tuned
on Windows for an RX 7900 XTX and recommends 64 GB of RAM, so this is well
outside what the fork was measured on.

- **2026-11-25, Belobug host:** the title booted, loaded the intro mission and
  reached the world (frame ~5366–6055). About two minutes later Wayland
  dropped the client (`xdg_popup was not created on the topmost popup`) and
  XWayland ended in `0xc0000005` in `victory-image-*.dll`. An earlier cold
  cache run built pipelines for about an hour and then lost the device
  (`0x887A0005 DXGI_ERROR_DEVICE_REMOVED`).
- **2026-11-26, CGBJ host:** the first 100-second Wayland test got through
  startup and into the world, with repeated
  `two-plane composer not made ... 0x8876086C` warnings. Long-run stability
  has not been measured yet.

So the launcher path works; the remaining failures are in the host, the
driver or the compositor, not in starting the game. Things worth trying:

- repeat the run — the shader/pipeline caches change which path is hot;
- `./build-victory.sh diag` and `--debug` to name the failing command;
- `USE_WAYLAND=0` to compare XWayland against the niri popup error;
- `CONSOLE=series-x`, `VKD3D_FEATURE_LEVEL_OVERRIDE=12_2`, `VKD3D_DXR=1`;
- a clean prefix (`rm -rf prefix state/cache`) after changing GPU settings.

## Troubleshooting

- **exit 53, `xmem.dll not found`** — direct mode; `victory.exe` is missing.
- **`d3dcompiler_47.dll ... not found`** — the prefix has no native
  `d3dcompiler_47` while `WINEDLLOVERRIDES` forces native. Run
  `./run.sh --check`; it tells you whether Microsoft's DLL is installed.
- **Black screen / no window** — check `logs/run-*.log` and
  `state/data/*/crashes.log`; try `USE_WAYLAND=0`.
- **First launch seems frozen** — shader translation and pipeline building;
  the loading screen can sit still, with sound, for minutes.
- **Prefix lock error** — the compatdata folder did not exist; `run.sh`
  creates it, or run `mkdir -p prefix`.

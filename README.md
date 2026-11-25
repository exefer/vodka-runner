# GTA VI (Xbox Series X|S) on Linux — Proton "Wineland" launcher

Launches the retail Xbox build `game_scarlett_master.exe` (v1.0.2.1) with
Proton `wineland-11.0-20261124-x86_64_v3` and a Wine prefix in `./pfx`.

```
GTA6-Xbox-launch/
├── run.sh              # the launcher (all settings at the top, commented)
├── victory/victory.exe # VIctory host, built from source (see below)
├── pfx/                # Proton compatdata; Wine prefix is pfx/pfx
├── state/              # VIctory shader cache + the title's saves/settings
└── logs/               # one log per launch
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

[VIctory](https://github.com/Belobug/VIctory-Belobug-AMD) is the host that
supplies those libraries and runs the title's x86-64 code. Under Proton its
D3D12 calls go through vkd3d-proton to Vulkan. `run.sh` launches:

```
proton run victory.exe run <game exe> --execute --console series-x
```

## Quick start

```bash
cd ~/Games/GTA6-Xbox-launch
./run.sh --check     # validate paths, print the plan
./run.sh             # launch
```

`./run.sh --help` lists the other switches (`--dry-run`, `--winecfg`,
`--debug`, `--direct`, `--victory PATH`, `-- ARGS`).

## Settings

Everything is at the top of `run.sh` in the `CONFIG` block, and every value
can also be set from the environment, e.g.:

```bash
ENABLE_MANGOHUD=0 ./run.sh
CONSOLE=series-s ./run.sh
VICTORY_AMBIENT=0.8 ./run.sh
```

Useful ones:

| Variable | Default | Meaning |
| --- | --- | --- |
| `PROTON_DIR` | `.../proton-wineland-11.0-20261124-x86_64_v3` | Proton build |
| `GAME_DIR` | `~/Games/GTA6.Xbox.v1.0.2.1-CYBERLEEK` | read-only game folder |
| `PREFIX_DIR` | `./pfx` | Proton compatdata (Wine prefix in `pfx/pfx`) |
| `VICTORY_EXE` | `./victory/victory.exe` | host; missing ⇒ direct mode |
| `CONSOLE` | `series-x` | `series-x` or `series-s` |
| `ENABLE_MANGOHUD` | `1` | Vulkan overlay (`MANGOHUD=1`) |
| `ENABLE_GAMEMODE` | `0` | wrap in `gamemoderun` |
| `VKD3D_DXR` | `0` | enable DXR in vkd3d-proton |
| `VICTORY_AMBIENT` | `0.6` | stand-in indirect light (fork option) |
| `VICTORY_HAIR` | `1` | hair-strand pipelines |
| `VICTORY_HOIST_CLAMPS` | `7` | indirect-draw clamp batching |
| `VICTORY_LOG` | `info` | VIctory log filter |

MangoHud works through its Vulkan implicit layer: `run.sh` exports
`MANGOHUD=1`, which Wine/vkd3d-proton inherit. Put your layout in
`~/.config/MangoHud/MangoHud.conf` or set `MANGOHUD_CONFIG` in `run.sh`.

## Debugging and where the logs go

- **Proton's own log is off by default.** `run.sh` exports `PROTON_LOG=0`;
  Proton only writes `~/steam-<appid>.log` when it is `1`. `--debug` turns it
  on.
- **`victory.exe`'s stdout does not reach the terminal.** It is a Windows
  console program launched through Proton's `steam.exe` wrapper, so its
  `println!` output goes to the emulated Windows console. Wine's own stderr
  (the `VKD3D_DEBUG` and `err:`/`warn:` lines) *is* forwarded, which is why
  vkd3d messages appear in `logs/run-*.log` but VIctory's do not.
- Failures are recorded in `state/data/<title id>/crashes.log`, and the
  per-frame debug dump is `state/data/<title id>/temp/victory-*.crash.log`.

`./run.sh --debug` enables, in one go:

| Variable | Value | Purpose |
| --- | --- | --- |
| `PROTON_LOG` | `1` | `~/steam-0.log` |
| `VKD3D_DEBUG` | `warn` | vkd3d-proton diagnostics on stderr |
| `VKD3D_CONFIG` | `breadcrumbs` | name the command that faulted (VK_EXT_device_fault) |
| `VICTORY_D3D12_DEBUG` | `1` | host debug layer — needs the diagnostics build |
| `VICTORY_LOG` | `debug` | VIctory log filter |

The diagnostics build is:

```bash
cargo xwin build --profile diag -p victory --features diagnostics \
    --target x86_64-pc-windows-msvc
```

## Prefix location

The game folder is immutable on this machine (`chattr +i` on every file and
on the folder), so nothing can be created inside it — including `./pfx`.
The script detects this and keeps the prefix in `./pfx` next to itself
instead. To put the prefix in the game folder literally:

```bash
sudo chattr -i "/home/exefer/Games/GTA6.Xbox.v1.0.2.1-CYBERLEEK"
PREFIX_DIR="/home/exefer/Games/GTA6.Xbox.v1.0.2.1-CYBERLEEK/pfx" ./run.sh
```

Proton always creates the real Wine prefix one level below the compatdata
folder (`$PREFIX_DIR/pfx`). Use `./run.sh --winecfg` to inspect or change
DLL overrides.

## Building victory.exe (what was done here)

Requirements: Rust (the repo pins its toolchain), `clang-cl`/`lld-link`,
and `cargo-xwin` (which fetches the MSVC CRT + Windows SDK; ~2 GB cache).

```bash
git clone --depth 1 https://github.com/Belobug/VIctory-Belobug-AMD
cd VIctory-Belobug-AMD
rustup toolchain install                     # 1.98.1 from rust-toolchain.toml
rustup target add x86_64-pc-windows-msvc

# cargo-xwin: install with `cargo install cargo-xwin`, or grab the release
# binary from https://github.com/rust-cross/cargo-xwin/releases

cargo xwin build --release -p victory --target x86_64-pc-windows-msvc
cp target/x86_64-pc-windows-msvc/release/victory.exe \
   ~/Games/GTA6-Xbox-launch/victory/
```

For the diagnostics build described in the fork's README (extra
`VICTORY_*` switches, frame capture, debug layer):

```bash
cargo xwin build --profile diag -p victory --features diagnostics \
    --target x86_64-pc-windows-msvc
```

## Current state on this machine

Observed on 2026-11-25 (NVIDIA RTX 3060 Ti, vkd3d-proton from Wineland):

1. **First launch** built ~2,500 pipelines for about an hour, then the
   D3D12 device was lost (`0x887A0005 DXGI_ERROR_DEVICE_REMOVED`). The
   shader/pipeline caches under `state/cache` survived.
2. **Later launches** reuse those caches and get much further: the title
   boots through its screens, loads the intro mission and **reaches the
   world** (the crash report shows the player at `-1783, -1913`, mission
   `fbk_stry000_FBK_STRY000_INTRO`, frame 5366, 49 peds / 140 vehicles /
   5046 objects streamed in).
3. About **two minutes** into the world the outcome depends on the window
   driver:
   - **Wayland** (default): niri drops the client with
     `wl_surface#53: error 2: xdg_popup was not created on the topmost popup`;
     the game exits 0. No `crashes.log` entry.
   - **XWayland** (`USE_WAYLAND=0`): reaches `Game Running Time: 0h:2m:26s`,
     `Frame: 6055`, then `0xc0000005` at
     `victory-image-*.dll+0x23cf683 (write 0x0)` — a null write in the title
     code. Exit 5.

So the launcher path works; the remaining failures are compositor/title
issues, not startup. Things worth trying next:

- repeat the run — the caches change which code path is hot;
- a diagnostics build (`--profile diag --features diagnostics`) with
  `VICTORY_D3D12_DEBUG=1` / `VKD3D_DEBUG=warn` to name the failing command;
- upstream [Marvisak/VIctory](https://github.com/Marvisak/VIctory) — this
  fork is tuned for AMD and has never been run on an NVIDIA card;
- `VKD3D_FEATURE_LEVEL_OVERRIDE=12_2` (or unset) and `VKD3D_DXR=1`;
- a clean prefix (`rm -rf pfx state/cache`) after changing GPU settings.

Even on Windows with a native AMD card the fork is not playable yet: 3–5 fps
in the world, the in-game phone renders the world unlit, and ray-traced
indirect light is replaced by a constant.

## Troubleshooting

- **exit 53, `xmem.dll not found`** — direct mode; `victory.exe` is missing.
- **Proton: prefix lock / `pfx.lock` missing** — the compatdata folder did not
  exist; `run.sh` creates it, or run `mkdir -p pfx`.
- **Black screen / no window** — check `logs/run-*.log` and
  `state/data/*/crashes.log`; try `PROTON_ENABLE_WAYLAND=0` (XWayland).
- **No console output from victory** — this Proton does not forward a Windows
  console app's stdout; read `crashes.log` and the shader cache instead.
- **First launch seems frozen** — shader translation and ~2,500 pipelines;
  the loading screen can sit still, with sound, for minutes.

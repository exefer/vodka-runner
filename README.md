# tequila-runner

Runs the retail Xbox build `game_scarlett_master.exe` (v1.0.2.1) on Linux with
[Proton Wineland](https://github.com/nanomatters/proton-salkim) and
[Tequila](https://github.com/recompdev/tequila), a Windows D3D12 compatibility
runtime with its own desktop launcher.

Tequila 2.0 runs Native only: it builds a PC program from your own copy of the
game (`tequila/native/`) and runs it. Its D3D12 calls are translated to Vulkan
by vkd3d-proton. The launcher downloads a pinned prebuilt release from GitHub,
verifies its SHA-256 and runs `tequila.exe` in the Proton prefix; no Tequila
source build is needed.

## Quick start

Requirements: x86-64-v3 CPU (AVX2), a Vulkan-capable GPU and driver, `bash`,
`curl`, `unzip`, `sha256sum`, a Proton Wineland build in Steam's
`compatibilitytools.d`, and `winetricks` (for Microsoft's shader compiler).

```bash
./run.sh          # interactive menu
./run.sh --check  # validate paths and print the plan
./run.sh --play   # launch
```

The first launch downloads Tequila 2.0.1 (`tequila-win64.zip`, about 97 MB)
into `./tequila`, creates the Wine prefix and installs `d3dcompiler_47` with
winetricks. The first start also prepares the Native game once (see
[Shader preparation](#shader-preparation)); keep about 7.5 GB free on the
drive with Tequila for that. Later launches reuse `prefix/`, `state/` and the
generated files in `tequila/native/`.

```
tequila-runner/
├── run.sh        # launcher (settings at the top)
├── tequila/      # pinned Tequila release and generated Native files
├── prefix/       # Proton compatdata; the Wine prefix is prefix/pfx
├── state/        # saves (data/), shader, pipeline and stream caches (cache/)
└── logs/         # one log per launch
```

## Interactive menu

`./run.sh` with no arguments in a terminal opens a small menu: Play, Prepare
shaders, Pre-build cache, Check setup, Show command, Wine settings, Latest
log, Update Tequila, Create shortcut. `./run.sh --help` lists the same actions
as command-line options.

## Command line

| Option | Action |
| --- | --- |
| `--play` | launch the title |
| `--check` | validate paths, print the plan and warnings |
| `--dry-run` | print the exact command without starting anything |
| `--prepare` | precompile Native shaders and pipelines |
| `--prebuild-cache` | fill the Fast-Stream Cache without starting the game |
| `--config` | print Tequila's data and cache paths |
| `--winecfg` | open the prefix's Wine settings |
| `--update` | download the pinned Tequila release again (preserves mods and local files) |
| `--shortcut` | install a desktop entry and the game icon |
| `--log` | show the newest launch log |
| `--console PROFILE` | `series-x` (default) or `series-s` |
| `--debug` | add vkd3d-proton `warn` and `breadcrumbs` diagnostics |
| `-- ARGS...` | pass arguments to `tequila.exe` |

A game folder or executable can be given after the options instead of
`GAME_DIR`: `./run.sh --play /path/to/GTA6.Xbox.v1.0.2.1`.

## Desktop shortcut

`--shortcut` (or **Create shortcut** in the menu) installs a
`tequila-runner.desktop` entry that runs `run.sh --play` in
`$XDG_DATA_HOME/applications`. The game's `xbs_logo_480.png` becomes the
`tequila-runner` icon in the hicolor theme, resized to 256, 128 and 64 px when
ImageMagick is available; without a game icon the entry uses
`applications-games`.

## Shader preparation

Tequila 2.0 is Native only. On its first start it prepares the game once from
your own files: it converts the game's shaders to PC programs in
`tequila/native/render.pack` (about ten minutes on a fast CPU) and builds
pipelines for your GPU into `state/cache/pipelines/pc/` (a few minutes up to
half an hour). You can stop at any time; what is made is kept and the next
start goes on from there. Later starts have nothing to prepare.

Updating from Tequila 1.1.0 or older to 2.0.x reconverts `render.pack` once
because the shader recipe changed, and an existing Fast-Stream Cache rebuilds
from the start for the new LZ4 layout. Updating from 2.0.0 to 2.0.1 keeps both
intact. Existing saves, settings, bindings and mods are kept.

`--prepare` runs `tequila.exe prepare-shaders <game dir>` with the same prefix,
game files and cache as play, without starting the game. Extra arguments after
`--` go to Tequila, for example `./run.sh --prepare -- --jobs 8`.

## Fast-Stream Cache

Off by default. `FAST_CACHE=full` caches every texture (about 90 GB);
a number such as `FAST_CACHE=32` caps the cache at that many GiB.
`--prebuild-cache` fills it before you play:

```bash
FAST_CACHE=full ./run.sh --prebuild-cache
FAST_CACHE=full ./run.sh --play
```

Play uses the cache only when `FAST_CACHE` is not `off`. To keep it on (also
for the menu and the desktop shortcut), change the default in the `CONFIG`
block of `run.sh`. Ctrl-C stops a pre-build; the next one resumes. Tequila
bypasses the cache while texture-changing mods are active, and
`--prebuild-cache` refuses to run with them. `LARP_PC_GDEFLATE_DIR` moves the
cache to another folder.

## Mods

Native mods (`.dll`, `.asi`) go in `tequila/mods/` beside `tequila.exe`;
Tequila also loads Native-shipped mods from `tequila/native/mods/`.
Tequila's mod manager stores disabled mods in `tequila/mods/disabled/`, and
the 2.0 line includes the Mod Tool in `tequila/tools/`.
`--update` and automatic release updates replace the release files, docs,
licenses, runtime files in `tequila/native/`, `scripts/`, `tools/` and
`benchmark/` from the new archive, but carry over `tequila/mods/`,
`tequila/native/mods/`, generated Native files (`render.pack`,
`render.pipelines`, `tequila.exe`), `bindings.ini`, VISE plugins, local
settings and logs. Delete `tequila/` to return to a clean release without local
mods or generated shaders.

## Settings

Every value in the `CONFIG` block of `run.sh` can also be set in the
environment:

| Variable | Default | Meaning |
| --- | --- | --- |
| `TEQUILA_VERSION` | `2.0.1` | pinned Tequila release version to download |
| `TEQUILA_DIR` | `./tequila` | downloaded release folder |
| `PROTON_DIR` | newest `proton-wineland-*` | Proton build to run |
| `STEAM_DIR` | `~/.steam/root` | Steam installation (for Proton discovery) |
| `GAME_NAME` | `GTA6.Xbox.v1.0.2.1` | dump folder name |
| `GAME_DIR` | `../$GAME_NAME`, else `~/Games/$GAME_NAME` | read-only game folder |
| `GAME_EXE` | `game_scarlett_master.exe` | title executable |
| `CONSOLE` | `series-x` | console model passed to the title |
| `FAST_CACHE` | `off` | Fast-Stream Cache |
| `PREFIX_DIR` | `./prefix` | Proton compatdata (Wine prefix in `prefix/pfx`) |
| `STATE_DIR` | `./state` | saves and caches |
| `LOG_DIR` | `./logs` | one log per launch |

To select a Proton build explicitly:

```bash
PROTON_DIR="$HOME/.steam/root/compatibilitytools.d/proton-wineland-11.0-20261211-x86_64_v3" ./run.sh --play
```

Optional Tequila runtime folders accept absolute Linux paths and are translated
to Windows paths before launch: `LARP_DLSS_PATH`, `LARP_FSR_PATH`,
`LARP_DLSS_INT8_DIR`, `LARP_STREAMLINE_DIR`, `LARP_XESS_PATH`, `LARP_SDL_PATH`,
`LARP_MODS_DIR`, `LARP_MNK_BINDINGS`, `LARP_MFG_UNLOCKER`, `LARP_LOG_FILE`,
`LARP_PC_GDEFLATE_DIR`.
`LARP_DLSS_PATH` defaults to
`$HOME/.local/share/proton/components/dlss/310.9.16`,
`LARP_FSR_PATH` and `LARP_XESS_PATH` to
`C:\windows\system32\umu\OptiScaler`, and `LARP_STREAMLINE_DIR` to
`C:\windows\system32\umu\OptiScaler\streamline`.
`LARP_OWNED` defaults to
`9PN4LLBR8RCH,9PLVSSH8849X` (store add-ons the user owns). Other `LARP_*` and
`TEQUILA_*` tuning variables are passed through unchanged, except the
Fast-Stream Cache variables set by `FAST_CACHE` (`LARP_PC_GDEFLATE_CACHE`,
`LARP_PC_GDEFLATE_ENCODE`, `LARP_PC_GDEFLATE_GB`).

## Prefix, state and the game folder

The game folder is read-only (immutable on this machine), so all runtime data
stays beside `run.sh`:

| Path | Contents |
| --- | --- |
| `prefix/` | Proton compatdata; **the Wine prefix is `prefix/pfx`** |
| `tequila/native/` | Tequila's Native runtime files plus generated `render.pack`, `render.pipelines` and `tequila.exe` |
| `state/cache/shaders/` | Tequila's translated shader cache |
| `state/cache/pipelines/` | Tequila and vkd3d-proton pipeline caches, including `pc/` |
| `state/cache/dstorage/` | textures Native keeps unpacked |
| `state/cache/gdeflate/` | the Fast-Stream Cache |
| `state/data/` | the title's saves and settings (keep) |
| `logs/` | one log per launch |

Proton expects the Wine prefix one level below the compatdata folder, hence
`prefix/pfx`. A missing prefix is created once with `proton run wineboot -u`,
then Microsoft's `d3dcompiler_47` is installed with `winetricks -q
d3dcompiler_47`. Every launch uses Proton's own `proton run` entry point, which
runs `setup_prefix()` with the current environment, so a Proton upgrade
refreshes the Wine links and environment-dependent prefix files (for example
`PROTON_NVIDIA_NVCUDA`) are updated immediately. `PROTON_NATIVE_STEAM=1`
bypasses Proton's `steam.exe` helper so `tequila.exe` keeps this terminal's
stdio and exit status. Wine's builtin compiler cannot compile the host shaders,
so the launcher requests the native DLL (`d3dcompiler_47=n`) and runs with
native `d3d12`, `d3d12core` and `dxgi`. To start over:

```bash
rm -rf prefix state/cache      # keeps saves in state/data
```

## Logging

The title runs with `proton run` and `PROTON_NATIVE_STEAM=1`, so Proton, Wine
and `tequila.exe` share this terminal's stdio. Output is tee'd to
`logs/<date>.log`, and
`logs/latest.log` is a relative symlink to the newest launch:
`tail -F logs/latest.log` follows it across runs. The log omits ANSI escape
codes; the terminal keeps its colors. Read logs with `less -R`
(the menu's **Latest log** or `./run.sh --log`). In the menu, launch output
stays in the terminal; from the command line `run.sh` ends with `exec`, so the
exit status is the title's.

`PROTON_LOG=1 ./run.sh --play` also writes Proton's environment dump to
`logs/steam-0.log`.

## Troubleshooting

- **Checksum or download error** — no files were installed. Check network
  access to `github.com/recompdev/tequila/releases`, or set
  `TEQUILA_DIR` to an existing extracted release and clear `--update`.
- **`d3dcompiler_47` warning** — run
  `WINEPREFIX="$PWD/prefix/pfx" winetricks -q d3dcompiler_47`, or delete
  `prefix/` and let the launcher recreate it.
- **`wine: could not load kernel32.dll` (exit 53)** — the prefix still points
  at a previous Proton build; the next launch refreshes it, or delete
  `prefix/` to start over.
- **`title not found`** — set `GAME_DIR` to the folder containing
  `game_scarlett_master.exe`, or pass the path to `./run.sh`.
- **`The portable build requires ... AVX2`** — Tequila's release needs an
  x86-64-v3 CPU.
- **Black window or wrong frames** — try `--console series-x` (default) and
  update `TEQUILA_VERSION`; review `logs/<date>.log` for skip and failure lines.
- **First launch is slow** — Native converts the game's shaders and builds
  pipelines once; run `./run.sh --prepare` ahead of time to do that before
  playing. Allow about 7.5 GB free on the drive with Tequila.

# tequila-runner

Runs the retail Xbox build `game_scarlett_master.exe` (v1.0.2.1) on Linux with
[Proton Wineland](https://github.com/nanomatters/proton-salkim) and
[Tequila](https://github.com/recompdev/tequila), a Windows D3D12 compatibility
runtime with its own desktop launcher.

Tequila supplies the console-only libraries the Xbox GDK title imports
(`xmem.dll`, `d3d12_xs.dll`, `XCRDAPI.dll`, ...) and runs the title's x86-64
code. Its D3D12 calls are translated to Vulkan by vkd3d-proton. Tequila is a
prebuilt release: the launcher downloads a pinned version from GitHub, verifies
its SHA-256 and runs `tequila.exe` in the Proton prefix. Nothing is compiled.

## Quick start

Requirements: x86-64-v3 CPU (AVX2), a Vulkan-capable GPU and driver, `bash`,
`curl`, `unzip`, `sha256sum`, a Proton Wineland build in Steam's
`compatibilitytools.d`, and `winetricks` (for Microsoft's shader compiler).

```bash
./run.sh          # interactive menu
./run.sh --check  # validate paths and print the plan
./run.sh --play   # launch
```

The first launch downloads Tequila 1.1.0 (`tequila-win64.zip`, about 88 MB)
into `./tequila`, creates the Wine prefix and installs `d3dcompiler_47` with
winetricks. Later launches reuse `prefix/` and `state/`.

```
tequila-runner/
├── run.sh        # launcher (settings at the top)
├── tequila/      # pinned Tequila release (downloaded)
├── prefix/       # Proton compatdata; the Wine prefix is prefix/pfx
├── state/        # saves (data/), shader and pipeline caches (cache/)
└── logs/         # one log per launch
```

## Interactive menu

`./run.sh` with no arguments in a terminal opens a small menu: Play, Prepare
shaders (full/balanced/fast), Translate shaders, Check setup, Show command,
Wine settings, Latest log, Update Tequila, Create shortcut. `./run.sh --help`
lists the same actions as command-line options.

## Command line

| Option | Action |
| --- | --- |
| `--play` | launch the title |
| `--check` | validate paths, print the plan and warnings |
| `--dry-run` | print the exact command without starting anything |
| `--prepare MODE` | precompile shaders: `full`, `balanced` or `fast` |
| `--translate` | translate shaders only (no pipelines) |
| `--config` | print Tequila's data and cache paths |
| `--winecfg` | open the prefix's Wine settings |
| `--update` | download the pinned Tequila release again (preserves mods) |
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

`--prepare MODE` runs
`tequila.exe prepare-shaders <game dir> --prepare-mode MODE`. It writes
`state/cache/shaders` using the same prefix and cache as gameplay, so the first
launch does not translate shaders while it plays:

- `full` — request a host pipeline for every translated shader
- `balanced` — also warm compute and shaders from previously drawn pipelines
- `fast` — translate shaders without preparing pipelines

`--translate` translates the title's shaders and reports what the translator
cannot handle yet, without creating pipelines. Preparation takes a while once;
the cache survives updating the launcher and `prefix/`.

## Mods

Native mods (`.dll`, `.asi`) go in `tequila/mods/` beside `tequila.exe`.
Tequila's mod manager stores disabled mods in `tequila/mods/disabled/`.
`--update` and automatic release updates replace the pinned Tequila files but
carry over `tequila/mods/` and other user-added files in `tequila/` (such as
`bindings.ini`, VISE plugins, scripts and settings). Delete `tequila/` to
return to a clean release without local mods.

## Settings

Every value in the `CONFIG` block of `run.sh` can also be set in the
environment:

| Variable | Default | Meaning |
| --- | --- | --- |
| `TEQUILA_VERSION` | `1.1.0` | pinned Tequila release version to download |
| `TEQUILA_DIR` | `./tequila` | downloaded release folder |
| `PROTON_DIR` | newest `proton-wineland-*` | Proton build to run |
| `STEAM_DIR` | `~/.steam/root` | Steam installation (for Proton discovery) |
| `GAME_NAME` | `GTA6.Xbox.v1.0.2.1` | dump folder name |
| `GAME_DIR` | `../$GAME_NAME`, else `~/Games/$GAME_NAME` | read-only game folder |
| `GAME_EXE` | `game_scarlett_master.exe` | title executable |
| `CONSOLE` | `series-x` | console model passed to the title |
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
`LARP_MODS_DIR`, `LARP_MNK_BINDINGS`, `LARP_MFG_UNLOCKER`, `LARP_LOG_FILE`.
`LARP_DLSS_PATH` defaults to
`$HOME/.local/share/proton/components/dlss/310.9.16`,
`LARP_FSR_PATH` and `LARP_XESS_PATH` to
`C:\windows\system32\umu\OptiScaler`, and `LARP_STREAMLINE_DIR` to
`C:\windows\system32\umu\OptiScaler\streamline`.
`LARP_OWNED` defaults to
`9PN4LLBR8RCH,9PLVSSH8849X` (store add-ons the user owns). Other `LARP_*` and
`TEQUILA_*` tuning variables are passed through unchanged.

## Prefix, state and the game folder

The game folder is read-only (immutable on this machine), so all runtime data
stays beside `run.sh`:

| Path | Contents |
| --- | --- |
| `prefix/` | Proton compatdata; **the Wine prefix is `prefix/pfx`** |
| `state/cache/shaders/` | Tequila's translated shader cache |
| `state/cache/pipelines/` | Tequila and vkd3d-proton pipeline cache |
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
- **First launch is slow** — shader translation and pipeline building; run
  `./run.sh --prepare balanced` ahead of time to move that work offline.

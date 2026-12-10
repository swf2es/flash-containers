# flash-containers (moved)

These containers now live in swf2es itself, under [`oracle/containers/`](https://github.com/swf2es/swf2es/tree/dev/oracle/containers). They are run from TypeScript by `oracle/containers.ts` and `oracle/projector.ts`, so nothing has to be put on `PATH`. This repository is archived and no longer updated.

---

# flash-containers

Flash runtimes in podman or docker containers, as references for
[swf2es](https://github.com/swf2es/swf2es): what Flash traces and draws,
run the same way on any Linux machine, and on Windows through WSL2, without
installing Wine or the runtimes on the host.

Each runtime is an image (`images/<runtime>/Containerfile`) and a command
(`bin/<name>-container`, with `bin/<name>-container.ps1` for PowerShell)
that runs it in a container of its own:

| Command | Runtime | Image |
| --- | --- | --- |
| `adl-container` | AIR's adl: the AIR SDK 51.5.1.1's Windows runtime (64-bit) | `adl` |
| `amxmlc-container` | the same SDK's amxmlc (mxmlc for AIR), on Linux's Java | `adl` |
| `fp32-container` | Flash Player 32.0.0.465's Windows projector | `fp32` |
| `fp32-debug-container` | Flash Player 32.0.0.465's Windows debug projector | `fp32` |
| `fp11-container` | Flash Player 11.9.900.170's Windows projector | `fp11` |
| `fp11-debug-container` | Flash Player 11.9.900.170's Windows debug projector | `fp11` |

The Windows runtimes run under Wine 11.0 on a virtual X display, on a base
image they share (`images/wine`). Planned for later: PepperFlash
(`ppapi-container`), Flash's plugin in an old Chromium.

## Licences

This repository's own files (the Containerfiles and scripts) are under the
Apache License 2.0 ([LICENSE](LICENSE)).

**The runtimes are not.** No Adobe or HARMAN binary is in this repository,
nor in anything it publishes: each image downloads its runtime as it is
built, from a pinned version's URL, and the build fails unless the download
has the sha256 the Containerfile pins. By building an image you accept the
licence of what it downloads:

- the AIR SDK (adl image): HARMAN's AIR SDK licence. Its downloads page,
  <https://airsdk.dev>, asks for it to be acknowledged; the SDK's
  `AIR SDK license.pdf` is in the image, at `/opt/airsdk`.
- Flash Player (fp32 and fp11 images): Adobe's Flash Player licence. Adobe
  ended Flash Player in 2020; the projectors come from Adobe's download
  server, or the Internet Archive's copy of the same URL where Adobe's now
  leads to its end-of-life page.
- The Microsoft core fonts the base image installs with winetricks: the
  Microsoft TrueType core fonts EULA.
- Wine (LGPL-2.1), Debian's packages and fonts: their own licences.

The first run of a command builds its image, and asks on a terminal whether
you accept the licences. Elsewhere (scripts, CI) set
`FLASH_CONTAINERS_ACCEPT_LICENSES=yes`, or build once from a terminal with
`--build`.

The repository holds only its own scripts; the images hold the runtimes.
Build them yourself, and never push them to a registry, public or private:
that would redistribute Adobe's and HARMAN's software.

## Requirements

- Linux with podman (rootless is fine) or docker, or Windows with Docker
  Desktop or Podman Desktop (WSL2).
- Network access while an image builds: about 900 MB of packages and the
  runtime's download (the AIR SDK is 600 MB, of which the image keeps 80).
- Disk: the base image is 2.9 GB; adl adds 0.3 GB, each projector image
  0.05 GB.

## Usage

Each command takes its runtime's own arguments, runs it in a new container
(so runs can go in parallel), puts what the runtime writes on stdout and
stderr as it gives them, and exits with its status. A first run builds the
image (and the base image), which takes some minutes; after that a run
starts in under a second.

The current directory is mounted at its own path and the command runs there,
so relative paths work; an absolute path in an argument (or after `=` in
one, or in a comma-separated list there) is mounted at its own path too.
Containers use the host's network, so a runtime reaches servers on the
host's loopback (swf2es's oracle listens on `127.0.0.1`).

```sh
bin/adl-container --build               # build (or rebuild) the image, and stop
bin/adl-container app.xml . -- arg1     # adl <descriptor> [root dir] [-- arguments]
bin/adl-container -nodebug app.xml .
bin/amxmlc-container -output App.swf App.as
bin/adl-container --shell               # bash in the container, on its X display

FLASH_CONTAINERS_TIMEOUT=10 FLASH_CONTAINERS_CAPTURE=2:frame.png bin/fp32-container movie.swf
FLASH_CONTAINERS_TIMEOUT=10 bin/fp32-debug-container movie.swf > traces.txt
```

Killing a command ends its container, even with SIGKILL to its process
group (as swf2es's oracle ends adl): the wrapper holds the container's
standard input open, and the container ends everything in it when that
closes.

### adl

`adl-container` runs `adl64.exe` under Wine. Paths before `--` are given to
adl as Wine sees them (absolute ones on Wine's `Z:` drive).

- Traces need `<diagnostics><traceToConsole>true</traceToConsole></diagnostics>`
  in the descriptor; they come on stderr, lines ending in `\r\r\n`, as adl
  under Wine prints them, and mostly as adl exits (Wine buffers them).
- For hidden runs, `<visible>false</visible>` and `<renderMode>cpu</renderMode>`.
  AIR's windows, and any dialog it opens, stay on the container's display.
- AIR runs one instance of an application id at a time, but each container
  is a machine of its own: the same descriptor can run in several at once.
- Never put an `mm.cfg` in the adl image's Wine profile: with
  `TraceOutputFileEnable` it takes adl's traces away from stderr.

`amxmlc-container` (and the image's `mxmlc`, `compc`, `acompc` and the
rest, through `--shell`) runs the SDK's compilers on OpenJDK 21.

### Flash Player projectors

`fp32-container` and `fp11-container` run a projector on a SWF's path or
URL; the `-debug-` commands run the debug projector, whose traces (written
to `flashlog.txt` through an `mm.cfg` the image keeps) come on stdout as it
writes them. The debug projector's dialogs for uncaught errors are off
(`SuppressDebuggerExceptionDialogs`), so that its errors go to the log; set
`FLASH_CONTAINERS_DIALOGS=1` for them.

A run ends when the projector does (its window closed, or the SWF's
`fscommand("quit")`), or after `FLASH_CONTAINERS_TIMEOUT` seconds, with
status 124. `FLASH_CONTAINERS_CAPTURE="2:a.png,5.5:b.png"` saves the
projector's window as PNGs that many seconds after it opens (the files
relative to the current directory), and `FLASH_CONTAINERS_VNC=5901` serves
the display by VNC on the host's `127.0.0.1:5901`, to watch a run. A
capture is the whole window, its menu bar included.

The debug projectors' logs carry lines of the projectors' own, such as
`Warning: valueOf is not a function`, among a SWF's traces: the
projector writes them, not the SWF.

### With swf2es's oracle

swf2es's `oracle/flash.ts`, and `tests/context3d/oracle.ts`, take adl and
amxmlc from the `ADL` and `AMXMLC` environment variables, which may name
these commands as they are:

```sh
export ADL=$HOME/Projects/github.com-swf2es/flash-containers/bin/adl-container
export AMXMLC=$HOME/Projects/github.com-swf2es/flash-containers/bin/amxmlc-container
SWF2ES_FLASH_FRESH=1 node tests/player/run.ts --update some-case
node oracle/flash.ts file.swf 3 1 3
```

How the image compares with the host's adl, which drew swf2es's references
(Wine 11.0 from flathub, under Xwayland), on the player's 486 cases that
finish: see "Against a desktop's adl" below.

## The base image

`images/wine`: Debian 13 (`debian:trixie-slim`, pinned by digest), and

- Wine from WineHQ's repository, `winehq-stable` 11.0.0.0~trixie-1, its
  key pinned by hash: the version of the flatpak `org.winehq.Wine` the
  references were drawn with.
- A 64-bit prefix, booted at build time, with winetricks' (pinned by hash)
  `corefonts` and Windows XP's version, as that prefix has; Mono and Gecko
  left out. wineboot copies Wine's DLLs into the prefix: those the same as
  Wine's become links to them, which saves 1.3 GB.
- Fonts for fontconfig, which Wine falls back to: the families the flatpak's
  Wine sees, from its runtime and the host (DejaVu,
  Liberation, GNU FreeFont, TeX Gyre, URW base35, Noto with CJK and emoji,
  Carlito, Caladea, Droid, Open Sans, STIX, PT Sans, Padauk, Vazirmatn,
  Rachana, Meera).
- Xvfb (with Mesa's llvmpipe for GL), or Weston and Xwayland on a GPU,
  listening only on its socket file:
  containers have the host's network, whose abstract sockets the host and
  other containers share, so each picks a display number free there.
- Sound: PipeWire with a null sink, which keeps a sound's time by the
  system clock, so that `SOUND_COMPLETE` and `SoundChannel.position` follow
  real time as with a sound card. ALSA's default is a null device, so that
  nothing prints ALSA's errors among the traces.
- `en_US.UTF-8`; the time zone is `TZ`, or the host's zone if `TZ` is unset.

## Against a desktop's adl

Run on swf2es's player cases (`tests/player/run.ts --update`, every case
that is not a known gap: 488, of which 2, `air-float` and
`bitmap-encode-jpegxr`, do not finish in the host's adl either), the
container gives byte for byte what the host's adl gives today for every
case but filter-menu (see below). Of the checked-in references, drawn over
time with the host's adl, 462 match the container exactly; of the other 24,
23 are what the host's adl itself no longer gives:

- 23 cases (AVM1 `Number.toString` with a radix, LocalConnection's order,
  3D, filters, `drawTriangles`, text measurement, a font query): the host's
  adl and the container agree, and both differ from the reference, which an
  older host setup drew.
- filter-menu: device text under a bevel, where some pixels differ by 1 in
  a channel. AIR draws device text through Wine's X11 driver, whose result
  follows the X session: the X server (XRender on Xwayland or Xvfb) and the
  desktop's Xft settings (`Xft.rgba`, `Xft.hintstyle`) both move it. The
  host's adl on a plain Xvfb on the host gives the container's pixels
  exactly; on the desktop's Xwayland it gives others, and the reference has
  those of the desktop it was drawn on.

So the container reproduces a desktop's adl except where the desktop's X
session shows through in device text, and gives the same on every machine.

Startup: a run of a small AIR application, from command to exit, takes
about 0.9 s in the container (rootless podman), against 1.0 to 1.3 s with the
host's flatpak Wine (3.3 s cold).

## GPU and Stage3D

By default the images draw on the CPU: Xvfb with Mesa's llvmpipe, the same
on every machine. In `renderMode` direct, AIR's Stage3D runs on Direct3D 9
through Wine's wined3d, there on llvmpipe, and differs from a GPU's in the
last bit: on swf2es's Context3D probes against AIR (`tests/context3d/oracle.ts`),
14 of 18 match the references drawn on a desktop GPU, and 4 differ
(blending's rounding by 1, a mipmap level's interpolation, an antialiased
back buffer read back smaller, a cube texture's mip level). `driverInfo` is
`DirectX9` there, and `DirectX9Ex` on a GPU.

For Stage3D, give the container a GPU's render node:

```sh
FLASH_CONTAINERS_GPU=/dev/dri/renderD128 bin/adl-container app.xml .
```

The display is then Xwayland on a headless Weston drawing on that GPU with
Mesa's driver in the image (Intel, AMD, and others Mesa drives), and
Stage3D runs on it: on an Intel GPU (Mesa's iris, as the desktop's), every
probe tried matches the references, and `driverInfo` is `DirectX9Ex`.
`ls -l /dev/dri/by-path` tells which node is which GPU. NVIDIA's own driver
is not in the image, so an NVIDIA GPU does not work this way (its node
fails in Weston); that would take NVIDIA's container toolkit and its
userspace in the image. Linux only: Docker Desktop on Windows has no render
nodes to give.

## Environment

| Variable | Meaning |
| --- | --- |
| `FLASH_CONTAINERS_ENGINE` | `podman` or `docker` (default: podman if installed, else docker) |
| `FLASH_CONTAINERS_ACCEPT_LICENSES` | `yes`: accept the runtimes' licences when an image is built |
| `FLASH_CONTAINERS_BUILD_ARGS` | more arguments for the engine's `build` |
| `FLASH_CONTAINERS_RUN_ARGS` | more arguments for the engine's `run` |
| `FLASH_CONTAINERS_IMAGE` | an image to run in place of the one built from `images/` |
| `FLASH_CONTAINERS_TIMEOUT` | end the runtime after that many seconds (status 124) |
| `FLASH_CONTAINERS_SCREEN` | the virtual display, as Xvfb's `-screen` (default `1920x1080x24`) |
| `FLASH_CONTAINERS_GPU` | a GPU's render node, `/dev/dri/renderD<n>`: draw on it (see "GPU and Stage3D") |
| `FLASH_CONTAINERS_CAPTURE` | projectors: `<seconds>:<file.png>[,...]`, the window as PNGs |
| `FLASH_CONTAINERS_VNC` | projectors: a VNC server on that port of the host's loopback |
| `FLASH_CONTAINERS_DIALOGS` | debug projectors: `1` for the dialogs for uncaught errors |

An image's tag is a hash of its sources, its base's and `images/common`, so
a change to them builds it again on the next run.

## Engines and SELinux

- **Rootless podman** (and rootless docker): the container's root is you,
  so what a runtime writes to a mount is yours.
- **Rootful docker**: the entrypoint runs the runtime as your user
  (`HOST_UID`, `HOST_GID`).
- **SELinux**: containers run with label confinement off
  (`--security-opt label=disable`), as toolbox's do. The other way, a `:z`
  or `:Z` mount, relabels the mounted tree on the host, which for a
  directory under your home would relabel your files; the wrappers never
  do that. A run of `adl-container` under rootless podman logs no AVC
  denial (`ausearch -m avc -ts recent`).

## Windows

The `.ps1` commands run the same Linux image with Docker Desktop or Podman
Desktop (WSL2):

```powershell
$env:FLASH_CONTAINERS_ACCEPT_LICENSES = "yes"
.\bin\adl-container.ps1 app.xml . '--' 1234
```

- Write adl's `--` quoted, `'--'`: PowerShell takes a bare `--` for itself.
- The current directory is mounted at `/work`; an absolute Windows path in
  an argument is mounted and rewritten to the container's path.
- Reaching the host's loopback needs host networking: Docker Desktop 4.34 or
  later with "Enable host networking" (Settings, Resources, Network), or
  WSL2's mirrored networking for Podman.
- A killed PowerShell does not end its container: set
  `FLASH_CONTAINERS_TIMEOUT` for unattended runs.
- Check out the repository with LF line endings (`.gitattributes` asks for
  them): the scripts copied into the images are bash, and the image tags
  hash the files as they are.

## Layout

```
bin/<name>-container        the commands (bash)
bin/<name>-container.ps1    the same for PowerShell
bin/lib/common.sh, .ps1     what they share: building, mounts, running
images/wine/                the base image: Wine, the prefix, fonts, sound
images/adl/                 adl and the AIR SDK's compilers
images/fp32/, images/fp11/  the projectors
images/common/              what the images share: the X display, the
                            entrypoints' helpers, the projectors' entrypoint
```

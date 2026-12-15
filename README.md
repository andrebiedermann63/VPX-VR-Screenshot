<p align="center">
  <img src="docs/images/capture.png" alt="VPX VR Screenshot" width="128">
</p>

<h1 align="center">VPX VR Screenshot</h1>

<p align="center">
  <b>Automatic VR pictures and videos of your Visual Pinball X tables – without putting on a headset.</b>
</p>

<p align="center">
  <a href="https://www.youtube.com/watch?v=-NiA-3lq7Yg">
    <img src="https://img.youtube.com/vi/-NiA-3lq7Yg/maxresdefault.jpg" alt="Demo video on YouTube" width="640">
  </a>
  <br><i>Demo video on YouTube (1:23)</i>
</p>

Every VR pinball collection needs pictures for the frontend or launcher, and taking them by hand means one table after the other with the headset on. **VPX VR Screenshot** does it on its own: a small virtual VR headset takes the place of your real one, VPX loads each table, a game is started, the table is aligned and the picture is saved. Room, cabinet, playfield and backglass look exactly as in VR, and every table is seen from the same camera.

The pictures are made for the **[VPX VR Launcher](https://github.com/andrebiedermann63/VPX-VR-Launcher)**: portrait 2:3, saved next to each table with the same name. They work just as well for PinUP Popper or any other frontend.

> **New in version 24:** the **new folder structure of VPX 10.9 – one folder per table** – is supported. The table list may name the table as `Folder\Table.vpx`; the old form `Table.vpx` keeps working, and both can be mixed.

<p align="center">
  <img src="docs/images/example-pictures.jpg" alt="Example pictures" width="900">
</p>

<p align="center">
  <img src="docs/images/setup-window.jpg" alt="Settings window with live preview" width="760">
  <br><i>The settings window: camera values, saved camera positions and the live preview.</i>
</p>

**Product sheet (PDF):** [English](docs/VPX-VR-Screenshot-Product-Sheet-EN.pdf) · [Deutsch](docs/VPX-VR-Screenshot-Produktblatt-DE.pdf)

## Features

- **No headset needed** – a virtual OpenXR headset stands in for your real one, only for the VPX instances the tool starts. Your VR setup and your SteamVR/OpenXR selection stay untouched.
- **Same camera for every table** – height, distance, tilt and field of view are fixed, and every table is aligned automatically (like Numpad 5 in VPX) before the picture is taken.
- **Live preview** – drop a table on the settings window and fine-tune the camera while the preview refreshes every few seconds.
- **Saved camera positions** – store the camera under a name and load it again with one click; `(Standard)` brings back the factory values.
- **Fully automatic batch** – credits, game start, alignment, picture, next table: about 30 s per table. Only missing pictures are created.
- **Pictures or videos** – PNG in any size with supersampling, or short MP4 (H.264) / OGV (Ogg Theora) clips with a smooth camera swing, in demo mode or with a running game.
- **Robust** – hanging tables and script error dialogs are skipped, leftover PinUP and B2S programs are closed, and your VPX settings are restored afterwards.
- **Independent of your headset settings** – moved the table up or down while playing? Table height and size are pinned for every capture, so the pictures stay the same.
- **Several VPX versions** – up to four VPX programs (variants A-D, e.g. 10.8 GL and 10.9); a table list (e.g. the launcher's `tables.csv`) says which table uses which. A table is never captured with the wrong program: if its program is missing, it is skipped and listed.
- **One folder per table (VPX 10.9)** – tables in their own folders (`Tables\Checkpoint (Data East 1991)\Checkpoint (Data East 1991)2.1.vpx`) are found, and the table list may contain `Folder\Table.vpx`. The picture is still named after the table file only, e.g. `Checkpoint (Data East 1991)2.1.png`.
- **Start files (.bat)** – a `<table>.bat` beside the table (e.g. Spike2Vpx for Stern SPIKE 2 tables) is started instead of VPX; the tool finds the VPX it starts, captures it and waits until the .bat has cleaned up (new in 28, tested with Stern SPIKE 2 tables of Spike2Vpx).
- **English and German** – settings window in both languages, window size Normal / Large / Double.

## Requirements

- Windows 10 or 11, 64-bit, a DirectX 11 graphics card
- [Visual Pinball X](https://github.com/vpinball/vpinball) **10.9**, **10.8.1** (`VPinballX_BGFX64.exe`, Direct3D 11 backend) or **10.8** (`VPinballX_GL64.exe` with [OpenComposite](https://gitlab.com/znixian/OpenOVR))
- VR enabled in VPX (*Enable VR* = Enabled or Autodetect)
- No VR headset is needed for the captures

Tested with VPX 10.8 (GL, OpenComposite) and VPX 10.8.1 (BGFX) on Windows 11 with an RTX 4090. VPX 10.9 (BGFX) works as a variant and with one folder per table; its support is new and still marked *untested* in the settings window.

## Installation

1. Download the latest zip from **[Releases](https://github.com/andrebiedermann63/VPX-VR-Screenshot/releases/latest)**.
2. Unzip it to a fixed place, e.g. `C:\VPX-VR-Screenshot`.
3. Double-click **`Setup.exe`** and follow the tab **Getting started**: VPX program, self test, tables folder and pictures folder.
4. Drop a table on the window, wait for the preview and adjust the camera. Then click **Capture all tables**.

> **Windows SmartScreen:** on the first start Windows may show *“Windows protected your PC”*, because the exe is new and not signed.
> This is normal for small open-source tools. Click **More info → Run anyway**. The complete source code is in this repository.

> **Do not run the tool as administrator.** An elevated VPX ignores the virtual headset; the batch refuses to run elevated.

The complete user guide is in [`dist/README.md`](dist/README.md) (German: [`dist/README.de.md`](dist/README.de.md)); it is also part of the download.

## Usage

| What | How |
|---|---|
| Settings and live preview | `Setup.exe` (drop a `.vpx` on the window or on `Setup.exe`) |
| Capture all tables | *Capture all tables* in the Setup window, or `Capture.exe` |
| Recreate all pictures | `Capture.exe -Force` |
| Keep pictures of removed tables | `Capture.exe -KeepOrphans` |
| Only the tables of one VPX variant | `Capture.exe -Variant C` (or Setup, tab VPX) |
| Preview mode without a window | Drop a table on `Tune.bat` |
| If your antivirus blocks the exe files | `Setup.bat` and `Capture.bat` do the same |
| Cancel a running batch | `Ctrl+C` in the console window |
| Check the virtual headset | `runtime\SelfTest.exe` (`/video` or `/ogv` tests the video encoders) |

Results: `<table name>.png` (or `.mp4` / `.ogv`) in the pictures folder, or next to each table with the option *The pictures are in the tables folder*. Each run also writes `capture-log.csv`, `capture-batch.log` and `vpxcapture-runtime.log`.

## How it works

VPX talks to VR headsets through OpenXR. `vpx_xr_capture.dll` is a minimal, headless OpenXR runtime (Direct3D 11 and OpenGL). The batch activates it only for the VPX process it starts, through the `XR_RUNTIME_JSON` environment variable. The runtime reports a fixed head pose from `runtime\vpxcapture.ini`, presses the VPX keys for credits, start and *Align VR view*, then saves the left-eye image as PNG (or encodes a video) and ends VPX. Details: [`docs/TECHNICAL.md`](docs/TECHNICAL.md).

## Building from source

The release zip contains the compiled DLL, `SelfTest.exe` and the two starters `Setup.exe` / `Capture.exe`; building is only needed if you want to change the code.

**Visual Studio 2022 + CMake:**

```bat
cmake -B build -A x64
cmake --build build --config Release
```

The DLL and `SelfTest.exe` are copied to `dist\runtime\`, `Setup.exe` and `Capture.exe` to `dist\`. Copy `dist\Capture-Settings.example.ini` to `Capture-Settings.ini` and `dist\runtime\vpxcapture.example.ini` to `vpxcapture.ini`; the `dist` folder is then the complete tool.

The releases are built and published by GitHub Actions (`.github/workflows/release.yml`, see [`docs/TECHNICAL.md`](docs/TECHNICAL.md#releases)).

**llvm-mingw (cross-compiling, how the releases are built):** see [`docs/TECHNICAL.md`](docs/TECHNICAL.md#building).

## Project layout

| Path | Content |
|---|---|
| `src/` | OpenXR runtime (`vpx_xr_capture.cpp`), Theora writer, self test, starters with icons (`src/launcher/`) |
| `dist/` | Scripts, settings window, language files, runtime manifest and default settings – the tool itself |
| `third_party/` | OpenXR headers (Apache 2.0), libtheora and libogg (BSD) |
| `docs/` | Technical notes and images |

## Related

- **[VPX VR Launcher](https://github.com/andrebiedermann63/VPX-VR-Launcher)** – VR table launcher for Visual Pinball X that shows these pictures and videos.

## License

[MIT](LICENSE) © 2026 Andre Biedermann (Speedygonzales).
Included libraries keep their own licences, see [`THIRD-PARTY-NOTICES.txt`](THIRD-PARTY-NOTICES.txt).

Visual Pinball X, the tables, their artwork and the PinUP / B2S programs belong to their respective authors and are not part of this project.

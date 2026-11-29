# Changelog

Versions are whole numbers; Git tags are `v<number>`.

## 19 – first public release (2026-11)

First version published on GitHub, under the MIT licence.

- Camera presets: save the camera under a name and load it again (Setup, Camera tab). `(Standard)` restores the factory values and replaces the former *Camera defaults* button.
- Fixed: the default `runtime/vpxcapture.ini` of a new installation was missing its `[Video]` section header (since version 10). The settings worked through their defaults, but the file was confusing. Existing installations are not affected.
- New starters **`Setup.exe`** and **`Capture.exe`** with their own icons; they do the same as `Setup.bat` / `Capture.bat`, which stay as an alternative (e.g. if an antivirus blocks the exe files).
- Getting started: the text of step 1 is shorter, so it is no longer cut off.
- All comments and the default ini file are now in English; the old `Diagnose` script (a one-off crash test from early versions) was removed.

## Development history (before the public release)

- **18** – VR table height and size stay fixed: a reference is written into the VPX settings for every capture, so moving the table with the real headset no longer changes the pictures.
- **17** – window size Normal / Large / Double for the settings window.
- **16** – better OGV quality (Theora speed level 2, own bitrate setting, default 24 Mbit/s).
- **15** – Ogg Theora (`.ogv`) as second video format, e.g. for launchers made with Godot.
- **14** – PinUP helper programs are recognised by name prefix (`PinUpDisplayX.exe`, `PinUpPlayer160y.exe`); the batch refuses to run as administrator.
- **13** – cleanup of helper programs reworked (before/after each table and after the last one).
- **12** – leftovers of an interrupted run are ended when the batch starts.
- **11** – videos can start a game and launch the ball (`KeysAtStart`, default `Up(1.5)`).
- **10** – video mode: short MP4 per table with a camera swing (Media Foundation, hardware encoder when available).
- **09** – tables with a script error dialog are skipped after 10 s instead of waiting for the timeout.
- **08** – helper programs started by tables (PinUP, B2S) are closed after each table.
- **07** – VPX 10.8 (GL) support through OpenComposite; key presses with SendInput for DirectInput; window watcher closes VPX when it falls back to the editor.
- **06** – one alignment right after the game start instead of three.
- **0.1 – 0.5** – first versions: virtual OpenXR headset for VPX 10.8.1, settings window with live preview, pictures in the tables folder, key sequence with hold times, automatic focus handling.

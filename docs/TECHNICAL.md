# Technical notes

How VPX VR Screenshot works inside, the decisions behind it and the pitfalls found during development. For using the tool, see [`dist/README.md`](../dist/README.md).

## Overview

| Part | File(s) | Role |
|---|---|---|
| Virtual headset | `src/vpx_xr_capture.cpp`, `src/theora_writer.h` → `runtime/vpx_xr_capture.dll` | Minimal headless **OpenXR runtime** for Direct3D 11 and OpenGL. Reports a fixed head pose and field of view from `runtime/vpxcapture.ini`, saves the left-eye image as PNG (WIC) or encodes a video (MP4 through Media Foundation, OGV through libtheora), then ends the process. |
| Runtime manifest | `dist/runtime/vpxcapture_runtime.json` | Points the OpenXR loader to the DLL. Activated per process with `XR_RUNTIME_JSON`, so the system runtime stays untouched. |
| Starters | `src/launcher/` → `Setup.exe`, `Capture.exe` | Small C programs with the icons and an `asInvoker` manifest. `Setup.exe` starts `Setup.ps1` hidden (a dropped table is passed on as `-Table`), `Capture.exe` runs `Capture-Tables.ps1` in its console with all parameters and waits for a key at the end. Both use Windows PowerShell from the system folder. The `.bat` files do the same. |
| Self test | `src/selftest.cpp` → `runtime/SelfTest.exe` | Loads the DLL directly (`xrNegotiateLoaderRuntimeInterface`) and replays the VPX call sequence with a real D3D11 device. `/video` and `/ogv` test the encoders, `/nopause` skips the final key press. |
| Batch | `dist/Capture-Tables.ps1`, `Capture.exe` / `Capture.bat`, `Tune.bat` | Loops over the tables, starts VPX with the environment variables, handles timeout, skip-existing, orphan deletion, helper programs and script error dialogs. Backs up and restores the VPX settings. Tune mode = periodic pictures without exit. |
| VPX variants | `dist/VpxVariants.ps1` | Shared by Setup and batch: variants A-D (program, type, options, settings file), automatic settings file, table list (CSV) reader, variant of a table. |
| Settings window | `dist/Setup.ps1`, `Setup.exe` / `Setup.bat`, `dist/lang/*.psd1` | WinForms (Windows PowerShell 5.1), tabs Getting started / Camera / Capture / Video / VPX / Batch, live preview. Saves immediately. Localized (English default, German). |
| Settings | `runtime/vpxcapture.ini` (camera, picture, timing, keys), `Capture-Settings.ini` (paths, batch options, language), `Camera-Presets.ini` (saved camera positions) | Read and written with the Win32 profile API. The runtime ini is re-read every 0.5 s while VPX runs. |

## Runtime sequence (one VPX session)

1. **Startup.** The DLL offers `XR_KHR_D3D11_enable`, `XR_KHR_opengl_enable`, `XR_KHR_win32_convert_performance_counter_time`, `XR_KHR_composition_layer_depth` and accepts `XR_EXT_debug_utils`. VPX creates a STAGE space, colour and depth swapchains (texture array of 2, typeless textures), a UI swapchain and actions. Actions are stubs that are always inactive.
2. **Game start** after `[Game] StartAt` seconds (default 12): the key sequence `KeySequence` (default `5*4, Enter`) is sent, then the runtime waits `WaitAfterStart` seconds (default 5).
3. **Alignment**, once, right after the game start (without a game start after `[Capture] RecenterAt` seconds): the runtime presses VPX's *Align VR view* key (Numpad 5) and reports a *neutral* pose for a moment (X = 0, Z = 0, yaw/roll = 0), so the alignment is identical for every table. After that, X/Z/yaw/roll act as offsets.
4. **Capture**, at the earliest after `[Capture] Delay` seconds: the swapchain image released two frames earlier is copied (it may still be in flight on the BGFX render thread). With supersampling, VPX renders at `Supersample` × size and the picture is reduced with a box filter in linear light. PNG through WIC, then `TerminateProcess`.
5. **Thread safety.** `ID3D11Multithread::SetMultithreadProtected(TRUE)` is set on the application's device, because the readback runs on VPX's thread while BGFX renders on another one.

### Keys and focus

- VPX 10.8.1 (SDL): `PostMessage(WM_KEYDOWN/UP)` with the correct scan code in `lParam` to the VPX windows of the own process (`KeyMethod = post`).
- VPX 10.8 (DirectInput): real key presses with `SendInput` and scan codes (`KeyMethod = sendinput`). The VPX window must have the focus: ALT tap, `AttachThreadInput`, `BringWindowToTop` / `SetForegroundWindow` / `SetFocus`, a mouse click into the window centre; the focus must hold 2.5 s (up to 3 attempts). The previous foreground window gets the focus back afterwards.
- The batch sets `VPXCAPTURE_KEYMETHOD` from the VPX version; a non-empty `[Advanced] KeyMethod` wins.
- Key sequence syntax: `Key*N`, `wait:2`, `Key(1.5)` (hold), names `0-9`, `a-z`, `Enter`, `Space`, `Esc`, arrows (extended scan codes), `LShift`, `RShift`, `Numpad0-9`, `F1-F12`, or `sc:0x1C`.

### OpenGL / VPX 10.8

VPX 10.8 speaks OpenVR. With OpenComposite (OpenVR → OpenXR) it reaches this runtime. OpenComposite first creates a temporary D3D11 session and destroys it, then a GL session on the first submit; queued events of the destroyed session are purged (OpenComposite asserts on them). GL readback uses `glGetTextureSubImage` for one layer when available (otherwise `glGetTexImage`), with a vertical flip, and retries on the next frame if no GL context is current.

### Video mode

`CaptureMode = video` → `VPXCAPTURE_MODE`. Video size, supersampling 1, frame pacing = video frame rate, no key sequence unless `[Video] StartGame = 1` (then `KeysAtStart`, default `Up(1.5)`, is sent right before the recording; recording starts after the keys are released).

After the alignment the camera is placed at −`OrbitDegrees`; after `Delay` and at least 1 s of settling, the display time of the current frame becomes time 0. The camera rotates around a vertical axis through a pivot `PivotDistance` metres ahead, angle −A·cos(π·u), u = 0…1. Every frame is read back two frames later and queued to an encoder thread:

- **MP4:** Media Foundation SinkWriter, RGB32 → H.264, hardware encoder first with software fallback (also when the first frame fails). Media Foundation is loaded at run time, so N editions of Windows can still make pictures.
- **OGV:** `theora_writer.h`, BGRA → BT.601 limited Y'CbCr 4:2:0, frame size padded to 16 with a picture region, target bitrate (`OgvBitrateMbps`, default 24), speed level 2, keyframe shift 6, last frame flagged as end of stream.
- **Constant frame rate:** output frame n takes the newest recorded frame with time ≤ n / fps; padded at the end.

## Batch details

- **VPX variants A-D** (since 20, `VpxVariants.ps1`). Keys in `[Pfade]`: variant A keeps the old names (`VpxLabel`, `VpxExe`, `VpxVersion`, `VpxArguments`, `VpxIni`), B-D add `_B`/`_C`/`_D`. `VpxVersion` is the **type**, and the type decides everything version-specific:

  | Type | Keys sent with | Default options | Settings file (automatic) | Fixed VR keys |
  |---|---|---|---|---|
  | `10.8` (GL, OpenComposite) | SendInput (DirectInput) | `-minimized -play` | `%APPDATA%\VPinballX\VPinballX.ini` | TableZ, Slope, Scale… |
  | `10.8.1` (BGFX) | PostMessage | `-play` | `%APPDATA%\VPinballX\10.8\VPinballX.ini` | TableZ, LockbarWidth/Height |
  | `10.9` (BGFX, **untested**) | PostMessage + environment `SDL_WINDOWS_RAW_KEYBOARD=0` | `-play` | `%APPDATA%\VPinballX\10.9\VPinballX.ini` | RoomOffsetZ, TableOffsetY/Z, SeatedTilt, OverrideLockbarWidth/Height, LockbarWidth/Height, ScreenPlayerX/Y |

  VPX 10.9 reads the keyboard with SDL raw input by default (`Input.RawKeyboard`, `src/core/player.cpp`); raw input does not see posted `WM_KEYDOWN`. The environment variable `SDL_WINDOWS_RAW_KEYBOARD=0` (documented there as override) switches it to window messages, only for the VPX started by the batch. In 10.9 *Align VR view* (`VRDevice::RecenterRoom`) sets `RoomOffsetX/Y` and `RoomYaw` from the head pose plus `Player.ScreenPlayerX/Y`; `RoomOffsetZ` and the table offsets stay, hence the fixed keys above.
  Automatic settings file: the `%APPDATA%` path of the type, then `VPinballX.ini` in the program folder; `VpxIni` overrides it. A variant is usable only if program **and** settings file exist (`Problem`: `no-program`, `exe-missing`, `ini-missing`).
- **Table list** (`TablesCsv`, only read): `;`-separated, UTF-8 with/without BOM or ANSI (Windows-1252, chosen when the bytes are not valid UTF-8), quotes with doubled `"`, line breaks inside quotes allowed. Columns found by header name, case-insensitive: `Filename` (required), `VPX` (optional). `Filename` is `Table.vpx` or `Folder\Table.vpx` (`/` accepted), relative to `TablesDir`; absolute paths, `.`/`..` and more than one folder level are rejected (line ignored and logged; a scanned table with that file name is skipped). Matching, case-insensitive: 1. path relative to `TablesDir`, 2. a line without folder with the same file name (found in any folder, as before), 3. the only line with this file name but another folder (renamed folder, logged); several such lines = skipped. A path listed twice: the first line wins (logged). Lines whose `.vpx` is not found are logged (only for a whole run without filter). The batch still finds the tables by scanning `TablesDir` recursively; the list only gives the variant. Pictures are named after the file name without folder, so the same name in two folders gives one picture (warning). Empty `VPX` or table not in the list = A; without a list all tables are A. Unknown letters are skipped, never captured with A.
- **Order and filter.** The tables are sorted by variant (A, B, C, D, unknown last), then by path. `-Variant C` / `[Optionen] VariantFilter` keeps only one variant; a single table (`-Table`, preview) is never filtered.
- **Settings backup.** The settings files of all variants used in the run (plus `VPinballX.ini` in their program folders) are backed up before the first table and restored at the end. A leftover `*.vpxcapture-backup` from an interrupted run is restored first, also for variants not used in this run.
- **Fixed VR table height/size.** VPX 10.8 saves `[PlayerVR] Slope, Orientation, TableX/Y/Z` when it exits; the alignment only resets TableX/Y/Orientation, so TableZ (table up/down) and the scale keys survive. The batch stores a reference per VPX type in `Capture-Settings.ini`, section `[VRReference_<type>]` (10.8: `PlayerVR.TableZ, Slope, ScaleToFixedWidth, ScaleAbsolute, ScaleRelative`; 10.8.1: `PlayerVR.TableZ`, `Player.LockbarWidth, LockbarHeight`; 10.9: see the table above, section `[VRFixed_10.9]` with the VPX defaults, never taken from the VPX settings, so 10.9 pictures do not depend on sessions with the real headset; for the other types, keys missing in the reference are taken from the VPX settings), and writes it into the settings file of a variant before its first table (only that file). Off with `[Optionen] FixVrTable = 0`.
- **Window watcher.** The windows of the started VPX process are enumerated every 0.5 s. If `Visual Pinball Player` was seen and has been gone for 3 s while VPX still runs (back in the editor), VPX is closed (`CloseMainWindow`, after 8 s `Stop-Process`).
- **Script error dialogs.** A `Script Runtime Error` window or a `VBScript` message box of the VPX process that stays open for `ErrorDialogWait` seconds (default 10) ends the table with status `script-error`.
- **Helper programs** (`CloseAfterTable`, default `B2SBackglassServerEXE, PinUpDisplay, PinUpPlayer`, matched as name prefixes): leftovers are ended once at batch start (PinUP programs are left alone while `PinUpMenu`, the Popper frontend, runs); instances that still run after that are protected. After each table: 3 s grace, then all unprotected instances are ended; before each table and 5 s after the last one again. `taskkill /T /F` as fallback; `STILL RUNNING` in the log means the program runs elevated.
- **Not elevated.** The OpenXR loader ignores `XR_RUNTIME_JSON` for elevated processes (OpenComposite then fails with `XR_ERROR_FORM_FACTOR_UNAVAILABLE`), so the batch refuses to run as administrator and Setup shows a warning.
- **Logs:** `capture-log.csv` (one line per table; `skipped-variant` for tables skipped because of their variant), `capture-batch.log` (all variants at the start, per table variant/type/key method/settings file and the command, window titles, how VPX ended, at the end the summary of skipped tables with reasons), `vpxcapture-runtime.log` (runtime details, focus).

### Environment variables (batch → runtime)

| Variable | Meaning |
|---|---|
| `XR_RUNTIME_JSON` | Path of `vpxcapture_runtime.json` (OpenXR loader) |
| `VPXCAPTURE_INI` | Runtime settings file |
| `VPXCAPTURE_OUT` | Output file (`.png`, `.mp4` or `.ogv`; the extension selects the encoder) |
| `VPXCAPTURE_LOG` | Runtime log file |
| `VPXCAPTURE_MODE` | `picture` or `video` |
| `VPXCAPTURE_TUNE` | Tune mode (periodic pictures, no exit) |
| `VPXCAPTURE_DELAY`, `VPXCAPTURE_EXIT`, `VPXCAPTURE_RECENTER`, `VPXCAPTURE_GAMESTART` | Override the corresponding ini values (used by the self test) |
| `VPXCAPTURE_KEYMETHOD` | `post` or `sendinput` |
| `VPXCAPTURE_VERBOSE` | More logging |

## Pitfalls

- **VPX 10.8.1 build 6482 crashes with `-Ini <file>`** (access violation before logging starts). The batch therefore uses the normal VPX settings; `-UseCaptureIni` is optional.
- **Older 10.8.1 builds use other VR setting names** (`Orientation`, `TableX/Y/Z` instead of `HeadSetOrientation`, `HeadSetX/Y`, `TableOffsetY/Z`). The automatic alignment makes the tool independent of both.
- In VR mode VPX does **not** pause when its window loses focus. VPX takes the focus when it starts, so the Setup window has to be brought back with ALT+TAB; doing it automatically was not reliable.
- The **self test** must disable alignment and game start, otherwise it never captures within its time limit.
- **Windows PowerShell 5.1:** `$PSScriptRoot` is not available in `param()` defaults; `.psd1` language files must be UTF-8 **with BOM**; the scripts are kept ASCII.
- **Settings files** are read and written with the Win32 profile API (ANSI) by both the window and the batch, so paths with umlauts stay intact. The section names `[Pfade]` and `[Optionen]` in `Capture-Settings.ini` are German for historical reasons and kept for compatibility.
- Other OpenXR tools (OpenXR Toolkit, OpenKneeboard, …) hook into every OpenXR application as implicit API layers and can interfere.

## Building

**Visual Studio 2022 + CMake** (see `CMakeLists.txt`): `cmake -B build -A x64` and `cmake --build build --config Release`. With MSVC, libtheora is built without its x86 SIMD code (GCC-style inline assembly).

**llvm-mingw** (how the releases are built, cross-compiled on Linux with llvm-mingw 20241119 ucrt, statically linked, no VC++ redistributable needed):

```sh
mkdir -p obj
# libtheora + libogg (C, with x86 SIMD)
for f in third_party/libtheora/lib/*.c third_party/libtheora/lib/x86/*.c; do
  case $f in *encoder_disabled.c) continue;; esac
  x86_64-w64-mingw32-clang -O2 -w -DOC_X86_ASM -DOC_X86_64_ASM -Ithird_party/libtheora/include -Ithird_party/libogg/include -Ithird_party/libtheora/lib -c $f -o obj/$(basename $(dirname $f))_$(basename $f .c).o
done
for f in third_party/libogg/src/*.c; do
  x86_64-w64-mingw32-clang -O2 -w -Ithird_party/libogg/include -c $f -o obj/ogg_$(basename $f .c).o
done
# runtime DLL
x86_64-w64-mingw32-clang++ -std=c++20 -O2 -Wall -shared -static -Ithird_party -Ithird_party/libtheora/include -Ithird_party/libogg/include src/vpx_xr_capture.cpp obj/*.o -o dist/runtime/vpx_xr_capture.dll -ld3d11 -ldxgi -lole32 -luuid -luser32 -lopengl32 -lwindowscodecs -lmfuuid -Wl,--kill-at
# self test
x86_64-w64-mingw32-clang++ -std=c++20 -O2 -Wall -static -municode -Ithird_party src/selftest.cpp -o dist/runtime/SelfTest.exe -ld3d11 -ldxgi -lole32 -luuid
# starters with icons
cd src/launcher
x86_64-w64-mingw32-windres -DLAUNCHER_SETUP launcher.rc -O coff -o ../../obj/setup_res.o
x86_64-w64-mingw32-windres launcher.rc -O coff -o ../../obj/capture_res.o
x86_64-w64-mingw32-clang -O2 -Wall -static -municode -mwindows -DLAUNCHER_SETUP launcher.c ../../obj/setup_res.o -o ../../dist/Setup.exe -lshell32
x86_64-w64-mingw32-clang -O2 -Wall -static -municode launcher.c ../../obj/capture_res.o -o ../../dist/Capture.exe
```

The DLL imports only system DLLs that exist on every Windows edition (check with `llvm-objdump -p`). `third_party/libogg/include/ogg/config_types.h` is hand-written for this build.

## Releases

Built and published by GitHub Actions, `.github/workflows/release.yml` (runs on `windows-latest`):

- **Trigger:** a push to `main` that changes `dist/VERSION.txt`, `RELEASE-NOTES.md` or the workflow file, or by hand (*Actions → Release → Run workflow*; the option *Only build* gives the zip as a download without publishing).
- **Gate:** the version is read from `dist/VERSION.txt` (the only place of the version number; the starters get it through `-DVPX_VERSION`). Published only if the release `vNN` does not exist yet **and** the first line of `RELEASE-NOTES.md` is exactly `<!-- VPX-VR-Screenshot NN -->`; otherwise the run ends quietly.
- **Build:** llvm-mingw 20241119 (ucrt) from its GitHub release, cached; commands in `release/build.sh` (also usable on Linux). A step checks that the binaries only need Windows system DLLs. `SelfTest.exe` (PNG and OGV) runs with the software renderer of the machine; a failure there is only a warning.
- **Zip:** `VPX-VR-Screenshot-NN-Windows.zip`, top folder `VPX-VR-Screenshot`: all files of `dist` that are in the repository (`*.example.*` under their real names), the four built programs, `LICENSE`, `THIRD-PARTY-NOTICES.txt` and `release/README.txt` with the version; Windows line endings for text files. The run stops if a file is missing or something personal (`Camera-Presets.ini`, logs, screenshots) would be in it.
- **Release:** tag `vNN` on the pushed commit, title "VPX VR Screenshot NN", text = `RELEASE-NOTES.md` without its first line, marked as latest.

## Testing

- `Capture-Tables.ps1` can be tested with PowerShell 7 and a fake VPX executable that writes `$VPXCAPTURE_OUT`; reading the settings uses kernel32, so that part needs Windows.
- `Setup.ps1` can only be syntax-checked off Windows (`[System.Management.Automation.Language.Parser]::ParseFile`).
- `theora_writer.h` is portable and can be tested natively with the same libtheora sources.
- Graphics backend: VPX 10.9 chooses the OpenXR graphics extension from `[Player] GfxBackend` (src/renderer/VRDevice.cpp, `SelectOpenXRRendererType`): `Direct3D12` → `XR_KHR_D3D12_enable`, everything else → `XR_KHR_D3D11_enable` (Vulkan only in debug builds). The runtime offers only `XR_KHR_D3D11_enable`, so `Set-CaptureGfxBackend` sets `Direct3D11` in the variant's settings file (only one that is backed up and restored, or the capture ini) when it is `Direct3D12`. Spike2Vpx copies that file for start files, so it applies there too. Seen with VPX 10.9.0 Beta Rev. 7477 (RC3): `xrCreateInstance`, then `xrDestroyInstance` without a session.
- Start files (`<table>.bat`): started with `cmd /d /c ""<bat>""`, hidden, working folder = table folder, after the variant's environment is set (inherited through cmd → PowerShell → Python → VPX; Spike2Vpx's `play_spike2.py` builds VPX's environment from `os.environ`). The VPX processes running before are remembered; the first new process `VPinball*` or with a variant's program name is the table's VPX (`Get-VpxProcesses`) and goes through `Wait-Vpx` as usual. The runtime counts its delays from the OpenXR session start, so the emulator boot is not part of them, and it ends VPX itself after the picture (TerminateProcess), which the .bat sees as a normal end. Then `Wait-StartFile` waits `StartFileEndWait` s (default 120) for the .bat; the .bat is never ended. No VPX within `StartFileVpxWait` s (default 180) with the .bat still running, or the .bat still running afterwards: `$script:stopReason`, the batch stops. A .bat that ends without VPX: table failed, batch continues. For start files the batch sets `VPXCAPTURE_GAMESTART` = `[Game] StartAt` of the runtime ini + `StartFileGameDelay` (default 60, tested with The Munsters; without a key sequence `VPXCAPTURE_DELAY` instead), because the emulated game may not take coins yet when VPX opens (SPIKE 2: 'Updating node board runtime', about 20 s); the capture waits for the sequence + `WaitAfterStart` anyway. VPX output cannot be redirected for start files (VPX is started by the .bat). Spike2Vpx copies the user's 10.9 `VPinballX.ini` (or a `-Ini` from its options) into a temporary run ini, so the fixed VR values written into the variant's ini before the start are used when the variant's ini is that file; keep_vpx_changes only writes back keys VPX changed during the run (none, VPX is terminated). Tested on Linux with fake `cmd.exe`, start files and VPX scripts (normal, ends without VPX, never starts VPX, does not end).
- VPX output: the Windows build of VPX 10.9 is a GUI program that calls `AttachConsole(ATTACH_PARENT_PROCESS)` at start (src/core/main.cpp) unless both standard output and error are redirected. The batch therefore starts VPX with `-RedirectStandardOutput`/`-RedirectStandardError` to `vpx-output.log` / `vpx-errors.log` in the log folder; otherwise the VPX log (and empty lines) appear in the batch window.
- The variant logic (table list, skipping, filter, backups, VR reference per type) was tested with PowerShell 7 on Linux, a managed stand-in for the kernel32 profile functions and fake VPX programs that log their command line and key method.
- Real tests: VPX 10.8.1 BGFX and VPX 10.8 GL with OpenComposite on Windows 11. VPX 10.9: not tested yet (window titles, keys, settings keys).

## Reference

VPX source: https://github.com/vpinball/vpinball, mainly `src/renderer/VRDevice.cpp`, `XRD3D11Backend.h` and `src/input/InputManager.cpp`.

## Ideas

- Per-table overrides (camera, key sequence, wait time).
- Localize the console output of the batch.
- Support other VPX graphics backends (Vulkan/D3D12) in the runtime.

# VPX VR Screenshot

**Version 29** · https://github.com/andrebiedermann63/VPX-VR-Screenshot

Automatically creates one picture per Visual Pinball X table, as it looks in VR: room, cabinet, playfield and backglass. Every picture is taken from the same camera position, in portrait format (2:3 or 9:16). A real VR headset is **not** needed.

*(Deutsche Anleitung: `README.de.md`)*

---

## In 30 seconds: how it works

VPX 10.8.1 (BGFX) talks to VR headsets through **OpenXR**. This tool contains a small **virtual headset** (`runtime\vpx_xr_capture.dll`). For every table:

1. **VPX starts in VR mode.** VPX sees the virtual headset instead of your real one.
2. **A game is started.** It inserts credits and presses start (by default 4 × `5`, then `Enter`), so the playfield is lit.
3. **The table is aligned.** The virtual headset presses "Align VR view" (Numpad 5) once, so every table stands in the same place.
4. **The picture is saved.** A few seconds later it saves `<table name>.png` and closes VPX.

Your normal VR setup is left alone. The virtual headset is only active for the VPX instances this tool starts, and your SteamVR/OpenXR selection is not changed. Your VPX settings are backed up before each run and restored afterwards.

---

## Quick start

1. Unzip the folder anywhere, e.g. `C:\VPX-VR-Screenshot`.
2. Double-click **`Setup.exe`**. On the first start Windows SmartScreen may show *“Windows protected your PC”*, because the exe is new and not signed: click **More info → Run anyway**.
3. Work through the tab **Getting started**:
   1. **Set the VPX program:** on the tab **VPX**, variant A: select `VPinballX_BGFX64.exe` (10.8.1) or `VPinballX_GL64.exe` (10.8, see below) and its type. Several VPX versions: see *Several VPX versions* below.
   2. **Run the self test:** a few seconds; it must report success.
   3. **Choose the folders:** your tables folder and a separate pictures folder.
   4. **Adjust the camera:** drop a table into the window, wait about 20 s for the preview, then fine-tune on the **Camera** tab.
   5. **Capture all tables:** about 30 s per table. Do not use the PC while it runs.

Each step shows a green check mark when it is done. All changes are saved immediately.

---

## The Setup window

| Area | What you do there |
|---|---|
| **Top** | Drop a `.vpx` table into the window or click *Select table*. VPX starts in preview mode; *Stop VPX* ends it. |
| **Right side** | Live preview, refreshed every few seconds. |
| **Getting started** | The 5 steps above, with status. |
| **Camera** | Position and view of the camera (see below). |
| **Capture** | Picture size and format, supersampling, timing, the key sequence that starts a game. |
| **Video** | Picture or video, length, camera swing, size, bitrate. |
| **VPX** | VPX programs (variants A-D), table list, *Only tables of variant* (see *Several VPX versions*). |
| **Batch** | Tables and pictures folders, file name filter, timeout, deleting old pictures, start files (.bat), language, *Capture all tables*. |

### Aligning the table

The table is aligned automatically once, right after the game has been started (like Numpad 5 in VPX). VPX gets the keyboard focus for a moment to receive the key, and your previous window gets it back afterwards. If the table is still not centered, click **Align table now** at the top of the Camera tab.

### Camera values

| Value | Meaning |
|---|---|
| X | Move left / right (m), 0 = centered |
| Y | Eye height above the floor (m) |
| Z | Move closer (negative) or farther away (positive) (m) |
| Look down | Tilt in degrees: 0 = straight ahead, 90 = straight down |
| Field of view | Vertical field of view in degrees; bigger means more wide-angle |
| Image shift | Moves the picture up/down without changing the perspective |
| Yaw / Roll | Turn left/right or tilt sideways; normally 0 |

Tips:
- Backglass cut off at the top: reduce *Look down* or raise *Image shift* a little.
- Too much floor in the picture: reduce *Z* or the field of view.

### Capture timing

The default sequence takes about 20–25 seconds per table:

1. After 12 s a game is started (key sequence `5*4, Enter`).
2. Right after that the table is aligned once (like Numpad 5).
3. 5 s after the game start the picture is taken.

If a table needs longer to boot, raise *Start a game after*. The key sequence understands:
- `key*N` to press a key N times,
- `wait:2` to pause for 2 seconds,
- `key(1.5)` to hold a key for 1.5 seconds, e.g. `Up(1.5)` to pull the plunger,
- key names such as `Enter`, `Space`, `Up`/`Down`/`Left`/`Right`, `LShift`, `Numpad5` and `F1`.

Example with ball launch: `5*4, Enter, wait:3, Up(1.5)`

---

## Saved camera positions

Camera tab, below the camera values: pick a saved position and click **Load**, or type a new name and click **Save** to store the current values (X, Y, Z, look down, field of view, image shift, yaw, roll). **Delete** removes the selected one. `(Standard)` loads the factory values (it replaces the former *Camera defaults* button). Loading writes the values immediately, like changing them by hand, so the preview and the next batch use them. The positions are stored in `Camera-Presets.ini` in the tool folder; updates never overwrite it.

---

## VR table height and size stay fixed

When you play with your real headset and move the table up or down (or change its size), VPX saves this in its settings when it closes, and the next captures would look different. The alignment (keypad 5) only resets the position and rotation, not height and size. So the batch stores a **reference** (Camera tab, *VR table height and size*) and writes it into the VPX settings for every capture; your own settings are restored afterwards. The reference is taken from VPX automatically on the first capture, or with *Take current values from VPX* (stop VPX first; take it when the table looks right). Values: VPX 10.8 `[PlayerVR] TableZ, Slope, ScaleToFixedWidth, ScaleAbsolute, ScaleRelative`; VPX 10.8.1 `[PlayerVR] TableZ`, `[Player] LockbarWidth, LockbarHeight`. Stored in `Capture-Settings.ini`, section `[VRReference_<version>]`. Turn off with the checkbox (`FixVrTable = 0`).

---

## Size of the Setup window

Camera tab, section *This window*: **Normal (100%)**, **Large (150%)** or **Double (200%)**. The window is rebuilt immediately at the new size on the same tab; a running preview continues. If the screen is too small, the largest size that fits is used (a note says so). Stored as `SetupScale` in `Capture-Settings.ini`.

---

## Videos instead of pictures

Setup, tab **Video**, *Capture* = `Video (MP4)`: the batch then records a short MP4 per table (`<table name>.mp4`) instead of a PNG. The table runs in demo (attract) mode, and the camera swings smoothly from one side to the other around the playfield centre.

- The middle of the swing is exactly the camera of the Camera tab (the live preview always shows that view as a picture).
- *Swing* = degrees to each side, *Pivot distance* = metres from the camera to the point it circles around (about the playfield centre; larger = wider arc).
- Recording starts after the *Delay* of the Capture tab. Default 5 s, 1080 x 1620, 30 fps, 12 Mbit/s, H.264. No supersampling.
- The graphics card's H.264 encoder is used when available, otherwise the Windows software encoder (`[Video] HardwareEncoder` in `runtime\vpxcapture.ini`).
- Demo mode depends on the table: many older machines (e.g. Gottlieb System 1, EM tables) show no light show when idle, so nothing moves. For those, tick *Start a game* on the Video tab: credits and start are sent like for pictures, and right before recording the *Keys right before recording* (default `Up(1.5)` = plunger) are sent, so the ball is in play during the video.
- Format: *Video (MP4)* = H.264, *Video (OGV, Ogg Theora)* = `<table name>.ogv` for players that only play Theora (e.g. launchers made with Godot). Theora is encoded by libtheora (built in, BSD licence, see `THIRD-PARTY-NOTICES.txt`); Theora is an older codec and needs about twice the bitrate of H.264 for similar quality, so it has its own setting *Bitrate OGV* (default 24 Mbit/s; 12 Mbit/s MP4 is roughly comparable to 24 Mbit/s OGV). Test: `runtime\SelfTest.exe /ogv`.
- Pictures and videos are separate: in video mode existing PNGs are left alone and vice versa.
- Test: `runtime\SelfTest.exe /video` writes `runtime\selftest.mp4` (5 s, orange).
- Switch back to *Picture (PNG)* at any time; everything else works as before.

---

## VPX 10.8 (GL) instead of 10.8.1

The tool also works with VPX **10.8** (`VPinballX_GL64.exe`). VPX 10.8 speaks OpenVR (SteamVR); without SteamVR this runs through **OpenComposite**, which passes everything on to OpenXR, and so to the virtual headset.

1. OpenComposite must be installed in the VPX folder (the same setup you use with your real headset, e.g. via PimaxOpenXR). Leave `initUsingVulkan` off in `opencomposite.ini` (default).
2. Tab VPX: **type** = `10.8 (GL, OpenComposite)`. The start options switch to `-minimized -play` automatically.
3. Keys go to VPX 10.8 as real key presses (it reads the keyboard with DirectInput). The VPX window must keep the focus, so do not use the PC while capturing.

**Start options** (tab VPX): passed to VPX before the table path, `-play` is added if missing. Default 10.8.1: `-play`, 10.8: `-minimized -play` (10.8 stays in its editor with `-play` alone).

**Helper programs:** some tables start programs such as PinUP Player/Display or the B2S server, which sometimes stay open after VPX. After each table the batch waits up to 3 s and then ends the ones still running (Batch tab, *Close after each table*; default `B2SBackglassServerEXE, PinUpDisplay, PinUpPlayer`). Programs that were already running when the batch started (e.g. a frontend) are left alone; everything else is also ended before the next table and once more 5 s after the last one (some tables start PinUP only after VPX has closed). Names match as prefixes: `PinUpDisplay` also covers `PinUpDisplayX.exe` and `PinUpDisplayX2.exe`, `PinUpPlayer` also `PinUpPlayer160y.exe`. Do not start the tool as administrator: an elevated VPX ignores the virtual headset (OpenComposite then reports `XR_ERROR_FORM_FACTOR_UNAVAILABLE`); the batch refuses to run elevated. If a program cannot be ended (it runs as administrator), `capture-batch.log` says so: then remove "Run as administrator" from that program. This is logged in `capture-batch.log`. Leftovers of an interrupted earlier run are ended once when the batch starts (PinUP programs are left alone while PinUP Popper / `PinUpMenu` is running).

**Script errors:** if a table shows a script error dialog (`Script Runtime Error`, a `VBScript` message box), the table is skipped after 10 s instead of waiting for the timeout. It is marked `script-error` in `capture-log.csv`. Setting `[Optionen] ErrorDialogWait = 10` (seconds, 0 = off).

**Direct3D 12:** the virtual headset supports Direct3D 11 only. If VPX 10.9 is set to the graphics backend *Direct3D12*, the batch uses *Direct3D11* during the capture and puts your setting back afterwards; your normal play is not affected.

**Start files (.bat):** if `<table>.bat` lies beside `<table>.vpx` (same name, same folder, e.g. made by Spike2Vpx for Stern SPIKE 2 tables), the batch starts the .bat instead of VPX, hidden, in the table's folder. The .bat starts its own VPX (often after booting an emulator); the batch waits for this new VPX (up to `StartFileVpxWait` = 180 s), watches it like its own and, after the picture, waits until the .bat has cleaned up (up to `StartFileEndWait` = 120 s). The .bat is never ended by the tool; if a time runs out, the batch stops with a message so that no second emulator starts. The timing of the picture counts from the VR start in VPX, so the emulator boot time does not matter; coins and game start come `StartFileGameDelay` = 60 s later than for other tables, because the emulated game is often not ready yet when VPX opens (SPIKE 2: *Updating node board runtime* for about 20 s). The three times are set in Setup, tab **Batch**, section *Start files (.bat)*. Fixed VR values and key method come from the table's variant. The log shows `Start file:` and `VPX found after … s`. Tested with The Munsters (Stern SPIKE 2, Spike2Vpx).

**Safety net:** the batch watches the windows of the VPX process it started. If the table window (`Visual Pinball Player`) has disappeared for 3 s but VPX is still running (back in the editor), VPX is closed (after 8 s forcibly), so one table can never block the next. Everything is logged in `capture-batch.log` (start options, window title changes, whether VPX ended by itself or was closed); `vpxcapture-runtime.log` also logs which window had the focus.

## Several VPX versions (variants A-D)

If some tables need another VPX program (e.g. 10.8 GL for most tables, 10.9 for a few), the tool can start the right one for every table. It works on its own, without the VPX VR Launcher.

1. Setup, tab **VPX**: fill in up to four programs **A-D**. For each: a name (only for the logs), the **type** (`10.8 (GL, OpenComposite)`, `10.8.1 (BGFX)` or `10.9 (BGFX, untested)`), the program, the start options and the **settings file** of this VPX. Leave the settings file empty and it is found automatically (`%APPDATA%\VPinballX\<version>\VPinballX.ini`, then the program folder); the line below shows which file is used, in green when everything is fine.
2. **Table list:** a CSV file with the columns `Filename` and `VPX` (A-D), separated by `;`, e.g. the `tables.csv` of the VPX VR Launcher. It is only read, never changed. `Filename` is the table file, or one folder and the table file for one folder per table (`Checkpoint (Data East 1991)\Checkpoint (Data East 1991)2.1.vpx`, `\` or `/`), always relative to the tables folder. The picture is still named after the table file only and stays in the pictures folder. Lines with an absolute path, `..` or deeper folders are ignored and logged. Tables with an empty `VPX` field, and tables that are not in the list, use **A**. Without a table list all tables use A, exactly as before.
3. **Only tables of variant:** captures only the tables of one variant, e.g. after setting up a new VPX together with *Recreate existing pictures*. Command line: `Capture.exe -Variant C`.

A table is **never captured with another program** than the one of its variant. If its variant has no program, the program or its settings file does not exist, or the letter is unknown, the table is skipped; the end of the batch lists these tables with the reason (also in `capture-batch.log`, status `skipped-variant` in `capture-log.csv`). `capture-batch.log` shows for every table which variant, type and program were used. The VR table height and size (see above) are kept per VPX type.

---

## Capturing all tables

You have three ways to start it:
- *Capture all tables* in the Setup window,
- double-click **`Capture.exe`**,
- from a console: `Capture.exe -Force` (recreates all pictures) or `Capture.exe -KeepOrphans`.

What happens:
- Only missing pictures are created. Existing ones are skipped.
- Pictures whose table no longer exists are deleted. Use a dedicated pictures folder for this reason.
- Option **The pictures are in the tables folder** (Batch tab): each PNG is saved next to its table, with the same name (`Fire! (Williams 1987).vpx` → `Fire! (Williams 1987).png`). Deleting pictures without a table is then off, and the logs go to the `logs` folder of the tool.
- The pictures folder also gets `capture-log.csv` (one line per table) and `vpxcapture-runtime.log` (details of the virtual headset).
- You can cancel with **Ctrl+C**. If a VPX window is still open, end VPX in the Task Manager. The next run continues with the missing pictures.

---

## Troubleshooting

| Problem | Solution |
|---|---|
| Self test fails | Start `runtime\SelfTest.exe` manually and read the message. A DirectX 11 capable graphics card is required. |
| VPX does not start in VR / no picture | In VPX, set *Enable VR* to Enabled or Autodetect and the graphics backend to Direct3D 11. Do not run the tool as administrator. |
| Table looks dark | Raise *Wait after game start*, or check the key sequence (your credit/start keys). |
| Cabinet or backglass missing | Some VR tables hide the cabinet (`Const VRRoom = 0` in the script). Put a copy of the script as `<table name>.vbs` next to the table and set `VRRoom` to a room. |
| A table hangs (script error dialog) | It is stopped after the timeout and marked in `capture-log.csv`. |
| Picture blurry | Raise *Supersampling* (2–3) or the picture size. |
| VPX 10.8 stays in the editor | Use the start options `-minimized -play`. The safety net closes VPX after 3 s anyway; see `capture-batch.log`. |
| VPX 10.8: no credits / game does not start | The VPX window did not get the focus. Do not touch mouse or keyboard during capture; check the focus lines in `vpxcapture-runtime.log`. |
| Other OpenXR tools (OpenXR Toolkit, OpenKneeboard, ...) | They can hook into every OpenXR app; disable them if you have problems. |

---

## Files

| File | Purpose |
|---|---|
| `Setup.exe` | Settings window with live preview (recommended) |
| `Capture.exe` | Captures all tables using `Capture-Settings.ini` |
| `Setup.bat`, `Capture.bat` | Same as the two exe files, in case your antivirus blocks them |
| `Tune.bat` | Preview mode without a window: drop a table onto it |
| `Capture-Settings.ini` | Paths and batch options |
| `runtime\vpxcapture.ini` | Camera, picture and timing settings |
| `runtime\vpx_xr_capture.dll` | The virtual headset (OpenXR runtime) |
| `runtime\SelfTest.exe` | Checks the virtual headset without VPX |
| `lang\*.psd1` | Languages of the Setup window. To add one, copy `en.psd1` and translate it (save as UTF-8 with BOM). |
| `LICENSE`, `THIRD-PARTY-NOTICES.txt` | MIT licence of this tool, licences of the included libraries |

Source code, building instructions and new versions: https://github.com/andrebiedermann63/VPX-VR-Screenshot

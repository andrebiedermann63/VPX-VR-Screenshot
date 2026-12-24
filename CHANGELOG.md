# Changelog

Versions are whole numbers; Git tags are `v<number>`.

## 29 – VPX 10.9 with Direct3D 12 (2026-12)

- **Fix:** with the graphics backend *Direct3D12* (VPX 10.9, e.g. release candidate 3) VPX asks the OpenXR runtime for Direct3D 12 and stopped with *VR mode activated but OpenXR initialization failed* for every table. The virtual headset supports Direct3D 11 only, so the batch sets `[Player] GfxBackend = Direct3D11` in the variant's settings file during the capture and restores the user's value afterwards, like the other temporary settings. Logged as *Graphics backend for variant …*.
## 28 – Start files (.bat) and pictures beside the table (2026-12)

(25-27 were test versions only.)

- **Start files:** if `<table>.bat` lies beside `<table>.vpx` (e.g. made by Spike2Vpx for Stern SPIKE 2 tables), the batch starts the .bat instead of VPX, hidden, in the table's folder. It inherits the virtual headset and the capture settings; its own VPX program and options are used. The new VPX is found as a new process (`VPinball*` or a variant's program) and watched like a VPX started by the tool. After VPX ended the batch waits until the .bat has cleaned up (up to `StartFileEndWait` = 120 s). The .bat is never ended by the tool: if no VPX appears within `StartFileVpxWait` = 180 s or the .bat does not end, the batch stops with a clear message, so no second emulator can start. Fixed VR values and key method come from the table's variant. Coins and game start come `StartFileGameDelay` = 60 s later than for other tables, because the emulator is not ready when VPX opens (SPIKE 2 shows *Updating node board runtime* for about 20 s). Tested with The Munsters (Stern SPIKE 2, Spike2Vpx). The three waiting times are set in Setup, tab **Batch**, section *Start files (.bat)*.
- **Pictures beside the table** is the new default for new installations (`PicturesInTablesFolder = 1`), also for tables in their own folder. Existing settings stay as they are.
- `Filename` in the table list without `.vpx`: `.vpx` is added for the path (the list itself is not changed).
## 24 – One folder per table (2026-12)

(23 was a test version only.)

- **Table list with folders:** the column `Filename` may now contain one folder, `Folder\Table.vpx` (one folder per table, as in VPX 10.9). `/` works too. It is always relative to the tables folder. The old form `Table.vpx` still works and is found in any folder.
- The picture keeps the file name of the table without folder and without `.vpx` (e.g. `Checkpoint (Data East 1991)2.1.png`) and stays in the pictures folder. Display, order and logs use the file name without folder.
- If a folder was renamed and the list still has the old name, the table is found by its file name (when that name is in the list only once) and the log says so.
- Lines with an absolute path, `..` or more than one folder level are ignored; a table with that file name is skipped. Lines whose `.vpx` is not there are listed in `capture-batch.log`. Nothing stops the batch.
- The same table name in two folders gives only one picture: a warning is shown and logged.
- **No VPX messages in the batch window:** newer VPX 10.9 builds write their log into the window of the program that started them (warnings and many empty lines). The batch now sends this output to `vpx-output.log` and `vpx-errors.log` in the log folder (last table only).

## 22 – VPX 10.9 independent of the real headset (2026-12)

- **Automatic releases:** GitHub builds and publishes the download (`.github/workflows/release.yml`, same llvm-mingw tool chain as before). The zip is now called `VPX-VR-Screenshot-NN-Windows.zip`. The default settings are in the repository as `dist/Capture-Settings.example.ini` and `dist/runtime/vpxcapture.example.ini`; the zip contains them under their real names.
- The fixed VR values of VPX 10.9 (height, table offsets, seated tilt, lockbar size, player position) are now the **VPX defaults**, not values of a session with the real headset. They are kept in the new section `[VRFixed_10.9]` of `Capture-Settings.ini`; the camera values of the tool alone decide the view. *Take current values from VPX* (Camera tab) leaves 10.9 alone.

## 21 – VPX 10.9: alignment and fixed VR position (2026-12)

- **VPX 10.9 receives the keys:** 10.9 reads the keyboard through raw input by default, which ignores the key messages of the runtime, so *Align VR view* (and credits/start) never arrived and every table was seen from a different place. For variants of type 10.9 the tool now starts VPX with `SDL_WINDOWS_RAW_KEYBOARD=0` (an override documented in the VPX sources), only for the VPX it starts.
- **Fixed VR position for 10.9:** in 10.9 *Align VR view* only sets the horizontal position and the direction. The height (`RoomOffsetZ`, keys 8/2), the table offsets, seated tilt, lockbar size and player position are now kept from the reference (`[VRReference_10.9]`), like `TableZ` for 10.8. Keys missing in an existing reference are taken from the VPX settings on the first run.

## 20 – VPX variants A-D (2026-12)

- **Several VPX programs:** up to four variants A-D (name, type, program, start options, settings file) on the new Setup tab **VPX**. Variant A keeps the old settings (`VpxExe`, `VpxVersion`, `VpxArguments`), so existing installations work unchanged.
- **Table list:** a CSV file with the columns `Filename` and `VPX` (e.g. the `tables.csv` of the VPX VR Launcher) says which table uses which variant. It is only read. Empty or not listed = A; without a list all tables use A.
- **Never the wrong program:** tables whose variant has no program, a missing program or settings file, or an unknown letter are skipped and listed at the end of the batch (`skipped-variant` in `capture-log.csv`, reason in `capture-batch.log`). The live preview does not start such a table either.
- **Log:** variant, type, program, key method and settings file for every table.
- **Filter by variant:** *Only tables of variant* (tab VPX) or `Capture.exe -Variant C`.
- **Settings file per program:** found automatically (`%APPDATA%\VPinballX\<version>\VPinballX.ini`, then the program folder) or chosen by hand. Backup/restore and the fixed VR table height/size work per variant and VPX type.
- **VPX 10.9** can be chosen as type (handled like 10.8.1 BGFX, settings in `%APPDATA%\VPinballX\10.9\`); not tested yet.
- The VPX program, type and start options moved from the Batch tab to the tab VPX.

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

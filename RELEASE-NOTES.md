<!-- VPX-VR-Screenshot 28 -->
## English

**New: start files (.bat), e.g. for Stern SPIKE 2 tables.** If `<table>.bat` lies beside `<table>.vpx` (same name, same folder, e.g. made by Spike2Vpx), the batch starts the .bat instead of VPX, so the emulator runs and the picture shows the table as you play it.

- The .bat is started hidden in the table's folder and starts its own VPX; the batch finds this VPX, captures it and then waits until the .bat has cleaned up (emulator stopped) before the next table starts.
- The .bat is never ended by the tool. If no VPX appears or the .bat does not end, the batch stops with a clear message, so no second emulator can start.
- Coins and game start come later for these tables, because the emulated game is not ready when VPX opens (SPIKE 2: *Updating node board runtime*). Default 60 s, tested with The Munsters.
- The three waiting times are in Setup, tab **Batch**, section *Start files (.bat)*. The log shows `Start file:` and `VPX found after … s`.

**Also new**
- **Pictures beside the table** is the default for new installations, also for tables in their own folder (VPX 10.9). Existing settings stay as they are.
- In the table list, `Filename` without `.vpx` works too (`.vpx` is added for the path; the list is not changed).

**Update:** unzip over your old folder. `Capture-Settings.ini` and `runtime\vpxcapture.ini` in the zip are the default settings: keep a copy of yours and put them back, or do not copy these two files.

## Deutsch

**Neu: Start-Dateien (.bat), z. B. für Stern-SPIKE-2-Tische.** Liegt neben `<Tisch>.vpx` eine `<Tisch>.bat` (gleicher Name, gleicher Ordner, z. B. von Spike2Vpx), startet der Batch die .bat statt VPX. So läuft der Emulator, und das Bild zeigt den Tisch so, wie du ihn spielst.

- Die .bat wird versteckt im Tischordner gestartet und startet ihr eigenes VPX; der Batch findet dieses VPX, nimmt es auf und wartet danach, bis die .bat aufgeräumt hat (Emulator beendet), bevor der nächste Tisch startet.
- Die .bat wird nie vom Tool beendet. Erscheint kein VPX oder endet die .bat nicht, hält der Batch mit einer klaren Meldung an, damit kein zweiter Emulator startet.
- Münzen und Spielstart kommen bei diesen Tischen später, weil das emulierte Spiel beim Öffnen von VPX noch nicht bereit ist (SPIKE 2: *Updating node board runtime*). Vorgabe 60 s, getestet mit The Munsters.
- Die drei Wartezeiten stehen im Setup, Registerkarte **Batch**, Abschnitt *Start-Dateien (.bat)*. Im Log stehen `Start file:` und `VPX found after … s`.

**Ausserdem neu**
- **Bilder beim Tisch** ist bei neuen Installationen die Vorgabe, auch für Tische im eigenen Ordner (VPX 10.9). Bestehende Einstellungen bleiben, wie sie sind.
- In der Tischliste geht `Filename` auch ohne `.vpx` (`.vpx` wird für den Pfad ergänzt; die Liste wird nicht geändert).

**Update:** Über den alten Ordner entpacken. `Capture-Settings.ini` und `runtime\vpxcapture.ini` in der Zip sind die Standard-Einstellungen: Deine vorher sichern und zurückkopieren, oder diese zwei Dateien nicht kopieren.

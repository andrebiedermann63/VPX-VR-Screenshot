<!-- VPX-VR-Screenshot 24 -->
## English

**New: one folder per table (VPX 10.9).** VPX 10.9 can keep every table in its own folder. VPX VR Screenshot now supports this structure, also mixed with the old one.

- **Table list with folders:** the column `Filename` of the table list (e.g. the `tables.csv` of the VPX VR Launcher) may contain one folder: `Checkpoint (Data East 1991)\Checkpoint (Data East 1991)2.1.vpx`. `/` works too. It is always relative to the tables folder. The old form `Table.vpx` keeps working.
- **Pictures:** named after the table file only, without folder and `.vpx` (e.g. `Checkpoint (Data East 1991)2.1.png`), in the pictures folder as before. Display, order and logs use the same name.
- **Renamed folder:** if the table list still has the old folder name, the table is found by its file name (when that name is in the list only once); the log says so.
- **Safe:** lines with an absolute path, `..` or more than one folder level are ignored and logged; lines whose `.vpx` is missing are listed in `capture-batch.log`. Nothing stops the batch. The same table name in two folders gives a warning (only one picture).
- **Clean batch window:** newer VPX 10.9 builds wrote their own log (warnings, many empty lines) into the batch window. This output now goes to `vpx-output.log` and `vpx-errors.log` in the log folder.

**Update:** unzip over your old folder. `Capture-Settings.ini` and `runtime\vpxcapture.ini` in the zip are the default settings: keep a copy of yours and put them back, or do not copy these two files.

## Deutsch

**Neu: ein Ordner pro Tisch (VPX 10.9).** VPX 10.9 kann jeden Tisch in einem eigenen Ordner ablegen. VPX VR Screenshot unterstützt diese Ordnerstruktur jetzt, auch gemischt mit der alten.

- **Tischliste mit Ordnern:** Die Spalte `Filename` der Tischliste (z. B. die `tables.csv` des VPX VR Launchers) darf einen Ordner enthalten: `Checkpoint (Data East 1991)\Checkpoint (Data East 1991)2.1.vpx`. `/` geht auch. Der Pfad ist immer relativ zum Tischordner. Die alte Form `Tisch.vpx` funktioniert weiter.
- **Bilder:** heissen nur wie die Tischdatei, ohne Ordner und ohne `.vpx` (z. B. `Checkpoint (Data East 1991)2.1.png`), und liegen wie bisher im Bildordner. Anzeige, Reihenfolge und Logs nutzen denselben Namen.
- **Umbenannter Ordner:** Steht in der Tischliste noch der alte Ordnername, wird der Tisch über seinen Dateinamen gefunden (wenn der Name nur einmal in der Liste steht); das Log vermerkt das.
- **Sicher:** Zeilen mit absolutem Pfad, `..` oder mehr als einer Ordnerebene werden ignoriert und im Log genannt; Zeilen ohne vorhandene `.vpx` stehen in `capture-batch.log`. Der Batch läuft immer weiter. Gleicher Tischname in zwei Ordnern gibt eine Warnung (nur ein Bild).
- **Sauberes Batch-Fenster:** Neuere Versionen von VPX 10.9 schrieben ihr eigenes Log (Warnungen, viele Leerzeilen) ins Batch-Fenster. Diese Ausgaben landen jetzt in `vpx-output.log` und `vpx-errors.log` im Log-Ordner.

**Update:** Über den alten Ordner entpacken. `Capture-Settings.ini` und `runtime\vpxcapture.ini` in der Zip sind die Standard-Einstellungen: Deine vorher sichern und zurückkopieren, oder diese zwei Dateien nicht kopieren.

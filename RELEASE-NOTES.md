<!-- VPX-VR-Screenshot 22 -->
## English

**New since version 19**

- **Several VPX versions (variants A–D):** up to four VPX programs, e.g. 10.8 GL for most tables and 10.9 for a few. Each has a name, a type (10.8 GL, 10.8.1 BGFX or 10.9 BGFX), its program, start options and its VPX settings file (found automatically or chosen by hand). Everything is on the new Setup tab **VPX**; your existing VPX program simply becomes variant A.
- **Table list:** a CSV file with the columns `Filename` and `VPX` (for example the `tables.csv` of the VPX VR Launcher) says which table uses which variant. It is only read, never changed. Empty field or table not in the list = A; without a list everything works as before.
- **Never the wrong program:** a table whose variant has no program, a missing program or settings file, or an unknown letter is skipped and listed with the reason at the end of the batch. The live preview does not start such a table either.
- **Only one variant:** *Only tables of variant* on the tab VPX (or `Capture.exe -Variant C`), e.g. to redo only the 10.9 tables after setting up a new VPX.
- **VPX 10.9:** the tool switches the VPX it starts to window-message keyboard input (10.9 reads raw keyboard input by default and missed the keys for credits, start and *Align VR view*). The VR position of 10.9 is fixed to neutral VPX defaults, so the pictures do not depend on what you adjusted while playing with your headset. One set of camera values works for 10.8 and 10.9. 10.9 is still marked "untested" in Setup and log.
- `capture-batch.log` shows for every table which variant, type and program were used.
- The download is now built and published automatically by GitHub (same tool chain as before). The zip is now called `VPX-VR-Screenshot-22-Windows.zip`.

**Update from version 19:** unzip and copy everything over your old folder. Your `Capture-Settings.ini` and `runtime\vpxcapture.ini` are replaced by the defaults, so keep a copy of both first and put them back afterwards (or set the paths and camera again in Setup).

## Deutsch

**Neu seit Version 19**

- **Mehrere VPX-Versionen (Varianten A–D):** bis zu vier VPX-Programme, z. B. 10.8 GL für die meisten Tische und 10.9 für einige. Jedes hat einen Namen, eine Art (10.8 GL, 10.8.1 BGFX oder 10.9 BGFX), sein Programm, Startoptionen und seine VPX-Einstellungsdatei (automatisch gefunden oder von Hand gewählt). Alles steht auf dem neuen Setup-Tab **VPX**; dein bisheriges VPX-Programm wird einfach Variante A.
- **Tischliste:** Eine CSV-Datei mit den Spalten `Filename` und `VPX` (z. B. die `tables.csv` des VPX VR Launchers) legt fest, welcher Tisch welche Variante nutzt. Sie wird nur gelesen, nie geändert. Leeres Feld oder Tisch nicht in der Liste = A; ohne Liste läuft alles wie bisher.
- **Nie das falsche Programm:** Ein Tisch, dessen Variante kein Programm hat, dessen Programm oder Einstellungsdatei fehlt oder dessen Buchstabe unbekannt ist, wird übersprungen und am Ende des Batches mit Grund aufgelistet. Auch die Live-Vorschau startet so einen Tisch nicht.
- **Nur eine Variante:** *Nur Tische der Variante* auf dem Tab VPX (oder `Capture.exe -Variant C`), z. B. um nach dem Einrichten eines neuen VPX nur die 10.9-Tische neu aufzunehmen.
- **VPX 10.9:** Das Tool stellt das von ihm gestartete VPX auf Tastatur-Nachrichten um (10.9 liest die Tastatur standardmäßig über Raw Input und hat die Tasten für Credits, Start und *Align VR view* nicht bekommen). Die VR-Position von 10.9 ist auf neutrale VPX-Standardwerte festgelegt, damit die Bilder nicht davon abhängen, was du beim Spielen mit der Brille verstellt hast. Dieselben Kamerawerte passen für 10.8 und 10.9. 10.9 ist im Setup und im Log noch als „ungetestet“ markiert.
- `capture-batch.log` zeigt für jeden Tisch Variante, Art und Programm.
- Der Download wird jetzt automatisch von GitHub gebaut und veröffentlicht (gleiche Werkzeuge wie bisher). Die ZIP heißt jetzt `VPX-VR-Screenshot-22-Windows.zip`.

**Update von Version 19:** entpacken und alles über den alten Ordner kopieren. Deine `Capture-Settings.ini` und `runtime\vpxcapture.ini` werden dabei durch die Standardwerte ersetzt: vorher beide sichern und danach zurückkopieren (oder Pfade und Kamera im Setup neu einstellen).

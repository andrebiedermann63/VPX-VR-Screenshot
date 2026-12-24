# VPX VR Screenshot – virtuelles Headset für Visual Pinball X 10.8 / 10.8.1

**Version 29** · https://github.com/andrebiedermann63/VPX-VR-Screenshot

Erstellt automatisch für viele Tische ein Bild aus der VR-Ansicht (Raum, Gehäuse, Spielfeld und Backbox), immer aus derselben Kameraposition, im Hochformat 2:3 (oder 9:16).

## So funktioniert es

VPX 10.8.1 (BGFX) spricht im VR-Modus nur über **OpenXR** mit der Brille. `vpx_xr_capture.dll` ist eine eigene, minimale OpenXR-Runtime, quasi eine **virtuelle VR-Brille**:

- Sie meldet VPX eine **feste Kopfposition** (aus `runtime\vpxcapture.ini`). Ein echtes Headset ist nicht nötig.
- Nach der eingestellten Wartezeit speichert sie das Bild des linken Auges als **PNG** und beendet VPX.
- Sie wird nur für den VPX-Prozess aktiviert, den das Skript startet (Umgebungsvariable `XR_RUNTIME_JSON`). Deine systemweite Auswahl (SteamVR, Oculus/Meta, Virtual Desktop, …) wird **nicht verändert**. Wenn du VPX normal startest, läuft alles wie bisher.
- VPX selbst wird nicht verändert.

## Voraussetzungen

- Windows 10/11 (64 Bit), Visual Pinball X **10.8.1 BGFX** (`VPinballX_BGFX64.exe`) oder **10.8 GL** mit OpenComposite (`VPinballX_GL64.exe`)
- PowerShell 5.1 (bei Windows dabei)
- Skript **nicht als Administrator** starten. Der OpenXR-Loader ignoriert `XR_RUNTIME_JSON` bei erhöhten Rechten.

## Inhalt

| Datei | Zweck |
|---|---|
| `Capture-Tables.ps1` | Arbeitet alle Tische ab |
| `Setup.exe` | Fenster für alle Einstellungen mit Live-Vorschau |
| `Capture.exe` | Nimmt alle Tische gemäß `Capture-Settings.ini` auf |
| `Setup.bat`, `Capture.bat` | Dasselbe wie die beiden exe-Dateien, falls dein Virenscanner sie blockiert |
| `runtime\vpx_xr_capture.dll` | Die virtuelle OpenXR-Runtime |
| `runtime\vpxcapture_runtime.json` | OpenXR-Manifest der Runtime |
| `runtime\vpxcapture.ini` | Kamera, Bildgröße, Wartezeit |
| `runtime\SelfTest.exe` | Prüft die Runtime ohne VPX |
| `LICENSE`, `THIRD-PARTY-NOTICES.txt` | MIT-Lizenz des Tools, Lizenzen der enthaltenen Bibliotheken |

## Automatische Tischausrichtung

Etwa 3 Sekunden nach dem Start drückt die Runtime automatisch die VPX-Taste **„Align VR view“** (Numpad 5). Dabei meldet sie kurz eine neutrale Kopfposition, damit jeder Tisch gleich ausgerichtet wird, egal welche Tischposition in VPX gespeichert ist. `X`, `Z`, `Yaw` und `Roll` verschieben bzw. drehen die Kamera danach relativ zu dieser Ausrichtung. Das Skript sichert deine `VPinballX.ini` vorher und stellt sie am Ende wieder her, damit deine VR-Position zum Spielen erhalten bleibt. Abschalten mit `RecenterAt = 0`.

## Schritt 0: Selbsttest (ohne VPX)

`runtime\SelfTest.exe` per Doppelklick oder in der Konsole starten. Es spielt die OpenXR-Aufrufe von VPX mit deiner Grafikkarte nach und muss nach wenigen Sekunden `ERFOLG` melden und ein komplett **oranges** `runtime\selftest.png` schreiben. Klappt das, funktioniert die virtuelle Brille auf deinem PC.

## Einstellungen: Capture-Settings.ini

Pfade und Optionen stehen in `Capture-Settings.ini`: VPX-Programm, Tischordner, Bildordner, Filter, Timeout und das Löschen verwaister Bilder. Danach reicht ein Doppelklick auf `Capture.exe`.

**Achtung:** Bei `DeleteOrphans = 1` werden im Bildordner alle PNGs gelöscht, zu denen es keinen Tisch (mehr) gibt. Verwende dafür einen eigenen Ordner.

## Spiel starten vor der Aufnahme

Manche Tische sind dunkel, bis ein Spiel läuft. Die Runtime drückt deshalb nach `StartAt` Sekunden die Tasten aus `KeySequence` (Standard: 4 × Taste 5 für Credits, dann Enter) und nimmt `WaitAfterStart` Sekunden danach auf. Einstellbar in `runtime\vpxcapture.ini`, Abschnitt `[Game]`.

## Schritt 1: alles einstellen mit Setup (empfohlen)

Doppelklick auf **`Setup.exe`**, oder einen Tisch direkt auf `Setup.exe` ziehen. Jede Änderung wird **sofort** gespeichert.

Beim ersten Start zeigt Windows SmartScreen eventuell *„Der Computer wurde durch Windows geschützt“*, weil die exe neu und nicht signiert ist: **Weitere Informationen → Trotzdem ausführen**.

- **Oben:** Tisch ins Fenster ziehen oder auswählen. VPX startet im Vorschau-Modus, die Live-Vorschau erscheint rechts (erstes Bild nach etwa 20 s).
- **Registerkarte Kamera:** Position, Neigung, Sichtfeld, Yaw und Roll. Unten: **Größe dieses Fensters** – Normal (100%), Groß (150%), Doppelt (200%). Das Fenster wird sofort in der neuen Größe neu aufgebaut (gleicher Tab, eine laufende Vorschau läuft weiter); ist der Bildschirm zu klein, wird die größte passende Größe verwendet.
- **Registerkarte Aufnahme:** Bildformat und Auflösung, Supersampling, Ausrichten, Spielstart mit Tastenfolge und Wartezeiten.
- **Registerkarte VPX:** die VPX-Programme (Varianten A-D), die Tischliste und der Filter nach Variante (siehe *Mehrere VPX-Versionen*).
- **Registerkarte Batch:**
  - Tischordner und Bildordner, dazu Filter, Timeout und das Löschen verwaister Bilder.
  - Auswahl der **Sprache** (Deutsch/English).
  - Knopf **„Alle Tische aufnehmen“** startet die Aufnahme aller Tische.
- **Schließen:** VPX wird beendet, und deine VPX-Einstellungen werden wiederhergestellt.

Weitere Sprachen: Datei `lang\en.psd1` kopieren (z. B. `lang\fr.psd1`) und die Texte übersetzen. Die Datei muss als UTF-8 mit BOM gespeichert sein.

## Alternative: Tune-Modus ohne Fenster

Einen Tisch auf `Tune.bat` ziehen, oder:

```bat
Tune.bat "C:\vPinball\VisualPinball\Tables\Fire! (Williams 1987).vpx"
```

VPX läuft dann weiter und schreibt alle 2 Sekunden `<Bildordner>\<Tisch>.png`. Öffne das Bild, ändere `runtime\vpxcapture.ini` und speichere. Die Kamera übernimmt die Änderung sofort, nur Bildgröße und Supersample brauchen einen Neustart. Wenn alles passt, VPX schließen.

Die Startwerte sind aus deinem Beispielbild abgeleitet:

| Wert | Bedeutung | Start |
|---|---|---|
| `X` | links/rechts relativ zur Ausrichtung (m) | 0 |
| `Y` | Augenhöhe über dem Boden (m) | 1.0 |
| `Z` | vor/zurück relativ zur Ausrichtung (m), größer = weiter weg | 0 |
| `PitchDown` | Neigung nach unten (°) | 40 |
| `VerticalFov` | vertikales Sichtfeld (°), größer = mehr Weitwinkel | 118 |
| `ShiftY` | verschiebt das Bild vertikal, ohne die Perspektive zu ändern | 0 |
| `Width` / `Height` | Bildgröße: 1280×1920 = 2:3, 1080×1920 = 9:16 | 1280 × 1920 |
| `Supersample` | interne Renderauflösung = Faktor × Bildgröße, danach verkleinert (schärfer) | 2 |

Faustregeln: Ist die Backbox oben angeschnitten, `PitchDown` verkleinern oder `ShiftY` leicht positiv setzen. Ist zu viel Boden im Bild, `Z` verkleinern oder `VerticalFov` reduzieren.

## Gespeicherte Kamerapositionen

Tab Kamera, unter den Kamerawerten: eine gespeicherte Position auswählen und **Laden** klicken, oder einen neuen Namen eingeben und **Speichern** klicken, um die aktuellen Werte zu sichern (X, Y, Z, Neigung, Sichtfeld, Bildverschiebung, Yaw, Roll). **Löschen** entfernt die ausgewählte. `(Standard)` lädt die Werkseinstellung (ersetzt den früheren Knopf *Kamera-Standardwerte*). Laden schreibt die Werte sofort, wie eine Änderung von Hand, also nutzen Vorschau und der nächste Batch sie. Die Positionen stehen in `Camera-Presets.ini` im Tool-Ordner; Updates überschreiben diese Datei nie.

## VR-Tischhöhe und -größe bleiben fest

Spielst du mit der echten Brille und verstellst dabei Höhe oder Größe des Tisches, speichert VPX das beim Beenden, und die nächsten Aufnahmen sähen anders aus. Das Ausrichten (Numpad 5) setzt nur Position und Drehung zurück, nicht Höhe und Größe. Deshalb merkt sich der Batch eine **Referenz** (Tab Kamera, *VR-Tischhöhe und -größe*) und schreibt sie für jede Aufnahme in die VPX-Einstellungen; deine eigenen Einstellungen werden danach wiederhergestellt. Die Referenz wird bei der ersten Aufnahme automatisch aus VPX übernommen, oder mit *Aktuelle Werte aus VPX übernehmen* (vorher VPX beenden; dann übernehmen, wenn der Tisch richtig aussieht). Werte: VPX 10.8 `[PlayerVR] TableZ, Slope, ScaleToFixedWidth, ScaleAbsolute, ScaleRelative`; VPX 10.8.1 `[PlayerVR] TableZ`, `[Player] LockbarWidth, LockbarHeight`. Gespeichert in `Capture-Settings.ini`, Abschnitt `[VRReference_<Version>]`. Abschalten mit dem Häkchen (`FixVrTable = 0`).

## Videos statt Bilder

Einrichtung, Tab **Video**, *Aufnahme* = `Video (MP4)`: Der Batch nimmt dann pro Tisch ein kurzes MP4 auf (`<Tischname>.mp4`) statt eines PNG. Der Tisch läuft im Demomodus, und die Kamera schwenkt gleichmäßig von einer Seite zur anderen um die Spielfeldmitte.

- Die Mitte des Schwenks ist genau die Kamera aus dem Tab Kamera (die Live-Vorschau zeigt diese Ansicht weiterhin als Bild).
- *Schwenk* = Grad je Seite, *Drehpunkt* = Meter von der Kamera bis zum Punkt, um den sie kreist (etwa Spielfeldmitte; größer = weiterer Bogen).
- Die Aufnahme beginnt nach der *Wartezeit* aus dem Tab Aufnahme. Standard 5 s, 1080 x 1620, 30 Bilder/s, 12 Mbit/s, H.264. Kein Supersampling.
- Der H.264-Encoder der Grafikkarte wird verwendet, wenn vorhanden, sonst der Software-Encoder von Windows (`[Video] HardwareEncoder` in `runtime\vpxcapture.ini`).
- Der Demomodus hängt vom Tisch ab: Viele ältere Geräte (z. B. Gottlieb System 1, EM-Tische) haben im Leerlauf keine Lichtshow, dann bewegt sich nichts. Dafür auf dem Tab Video *Spiel starten* anhaken: Credits und Start werden wie bei Bildern gesendet, und direkt vor der Aufnahme die *Tasten vor der Aufnahme* (Standard `Up(1.5)` = Plunger), damit die Kugel im Video unterwegs ist.
- Format: *Video (MP4)* = H.264, *Video (OGV, Ogg Theora)* = `<Tischname>.ogv` für Player, die nur Theora abspielen (z. B. Launcher mit Godot). Theora wird mit libtheora kodiert (eingebaut, BSD-Lizenz, siehe `THIRD-PARTY-NOTICES.txt`); Theora ist ein älterer Codec und braucht für ähnliche Qualität etwa die doppelte Bitrate wie H.264, deshalb gibt es eine eigene Einstellung *Bitrate OGV* (Standard 24 Mbit/s; 12 Mbit/s MP4 entspricht etwa 24 Mbit/s OGV). Test: `runtime\SelfTest.exe /ogv`.
- Bilder und Videos sind getrennt: Im Videomodus bleiben vorhandene PNGs unberührt und umgekehrt.
- Test: `runtime\SelfTest.exe /video` schreibt `runtime\selftest.mp4` (5 s, orange).
- Zurück auf *Bild (PNG)* geht jederzeit; alles andere funktioniert wie bisher.

## VPX 10.8 (GL) statt 10.8.1

Das Tool funktioniert auch mit VPX **10.8** (`VPinballX_GL64.exe`). VPX 10.8 spricht OpenVR (SteamVR); ohne SteamVR läuft das über **OpenComposite**, das alles an OpenXR weitergibt, also an die virtuelle Brille.

1. OpenComposite muss im VPX-Ordner eingerichtet sein (so wie für deine echte Brille, z. B. mit PimaxOpenXR). `initUsingVulkan` in `opencomposite.ini` aus lassen (Standard).
2. Registerkarte VPX: **Art** = `10.8 (GL, OpenComposite)`. Die Startoptionen wechseln automatisch auf `-minimized -play`.
3. Tasten gehen bei 10.8 als echte Tastendrücke an VPX (DirectInput). Das VPX-Fenster muss den Fokus behalten, also während der Aufnahme den PC nicht benutzen.

**Startoptionen** (Registerkarte VPX): werden vor dem Tischpfad an VPX übergeben, `-play` wird ergänzt, falls es fehlt. Standard 10.8.1: `-play`, 10.8: `-minimized -play` (10.8 bleibt mit `-play` allein im Editor).

**Hilfsprogramme:** Manche Tische starten Programme wie PinUP Player/Display oder den B2S-Server, die nach VPX manchmal offen bleiben. Nach jedem Tisch wartet der Batch bis zu 3 s und beendet die, die dann noch laufen (Registerkarte Batch, *Nach jedem Tisch beenden*; Standard `B2SBackglassServerEXE, PinUpDisplay, PinUpPlayer`). Programme, die schon vor dem Batch liefen (z. B. ein Frontend), bleiben in Ruhe; alle anderen werden zusätzlich vor dem nächsten Tisch und 5 s nach dem letzten Tisch beendet (manche Tische starten PinUP erst, nachdem VPX zu ist). Namen gelten als Anfang: `PinUpDisplay` erfasst auch `PinUpDisplayX.exe` und `PinUpDisplayX2.exe`, `PinUpPlayer` auch `PinUpPlayer160y.exe`. Das Tool nicht als Administrator starten: Ein VPX mit Administratorrechten ignoriert die virtuelle Brille (OpenComposite meldet dann `XR_ERROR_FORM_FACTOR_UNAVAILABLE`); der Batch startet dann gar nicht erst. Lässt sich ein Programm nicht beenden (läuft als Administrator), steht das in `capture-batch.log`: dann bei diesem Programm "Als Administrator ausführen" entfernen. Das steht auch in `capture-batch.log`. Reste eines abgebrochenen früheren Laufs werden beim Start des Batches einmal beendet (PinUP-Programme bleiben in Ruhe, solange PinUP Popper / `PinUpMenu` läuft).

**Skriptfehler:** Zeigt ein Tisch einen Skriptfehler (`Script Runtime Error`, eine `VBScript`-Meldung), wird er nach 10 s übersprungen, statt bis zum Timeout zu warten. In `capture-log.csv` steht dann `script-error`. Einstellung `[Optionen] ErrorDialogWait = 10` (Sekunden, 0 = aus).

**Direct3D 12:** Die virtuelle Brille kann nur Direct3D 11. Ist VPX 10.9 auf das Grafik-Backend *Direct3D12* gestellt, nimmt der Batch während der Aufnahme *Direct3D11* und stellt deine Einstellung danach zurück; dein normales Spielen ist davon nicht betroffen.

**Start-Dateien (.bat):** Liegt neben `<Tisch>.vpx` eine `<Tisch>.bat` (gleicher Name, gleicher Ordner, z. B. von Spike2Vpx für Stern-SPIKE-2-Tische), startet der Batch die .bat statt VPX, versteckt, im Tischordner. Die .bat startet ihr eigenes VPX (oft nach dem Booten eines Emulators); der Batch wartet auf dieses neue VPX (bis `StartFileVpxWait` = 180 s), überwacht es wie ein eigenes und wartet nach dem Bild, bis die .bat aufgeräumt hat (bis `StartFileEndWait` = 120 s). Die .bat wird nie vom Tool beendet; läuft eine Zeit ab, hält der Batch mit einer Meldung an, damit kein zweiter Emulator startet. Die Zeiten bis zum Bild zählen ab dem VR-Start in VPX, die Bootzeit des Emulators spielt keine Rolle; Münzen und Spielstart kommen `StartFileGameDelay` = 60 s später als bei anderen Tischen, weil das emulierte Spiel beim Öffnen von VPX oft noch nicht bereit ist (SPIKE 2: *Updating node board runtime* etwa 20 s). Die drei Zeiten stellst du im Setup ein, Registerkarte **Batch**, Abschnitt *Start-Dateien (.bat)*. Feste VR-Werte und Tastenmethode kommen von der Variante des Tisches. Im Log stehen `Start file:` und `VPX found after … s`. Getestet mit The Munsters (Stern SPIKE 2, Spike2Vpx).

**Sicherheitsnetz:** Der Batch beobachtet die Fenster des gestarteten VPX-Prozesses. Ist das Tischfenster (`Visual Pinball Player`) 3 s verschwunden, VPX läuft aber noch (zurück im Editor), wird VPX geschlossen (nach 8 s hart beendet). Ein hängendes VPX blockiert so nie den nächsten Tisch. Alles steht in `capture-batch.log` (Startoptionen, Wechsel der Fenstertitel, ob VPX sich selbst beendet hat oder geschlossen wurde); `vpxcapture-runtime.log` protokolliert außerdem, welches Fenster den Fokus hatte.

## Mehrere VPX-Versionen (Varianten A-D)

Brauchen manche Tische ein anderes VPX-Programm (z. B. 10.8 GL für die meisten, 10.9 für einige), startet das Tool für jeden Tisch das richtige. Es funktioniert eigenständig, ohne den VPX VR Launcher.

1. Setup, Tab **VPX**: bis zu vier Programme **A-D** eintragen. Für jedes: einen Namen (nur für die Logs), die **Art** (`10.8 (GL, OpenComposite)`, `10.8.1 (BGFX)` oder `10.9 (BGFX, ungetestet)`), das Programm, die Startoptionen und die **Einstellungsdatei** dieses VPX. Bleibt die Einstellungsdatei leer, wird sie automatisch gesucht (`%APPDATA%\VPinballX\<Version>\VPinballX.ini`, dann der Programmordner); die Zeile darunter zeigt, welche Datei verwendet wird, grün, wenn alles passt.
2. **Tischliste:** eine CSV-Datei mit den Spalten `Filename` und `VPX` (A-D), Trennzeichen `;`, z. B. die `tables.csv` des VPX VR Launchers. Sie wird nur gelesen, nie geändert. `Filename` ist die Tischdatei, oder ein Ordner und die Tischdatei bei einem Ordner pro Tisch (`Checkpoint (Data East 1991)\Checkpoint (Data East 1991)2.1.vpx`, `\` oder `/`), immer relativ zum Tischordner. Das Bild heisst trotzdem nur wie die Tischdatei und liegt im Bildordner. Zeilen mit absolutem Pfad, `..` oder tieferen Ordnern werden ignoriert und im Log genannt. Tische mit leerem Feld `VPX` und Tische, die nicht in der Liste stehen, nutzen **A**. Ohne Tischliste nutzen alle Tische A, genau wie bisher.
3. **Nur Tische der Variante:** nimmt nur die Tische einer Variante auf, z. B. nach dem Einrichten eines neuen VPX zusammen mit *Vorhandene Bilder neu erstellen*. Kommandozeile: `Capture.exe -Variant C`.

Ein Tisch wird **nie mit einem anderen Programm** aufgenommen als dem seiner Variante. Hat seine Variante kein Programm, fehlt das Programm oder seine Einstellungsdatei, oder ist der Buchstabe unbekannt, wird der Tisch übersprungen; am Ende des Batches stehen diese Tische mit Grund (auch in `capture-batch.log`, Status `skipped-variant` in `capture-log.csv`). `capture-batch.log` zeigt für jeden Tisch Variante, Art und Programm. Die VR-Tischhöhe und -größe (siehe oben) gelten je VPX-Art.

## Schritt 2: alle Tische aufnehmen

Doppelklick auf `Capture.exe` (verwendet `Capture-Settings.ini`). Ablauf pro Tisch:

1. Fehlt das Bild, wird VPX gestartet.
2. Der Tisch wird ausgerichtet und ein Spiel gestartet.
3. Das Bild wird gespeichert, danach wird VPX beendet.

- Option **Die Bilder sind im Tischordner** (Registerkarte Batch): Jedes PNG wird neben seinem Tisch mit gleichem Namen gespeichert. Das Löschen von Bildern ohne Tisch ist dann aus, die Logs landen im Ordner `logs` des Tools.
- Vorhandene Bilder werden übersprungen (`-Force` erstellt sie neu), Bilder ohne Tisch werden gelöscht (`-KeepOrphans` verhindert das).
- Das Protokoll steht in `<Bildordner>\capture-log.csv`, das Runtime-Log in `<Bildordner>\vpxcapture-runtime.log`.

Weitere Parameter:

| Parameter | Bedeutung |
|---|---|
| `-Filter "Williams*"` | nur passende Dateinamen |
| `-OutDir "D:\Bilder"` | anderer Ausgabeordner |
| `-Delay 30` | Wartezeit in Sekunden (überschreibt die ini), z. B. für langsam bootende ROMs |
| `-Timeout 120` | VPX nach so vielen Sekunden hart beenden, falls etwas hängt |
| `-AddBackglass` | blendet bei Tischen ohne eigene VR-Backbox ein Standard-Backglass ein (für VR-Tische weglassen) |
| `-BaseIni "..."` | VPX-Einstellungen, die als Vorlage kopiert werden (sonst automatisch gesucht) |

### VPX-Einstellungen

Das Skript startet VPX mit **deinen normalen Einstellungen**. VR muss dort aktiviert sein („Enable VR“ auf Enabled oder Autodetect), Grafik-Backend Direct3D 11. Die Kamera bezieht sich auf deine gespeicherte VR-Tischposition.

Optional legt `-UseCaptureIni` eine eigene Kopie `VPinballX-capture.ini` an und übergibt sie per `-Ini`. Bei manchen 10.8.1-Builds (z. B. 6482) stürzt VPX mit `-Ini` allerdings ab, deshalb ist das standardmäßig aus. `-AddBackglass` wirkt nur zusammen mit `-UseCaptureIni`.

## Bekannte Stolpersteine

- **Gehäuse oder Backbox fehlen:** Manche VR-Tische haben im Skript `Const VRRoom = 0`. Dann eine Kopie des Skripts als `<Tischname>.vbs` neben den Tisch legen und dort `VRRoom` auf einen Raum setzen. VPX lädt die .vbs statt des eingebauten Skripts.
- **Tische ohne VR-Raum** zeigen nur Spielfeld und Gehäuse, eventuell schwebend vor schwarzem Hintergrund. Mit `-AddBackglass` kommt wenigstens ein Backglass dazu.
- **Skriptfehler-Dialoge** blockieren VPX. Nach `-Timeout` wird VPX beendet und der Tisch im Protokoll als `timeout` markiert.
- **Keine Bilder, Log leer:** Prüfen, ob das Skript als Administrator lief. Dann sieht VPX die virtuelle Brille nicht und versucht die echte zu benutzen.
- **OpenXR-Zusatzprogramme** (z. B. OpenXR Toolkit, OpenKneeboard) hängen sich als „implicit API layer“ in jede OpenXR-App, auch hier. Bei Problemen für die Aufnahme deaktivieren.
- **VPX 10.8 bleibt im Editor:** Startoptionen `-minimized -play` verwenden. Das Sicherheitsnetz schließt VPX nach 3 s trotzdem, siehe `capture-batch.log`.
- **VPX 10.8: keine Credits / Spiel startet nicht:** Das VPX-Fenster hatte nicht den Fokus. Während der Aufnahme Maus und Tastatur nicht benutzen; Fokus-Zeilen in `vpxcapture-runtime.log` prüfen.
- **Bilder zu dunkel oder zu hell:** in der ini `ForceSrgbConversion = 1` testen.

## Selbst bauen (optional)

Quellcode, Bauanleitung und neue Versionen: https://github.com/andrebiedermann63/VPX-VR-Screenshot

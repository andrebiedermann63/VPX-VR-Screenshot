<!-- VPX-VR-Screenshot 29 -->
## English

**Fix for VPX 10.9 with Direct3D 12.** If VPX 10.9 is set to the graphics backend *Direct3D12* (seen with release candidate 3, Rev. 7477), every table stopped with *VR mode activated but OpenXR initialization failed*: VPX then asks the OpenXR runtime for Direct3D 12, and the virtual headset of the tool supports Direct3D 11 only.

- During the capture the batch now sets `[Player] GfxBackend = Direct3D11` in the settings file of the 10.9 variant and puts your value back afterwards, like the other temporary settings. Your normal play is not affected.
- This also works for start files (.bat, e.g. Spike2Vpx), because they copy that settings file.
- The window and `capture-batch.log` show *Graphics backend for variant …*.

**Update:** unzip over your old folder. `Capture-Settings.ini` and `runtime\vpxcapture.ini` in the zip are the default settings: keep a copy of yours and put them back, or do not copy these two files.

## Deutsch

**Korrektur für VPX 10.9 mit Direct3D 12.** Ist VPX 10.9 auf das Grafik-Backend *Direct3D12* gestellt (gesehen mit Release Candidate 3, Rev. 7477), brach jeder Tisch mit *VR mode activated but OpenXR initialization failed* ab: VPX verlangt dann von der OpenXR-Runtime Direct3D 12, und die virtuelle Brille des Tools kann nur Direct3D 11.

- Während der Aufnahme setzt der Batch jetzt `[Player] GfxBackend = Direct3D11` in der Einstellungsdatei der 10.9-Variante und stellt deinen Wert danach zurück, wie die anderen vorübergehenden Einstellungen. Dein normales Spielen ist davon nicht betroffen.
- Das gilt auch für Start-Dateien (.bat, z. B. Spike2Vpx), weil sie diese Einstellungsdatei kopieren.
- Im Fenster und in `capture-batch.log` steht *Graphics backend for variant …*.

**Update:** Über den alten Ordner entpacken. `Capture-Settings.ini` und `runtime\vpxcapture.ini` in der Zip sind die Standard-Einstellungen: Deine vorher sichern und zurückkopieren, oder diese zwei Dateien nicht kopieren.

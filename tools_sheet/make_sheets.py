#!/usr/bin/env python3
"""Product sheets of VPX VR Screenshot (German and English PDF, A4, 2 pages).

Usage:  python3 make_sheets.py [output folder]
Needs:  Google Chrome or Chromium (headless printing) and the font Inter (falls back to sans-serif).
Texts:  the dictionaries DE and EN below. The version is read from dist/VERSION.txt of the repository.
Images: tools_sheet/images (settings window with clips, five table pictures, two icons).
"""
import html, os, pathlib, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
IMG = os.path.join(HERE, 'images')


def read_version():
    try:
        with open(os.path.join(REPO, 'dist', 'VERSION.txt'), encoding='utf-8') as f:
            return f.read().strip()
    except OSError:
        return '?'


URL = 'github.com/andrebiedermann63/VPX-VR-Screenshot'

DE = {
    'file': 'VPX-VR-Screenshot-Produktblatt-DE.pdf', 'lang': 'de',
    'subtitle': 'Automatische VR-Bilder deiner Visual-Pinball-X-Tische',
    'tagline': 'Ein Bild oder kurzes Video pro Tisch, immer aus derselben VR-Ansicht – ohne die Brille aufzusetzen.',
    'new': 'Neu: Start-Dateien (.bat) für Stern SPIKE 2 · ein Ordner pro Tisch (VPX 10.9)',
    'intro': 'Jede VR-Flippersammlung braucht Bilder für Frontend oder Launcher – von Hand heißt das: Brille auf, ein Tisch nach dem anderen. '
             'VPX VR Screenshot erledigt das selbst: Eine virtuelle VR-Brille ersetzt deine echte, VPX lädt jeden Tisch, startet ein Spiel, '
             'richtet den Tisch aus und speichert das Bild. Raum, Gehäuse, Spielfeld und Backglass wie in VR, jeder Tisch mit derselben Kamera.',
    'hero_caption': 'Das Einstellungsfenster mit Live-Vorschau: Kamerawerte, gespeicherte Kamerapositionen, feste VR-Tischhöhe. Rechts: Standbilder aus zwei Videoclips.',
    'features_title': 'Was VPX VR Screenshot kann',
    'features': [
        ('Neu: Start-Dateien (.bat)', 'Liegt neben dem Tisch eine .bat (z. B. Spike2Vpx für Stern SPIKE 2), startet das Tool sie statt VPX: Emulator, Aufnahme, sauberes Aufräumen.', True),
        ('Ein Ordner pro Tisch (VPX 10.9)', 'Die neue Ordnerstruktur von VPX 10.9 wird unterstützt, auch gemischt mit der alten. Das Bild heißt wie die Tischdatei, ohne Ordner.', False),
        ('Mehrere VPX-Versionen', 'Bis zu vier VPX-Programme in einem Lauf, z. B. 10.8 GL, 10.8.1 BGFX und 10.9. Jeder Tisch startet mit seiner Version, nie mit der falschen.', False),
        ('Keine Brille nötig', 'Eine virtuelle OpenXR-Brille ersetzt deine echte, nur für das vom Tool gestartete VPX. Dein VR-Setup bleibt unverändert.', False),
        ('Gleiche Kamera für jeden Tisch', 'Höhe, Abstand, Neigung und Blickwinkel sind fest, und jeder Tisch wird vor dem Bild automatisch ausgerichtet.', False),
        ('Live-Vorschau und Kamerapositionen', 'Tisch auf das Fenster ziehen und die Kamera einstellen. Positionen unter einem Namen speichern und mit einem Klick laden.', False),
        ('Vollautomatischer Batch', 'Credits, Spielstart, Ausrichten, Bild, nächster Tisch: etwa 30 s pro Tisch. Es werden nur fehlende Bilder erstellt.', False),
        ('Bilder oder Videos', 'PNG in jeder Größe oder kurze MP4- / OGV-Clips mit sanftem Kameraschwenk, im Demo-Modus oder mit laufendem Spiel.', False),
        ('Robust', 'Hängende Tische und Skriptfehler werden übersprungen, übrige PinUP- und B2S-Programme beendet, deine VPX-Einstellungen wiederhergestellt.', False),
        ('Unabhängig von deiner Brille', 'Tisch beim Spielen höher oder tiefer gestellt? Tischhöhe und -größe werden für jede Aufnahme festgehalten, die Bilder bleiben gleich.', False),
    ],
    'gallery_title': 'Bilder für die ganze Sammlung',
    'gallery_caption': 'Hochformat 2:3 oder 9:16 in jeder Auflösung, benannt wie der Tisch: bereit für PinUP Popper, den VPX VR Launcher oder jedes andere Frontend.',
    'window_title': 'Das Einstellungsfenster auf einen Blick',
    'window': [
        ('Erste Schritte', 'Fünf Schritte mit grünem Haken: VPX-Programm, Selbsttest, Ordner, Kamera, Aufnahme'),
        ('Kamera', 'Position, Höhe, Neigung, Blickwinkel, Drehen/Kippen · gespeicherte Positionen · feste VR-Tischhöhe'),
        ('Aufnahme', 'Bildgröße und Format, Supersampling, Zeiten und die Tastenfolge für den Spielstart'),
        ('Video', 'Bild oder Video (MP4 / OGV), Länge, Schwenk, Größe, Bildrate, Bitrate, Demo oder Spiel'),
        ('VPX', 'VPX-Programme A–D (10.8, 10.8.1, 10.9) · Tischliste mit Ordnern · nur Tische einer Version'),
        ('Batch', 'Tisch- und Bildordner, Dateifilter, Timeout, Hilfsprogramme, Wartezeiten der Start-Dateien, Sprache'),
        ('Fenstergröße', 'Normal (100%), Groß (150%) oder Doppelt (200%)'),
    ],
    'specs_title': 'Technische Daten',
    'specs': [
        ('System', 'Windows 10/11, 64 Bit, Grafikkarte mit DirectX 11'),
        ('Voraussetzung', 'Visual Pinball X 10.9, 10.8.1 (BGFX) oder 10.8 (GL) mit OpenComposite, VR in VPX aktiv'),
        ('Tischordner', 'Alle Tische in einem Ordner oder ein Ordner pro Tisch (VPX 10.9), auch gemischt'),
        ('Start-Dateien', '<Tisch>.bat neben der .vpx wird statt VPX gestartet (z. B. Spike2Vpx, Stern SPIKE 2)'),
        ('Brille', 'Nicht nötig: virtuelle OpenXR-Runtime, nur für das vom Tool gestartete VPX aktiv'),
        ('Bilder', 'PNG, 2:3 oder 9:16, jede Größe, Supersampling 1–4'),
        ('Videos', 'MP4 (H.264) oder OGV (Ogg Theora), Standard 5 s, 1080 × 1620, 30 fps'),
        ('Tempo', 'Etwa 30 s pro Tisch, nur fehlende Bilder'),
        ('Sprachen', 'Deutsch und Englisch'),
        ('Version', '{v} · kostenlos, Open Source (MIT)'),
    ],
    'install_title': 'Installation',
    'install': [
        ('Herunterladen', 'Die Zip unter „Releases“ auf ' + URL + ' laden und an einen festen Ort entpacken, z. B. C:\\VPX-VR-Screenshot. Nicht als Administrator starten.'),
        ('Einrichten', 'Setup.exe starten und „Erste Schritte“ folgen: VPX-Programm, Selbsttest, Tischordner und Bildordner.'),
        ('Kamera', 'Einen Tisch auf das Fenster ziehen, auf die Vorschau warten und die Kamera einstellen.'),
        ('Aufnehmen', '„Alle Tische aufnehmen“ klicken und den PC währenddessen in Ruhe lassen.'),
    ],
    'tip_title': 'Tipp',
    'tip': 'Tische in eigenen Ordnern (VPX 10.9)? Einfach den obersten Tischordner wählen, die Unterordner werden mitgesucht. '
           'Mit der tables.csv des VPX VR Launchers startet jeder Tisch mit seiner VPX-Version.',
    'closing_title': 'VPX VR Screenshot – deine ganze Sammlung, aus derselben VR-Ansicht.',
    'closing': 'Virtuelle Brille, automatischer Batch, Bilder und Videos für Visual Pinball X 10.8, 10.8.1 und 10.9.',
    'download': 'Download: ',
    'page': 'Seite {n} von 2',
}

EN = {
    'file': 'VPX-VR-Screenshot-Product-Sheet-EN.pdf', 'lang': 'en',
    'subtitle': 'Automatic VR pictures of your Visual Pinball X tables',
    'tagline': 'One picture or short video per table, always from the same VR view, without putting on a headset.',
    'new': 'New: start files (.bat) for Stern SPIKE 2 · one folder per table (VPX 10.9)',
    'intro': 'Every VR pinball collection needs pictures for the frontend or launcher, and taking them by hand means one table after the other with the headset on. '
             'VPX VR Screenshot does it on its own: a virtual VR headset takes the place of your real one, VPX loads each table, a game is started, '
             'the table is aligned and the picture is saved. Room, cabinet, playfield and backglass look exactly as in VR, and every table is seen from the same camera.',
    'hero_caption': 'The settings window with live preview: camera values, saved camera positions, fixed VR table height. Right: stills from two video clips.',
    'features_title': 'What VPX VR Screenshot does',
    'features': [
        ('New: start files (.bat)', 'A .bat beside the table (e.g. Spike2Vpx for Stern SPIKE 2) is started instead of VPX: emulator, capture, clean shutdown.', True),
        ('One folder per table (VPX 10.9)', 'The new folder structure of VPX 10.9 is supported, also mixed with the old one. The picture is named after the table file, without the folder.', False),
        ('Several VPX versions', 'Up to four VPX programs in one run, e.g. 10.8 GL, 10.8.1 BGFX and 10.9. Every table starts with its own version, never with the wrong one.', False),
        ('No headset needed', 'A virtual OpenXR headset stands in for your real one, only for the VPX it starts. Your VR setup and SteamVR/OpenXR choice stay untouched.', False),
        ('Same camera for every table', 'Height, distance, tilt and field of view are fixed, and every table is aligned automatically before the picture is taken.', False),
        ('Live preview and saved positions', 'Drop a table on the window and fine-tune the camera. Store positions under a name and load them with one click.', False),
        ('Fully automatic batch', 'Credits, game start, alignment, picture, next table: about 30 s per table. Only missing pictures are created.', False),
        ('Pictures or videos', 'PNG in any size with supersampling, or short MP4 / OGV clips with a smooth camera swing, in demo mode or with a running game.', False),
        ('Robust', 'Hanging tables and script error dialogs are skipped, leftover PinUP and B2S programs are closed. Your VPX settings are restored afterwards.', False),
        ('Independent of your headset', 'Moved the table up or down while playing? Table height and size are pinned for every capture, so the pictures stay the same.', False),
    ],
    'gallery_title': 'Pictures for your whole collection',
    'gallery_caption': 'Portrait 2:3 or 9:16 in any resolution, named like the table: ready for PinUP Popper, the VPX VR Launcher or any other frontend.',
    'window_title': 'The settings window at a glance',
    'window': [
        ('Getting started', 'Five steps with green check marks: VPX program, self test, folders, camera, capture'),
        ('Camera', 'Position, height, tilt, field of view, yaw/roll · saved positions · fixed VR table height'),
        ('Capture', 'Picture size and format, supersampling, timing and the key sequence that starts a game'),
        ('Video', 'Picture or video (MP4 / OGV), length, swing, size, frame rate, bitrate, demo or game'),
        ('VPX', 'VPX programs A–D (10.8, 10.8.1, 10.9) · table list with folders · only tables of one version'),
        ('Batch', 'Tables and pictures folder, file name filter, timeout, helper programs, start file waiting times, language'),
        ('Window size', 'Normal (100%), Large (150%) or Double (200%)'),
    ],
    'specs_title': 'Specifications',
    'specs': [
        ('System', 'Windows 10/11, 64-bit, DirectX 11 graphics card'),
        ('Requires', 'Visual Pinball X 10.9, 10.8.1 (BGFX) or 10.8 (GL) with OpenComposite, VR enabled in VPX'),
        ('Tables folder', 'All tables in one folder or one folder per table (VPX 10.9), also mixed'),
        ('Start files', '<table>.bat beside the .vpx is started instead of VPX (e.g. Spike2Vpx, Stern SPIKE 2)'),
        ('Headset', 'Not needed: virtual OpenXR runtime, active only for the VPX the tool starts'),
        ('Pictures', 'PNG, 2:3 or 9:16, any size, supersampling 1–4'),
        ('Videos', 'MP4 (H.264) or OGV (Ogg Theora), default 5 s, 1080 × 1620, 30 fps'),
        ('Speed', 'About 30 s per table, only missing pictures'),
        ('Languages', 'English and German'),
        ('Version', '{v} · free, open source (MIT)'),
    ],
    'install_title': 'Installation',
    'install': [
        ('Download', 'Get the zip under “Releases” on ' + URL + ' and unzip it to a fixed place, e.g. C:\\VPX-VR-Screenshot. Do not run it as administrator.'),
        ('Set up', 'Start Setup.exe and follow “Getting started”: VPX program, self test, tables folder and pictures folder.'),
        ('Camera', 'Drop a table on the window, wait for the preview and adjust the camera.'),
        ('Capture', 'Click “Capture all tables” and leave the PC alone while it runs.'),
    ],
    'tip_title': 'Tip',
    'tip': 'Tables in their own folders (VPX 10.9)? Just choose the top tables folder, the subfolders are searched too. '
           'With the tables.csv of the VPX VR Launcher every table starts with its own VPX version.',
    'closing_title': 'VPX VR Screenshot – your whole collection, pictured from the same VR view.',
    'closing': 'Virtual headset, automatic batch, pictures and videos for Visual Pinball X 10.8, 10.8.1 and 10.9.',
    'download': 'Download: ',
    'page': 'Page {n} of 2',
}

CSS = r"""
@page { size: A4; margin: 0; }
* { box-sizing: border-box; }
html, body { margin: 0; padding: 0; }
body { font-family: 'Inter', 'Segoe UI', Arial, sans-serif; color: #1f2230; -webkit-print-color-adjust: exact; print-color-adjust: exact; }
.page { width: 210mm; height: 297mm; position: relative; overflow: hidden; page-break-after: always; }
.page:last-child { page-break-after: auto; }
.content { padding: 0 14mm; }
header { background: linear-gradient(100deg, #0d0f27 0%, #1e1f55 55%, #403b90 100%); color: #fff; padding: 7.5mm 14mm 5.5mm; display: flex; gap: 8mm; align-items: center; border-bottom: 1.6mm solid #e2ba54; }
header img { width: 30mm; height: 30mm; }
header h1 { margin: 0; font-size: 27pt; font-weight: 800; letter-spacing: -0.3pt; }
header .sub { color: #e2ba54; font-weight: 700; font-size: 11.5pt; margin-top: 1mm; }
header .tag { font-size: 8.6pt; margin-top: 2.2mm; line-height: 1.45; color: #e7e8f4; max-width: 125mm; }
header .new { display: inline-block; margin-top: 2.6mm; background: #e2ba54; color: #15173a; font-weight: 800; font-size: 8.4pt; padding: 1.1mm 3mm; border-radius: 1.2mm; }
.intro { font-size: 8.6pt; line-height: 1.55; color: #3a3d4a; margin: 4.5mm 0 3.5mm; }
.hero img { width: 100%; border-radius: 2mm; box-shadow: 0 0.6mm 2mm rgba(0,0,0,0.35); display: block; }
.caption { font-style: italic; font-size: 6.9pt; color: #6b6e7b; margin-top: 1.6mm; line-height: 1.45; }
h2 { font-size: 12.5pt; font-weight: 800; margin: 4mm 0 2.6mm; padding-left: 3mm; border-left: 1.4mm solid #4a4fc0; line-height: 1.15; }
.cards { display: grid; grid-template-columns: 1fr 1fr; gap: 2mm 3mm; }
.card { background: #f3f3f5; border-radius: 1.6mm; padding: 2.2mm 3.2mm 2.4mm; border: 0.25mm solid #e6e6ec; }
.card .t { font-weight: 700; font-size: 8.4pt; display: flex; align-items: center; gap: 2mm; }
.card .t::before { content: ''; width: 3mm; height: 3mm; background: #e2ba54; border-radius: 0.6mm; flex: none; }
.card .d { font-size: 7.4pt; line-height: 1.45; color: #3a3d4a; margin-top: 1.2mm; }
.card.hl { background: #15173a; border-color: #15173a; }
.card.hl .t { color: #e2ba54; }
.card.hl .d { color: #e7e8f4; }
.gallery { display: flex; gap: 2.4mm; }
.gallery img { width: calc((100% - 4 * 2.4mm) / 5); aspect-ratio: 2 / 3; object-fit: cover; border-radius: 1.6mm; box-shadow: 0 0.5mm 1.6mm rgba(0,0,0,0.3); }
table { border-collapse: collapse; width: 100%; font-size: 7.6pt; }
.window td { padding: 2mm 2.4mm; border-bottom: 0.25mm solid #e1e1e7; vertical-align: top; line-height: 1.4; }
.window tr:nth-child(odd) td { background: #f3f3f5; }
.window td:first-child { font-weight: 700; width: 36mm; }
.cols { display: grid; grid-template-columns: 1fr 1fr; gap: 7mm; }
.specs td { padding: 1.7mm 0; border-bottom: 0.25mm solid #e1e1e7; vertical-align: top; line-height: 1.42; }
.specs td:first-child { font-weight: 700; width: 26mm; padding-right: 2mm; }
.steps { list-style: none; margin: 0; padding: 0; }
.steps li { display: flex; gap: 2.6mm; margin-bottom: 2.8mm; }
.steps .n { flex: none; width: 5.6mm; height: 5.6mm; border-radius: 50%; background: #4a4fc0; color: #fff; font-weight: 700; font-size: 7.6pt; display: flex; align-items: center; justify-content: center; }
.steps .t { font-weight: 700; font-size: 8.2pt; }
.steps .d { font-size: 7.5pt; line-height: 1.45; color: #3a3d4a; margin-top: 0.4mm; }
.tip { background: #15173a; color: #e7e8f4; border-radius: 1.6mm; padding: 3mm 3.6mm; font-size: 7.5pt; line-height: 1.5; }
.tip b { color: #e2ba54; font-size: 8.4pt; display: block; margin-bottom: 0.8mm; }
.closing { margin-top: 5mm; background: #f3f3f5; border: 0.25mm solid #e1e1e7; border-radius: 1.6mm; padding: 3.4mm 5mm; display: flex; gap: 5mm; align-items: center; }
.closing img { width: 14mm; height: 14mm; }
.closing .t { font-weight: 800; font-size: 9.6pt; }
.closing .d { font-size: 7.6pt; color: #4b4e5c; margin-top: 0.8mm; line-height: 1.45; }
.closing .u { font-size: 7.6pt; color: #4a4fc0; font-weight: 700; margin-top: 0.8mm; }
footer { position: absolute; left: 14mm; right: 14mm; bottom: 7mm; border-top: 0.25mm solid #e1e1e7; padding-top: 2mm; display: flex; justify-content: space-between; font-size: 6.6pt; color: #7b7e8b; }
"""


def esc(s):
    return html.escape(s, quote=True)


def build_html(T, v):
    def img(name):
        return pathlib.Path(IMG, name).as_uri()
    cards = ''.join('<div class="card%s"><div class="t">%s</div><div class="d">%s</div></div>'
                    % (' hl' if hl else '', esc(t), esc(d)) for t, d, hl in T['features'])
    window = ''.join('<tr><td>%s</td><td>%s</td></tr>' % (esc(a), esc(b)) for a, b in T['window'])
    specs = ''.join('<tr><td>%s</td><td>%s</td></tr>' % (esc(a), esc(b.format(v=v))) for a, b in T['specs'])
    steps = ''.join('<li><div class="n">%d</div><div><div class="t">%s</div><div class="d">%s</div></div></li>'
                    % (i + 1, esc(a), esc(b)) for i, (a, b) in enumerate(T['install']))
    gallery = ''.join('<img src="%s">' % img('table%d.jpg' % i) for i in range(1, 6))
    foot = 'VPX VR Screenshot · Version %s · by Speedygonzales' % esc(v)
    return f"""<!DOCTYPE html><html lang="{T['lang']}"><head><meta charset="utf-8"><style>{CSS}</style></head><body>
<div class="page">
  <header><img src="{img('icon-setup.png')}"><div>
    <h1>VPX VR Screenshot</h1><div class="sub">{esc(T['subtitle'])}</div>
    <div class="tag">{esc(T['tagline'])}</div>
    <div class="new">{esc(T['new'].format(v=v))}</div></div></header>
  <div class="content">
    <p class="intro">{esc(T['intro'])}</p>
    <div class="hero"><img src="{img('settings-and-clips.jpg')}"></div>
    <div class="caption">{esc(T['hero_caption'])}</div>
    <h2>{esc(T['features_title'])}</h2>
    <div class="cards">{cards}</div>
  </div>
  <footer><span>{foot}</span><span>{esc(T['page'].format(n=1))}</span></footer>
</div>
<div class="page">
  <div style="height:1.6mm;background:linear-gradient(90deg,#0d0f27,#403b90)"></div>
  <div class="content">
    <h2 style="margin-top:6mm">{esc(T['gallery_title'])}</h2>
    <div class="gallery">{gallery}</div>
    <div class="caption">{esc(T['gallery_caption'])}</div>
    <h2>{esc(T['window_title'])}</h2>
    <table class="window">{window}</table>
    <div class="cols">
      <div><h2>{esc(T['specs_title'])}</h2><table class="specs">{specs}</table></div>
      <div><h2>{esc(T['install_title'])}</h2><ol class="steps">{steps}</ol>
        <div class="tip"><b>{esc(T['tip_title'])}</b>{esc(T['tip'])}</div></div>
    </div>
    <div class="closing"><img src="{img('icon-capture.png')}"><div>
      <div class="t">{esc(T['closing_title'])}</div><div class="d">{esc(T['closing'])}</div>
      <div class="u">{esc(T['download'])}{URL}</div></div></div>
  </div>
  <footer><span>{foot}</span><span>{esc(T['page'].format(n=2))}</span></footer>
</div>
</body></html>"""


def find_chrome():
    for name in ('google-chrome', 'chromium', 'chromium-browser', 'chrome'):
        p = shutil.which(name)
        if p:
            return p
    for p in (r'C:\Program Files\Google\Chrome\Application\chrome.exe', r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'):
        if os.path.exists(p):
            return p
    sys.exit('Chrome/Chromium/Edge not found')


def main():
    out = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.join(HERE, 'out')
    os.makedirs(out, exist_ok=True)
    v = read_version()
    chrome = find_chrome()
    for T in (DE, EN):
        with tempfile.NamedTemporaryFile('w', suffix='.html', delete=False, encoding='utf-8') as f:
            f.write(build_html(T, v))
            page = f.name
        pdf = os.path.join(out, T['file'])
        subprocess.run([chrome, '--headless', '--disable-gpu', '--disable-background-networking', '--disable-component-update', '--no-sandbox', '--no-pdf-header-footer',
                        '--allow-file-access-from-files', '--print-to-pdf=' + pdf, pathlib.Path(page).as_uri()],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        shutil.copy(page, os.path.join(out, T['file'].replace('.pdf', '.html')))
        os.remove(page)
        print(pdf)


if __name__ == '__main__':
    main()

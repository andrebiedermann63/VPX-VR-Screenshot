# Product sheets

`make_sheets.py` makes the two product sheets (A4, 2 pages each) of VPX VR Screenshot:
`VPX-VR-Screenshot-Produktblatt-DE.pdf` and `VPX-VR-Screenshot-Product-Sheet-EN.pdf`.

    python make_sheets.py            (PDFs in tools_sheet/out)
    python make_sheets.py <folder>   (PDFs in <folder>)

- Needs Python 3 and Google Chrome, Chromium or Microsoft Edge (headless printing). Font: Inter, otherwise a sans-serif font.
- The version number comes from `dist/VERSION.txt`.
- All texts are in the dictionaries `DE` and `EN` in the script; the pictures are in `images/`.
- An `.html` copy of each sheet is written next to the PDF, for checking in a browser.
- The published PDFs are in `docs/` (linked from the main README). For a new version: run `python make_sheets.py`, check the PDFs in `out/` and copy them to `docs/` (the HTML copies are not needed there).

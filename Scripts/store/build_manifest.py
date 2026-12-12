#!/usr/bin/env python3
"""Build a compose manifest: every locale x screen for one device class.
usage: build_manifest.py <iphone|ipad> <raw_root> <art_dir> <out_root> > manifest.json
raw_root/<appLang>/<screen>.png come from capture_all.sh; captions from docs/appstore/screenshots/captions/<locale>.json.
Output: <out_root>/<locale>/<slot>-NN-<screen>.png (deliver reads fastlane/screenshots/<locale>/)."""
import json, os, sys

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CAPS = os.path.join(REPO, "docs/appstore/screenshots/captions")
# App Store locale -> in-app language code (LocalizationManager.AppLanguage)
LOCALES = {"en-US": "en", "ar-SA": "ar", "bn-BD": "bn", "de-DE": "de", "es-MX": "es", "fr-FR": "fr", "hi": "hi", "it": "it",
           "ja": "ja", "ko": "ko", "pt-BR": "pt", "ru": "ru", "th": "th", "ur-PK": "ur", "zh-Hans": "zh"}
# order = App Store order; (screen, background, accent colour)
SCREENS = [("cockpit", "bg-01-cockpit", "#E35BFF"), ("dashboard", "bg-02-dashboard", "#3FA9FF"),
           ("compass", "bg-03-compass", "#FF4F9A"), ("steps", "bg-04-steps", "#FFB020"),
           ("attitude", "bg-05-attitude", "#FFA552"), ("cpu", "bg-06-cpu", "#4C8DFF"),
           ("depth", "bg-07-depth", "#FFD23F"), ("ai", "bg-08-ai", "#D77BFF"),
           ("network", "bg-09-network", "#2FE0E8"), ("logger", "bg-10-logger", "#3BE08A")]
SIZE = {"iphone": (1320, 2868, "iphone-6.9", "iPhone"), "ipad": (2064, 2752, "ipad-13", "iPad")}

def main():
    device, raw, art, out = sys.argv[1:5]
    w, h, slot, name = SIZE[device]
    jobs = []
    for loc, lang in LOCALES.items():
        path = os.path.join(CAPS, f"{loc}.json")
        if not os.path.exists(path):
            print(f"skip {loc}: no captions", file=sys.stderr); continue
        caps = json.load(open(path))
        for i, (scr, bg, col) in enumerate(SCREENS, 1):
            c = caps[scr]
            shot = os.path.join(raw, lang, f"{scr}.png")
            if not os.path.exists(shot):
                print(f"missing {shot}", file=sys.stderr); continue
            jobs.append({"bg": os.path.join(art, bg + ".jpg"), "shot": shot,
                         "out": os.path.join(out, loc, f"{slot}-{i:02d}-{scr}.png"),
                         "title": c["title"].replace("{device}", name), "accent": c["accent"].replace("{device}", name),
                         "sub": c["sub"].replace("{device}", name), "color": col, "width": w, "height": h, "device": device})
    json.dump(jobs, sys.stdout, ensure_ascii=False, indent=1)

if __name__ == "__main__":
    main()

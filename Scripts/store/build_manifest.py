#!/usr/bin/env python3
"""Build a compose manifest: every locale x screen for one device class.
usage: build_manifest.py <iphone|ipad> <raw_root> <art_dir> <out_root> [langs...] > manifest.json
raw_root/<appLang>/<screen>.png come from capture_all.sh, raw_root/recap/<style>-<appLang>.png from Scripts/recap/render.sh; captions from docs/appstore/screenshots/captions/<locale>.json.
Output: <out_root>/<locale>/<slot>-NN-<screen>.png (deliver reads fastlane/screenshots/<locale>/)."""
import json, os, sys

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CAPS = os.path.join(REPO, "docs/appstore/screenshots/captions")
# App Store locale -> in-app language code (LocalizationManager.AppLanguage)
LOCALES = {"en-US": "en", "ar-SA": "ar", "bn-BD": "bn", "de-DE": "de", "es-MX": "es", "fr-FR": "fr", "hi": "hi", "it": "it",
           "ja": "ja", "ko": "ko", "pt-BR": "pt", "ru": "ru", "th": "th", "ur-PK": "ur", "zh-Hans": "zh"}
# Order = App Store order: (screen, accent colour, layout). The background is art/bg-NN-<screen>.jpg.
# Layouts (compose.swift): classic, tilt (angle), fan and front (left/right pictures behind or before the device), pop (one part magnified).
# `shot`, `left` and `right` name captures from screens.txt; "recap:<style>" is a frame from Scripts/recap/render.sh.
# `crop` is x, y, width, height of the magnified part, 0...1 from the top left, for (iPhone, iPad); `at` moves that part down the page.
SCREENS = [
    ("cockpit", "#E35BFF", {"layout": "tilt", "angle": 6}),
    ("recap", "#2FE6C8", {"layout": "front", "left": "recap:poster", "right": "recap:aurora", "sidesAreCards": True}),
    ("showoff", "#FF4F9A", {"layout": "front", "shot": "compass", "left": "steps", "right": "attitude"}),
    ("sensors", "#3FA9FF", {}),
    ("ride", "#FFA552", {"layout": "fan", "left": "snow", "right": "solar"}),
    ("trail", "#5BE37A", {"layout": "tilt", "angle": -6}),
    ("depth", "#FFD23F", {}),
    # An iPad shows the whole page in its upper half, so four of its cards stand enlarged in the lower half.
    ("ai", "#D77BFF", {"layout": "tilt", "angle": 6, "ipad": {"layout": "pop", "at": 0.655}}),
    ("network", "#2FE0E8", {"layout": "pop", "crop": ((0.04, 0.461, 0.92, 0.275), (0.012, 0.6095, 0.484, 0.152))}),
    ("logger", "#9BE03B", {"layout": "pop", "crop": ((0.03, 0.275, 0.94, 0.17), (0.012, 0.167, 0.976, 0.076))}),
]
# Where a language has taller lines, or a page that runs from right to left, the part sits elsewhere.
CROPS = {
    ("iphone", "logger", "ur"): (0.03, 0.308, 0.94, 0.184),
    ("ipad", "network", "th"): (0.012, 0.6204, 0.484, 0.152), ("ipad", "network", "hi"): (0.012, 0.632, 0.484, 0.152),
    ("ipad", "network", "bn"): (0.012, 0.632, 0.484, 0.152), ("ipad", "network", "ar"): (0.504, 0.6131, 0.484, 0.152),
    ("ipad", "network", "ur"): (0.504, 0.6342, 0.484, 0.152), ("ipad", "network", "ko"): (0.012, 0.6001, 0.484, 0.152),
    ("ipad", "network", "zh"): (0.012, 0.6001, 0.484, 0.152), ("ipad", "logger", "th"): (0.012, 0.1757, 0.976, 0.078),
    ("ipad", "logger", "hi"): (0.012, 0.1757, 0.976, 0.078), ("ipad", "logger", "bn"): (0.012, 0.1757, 0.976, 0.078),
    ("ipad", "logger", "ar"): (0.012, 0.1728, 0.976, 0.078), ("ipad", "logger", "ur"): (0.012, 0.1903, 0.976, 0.08),
}
# First two rows of cards on the iPad's AI page: top and bottom, measured in the captures.
AI_ROWS = {
    "en": (0.1101, 0.2903), "ar": (0.1108, 0.2874), "bn": (0.1254, 0.3361), "de": (0.1101, 0.3009), "es": (0.121, 0.3129),
    "fr": (0.121, 0.3125), "hi": (0.1116, 0.2947), "it": (0.1101, 0.2903), "ja": (0.121, 0.2896), "ko": (0.1101, 0.2787),
    "pt": (0.1101, 0.2903), "ru": (0.121, 0.3118), "th": (0.1116, 0.2947), "ur": (0.113, 0.3078), "zh": (0.1101, 0.2787),
}
for _lang, (_top, _bottom) in AI_ROWS.items():
    CROPS["ipad", "ai", _lang] = (0.334 if _lang in ("ar", "ur") else 0.007, _top - 0.006, 0.659, _bottom - _top + 0.012)
# With these system languages iOS reports Apple Intelligence as not ready and the page greys out two tools: the part goes there.
AT = {("ipad", "ai", lang): 0.48 for lang in ("ar", "hi", "th")}
SIZE = {"iphone": (1320, 2868, "iphone-6.9", "iPhone"), "ipad": (2064, 2752, "ipad-13", "iPad")}

def main():
    device, raw, art, out, *only = sys.argv[1:]
    w, h, slot, name = SIZE[device]
    jobs = []
    for loc, lang in LOCALES.items():
        if only and lang not in only:
            continue
        path = os.path.join(CAPS, f"{loc}.json")
        if not os.path.exists(path):
            print(f"skip {loc}: no captions", file=sys.stderr); continue
        caps = json.load(open(path))

        def picture(name):
            style = name.partition(":")[2]
            p = os.path.join(raw, "recap", f"{style}-{lang}.png") if style else os.path.join(raw, lang, f"{name}.png")
            if not os.path.exists(p):
                sys.exit(f"missing {p}")
            return p

        for i, (scr, col, look) in enumerate(SCREENS, 1):
            c, look = caps[scr], dict(look.get(device) or look)
            look.pop("ipad", None)
            job = {"bg": os.path.join(art, f"bg-{i:02d}-{scr}.jpg"), "shot": picture(look.pop("shot", scr)),
                   "out": os.path.join(out, loc, f"{slot}-{i:02d}-{scr}.png"), "color": col, "width": w, "height": h, "device": device}
            job |= {k: c[k].replace("{device}", name) for k in ("title", "accent", "sub")}
            job |= {k: picture(look.pop(k)) for k in ("left", "right") if k in look}
            if look.get("layout") == "pop":
                look["crop"] = CROPS.get((device, scr, lang)) or look["crop"][device == "ipad"]
                if (device, scr, lang) in AT:
                    look["at"] = AT[device, scr, lang]
            jobs.append(job | look)
    json.dump(jobs, sys.stdout, ensure_ascii=False, indent=1)

if __name__ == "__main__":
    main()

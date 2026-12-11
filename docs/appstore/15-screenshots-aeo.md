# 15 · Screenshots & AEO metadata (2026-12-11)

## Screenshots: capture → Codex art → compose

```bash
# iPhone 6.9" (1320x2868) and iPad 13" (2064x2752); one simulator at a time
Scripts/store/make_screenshots.sh iphone <iPhone 18 Pro Max udid>
Scripts/store/make_screenshots.sh ipad   <iPad Pro 13-inch (M5) udid>
# then: fastlane screenshots   (or store_listing for metadata + screenshots)
```

| Piece | File | Notes |
|---|---|---|
| Screen list | `Scripts/store/screens.txt` | `name=<launch args>`; order = App Store order (see `SCREENS` in `build_manifest.py`) |
| Capture | `capture.sh`, `capture_all.sh` | `simctl launch` per screen per app language (`-appLanguage xx`), 9:41 status bar |
| Demo sensors | `Services/DemoSensorFeed.swift` | launch arg `--demo-sensors` drives motion/heading/pedometer/barometer in the Simulator; GPS is a real `simctl location` walk |
| Permission prompts | `iPhoneSensorsUITests/ScreenshotPrimeUITests` | taps Allow once per fresh install (motion can't be granted by `simctl privacy`) |
| Background art | `docs/appstore/screenshots/art/bg-*.jpg` | generated with Codex (`codex exec` image generation, prompt below). Text-free; the UI shown is always the real app |
| Captions | `docs/appstore/screenshots/captions/<locale>.json` | `title` (2 lines), `accent` (substring drawn in colour), `sub`; `{device}` → iPhone/iPad |
| Compose | `Scripts/store/compose.swift` | AppKit/CoreText, so Arabic/Urdu RTL, Thai, Devanagari, Bengali and CJK shape correctly; output opaque RGB PNG |
| Output | `fastlane/screenshots/<locale>/<slot>-NN-<screen>.png` | gitignored; `deliver` detects the device class by size |

Hero pages (`--screenshot dashboard|logger`) use `ScreenshotHeroView` mock data; their text comes from
`Translations.screenshotExtras` (it was not wired into the lookup before 2026-12-11, so they showed raw keys).

Codex art prompt (re-run to refresh): `codex exec --skip-git-repo-check -s workspace-write -C /tmp/codexart - < prompt.txt`
— ten 2:3 portraits, dark base + one accent each, top 30 % calm, "absolutely NO text, letters, numbers, logos, devices or UI".
Use the Codex binary under `~/.codex/packages/app-server-daemon/releases/*/bin/codex`; the Homebrew 0.169 build hangs on start.

## Metadata (AEO)

`docs/appstore/metadata/<locale>/` for 15 locales: en-US, ar-SA, bn-BD, de-DE, es-MX, fr-FR, hi, it, ja, ko, pt-BR, ru, th, ur-PK, zh-Hans
(de-DE, it, ja and ko are new in 1.3). The description is answer-first: an opening paragraph that states what the app is and does,
then question headings the way people ask assistants ("What sensors does my iPhone have?", "Can it measure distance with LiDAR?",
"Is it private?"). Limits: subtitle ≤ 30, promo ≤ 170, description ≤ 4000 characters, keywords ≤ 100 **bytes**.

The marketing page (`docs/index.html`) carries the same FAQ as visible HTML plus JSON-LD (`MobileApplication` + `FAQPage`),
and `docs/llms.txt` gives answer engines a plain-text summary. Keep the facts in all three identical.

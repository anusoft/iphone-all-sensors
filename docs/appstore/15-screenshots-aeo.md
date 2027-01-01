# 15 · Screenshots & AEO metadata (updated 2027-01-01 for 1.5)

## Screenshots: capture → Codex art → compose

```bash
# iPhone 6.9" (1320x2868) and iPad 13" (2064x2752); one simulator at a time
Scripts/store/make_screenshots.sh iphone <iPhone 18 Pro Max udid>
Scripts/store/make_screenshots.sh ipad   <iPad Pro 13-inch (M5) udid>
python3 -B Scripts/store/validate_listing.py
# then: fastlane screenshots   (or store_listing for metadata + screenshots)
```

| Piece | File | Notes |
|---|---|---|
| Screen list | `Scripts/store/screens.txt` | `name=<launch args>`. `SCREENS` in `build_manifest.py` sets the App Store order, accent colour and layout. At most 10 per size |
| Capture | `capture.sh`, `capture_all.sh` | `simctl launch` per screen per app language (`-appLanguage xx`), 9:41 status bar. The simulated walk restarts for every language |
| Demo sensors | `Services/DemoSensorFeed.swift` | Debug simulator launch arg `--demo-sensors` drives motion/heading/pedometer/barometer in the Simulator; GPS is a real `simctl location` walk |
| Permission prompts | `iPhoneSensorsUITests/ScreenshotPrimeUITests` | taps Allow once per fresh install (motion can't be granted by `simctl privacy`) |
| Background art | `docs/appstore/screenshots/art/bg-*.jpg` | generated with Codex (`codex exec` image generation, prompt below). Text-free; the UI shown is always the real app |
| Recap frames | `Scripts/recap/render.sh --still <scene>` | one finished recap scene per language, drawn by the app's own code; the two cards on picture 2 |
| Captions | `docs/appstore/screenshots/captions/<locale>.json` | `title` (2 lines), `accent` (substring drawn in colour), `sub`; `{device}` → iPhone/iPad |
| Compose | `Scripts/store/compose.swift` | Layouts `classic`, `tilt`, `fan`, `front` (side pictures over the lower corners) and `pop` (one part of the screen magnified). AppKit/CoreText, so Arabic/Urdu RTL, Thai, Devanagari, Bengali and CJK shape correctly; output opaque RGB PNG |
| Output | `fastlane/screenshots/<locale>/<slot>-NN-<screen>.png` | gitignored; `deliver` detects the device class by size |

**Every picture shows the real app.** The mock pages (`--screenshot dashboard|logger`, `ScreenshotHeroView`) are no longer used:
Guideline 2.3.3 wants the app in use. The pictures are: AR cockpit, Yearly Recap, Show-Off (compass, steps, horizon), Sensors tab,
rides (race car, snowboard, Solar Flight), GPS trail, LiDAR depth, AI pipelines, a real ping, a running recording.
The LED Sign has no picture of its own on purpose: sign apps are a crowded category (Guideline 4.3).

Launch options used only for captures: `--ride <solar|Race_car|…>`, `--tab <sensors|tools|system|health|logger>`, and in debug builds
`--recap-at <seconds>`, `--net-ping` (pings 1.1.1.1, and leaves out the panels that list addresses) and `--record` (starts a recording of every sensor).

After a change of text or layout, check where the magnified part of pictures 9 and 10 (and 8 on iPad) sits: `crop` in `SCREENS`, `CROPS` and `AI_ROWS` for a language that needs its own, `at` to put the part over an empty place.

Codex art prompt (re-run to refresh): `codex exec --skip-git-repo-check -s workspace-write -C /tmp/codexart - < prompt.txt`
— ten 2:3 portraits, dark base + one accent each, top 30 % calm, "absolutely NO text, letters, numbers, logos, devices or UI".
Homebrew `codex-cli 0.180.0` works (about 35 s per picture). Art files are named `bg-NN-<screen>.jpg`; the prompt must keep the top third calm for the headline.

## Preflight

The compositor measures each authored headline line at its natural width before scaling.
Keep explicit line breaks in the headline and one line for the subtitle. Mark simulated
motion, GPS and depth as demos and the recap as sample data in each locale. Never show a simulator
CPU reading as a device performance benchmark, and never the Interfaces or VPN panel: they show this Mac's own addresses.

Run `python3 -B Scripts/store/validate_listing.py` after generating both sizes. This checks
field lengths, localized accents, exact filenames, RGB dimensions and PNG endings. Review
captures visually for prompts, stale UI, missing data and incorrect localizations before upload.
Recompose from existing raw files only for copy or framing previews. Recapture for a release
when the underlying UI changes.

## Metadata (AEO)

`docs/appstore/metadata/<locale>/` for 15 locales: en-US, ar-SA, bn-BD, de-DE, es-MX, fr-FR, hi, it, ja, ko, pt-BR, ru, th, ur-PK, zh-Hans
(de-DE, it, ja and ko are new in 1.3). The description is answer-first: an opening paragraph that states what the app is and does,
then question headings the way people ask assistants ("What sensors does my iPhone have?", "Can it measure distance with LiDAR?",
"Is it private?"). Limits: subtitle ≤ 30, promo ≤ 170, description ≤ 4000 characters, keywords ≤ 100 **bytes**.

The marketing page (`docs/index.html`) carries the same FAQ as visible HTML plus JSON-LD (`MobileApplication` + `FAQPage`),
and `docs/llms.txt` gives answer engines a plain-text summary. Keep the facts in all three identical.

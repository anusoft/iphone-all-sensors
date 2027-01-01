# Yearly Recap

Health tab → **Yearly Recap**. Reads one calendar year from Apple Health and plays it as an animated clip that can be
saved as a video. Planned for 1.5: it asks for Health types that 1.4 does not.

## Privacy

- Everything runs on the device. The recap makes no network request and keeps no copy of the health values.
- Only the choices are saved (`recap.settings`: style, font, language, shape, scenes).
- The finished MP4 sits in the temporary folder with complete file protection. It is removed when the person leaves the
  screen or makes another one. It leaves the app only through Save to Photos or Share.
- The recap asks for its own Health types (`RecapHealth.readTypes`). Do not add them to
  `HealthSensorManager.healthReadTypes()`, which drives the first-run page. The page before Apple's sheet has one button
  that leads to the sheet, and never a skip.

## Files

| File | Holds |
|---|---|
| `Services/RecapData.swift` | Plain values, merging, the figures (`RecapStory`), the sample year |
| `Services/RecapHealth.swift` | The only HealthKit code |
| `Services/RecapModel.swift` | Loading states for the screen |
| `Services/RecapPages.swift` | Settings, which scenes a year can fill, timing, easing |
| `Services/RecapText.swift` | Words in 15 languages, workout names |
| `Services/RecapStyle.swift` | Style file format, colours, fonts |
| `Services/RecapVideo.swift` | MP4 writer |
| `Views/Dashboard/RecapStage.swift` | Drawing: `RecapFrame` is a function of time |
| `Views/Dashboard/RecapView.swift` | The screen |
| `Views/Dashboard/RecapGuide.swift` | How to add a watch or scale, and which apps saved to Health from when to when |
| `RecapStyles/*.json` | One file per style |

## Rules

- **A scene without data is left out.** Never show a zero or an invented figure. Health does not say whether access was
  refused, so the empty page names both causes.
- **`RecapFrame` depends only on its inputs and the time.** No state, no implicit animation, no material, map or shader.
  The preview and the video draw the same view.
- **Figures count once.** Daily totals come from Health's own statistics, which merge all devices. Overlapping sleep
  and doubled workouts are merged in `RecapMerge`. A night belongs to the day it ends on. Its stages come from the one
  device that recorded most of them. A short workout of another sport inside a long one is kept.
- **The year is Gregorian** (`RecapCalendar`). `Calendar.current` is Buddhist on many Thai devices.
- **A year still under way** is compared with the same stretch of the year before.
- **Values that do not start at zero** (sleep, heart rate) are always a line, never bars.
- **Labels are nouns** ("Nights recorded: 210"), because many languages change the noun with the number.

- **Every Health type fills a scene.** `RecapHealth.readTypes` lists them. App Review does not allow asking for a type the
  app does not use, so add a type and its scene together, and update `docs/privacy.html`, the reviewer notes and
  `NSHealthShareUsageDescription`. Cycle tracking, medication, symptoms and clinical records are left out on purpose.
- **A clip lasts at most 90 seconds** (`RecapTimeline.longest`). With more scenes each one gets shorter.
- **Comparing with last year is optional.** "Compare with 2025" sits beside the year. It switches the `change` scene, so it
  and the scene list always agree. It is disabled, with the reason, when last year has fewer than 30 days of data.
- **Every scene can be switched off or moved.** A scene added by an update goes to its usual place in a saved order.
- **"Not Now" on Apple's sheet leaves the question open.** Reads then fail with "authorization not determined", which counts
  as no data. The empty page offers the sample, and "Try again" asks again.

## Style file

A style is one JSON file in `RecapStyles/`. The number in the file name sets its place in the list.

| Field | Values |
|---|---|
| `id`, `name` | Short and unique. The name is not translated. |
| `palettes` | One or more. Each has an `id`, `backgrounds` (one per scene, in turn), `inks` (text) and `accents` |
| `font` | An `id` from `RecapFont.all`: `system` `rounded` `serif` `mono` `avenir` `condensed` `futura` `din` `didot` `typewriter` `marker` `thonburi` `sukhumvit` `maru` |
| `weight` | 400 to 900 |
| `uppercase`, `centered` | `true` or `false` |
| `backdrop` | `rings` `blocks` `paper` `pixels` `aurora` `lanes` |
| `entrance` | `rise` `slam` `reveal` `type` `blur` `slide` |
| `transition` | `iris` `columns` `fade` `pixels` `sweep` |
| `chart` | `bars` `dots` `line` `blocks` |
| `tempo` | 0.8 (calm) to 1.3 (quick) |

Each scene takes the ink that reads best on its background, and only accents with a contrast of at least 3. A font that
lacks the letters of the chosen language falls back to San Francisco.

## Previews and tests

`Scripts/recap/render.sh` draws the recap on the Mac with sample data, from the same files as the app. It needs no simulator.

```bash
Scripts/recap/render.sh --style pulse --lang en,th --shape portrait,square --out /tmp/recap
```

Add `--palette all`, `--font didot`, `--hide`, or `--video --seconds 8`. `RecapTests` covers the figures, words, contrast,
timing, pictures and video. Launch arguments: `--recap` opens the screen, `--recap-sample` uses the sample year,
`--recap-at <seconds>` stops it at one moment, and `--recap-make` also makes its video at once (both in debug builds).

## Apple's "past 30 days" choice (iOS 27)

Apple's Health sheet has a second page since iOS 27: **Past 30 Days and Future Data** or **All Recorded Data and
Future Data**. With 30 days most of the year is missing. Unlike a refusal, Health reports this limit
(`earliestAuthorizedSampleDate(for:)`), so `RecapModel.limitedFrom` is set when it hides part of the year shown, and the
recap says from which day Health shares data and how to change it. The rule is `RecapCalendar.limit` (unit-tested).
**Not yet seen on a device with the 30-day choice.**

An iPad has Health data only when iCloud Health sync is on for that iPad and the iPhone. Without it the empty page shows.

## Which devices reach the recap

Steps for the person: [`health-sync-guide.md`](health-sync-guide.md).

The recap reads Apple Health and nothing else, so a watch counts only if its app saves to Health. Under the scene list
the screen shows how many days of each kind were found. `--recap --recap-audit` (debug builds) prints, for each type,
which apps wrote it and since when, and whether overlapping days were counted once. It prints counts, never values.

Seen on 2026-12-31: after its Apple Health sync was switched on, Google Health (Fitbit) sent the newest days first and then
worked backwards, about 2 days of history per minute while it was on screen (3, 6, 8, then 16 days back within 11 minutes).
It then stopped at about 30 days, and connecting it again added nothing. Google documents no limit or schedule for this
direction. A low count in the first minutes can still mean that the days are arriving.
The recap reads Health again when the person comes back to it (`RecapModel.refresh`), and has a "Read Health again" button.
A change on return needs more days than before, and never replaces a finished video.

## Checked on a real iPhone (2026-12-31)

An iPhone 16 Pro Max on iOS 27.2.1 with a full real year (365 days, no Watch): access, playback, and a 40 s video in 5 s.
Only day counts were read. `RecapUITests` passed there with made-up data: style, font, language, shape, hiding numbers,
making, sharing and saving. Real data showed three things the sample year hides, now covered by `RecapYear.phoneOnly()`:

- Without a Watch there is only a Move ring, so the scene counts that one (`RecapStory.hasOnlyMoveRing`).
- Heart rate and sleep need 7 days for a scene and 6 months for a chart. A chart line breaks at a month without data.
- `render.sh --phone` previews such a year.

## TestFlight

1.5 (32) was uploaded on 2026-12-31 from commit `f526be8`, with `MARKETING_VERSION=1.5 CURRENT_PROJECT_VERSION=32` given
to `xcodebuild archive`. `project.pbxproj` still says 1.4 (30). The external group is "Recap testers"
(`217df879-da6f-47b5-966f-f089b1766c93`). Never attach build 32 to the 1.4 App Store version.

# Handoff — where All Sensors stands and what to do next

Written 2026-12-11. A new session should read this, then `CLAUDE.md`.

## Everything is in `main`, 2027-01-01

`main` holds 1.4 (31), the Yearly Recap and the work below. **Build 1.5 from `main`; it is build 34.** Build 33 was made from older code and was never uploaded. **1.5 (34) is in App Review since 2027-01-01, 16:38.**

**App Review.** The owner decided to withdraw 1.4 (31) and submit 1.5 in its place. Submission `73d51933-c1a8-4e0b-bd90-bce69532f946`, `WAITING_FOR_REVIEW`: version 1.5 (record `54a3720d-6fd5-4752-b59a-909ea28604af`, the former 1.4), build 34 (`f94eaf71-aea0-4200-b811-ab70c6f20316`), the four scene packs, release `AFTER_APPROVAL`. Read back before submitting: 136 texts and 300 screenshots equal the files. The withdrawal ended the packs' earlier acceptance, so Apple reviews them again. 1.4 was never released: people go from 1.3 to 1.5. If Apple rejects 1.5, follow "After a rejection" in [runbook 14](appstore/14-build-upload-submit-for-review.md) and never run `asc.py submit`.

**Build 34 adds one fix** (`ae33537`). The regular storage cap check ended a recording from inside its own task, which the stop had just cancelled. GRDB refuses writes from a cancelled task, so up to 100 readings per sensor and the end time were lost. The stop now runs in a task of its own. `testStorageCapCheckSavesTheLastReadings` failed before the fix (0 of 3 readings saved) and passes now.

**Checked on build 34:** 258 unit tests, `Scripts/check.sh`, and the recording and recap UI tests on the iPad Pro 13-inch simulator. On the iPad mini (A20 Pro), a development build: 11 UI tests, covering every page, tools in 15 languages, AR and Show-Off in other languages, long menus, ride cockpits, swipes, every recap choice, the "Speak" menu, and a short real recording of two motion sensors that asks before sharing. No crash logs. The Signal City antenna is clear of the connection name on an iPhone SE and an iPhone 13 mini (simulators). On the iPhone 16 Pro Max (iOS 27.2.1), after the submission: all 14 UI tests of the same app code, the sync guide opened from the real recap and the short recording among them. The real recap video took 14 s for 23 scenes. No crash logs. A recording that really fills its cap is still covered by unit tests only.

**Testing the Logger on a person's device:** do not use `--record`. It resets that person's Logger settings and leaves a recording behind. Pass `-logger.masterEnabled YES` and `-loggingConfig.v1 "<hex of the JSON>"` instead: launch arguments are never saved.

**Store page for 1.5:**
- Texts in 15 languages: a question about the recap video, new subtitles and keywords, 85 Show-Off screens. `docs/index.html`, `llms.txt`, `support.html` and `privacy.html` say which version brings each feature, so they are also right for 1.3.
- Ten new screenshots per size and language, with new Codex art and highlight layouts. All show the real app. See [`15-screenshots-aeo.md`](appstore/15-screenshots-aeo.md). The files are in `fastlane/screenshots/` (not in git); `make_screenshots.sh` makes them again.
- Uploaded to 1.5 on 2027-01-01. Do not run a fastlane lane while 1.5 is in review.

**Logger settings that did nothing now work.** Found by comparing old plans with the code:
- The storage cap ends a recording (checked every 15 seconds) and keeps what was recorded. A new one starts only below the cap.
- The screen stays on while recording. iOS has one switch for this, so use `ScreenAwake.set(_:for:)` and never `isIdleTimerDisabled`.
- Sharing a recording asks first, because it can hold location and Health readings. Use `.modifier(RecordingShare(url:))`.
- Low Power Mode and heat now slow the motion sensors when they begin and end, not only at launch. A recording goes on at the slower rate. Before, it could lose every sample after a first run in Low Power Mode.
- "Start Sensor Recording" in Siri says why nothing is being recorded instead of "started".
- "By sensor" shows the newest recording, not a random one. A recording cut off by closing the app is no longer shown as active.
- A recording's page lists every sensor in it. Sensors written to CSV or JSON Lines (disk, uptime and others by default) were missing there, although their files were in the folder.
- "Start Log Session", "Stop Log Session" and the two slow-down notices were English in ten languages. `validate_localization.rb` missed them because the key arrives in a variable. It now checks every key that appears in the code.

**Also fixed:** the Network Toolbox said the IP lookup was "the app's only third-party calls", although Secure DNS also asks Google, Quad9 and AdGuard. The reason why an AI pipeline is not available was always in English. The "All sensors" row in the Logger lost its label and grew tall. The Start and Stop icons were invisible. The Flight Horizon and the attitude dial had gaps when tilted. The Signal City antenna stands on its tower.

**Checked before build 34, 2027-01-01:** 257 unit tests and 15 UI tests on the iPhone 18 Pro Max simulator: tabs, tools, the LED sign, ride cockpits, all Show-Off screens, first-run pages, a recording from start to share sheet, and the whole recap. On the iPad Pro 13-inch simulator: 257 unit tests and 6 UI tests (every page, the LED sign, Show-Off swipes, a recording, the recap). Real device: see build 34 above. Not checked: a recording that really fills its cap, and the motion rate under real heat or Low Power Mode (both only in unit tests).

**From the old plans, not built** (ideas, no text promises them): pins on the signal map, saved barometer and seismometer history, calibration for the level tool, system permission texts in the app's languages, sharing a recording without its location.

## Yearly Recap 1.5, 2026-12-31

**In review since 2027-01-01**, see above.

**What the recap reads:** every Health type that fills a scene, see [`yearly-recap.md`](yearly-recap.md). On the iPhone 16 Pro Max the counts confirmed Fitbit, Huawei, Zepp Life and iPhone data, overlapping days counted once, and the recap updating by itself after a return from Google Health.

**Also fixed for review:** a dead end after declining Health access, a privacy link that opened a missing page, a first page whose one button said "Accept All", and Logger recordings that went into backups.

**Google Health sends only about 30 days.** Counted on the iPhone at 19:15: Google Health holds 148 Fitbit nights back to July, Apple Health has 24, reaching 31 days back. Permissions are complete. The recap reads all that Apple Health has: a real video of 23 scenes was made on the iPhone. Connecting Google Health again at 19:28 added nothing in 34 minutes. Open: a way to bring in the older days. See [`health-sync-guide.md`](health-sync-guide.md).

**Merged with `main` on 2027-01-01** (`09f17bb`, the translated Toolbox, Show-Off, AR, LED Sign and sensor pages). In January an empty Health now shows the year that just ended, not the new one. On the merged code: 251 unit tests, and 8 UI tests on the iPad Air simulator (every page, long menus, ride cockpits, Show-Off swipes, the whole recap).

**On hardware, 2027-01-01** (merged code, development build of 1.5 (33), iPhone 16 Pro Max and iPad mini (A20 Pro), iOS 27.2.1). iPhone: 13 UI tests, iPad mini: 10, run in a test copy that takes no pictures. They cover the tabs and tools, Network, Camera and AI in all 15 languages, ten AR displays and 14 Show-Off screens in other languages, long menus, ride cockpits, Show-Off swipes and every recap choice. The iPad also opened every page, and the iPhone opened the sync guide from the real recap. The real recap on the iPhone took 14 s for 23 scenes. The "Speak" menu of Speech → Translate, empty on the simulator, lists 19 languages on the iPhone and 17 on the iPad and takes a new one. No crash logs. These runs check that screens open and answer; nobody looked at the translated layout on the devices.

**Merged with `main` again the same day** (`f205924`: the seismometer alarm crash in Hindi, Bengali and Urdu, and about 400 corrected older texts). That crash is in 1.3 (21) and 1.4 (31) too; 1.5 is the first version with the fix. On this code: 252 unit tests, `Scripts/check.sh`, and the same 8 UI tests on the iPad Air simulator. One of them first ran out of its 90 seconds with the sample video at 76 %, because other builds had overloaded the Mac; it passed when run again. This code is built for devices but has not run on one, and nobody set off the alarm in the app: the unit test formats its texts in all 15 languages.

**Before UI tests on a person's device:** Settings → Developer → Enable UI Automation must be on, and the device asks for its passcode. Otherwise every run ends with "Timed out while enabling automation mode". Turn on Do Not Disturb: a notification banner covers the top buttons, takes the tap and opens the person's own app. That failed two iPhone tests until they waited for the banner to leave.

**Not checked:** the 30-day choice on a device, VoiceOver, and sharing the video to another app.

## Stability pass and App Review 1.4 (31), 2026-12-31

**Submitted 2026-12-31.** Version 1.4 (31) went back into the same submission `f095ef4a-9931-4668-b273-33eb008adb92`, so the four accepted scene packs kept their approval. Read back afterwards: version and submission `WAITING_FOR_REVIEW`, four packs `ACCEPTED`, the app item `READY_FOR_REVIEW`, release `AFTER_APPROVAL`. Build `ec42b1ac-7bb5-4e9e-b435-619be357bc26` comes from commit `95cec17`. IPA SHA-256 `0a4fdf5f66c1c1d7154877aaaebf1da3d3e62fb34eb16777ecb28c4ba3a86bb6`.

**Checked on that commit:** 204 unit tests on the iPhone 18 Pro Max simulator. On the iPad mini (A20 Pro), 31 UI tests in a test copy (3 more skip themselves), plus fresh first runs that declined and allowed each of the five requests the copy makes. The real build 31 was installed on the iPad over the previous one and passed three UI tests. The only new crash log on the iPad came from the test copy (see below).

**Not checked on hardware:** the Health request (iPhone simulator only), any iPhone, VoiceOver, and downloading the Apple-hosted packs.

**Rejection.** Apple rejected 1.4 (29) under Guideline 5.1.1(iv): the first-run permission pages offered "Not Now" before the system request. Each page now has one Continue button that always opens the request.

**Found and fixed on the iPad mini before resubmitting:**
- A port number out of range and a WebSocket address without a host crashed their network tools. A WebSocket that never answered kept the tool running.
- Menus and segmented pickers on screens that redraw with every sensor sample lost taps. Wrap a menu in `Steady(key:)`. Use `LiveSegments` for a segmented picker (both in `SensorComponents.swift`). `Steady` alone did not help the segmented picker. On the iPad it lost 3 of 8 taps in Solar Flight and in a ride, and none with `LiveSegments`.
- Apple's compass and scale were hidden behind the Show-Off buttons on the GPS map. `SOMapInstruments` places them below.
- Free storage differed between pages, the camera page showed a raw audio category and an unusable torch level, and the pedometer did not say why a still device has no steps.

**Test copy.** A copy of the app under another bundle id has no app group, and Apple's `AssetPackManager` stops an app without one. Such a copy must skip the scene packs. The store build carries the group.

**After build 31, for the next build (not in 1.4 (31)):**
- The Show-Off maps get the space the sheet and buttons leave free as layout margins, so Apple's logo and the Legal link stay in view and the camera centres there. `testDraggingTheMapDoesNotNavigate` checks it.
- Disabled Toolbox buttons keep a readable label. `TBButton` draws that state itself; do not add `.opacity` for it.
- The place button on the GPS page stays on one line, or goes above the Auto switch where a language needs the width.
- Without a proximity sensor (every iPad) the Proximity page says so and shows no near/far reading.

**No GitHub build.** The owner had the workflow removed on 2026-12-31. Build and test on this Mac only. Run the four checks by hand before a release: `for v in no_force_unwraps privacy_config widget_claims localization; do ruby Scripts/validate_$v.rb; done`. SwiftLint isn't installed here. It last passed on GitHub for `2386ec7`.

**AI profiler memory peak.** The peak is now sampled by a high-priority timer. Before that, one run on GitHub's 3-core machine recorded a peak of zero while 40 MB was in use. The likely cause is that the background sampler never got a turn. This Mac could not reproduce it, and the fix has not run on that machine.

**How the text of the Toolbox, the Show-Off screens and the sensor pages is translated.** The English text is the key, and the translations are in `iPhoneSensors/iPhoneSensors/Resources/Screens.xcstrings` (about 3,540 texts, 14 languages). Three functions in `Services/ScreenText.swift` look them up in the language chosen in the app, not the device language:

- `L("\(count) devices")` for a text in the code. `L("Run", meaning: "start")` when one English word has two meanings.
- `LF("%.1f km", x)` for a number format.
- `LS(value)` for a text that isn't written where it is shown, such as an enum's raw value. Services keep these in English, because the app compares, logs and exports them. Never compare the result of `L`, `LF` or `LS`.

The older Show-Off screens keep their fixed labels in `LocalizationManager.swift` (`showOffVariantTable`). `SOText.localized` looks there first and then in the catalog, so a new label only needs a catalog entry. Use `SOText.shown(value)` for a label that arrives in a variable, and `.tracking(ScreenText.spacing(n))` instead of `.tracking(n)`: letter spacing breaks up Arabic, Urdu, Hindi and Bengali words.

**Arabic and Urdu values.** A value such as "±5 m" next to an Arabic or Urdu word would read "m 5±". Wrap it in `ScreenText.value("±5 m")`. In the tables, the placeholder stands between U+2066 or U+2068 and U+2069. These marks are invisible, so copy them when you change such a line. `ScreenText.directed` puts a right-to-left mark in front of a text that starts with a Latin word ("DNS والوكيل"). A text that must run from the left starts with U+200E in the table.

**Names and texts that belong to someone are never translated.** `TBRow`, `TBPill`, `TBPanel` and the camera choice buttons look up what they show. For a Wi-Fi name, a device name, a text on a tag or an AI answer use `TBRow(…, translates: false)` or a plain `Text`. Otherwise a network called "Home" would appear translated.

**What iOS writes by itself.** Use `ScreenText.bytes` for a size, because `ByteCountFormatter` writes "Zero KB" and "12 bytes" in the device language. Use the locale `ScreenText.dates` for day and month names. Use `TBChoice` instead of a menu picker when a choice can be long: a menu picker cuts off the second line ("английский (Соединенные Штаты Америки)").

A list of texts must be a computed property. A `static let` keeps the language it was first read in. `Scripts/validate_localization.rb` fails when a text has no translation, a placeholder differs, or nothing uses a catalog entry any more. `ScreenTextUITests` photographs every page and lists its texts: set `TEST_RUNNER_UITEST_LANGS="de ar"` and `TEST_RUNNER_UITEST_SHOTS=<dir>`.

Translations that a native speaker should check: [`translations-to-check.md`](translations-to-check.md).

**Older tables corrected, 2027-01-01.** The seismometer alarm texts in Hindi, Bengali and Urdu had `%@` before `%.2f`, but the code passes the number first. `String(format:)` crashes on that. It was reproduced in a small program and is covered by a unit test. It was not triggered in the app itself. Builds 1.4 (31) and 1.5 (33) contain those texts. Placeholders must stand in the English order or be numbered (`%2$@`). `validate_localization.rb` and `testEveryTranslationTakesItsValuesInTheEnglishOrder` check every table. The torch page has its own key, `label.torchLevel`, because `label.level` now means the battery's charge.

**UI tests on a large iPhone, 2027-01-01.** In landscape XCTest reports `isHittable` as false for every button over a map, although a tap reaches it: use `tapOverMap`. A button half under the home indicator gets no tap: use `liftAboveBottomEdge`. Both are in `NavigationUITests`.

Still English on purpose: console output and logs (ping, dig, GATT, camera, NFC), Bluetooth packet decoding, vendor, protocol and API names, unit symbols, the example texts and instructions for the AI tools, compass letters, and the exact names of system states on the data rows.

## App Review 1.4 (29), 2026-12-27

Apple returned `WAITING_FOR_REVIEW` for submission `f095ef4a-9931-4668-b273-33eb008adb92` and iOS version `54a3720d-6fd5-4752-b59a-909ea28604af` with `AFTER_APPROVAL`. Build `5463aaff-dfc2-43fa-bb20-a490be0851de` was `VALID`. Verified the five items against the app version and the four version IDs in Scripts/ScenePacks/2026-12-27.json. All 15 release notes matched and 300 screenshots were complete. Approval, storefront availability and on-device pack delivery remain pending.

The first validation returned 90360. Added the extension display name to source and the archived extension in a copy, re-signed both bundles and exported again with Xcode. The accepted IPA SHA-256 was `3d902e0a9e27f4b46c7987647b649e02c889241fbeb22db60adf72ec0782d25c`. Privacy, widget and listing checks passed. The prior iPad mini suite passed 200 tests, including language coverage.

## iPad sign orientation, 2026-12-27

In **Toolbox → ป้ายไฟ · LED Sign**, iPadOS controls the window, keyboard and buttons. The orientation menu controls the sign. Auto follows the window. Portrait and Landscape set the message direction in the player and show an upright preview of the selected shape in the editor. Lock remembers the displayed direction through quarter-turns and half-turns. Narrow tiles use a fitted canvas when their proportions differ from the selected direction. The keyboard can shrink the preview while keeping a portrait editor stacked.

The iPad mini (A20 Pro) simulator reproduced the previous layout failure in the portrait editor with the keyboard open and in both forced directions. The regression passed on the mini after restarting its simulator to recover from an Xcode launch failure. It also passed with Thai lettering on the iPad Pro 13-inch (M5) simulator. All 200 unit tests passed. The iPhone 17e and iPad mini UI checks measured the direction of the rendered word separately from the positions of the controls. Directly installed signed Release 1.3 (28) on the iPad mini (A20 Pro) and iPhone 16 Pro Max. Both devices reported build 28 and a running process. Physical rotation and window resizing are still unverified.

## Sign effects and rotation, 2026-12-27

Open **Toolbox → ป้ายไฟ · LED Sign**. Choose Neon trail or Star trail in Text or Draw. The light follows shaped glyph contours and pen paths. The draft includes speed and length, with defaults for older drafts. The Effects panel has 24 choices across five groups, including fireworks, hinged flaps, glass, gold, paper and glitch. Kinetic lettering deforms the rendered glyphs. The surfaces and particle effects run in Metal without a network request or an asset pack.

The rotation menu offers Auto rotate, Lock current orientation, Portrait and Landscape. Tap the full-screen player to reveal the menu and Done. Both screens share the choice for the current window. Leaving the sign releases its orientation request. If a window keeps its size, only the full-screen message turns inside the safe area. The editor keeps the preview above the tools in tall windows and beside them in wide windows. Controls scroll independently of the drawing board.

The iPhone Duo and iPad Pro simulators each passed 199 tests including 17 successive size proposals to one hosted sign editor. Those proposals exercise both Duo sizes, 466 × 678 and 669 × 951 points, in both orientations. The iPhone 17e, iPhone Duo outer display and 13-inch iPad Pro simulators passed the sign walkthroughs across runs. An additional iPad test reopened the sign from Toolbox after forcing Landscape and confirmed a fresh Auto rotate setting. The Duo simulator reported a device turn while its window remained tall. The test recorded this and then verified the explicit Landscape action. Automatic rotation on real Duo hardware and live folding remain unverified. A local Mac GPU harness rendered 24 effects on English, Thai plus drawing, and drawing alone at two times. All 72 pairs had visible content and changed between frames.

Installed signed Release 1.3 (27) directly on the iPhone 16 Pro Max and iPad mini (A20 Pro). Each reported build 27 and a running process after launch. The signed app compressed locally to 15,806,423 bytes. Device interaction, live rotation and VoiceOver still need hardware checks. No store release was made. Privacy and widget checks passed. The localization validator could not parse the existing Translations.extras table. The force unwrap check flagged 12 uses in unchanged files.

## Shared destinations, GPS instruments and ป้ายไฟ, 2026-12-27

Open **Set destination** in the Location section or tap the scope on an instrument. Pick a coordinate, a point on the map, a place search result, the current position, a favorite or Mecca. A signal map reading and the start and end of a recorded trail are also valid targets. The active target follows the app session. Only starring a place saves it between launches.

**Compass → Bearing** starts with Mecca if there is no selected target. Choose Target, Magnetic N or True N. An arrow on a rotating compass requires a fresh true heading. The separate direct bearing readout can fall back to travel direction or north up and labels its reference. It suppresses a direction within the fix uncertainty, for an expired fix or for antipodal points. The distance and car travel time are direct estimates. They do not account for roads, traffic or terrain.

The layers button switches between Standard, Hybrid and Satellite. The map style is shared across GPS views. Activity dashboards pair the map with a dedicated instrument. The waveform button describes its readings. Device roll reports the phone's attitude. Grade, ascent and climb rely on successive GPS samples with usable accuracy. Missing or stale readings show a dash.

**Toolbox → ป้ายไฟ · LED Sign** supports text with system and installed fonts, a touch drawing or both. Draw and Effects keep the complete design in view. Motion controls scrolling direction and speed. Tap the full-screen player for playback controls. The renderer uses Core Text and Metal. It requires no scene packs. The app stores one protected draft at `Documents/LightSign/draft.json` and excludes it from backup.

Apple Maps handles map imagery and submitted place searches. The picker parses decimal coordinates locally. Settings → Delete My Data clears saved places, the active destination, trails and the sign draft. Keep this network use in mind when preparing the next public privacy and product copy.

The GPS page uses the spare space beside the map on tall landscape windows for up to one minute of ground speed. A graph segment ends at a missing sample, a pause or a gap over five seconds.

Simulator checks passed on iPhone 17e and iPad Pro 13-inch. Each passed all 194 unit tests. Nine phone and eight tablet UI tests passed across runs. The iPad reruns cover the keyboard resizing fix and a direct tap on the landscape map scope. For repeat runs, use `TEST_RUNNER_GPS_SEARCH=1` for Apple Maps, and `TEST_RUNNER_GPS_ROUTE=1` with a simulated route for the trail test. The tests used a simulated route in Bangkok and a real Apple Maps search for Lumphini Park. Camera input, compass alignment, device roll and live GPS accuracy still need field checks.

Signed Release 1.3 (26) was installed directly on the iPhone 16 Pro Max and iPad mini (A20 Pro). Both reported build 26 and a running process after launch. A local ZIP of the signed app was 15,695,156 bytes. The main bundle includes SceneStarter and the Metal sign shaders. The high-resolution SceneAssets directory is separate. This was a device install only. No TestFlight upload or review submission accompanied the change.

## 3D artwork and Apple-hosted packs, 2026-12-27

The app embeds 962,980 bytes of starter art and metadata. This includes the first road bike and reduced textures. Every group remains playable offline using procedural models and standard materials. Keep the full-resolution `SceneAssets` folder outside the app target. [Scene pack instructions and receipts](../Scripts/ScenePacks/README.md) cover the generator, simulator checks and App Store Connect. Controller options, the ride picker and Settings open **3D Downloads**. Open the scene again after changing packs.

App Store Connect app 6776145177 processed version 1 of `scenes-vehicles-v1`, `scenes-landscape-v1`, `scenes-interiors-v1` and `scenes-solar-v1`. Each was READY_FOR_TESTING in altool and COMPLETE via the API. No app binary or review submission accompanied this asset upload. Keep `group.com.1moby.allsensors` on the app and the iOS 26 SceneDownloader extension. The app target still supports iOS 17 and keeps HealthKit.

An iPhone 17e simulator rendered the 100 ride courses and three Solar Flight views with both the starter and the extracted archives. All 80 packed files matched their originals. A second texture bake reproduced 48 PNGs byte for byte. The offline conversion must preserve RGB color maps or Metal can abort while allocating a texture. Preserve USD hierarchy transforms when batching roadside models.

The final simulator run passed 190 unit tests. UI walkthroughs covered Ride Cockpits, cruise and brake, Solar Flight controls and viewpoints, and the download list. The last needed a separate rerun with a drag inside the list and a visible-frame check in landscape. Xcode reported internal thread-priority warnings. The repository force-unwrap check still reports 12 pre-existing lines outside these changes.

Signed release configuration 1.3 (25) was installed directly on the iPhone 16 Pro Max and iPad mini (A20 Pro). Both devices reported build 25 and a running process after launch. This checks the starter build only. Verify the Apple-hosted download, removal and redownload on TestFlight. Physical sensor input and sustained frame rates remain untested in this pass.

## Show-Off, GPS activities and first-person rides, 2026-12-27

Development on `codex/adaptive-sensors`. These changes have not been distributed.

- Show-Off has 85 pages. Its title opens a view picker, the chevrons switch sensors and the bottom unit button stays visible while the view strip scrolls. Tap a reading to compare the same sample in two units. See [Show-Off reactions](show-off-reactions.md).
- GPS keeps the original indices 0–6. Altimap uses a pitched MapKit camera. Indices 7–15 are Walk, Trail / Hike, Bicycle, Run, Motorcycle, Car / Taxi, Train, Aircraft and Watercraft. The waveform opens the additional motion readings. Missing or expired measurements display a dash.
- Tap **Pin** and then the map to set a destination. The dashed line gives the direct distance and bearing. It does not provide street routing. Panning leaves speed-based zoom, and **Follow** resumes it. The destination stays selected across screens until cleared or the app exits.
- **Record** starts one GPS trail. Switch screens without losing the recording and tap the red recording icon to return. Recording pauses while the app is inactive. The next accepted point starts a separate segment after a pause or a gap longer than 30 seconds. **Stop** or leaving Show-Off saves the trail. **Trails** opens saved maps and individual deletion. Files in `Documents/GPSTrails` use complete file protection, are excluded from backup and are included in local data deletion.
- [Ride Cockpits](ride-controller.md) has 100 course scenes plus Starship in Solar Flight. The controller shows tilt or aim and signed push/pull in g only with fresh motion. Dragging is available without motion. Brake cancels Cruise. Check aiming, push/pull, haptics and frame pacing on a device.
- The five tabs, 21 sensor details, Toolbox, permission flow, AR, map and 3D layouts reflow with the window. Keep the scrollable controls reachable at compact heights. A simulator window rotation cannot verify folding between physical Duo displays.

### Verification

The iPhone 17e simulator passed the 189-test suite. Separate walkthroughs covered tab navigation, Toolbox, unit switching, map gestures, a pinned destination, recording across GPS pages, reopening a saved trail, Ride controls and Solar Flight. The iPhone Duo simulator passed ten focused tests and three walkthroughs. The Duo captures use its 466 × 678 point display. Its other display size was covered by layout calculations only.

The iPad Pro 13-inch simulator passed ten checks in each orientation and five walkthroughs across runs. Large windows reserve a separate row for GPS status and Follow so the button stays tappable after rotation. The gallery checks covered 113 page layouts per orientation on each of the three simulators.

Some simulator preview and 3D runs reported an internal thread priority warning. Measure frame pacing, real GPS reception, tilt, push/pull direction and haptics on hardware. The screenshots use test inputs and unavailable sensors can show dashes.

### Repeating the layout checks

Use the schemes in the next section. For `SmokeTests/testShowOffRegistryAndOptionalPreviews`, pass an absolute host folder in `TEST_RUNNER_SHOW_OFF_PREVIEWS` or `TEST_RUNNER_SENSOR_DETAIL_PREVIEWS`. Set both to the same folder to capture the 85 Show-Off pages, 21 details and seven main or System pages. To capture just GPS, set only the Show-Off folder and `TEST_RUNNER_SHOW_OFF_SENSOR=01`. This opt-in simulator helper uses the demo feed. The route comes from `simctl location`. Allow location and supply a moving simulator route before enabling `TEST_RUNNER_GPS_ROUTE=1` for `testRecordGPSTrailAcrossPages`.

On iPhone one preview run captures both orientations. On iPad, iPadOS controls the orientation of resizable windows and rejects programmatic turns with `UISceneErrorDomain 101`. Run `NavigationUITests/testDashboardAndInstrumentsRotate` with `TEST_RUNNER_PREVIEW_LANDSCAPE=1`, then run the preview test on the same simulator with the same flag. Repeat both runs with `TEST_RUNNER_PREVIEW_LANDSCAPE=0` for portrait. The preview check verifies the window aspect ratio before writing files.

## Responsive windows, 2026-12-26

On iPhone the Sensors toolbar has an Orientation menu for portrait and both landscape directions. Look under More when iOS collapses the toolbar. Each selection requests a geometry change on the current scene. There is no persistent rotation lock. The iPhone Duo simulator sometimes changes device orientation without rotating the window, so verify the window frame and the rendered UI.

- Shared card groups use the width proposed by the parent. Keep the logger inside the scrollable sensor grid. A pinned, expanded logging form can obscure all readings in short windows.
- Show-Off keeps its navigation at native size. Instrument columns split at a child boundary, and map controls use a side panel in wide windows. Preserve the interactive regions when changing either layout.
- Use the `iPhoneSensors` scheme for `SmokeTests` and the separate `iPhoneSensorsUITests` scheme for `NavigationUITests`. The focused checks are `testDashboardAndInstrumentsRotate`, `testPipelineLayoutAfterRotation` and `testShortWindowControls`. Set `TEST_RUNNER_UITEST_SHOTS` to an absolute host directory for captures. The camera layout check uses synthetic depth.
- Physical rotation, folding between Duo displays, split-window gestures, and live sensor and camera behavior still need hardware checks.

## State at handoff
| | |
|---|---|
| App Store | 1.3 (21) was `READY_FOR_SALE` on 2026-12-27 |
| Repo | `codex/adaptive-sensors`, project version 1.4, build 29 |
| Next release | Check the current App Store version, TestFlight and local device builds before choosing numbers. For App Review set and verify automatic release after approval (`AFTER_APPROVAL`). |

## Open work
### Needs a real device (never verified on hardware)
- **Manual Camera Depth tab** (LiDAR / TrueDepth overlay, tap-to-measure, exports) — built and unit-tested with
  `--depth-demo` synthetic frames only.
- Camera manual controls, RAW/ProRAW/ProRes, Camera Control; NFC read/write/lock; BLE scan/GATT/advertise/Channel
  Sounding; traceroute ICMP time-exceeded; Wi-Fi SSID (entitlement); motion/barometer/AirPods; AR displays with a live
  camera; iPhone SE and landscape fit.
- Enable the NFC and Wi-Fi-info capabilities on the App ID before device builds that use them.

### Toolbox overhaul 2026-12-11 (built + unit-tested in the simulator, not yet shipped — next release is 1.3)
Specs/plan: `docs/superpowers/specs/2026-12-11-ai-profiler-design.md`. New: AI Profiler, Models & Voices hub + voice browser,
Vision Lab "Run all" result cards, sound timeline + audio-file input, advanced network tools, available-first ordering.
Needs a real device to verify: profiler CPU/RAM numbers under real model load, Personal Voice list, speech-model downloads,
sound-file analysis of long files, NetConn TLS/DoT/DoH on cellular, SIP/UPnP against real equipment, router probe
(Local Network permission prompt), hop-device probe.

### AI Pipelines 2026-12-11 (1.3 (10) on TestFlight has Speech → Translate only; the rest are on `main`, not uploaded)
Hub `AIPipelinesHubView`: Speech→Translate (user-confirmed working on device), Live interpreter, Photo text→Translate,
Text→Translate→Speech, Read aloud, Speech→Summary, Document→Ask, Photo→Describe→Speech. Unit tests `AIPipelinesTests`.
Needs a real device: interpreter echo guard on speaker vs headphones, translation-pack download button, FoundationModels
summaries/Q&A quality and latency, OCR overlay alignment on rotated photos.

### Ride Cockpits and Solar Flight redesign 2026-12-13 (on `codex/adaptive-sensors`, in TestFlight 1.3 (22))

- Input now runs through `ControlScale`: sensor readings in SI units times ×1, ×10, ×100 or ×1,000, with Auto per ride. New ride **Human movement → Virtual phone** is the ×1 baseline (101 rides). See [Ride controller](ride-controller.md) for the model, physics and rendering.
- Shared look for every ride in `RideLook`, new Solar Flight lens and lighting, and a glass HUD (`CockpitHUD.swift`).
- All 175 unit tests passed. The Pulse, Ride Cockpits, ride search, Solar Flight and Virtual phone walkthroughs passed on iPhone and iPad simulators. Nothing here has run on hardware: the 1:1 claim, steering feel with gyro look-ahead, drag scale and frame rate all need a device. The checklist is at the end of the ride controller doc.
- On the iPad simulator a synthesized press reaches the pedals about 0.75 s late, on either pedal and at any touch point. The commit before this work behaves the same, and frames stay at 60 per second, so the walkthroughs now hold longer. Check on a real iPad whether a finger sees the same delay.
- The iPad simulator often fails to start the UI test runner on the second run in a row ("does not have a process ID"). Restarting that simulator clears it.
- Build 21 is still the one in review. The project's build number was not changed; build 22 below was archived with an override.

### Show-Off reactions and one unit system 2026-12-14 (on `codex/adaptive-sensors`, in TestFlight 1.3 (23))

- Every Show-Off screen and AR display answers a tap with a pulse that all components react to, and a tap on plain content moves every readout to the next unit system (metric, imperial, scientific). See [Show-Off reactions and the unit system](show-off-reactions.md) for the tap rules, the unit table and the rules for new screens.
- One stored unit choice (`so.units.system`) replaces the per-screen unit buttons. Ride Cockpits and Solar Flight keep their own controls and are unchanged.
- Simulator only (iPhone 17e, iOS 27.2). At `96fb40f` all seven Show-Off and AR UI tests passed (the 76-screen walkthrough, every AR display, the unit change, swipes over tappable art, map drag, swipes and playback). At `3071ce8`, the TestFlight 1.3 (23) commit, 179 of 179 unit tests and the walkthrough, AR and unit-change UI tests passed; the four gesture tests last ran at `96fb40f`. Live values were checked in all three unit systems with a simulated 1.5 m/s walk (GPS 5.4 km/h, 3.4 mph and 1.50 m/s, all ten AR displays) and the changed scales during a 30 m/s drive. On the iPad Pro 11-inch (M5) simulator the walkthrough, AR and unit-change UI tests also passed at `3071ce8`.
- The ripple shader bends only the hand-drawn background (`.soRippleFloor()` in `SOVariant`). On the whole page it turned maps, sliders and progress bars into a yellow placeholder and could blank a `ScrollView`; see [Why only the background ripples](show-off-reactions.md#why-only-the-background-ripples). AR displays and the two GPS map screens have no ripple.
- Nothing here has run on hardware. Check on a device: the background ripple and 3D dip at full frame rate, the shake pulse threshold of 2.6 g, haptics on a combo, the Bluetooth LIST rows during a pulse (the simulator has no Bluetooth, so it never shows rows), and that no readout is cut off in imperial or scientific units on a small phone.
- Scales step on round numbers in every system, and each needle or pointer moves in the same unit as its labels: the altimeter tape (5 m or 20 ft rows), the AR speed and altitude tapes, the Racing Telemetry gauge (300 km/h, 200 mph, 100 m/s), the GPS ORBIT rings (10/30/100 m or 30/100/300 ft) and the elevator's ascent goal (100 m or 300 ft). See [Scales](show-off-reactions.md#scales). Checked on the simulator during a simulated 30 m/s drive in all three systems; 179 of 179 unit tests and the walkthrough, AR and unit-change UI tests passed afterwards.
- Racing Telemetry now shows "± --" under a live speed that has no accuracy, instead of "NO SPEED".
- Left as they are: pitch ladders and compass scales stay in degrees, and a few prose captions (such as "3 m per floor") stay metric.

### App Review 1.3 (21) — released

- Replaced queued build 14 with build 21 (`5a37fc78-01a7-44ec-8c68-1eb19197afee`). At submission, Apple reported `215f462b-3533-4fd6-b5e0-c49a59884c05` and the version as `WAITING_FOR_REVIEW` with automatic release `AFTER_APPROVAL`.
- Verified the attached build, single review item, reviewer instructions and release notes across all 15 locales. The existing iPhone and iPad screenshot sets remain in place.

### TestFlight 1.3 (23) — available to Internal

- Apple reports build `75e1d53d-e0a3-4151-8fa3-9b78077882cc` as `VALID` and `IN_BETA_TESTING` in the Internal group (checked 2026-12-15). Build 21 remains `WAITING_FOR_REVIEW`.
- Archived `3071ce8` with `CURRENT_PROJECT_VERSION=23`. Testing notes (en-US) cover the tap reactions in Show-Off Mode and Augmented Reality, the unit switch, the shake pulse and what to report. See [Show-Off reactions and the unit system](show-off-reactions.md).
- 179 unit tests passed, and the walkthrough, AR and unit-change UI tests passed on iPhone 17e and iPad Pro 11-inch (M5) simulators. Nothing in this build has run on hardware.

### TestFlight 1.3 (22) — available to Internal

- Apple reports build `06882b09-a8b7-40cd-824e-58de263fc302` as `VALID` and `IN_BETA_TESTING` in the Internal group. Build 21 remains `WAITING_FOR_REVIEW`.
- Archived `1da076f` with `CURRENT_PROJECT_VERSION=22`. Testing notes cover the redesigned Ride Cockpits and Solar Flight, the input scale chip, the Virtual phone ride and gyro steering. See [Ride controller](ride-controller.md).
- 175 unit tests and five walkthroughs passed on iPhone and iPad simulators. Nothing in this build has run on hardware: the 1:1 Virtual phone push, steering feel, frame rate with the new lighting and the first-press response all need a device check.

### TestFlight 1.3 (21) — available to Internal

- Apple reports build `5a37fc78-01a7-44ec-8c68-1eb19197afee` as `VALID` and `IN_BETA_TESTING`. Build 14 remains `WAITING_FOR_REVIEW`.
- Archived `7957e03` with `CURRENT_PROJECT_VERSION=21`. See [Ride controller](ride-controller.md) for Wheel, Aim and Touch controls, the practice pad and scoring.
- 172 unit tests passed. After moving the pedals toward the screen edges, the Pulse and Solar Flight walkthroughs passed on iPhone and iPad simulators. On-device sampling rate, steering feel and haptics still need hardware testing.

### TestFlight 1.3 (20) — available to Internal

- Apple reports build `81853fb7-cb5c-4f2e-8ead-d9b05c6b1266` as `VALID` and `IN_BETA_TESTING`. Build 14 remains `WAITING_FOR_REVIEW`.
- Archived `0fbdf43` with `CURRENT_PROJECT_VERSION=20`. Testing notes cover 3D acceleration vectors, trails and the clean-stop challenge in Ride Cockpits and Solar Flight.
- All 169 unit tests and both simulator walkthroughs passed. Live device acceleration still needs hardware verification.

### TestFlight 1.3 (19) — available to Internal

- Apple reports build `0196f996-7750-4080-b354-41aa0130e939` as `VALID` and `IN_BETA_TESTING`. Build 14 remains `WAITING_FOR_REVIEW`.
- Archived `394ac02` with `CURRENT_PROJECT_VERSION=19`. Testing notes cover **Sensors → Ride Cockpits → Particles & molecules → Photon**, Pulse, Brake and the Motion & Mass panel.
- All 167 unit tests and the Pulse simulator walkthrough passed. Estimated phone movement still needs a physical-device check.

### TestFlight 1.3 (18) — available to Internal on 2026-12-13

- Apple reports build `769b3412-d892-4e97-9d4d-f0c3c504b6c3` as `VALID` and `IN_BETA_TESTING`. App Review still lists build 14 as `WAITING_FOR_REVIEW`.
- **Sensors → Ride Cockpits** includes 100 simulations across 12 categories. All 166 unit tests and both iPhone simulator walkthroughs passed on `be8d535`. Live steering needs device testing.
- Archived `5eb6598` with `CURRENT_PROJECT_VERSION=18`. It adds the existing privacy manifest to Copy Bundle Resources. Verify the exported app’s root `PrivacyInfo.xcprivacy` matches the source in addition to checking the GRDB bundle.

### TestFlight 1.3 (17) — available to Internal on 2026-12-13

- Build `a373b5d6-8750-40de-a741-a833d720ee2b` is `VALID` and `IN_BETA_TESTING`. App Review lists build 14 as `WAITING_FOR_REVIEW`.
- Commit `1d44b77` adds **Sensors → Solar Flight**. The Release archive used `CURRENT_PROJECT_VERSION=17`. All 165 unit tests and both simulator walkthroughs passed. Live steering sensitivity needs physical-device testing.

### TestFlight 1.3 (16) — available to Internal on 2026-12-13

- Build `eefb3a7b-fccb-445c-9517-7403346f12d3` is `VALID` and `IN_BETA_TESTING`. App Review lists build 14 as `WAITING_FOR_REVIEW`.
- Source commit `2db4b9e` adds sample timing and slow-sweep guidance to Magnetic 3D Map. The Release archive used `CURRENT_PROJECT_VERSION=16`. All 163 unit tests and the simulator navigation test passed. Live sensor timing still needs a physical-device check.

### TestFlight 1.3 (15) — available to Internal on 2026-12-13

- Build `c0b3340e-371e-4166-a81e-fa53cb2e9f08` is `VALID` and `IN_BETA_TESTING`. Testing notes cover **Sensors → Magnetic 3D Map → Close Scan** and the smaller 3D Trail markers.
- Source commit `bbd1224`. Release used the `CURRENT_PROJECT_VERSION=15` archive override. All 161 unit tests and the iPhone and iPad simulator checks passed. Detection of the user's reference object still needs hardware verification.
- App Review lists build 14 as `WAITING_FOR_REVIEW`.

### Release 1.3 (14) — submitted 2026-12-13 at 07:33 ICT

- App Review is `WAITING_FOR_REVIEW` for submission `978ab7f9-dac5-4372-922e-a01a4b01f416`, with automatic release after approval (`AFTER_APPROVAL`). Build 14 replaced build 12 in the review queue.
- Build `5ff2347c-ff51-4765-9e03-d96417c1b333` is `VALID` and `IN_BETA_TESTING` for the Internal group. The release notes were updated in all 15 App Store locales.
- Source commit `8e81676` adds a furnished room, animals, household models, and Fly mode under **Sensors → 3D Visuals → 3D Model Viewer → Library**. Release used the `CURRENT_PROJECT_VERSION=14` archive override.
- 158 unit tests and the iPhone and iPad simulator navigation walkthroughs passed. Live motion steering still needs a physical-device check.

### TestFlight 1.3 (13) — available to Internal on 2026-12-13

- Build `bd41da27-56ab-4b1f-971c-cf10a4bbeca2` is `VALID` and `IN_BETA_TESTING`. The in-app testing notes point to **Sensors → 3D Visuals** for the model viewer and magnetic map.
- Source is commit `b945e6e` on `codex/adaptive-sensors`. The Release archive used the `CURRENT_PROJECT_VERSION=13` command-line override. Three focused navigation tests passed on each of the iPhone and iPad simulators.

### Previous 1.3 (12) submission — withdrawn when build 14 replaced it

- Submission `42ecdc75-6475-4050-8cad-d6a0485b246e` was sent for review on 2026-12-12 at 20:07 ICT. It replaced build 11.
- Build `a2a74578-7189-4361-9b9a-4e83aad2d207` is `VALID` and `IN_BETA_TESTING` for the Internal TestFlight group. TestFlight includes testing instructions for the two new Show-Off views.
- Source is commit `6405996` on `codex/adaptive-sensors`. The Release archive used the `CURRENT_PROJECT_VERSION=12` command-line override. The checked-in project settings were unchanged.
- The listing has updated descriptions, promotional text, and release notes across 15 locales, plus updated reviewer instructions. It uses the same approved-format screenshot sets uploaded for build 11.
- The 156 simulator tests passed before archive. Live LiDAR mapping and motion accuracy still require a supported physical device.

### Previous 1.3 (11) submission — withdrawn when build 12 replaced it
- Metadata rewritten for AEO in 15 locales (`docs/appstore/metadata/`; de-DE, it, ja, ko new). Site FAQ + JSON-LD + `docs/llms.txt`.
- 300 screenshots (15 locales × 10 iPhone 6.9″ + 10 iPad 13″) in `fastlane/screenshots/` (gitignored, 711 MB) —
  regenerate with `Scripts/store/make_screenshots.sh`. See `docs/appstore/15-screenshots-aeo.md`.
- Re-upload after changes: `DELIVER_APP_VERSION=1.3 fastlane store_listing` (needs `ASC_KEY_ID`/`ASC_ISSUER_ID`). Apple returned a 500 mid-upload once; deliver retried and all 30 sets verified complete and in order.
- The original build 11 submission was `91330508-8c60-4a95-9648-5319d6d9dd37`. Resolution Center replies are manual.

### Adaptive layout and stability branch, 2026-12-12

See [verification notes](superpowers/plans/2026-12-12-adaptive-sensors.md). Show-Off playback cycles the selected sensor, dashboard search opens the live cards, and Health uses a dash until a query returns a reading. Voice enumeration moved off the main thread after a reproducible AI hub freeze. Phone and tablet QA captures are local in `build/adaptive-qa/`.

The refreshed `fastlane/screenshots/` set uses existing raw captures with new framing, captions and demo labels. Re-capture changed screens before submitting a new version. Validate with `python3 -B Scripts/store/validate_listing.py`.

### Follow-ups
- Health and Environment SDK refresh.
- Keep App Privacy / "on-device" copy consistent with the off-device traffic list in `CLAUDE.md`.

Full detail: [`plans/2026-12-09-sensors-toolbox-overhaul.md`](plans/2026-12-09-sensors-toolbox-overhaul.md).

## Release commands
Operator checklist: [`appstore/14-build-upload-submit-for-review.md`](appstore/14-build-upload-submit-for-review.md);
API gotchas: [`appstore/13-api-publish-runbook.md`](appstore/13-api-publish-runbook.md).
```bash
export ASC_KEY_ID=Y7U2DJCZQK ASC_ISSUER_ID=69a6de71-ebf1-47e3-e053-5b8c7c11a4d1
export SSL_CERT_FILE=$(python3 -c "import certifi;print(certifi.where())")
python3 Scripts/appstore/asc.py status
```
Key file: `~/.appstoreconnect/private_keys/AuthKey_Y7U2DJCZQK.p8` (a copy sits in the repo root, gitignored — never commit it).

## Sister project
**Standard Camera + Lidar** — a separate iOS 27 app in `~/Projects/standard-camera-lidar` (own git repo, no remote,
TestFlight only, ASC app id `6845567693`). It was built from a session started in this repo, but shares no code with it.
Its handoff is `~/Projects/standard-camera-lidar/docs/15-handoff.md`.

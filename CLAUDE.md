# All Sensors — project guide

SwiftUI **iOS/iPadOS** app that exposes every iPhone/iPad sensor (motion, location,
environment, health, system, camera) with live readouts, charts, a theatrical
"Show-Off Mode", and a data logger that exports CSV/JSON/SQLite.

## Project facts

| | |
|---|---|
| Xcode project | `iPhoneSensors/iPhoneSensors.xcodeproj` |
| Scheme / target | `iPhoneSensors` |
| Bundle id | `com.1moby.allsensors` |
| Deployment target | iOS 17.0 |
| Device family | `1,2` (iPhone **and** iPad) |
| Source root | `iPhoneSensors/iPhoneSensors/` (`App/`, `Views/`, `Services/`, `Models/`) |

The `project.pbxproj` is **hand-written** (no Xcode UI / xcodegen) with a custom ID
scheme — adding a new Swift file means editing 4 sections by hand. SourceKit lints are
unreliable for new files until they're in the target; trust a real build.

```bash
# Build for the simulator
xcodebuild -project iPhoneSensors/iPhoneSensors.xcodeproj -scheme iPhoneSensors \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro Max' build
```

**No GitHub builds.** The workflow was removed on 2026-12-31 at the owner's request: build and test on this Mac only, and
do not add GitHub Actions again. The former checks run by hand with `Scripts/check.sh`.

## App Store screenshots

`Scripts/store/make_screenshots.sh <iphone|ipad> <udid>` captures the real app in all 15 languages (demo sensor feed
`--demo-sensors`, simulated GPS walk), adds Codex-generated background art, highlight layouts + localized captions, and writes
`fastlane/screenshots/<locale>/` (6.9″ 1320×2868, iPad 13″ 2064×2752) for `fastlane screenshots`.
👉 [`docs/appstore/15-screenshots-aeo.md`](docs/appstore/15-screenshots-aeo.md) — pipeline, captions, Codex art, AEO metadata rules.

## App Store Connect & fastlane

The app record must be **created once by hand** (the App Store Connect API has no
create-app endpoint); the bundle id `com.1moby.allsensors` is already registered.
Everything after — metadata + build upload — is automated via fastlane
using the App Store Connect API key (`~/.appstoreconnect/private_keys/AuthKey_<id>.p8`;
`ASC_KEY_ID` / `ASC_ISSUER_ID` via env, never committed). Metadata **source of truth lives
in `docs/appstore/metadata/`** (read directly by `deliver`); lanes: `fastlane metadata` /
`screenshots` / `store_listing`.

👉 **Read [`docs/appstore/12-appstore-connect-and-fastlane.md`](docs/appstore/12-appstore-connect-and-fastlane.md)** for the fastlane metadata/screenshot workflow.

For **build → upload → age-rating → submit-for-review via the App Store Connect REST API**, use
[`docs/appstore/14-build-upload-submit-for-review.md`](docs/appstore/14-build-upload-submit-for-review.md)
as the operator checklist and
[`docs/appstore/13-api-publish-runbook.md`](docs/appstore/13-api-publish-runbook.md) for API
gotchas. The helper is **`scripts/appstore/asc.py`** (`status` / `age-rating-4plus` /
`content-rights` / `price-free` / `wait-build` / `encryption` / `attach-build` / `submit` /
`raw`). App id `6776145177`, team `D62Y8JVXB9`. App Privacy is the one UI-only step that gates
`submit` (publish "Data Not Collected"). 1.0 build 1 submitted 2026-06-03; 1.0 build 2
resubmitted 2026-06-08 after the permission-button wording rejection fix. **1.2 (9) submitted 2026-12-10 and
`READY_FOR_SALE` as of 2026-12-11. 1.3 (21) is live. 1.4 (29) was rejected 2026-12-31 under 5.1.1(iv). 1.4 (31) with the fix was resubmitted the same day and withdrawn on 2027-01-01. 1.5 (34), with everything from 1.4 and the Yearly Recap, was submitted in its place that day.** First-run permission pages (`FirstRunPage`) may only lead to the system request: never add a skip, "Not Now" or close control. Current state and open work: [`docs/handoff.md`](docs/handoff.md). ⚠️ The runbook flags the
**Guideline 4.3(a) "Design–Spam"** risk for this multi-app account — lead with Show-Off Mode (85
visualizations) + fully-on-device differentiation; Resolution Center replies are manual.

## Toolbox, AR suite & SDK inspector

- **Toolbox** (`Views/Toolbox/`, engines in `Services/`): Network (`NetworkTools.swift`),
  Bluetooth (`BluetoothToolbox.swift`), NFC (`NFCToolbox.swift`), Manual Camera
  (`ManualCameraController.swift`), On-device AI (`OnDeviceAI.swift`).
  Manual Camera **Depth tab** (LiDAR/TrueDepth overlay, tap-to-measure, export of 16-bit mm PNG /
  float32 .bin / colour PNG / PLY / JSON via ShareLink from `Caches/DepthExports`): pure pipeline in
  `Services/DepthKit.swift` (unit-tested), live stream opt-in (`MCOptions.depthStream`). Launch args
  `--depth-demo` (synthetic frames, no hardware) and `--depth-demo-large` (640×480). Zoom is clamped to
  `supportedVideoZoomRangesForDepthDataDelivery` while depth is delivered. Never run on real hardware yet. Shared UI kit:
  `ToolboxComponents.swift` (`TBPage`, `TBPanel`, …). Launch arg `--toolbox <id|hub>`;
  deep link `allsensors://1moby.allsensors/toolbox/<id>`.
- **Toolbox organisation** (2026-12-11 overhaul): usable things first, limited next, impossible last.
  Hub (`ToolboxAvailability`), AI hub (`orderedTools`) and the Network Toolbox (panel order +
  "Limited on this device" + "Not possible on iOS" = `NetUnsupported.all`) all follow this rule — keep it when adding tools.
- **Advanced network tools** (`Services/NetworkTools2.swift`, UI `NetworkAdvancedToolsView.swift`): Dig (+trace/+dnssec/-x),
  Secure DNS (UDP/DoT/DoH/HTTP-DNS JSON compare), Netcat (TCP/TLS + listener), UDP cat, WebSocket, SIP OPTIONS, Router probe,
  hop-device probe (button under Trace). Built on `NetConn` (NWConnection with a buffering receive loop). All user-initiated.
  Off-device traffic additions: Secure DNS → Cloudflare/Google/Quad9/AdGuard resolvers; others only to the host the user types.
- **AI profiler** (`Services/AIProfiler.swift`, `Views/Toolbox/AIProfileViews.swift`): `AIProfiler.shared.measure(tool:task:)` /
  `begin`+`end` / `.aiProfileSession`; badge via `AILatestProfile`. Time/CPU/RAM/thermal are measured; GPU/ANE are *estimated
  compute units only* (iOS exposes no load) — never show invented percentages.
- **AI Models & Voices** (`Services/AIModelCatalog.swift`, `AIModelsView.swift`): ready / to-download / custom / unavailable,
  language-grouped voice browser (`AIVoiceBrowser`), how-to guides (`AIModelGuide`). **Sound classification** keeps every
  window (`SoundChunk`, `SoundTimeline` pure model → segments/summary/CSV) and can classify audio files (`SNAudioFileAnalyzer`).
- **AI Pipelines** (`Services/AIPipelines.swift` + `SpeechTranslatePipeline.swift`, UI `AIPipelinesView.swift` / `SpeechTranslateView.swift`,
  AI hub row `.pipeline` → `AIPipelinesHubView`, catalog `AIPipelineCase.all`): Speech→Translate, Live interpreter (auto-speak + echo guard),
  Photo text→Translate (overlay), Text→Translate→Speech (+back-translation check), Read aloud, Speech→Summary, Document→Ask, Photo→Describe→Speech.
  Every stage goes through `PipelineRun.step` (timed + profiled) and `AITimeout`; translation via `PipelineTranslator` (view-less session, retry on a
  fresh one), TTS via `PipelineSpeaker`, LLM via `PipelineLLM`. All iOS 26. Launch arg `--toolbox pipelines` or `--toolbox pipeline:<case id>`.
- New Swift files: `python3 Scripts/add_swift_file.py <New.swift> <SiblingInSameGroup.swift>` edits the 4 pbxproj sections.
- **AR Sensor Suite**: 10 cockpit displays (`ARSensorSuite.swift` + `ARDisplays.swift`),
  launch arg `--ar`, HUD opacity `@AppStorage("ar.hudOpacity")` (max 0.99).
- **SDK JSON inspector** on every sensor page via `showOffEntry(...)`; snapshot builders in
  `Services/SDKSnapshot.swift` (`SDKSnapshotBuilder.register(sensorID:provider:)`).
- **Show-Off chrome clearance**: `SOChromeInsets` in `ShowOffComponents.swift` is the only
  inset source; never hardcode top/bottom padding in variants.
- **GPS state**: `LocationSensorManager.fixState` (`GeoFixState`) + `GeoIntelService` — use
  them for every no-data state; never show fabricated satellites/accuracy.
- Off-device traffic (all user-initiated): `IPGeoService` (Cloudflare trace + ipwho.is),
  Network Toolbox tools (ping/traceroute/DNS/DoH/HTTP/port checks and the surveyor's
  1.1.1.1 probes run only after tapping Run/Start), and `GeoIntelService` reverse
  geocoding to Apple ("Look up place" tap, or the opt-in "Auto" toggle,
  `geo.autoPlaceLookup`, default off).
  Keep App Privacy / "on-device" marketing copy consistent with this list.
- **Root navigation**: five tabs in `App/ContentView.swift` (`AppTab`: Sensors, Toolbox,
  System, Health, Logger) — never add a sixth (iOS then creates a "More" list that nests a
  second navigation bar). Environment and Diagnostics live under System via `SystemHubView`
  + `.systemSectionBar()`. Tool pages hide the tab bar. Use destination-based
  `NavigationLink { }`, not value links + `navigationDestination` (those failed to resolve
  when pushed from a lazy container).
- **Show-Off gestures**: one container drag in `ShowOffMode.swift`, decided by the pure
  `SOSwipeResolver` (left/right = screen, up/down = sensor). Anything the user drags,
  scrolls, pinches or scrubs MUST carry `.soInteractive()` so a drag starting on it never
  navigates. Tappables use `SOPressStyle` / `.soTappable` + `SOHaptics`. Content is disabled
  while a swipe is in progress, so swipes never fire taps.
- **Show-Off reactions and units**: `.soStage` (`ShowOffFX.swift`) turns a tap into a pulse that every
  component answers; a tap on plain content also moves every readout to the next unit system. Lay
  out a screen's main column with `SOStack`, add `.soReactive()` to stand-alone art and
  `.soReadout()` to a raw `Text` with a unit, and format every value with a unit through `SOU`
  (`SOUnits.swift`; one choice for Show-Off and AR). A plain `Button` needs `.soControl()`, or
  tapping it changes units. Only containers animate: a needle, bar or digit always shows the real
  reading. Never put a `layerEffect` or `drawingGroup` on a screen's content: maps, sliders and
  progress bars turn into a yellow placeholder and a `ScrollView` goes blank with no warning. The
  ripple shader lives on the hand-drawn background only (`.soRippleFloor()` in `SOVariant`).
  👉 [`docs/show-off-reactions.md`](docs/show-off-reactions.md).
- **Yearly Recap** (Health tab, planned for 1.5): a year from Apple Health as an animated clip and MP4, all on the device.
  A scene is a pure function of time (`RecapFrame`); styles are JSON in `RecapStyles/`. Its Health types stay apart from
  `HealthSensorManager.healthReadTypes()`. Test with `--recap --recap-sample`; on a person's device read counts only.
  Preview on the Mac with `Scripts/recap/render.sh`; new looks via the `recap-style` skill. 👉 [`docs/yearly-recap.md`](docs/yearly-recap.md).
- **UI tests** (real taps/swipes; there is no Simulator.app on this Mac):
  `xcodebuild -project iPhoneSensors/iPhoneSensors.xcodeproj -scheme iPhoneSensorsUITests
  -destination 'id=<udid>' test`; set `TEST_RUNNER_UITEST_SHOTS=<dir>` to save screenshots.
- Plan & platform limits: `docs/plans/2026-12-09-sensors-toolbox-overhaul.md`.

## Other docs

[`docs/handoff.md`](docs/handoff.md) — **start here**: release state, open work, sister project pointer.

`docs/sensors-show-off.md` (Show-Off Mode design spec), `docs/appstore/` (store metadata
& submission), `docs/features.md` / `docs/logging.md` (feature references).


## Shared Apple release workflow

Follow the shared release instructions in `AGENTS.md` and open `~/Projects/1moby-app-catelog/docs/runbooks/apple-release.md`.

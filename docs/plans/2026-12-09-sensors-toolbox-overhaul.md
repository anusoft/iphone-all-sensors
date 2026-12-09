# Sensors + Toolbox overhaul — plan (2026-12-09)

Source request: Show-Off overlap/nav/pills, GPS no-data states, 10 cockpit AR displays with
transparency, per-sensor raw SDK JSON, Network/Bluetooth/NFC/Camera/On-device-AI toolboxes,
and an SDK refresh of every sensor against the installed iOS 27.2 SDK (Xcode 27.2).

## Phase 1 — done in main (commit "feat: toolbox scaffolding…")
- `SOChromeInsets` (ShowOffComponents.swift): single clearance source for top bar / pills /
  mid-right sensor rail; iPad path converts into canvas points. Background bleeds full-screen.
- `SOSensorRail` (ShowOffMode.swift): ▲ previous / ▼ next sensor, mid-right.
- `SOPills`: `ViewThatFits` (regular → compact → tight → scroll); labels never wrap.
- `LocationSensorManager`: auto-start after authorization (root cause of "no data"),
  published `lastErrorDescription`, `servicesEnabled`, `fixCount`, `searchStartedAt`,
  `sourceInformation`, `ellipsoidalAltitude`; `GeoFixState` / `GeoFixQuality` model.
- `IPGeoService` (Cloudflare trace + ipwho.is) — user-initiated only.
- Toolbox hub (`Views/Toolbox/`), `TB*` design components, `--toolbox <id>` launch arg,
  Dashboard entry. New entitlements: NFC TAG, Wi-Fi info. New usage strings: NFC, speech,
  photo-add. Info.plist: Bonjour services, ISO7816 AIDs, FeliCa system codes.

## Phase 2/3 — parallel work packages (each owns its files; pbxproj already registered)
| WP | Owner files |
|---|---|
| AR | `ARSensorSuite.swift`, `ARDisplays.swift` |
| GPS | `GeoIntelService.swift`, `LocationDetailView.swift`, `HeadingDetailView.swift`, GPS/heading sections of `ShowOffVariants_Motion.swift`, `LocationDashboardCards.swift` |
| Network | `NetworkTools.swift`, `NetworkToolboxView.swift`, `NetworkDetailView.swift`, network part of `ConnectivitySensorManager.swift`, `ConnectivityDashboardCards.swift` |
| Bluetooth | `BluetoothToolbox.swift`, `BluetoothToolboxView.swift`, `BluetoothDetailView.swift` |
| NFC | `NFCToolbox.swift`, `NFCToolboxView.swift` |
| Camera | `ManualCameraController.swift`, `CameraToolboxView.swift`, `CameraDetailView.swift` |
| AI | `OnDeviceAI.swift`, `AIToolboxView.swift` |
| Sensors/JSON | `SDKSnapshot.swift`, `SDKInspectorView.swift`, `ShowOffEntryModifier` in `ShowOffMode.swift`, Motion/Environment/System/Health managers + their detail views |

## Platform limits to surface honestly (never fake)
Nearby Wi-Fi AP scan (NEHotspotHelper entitlement only), cellular signal strength, carrier
name (deprecated → "--"), GNSS satellite count, VPN detection is heuristic (utun/ipsec/ppp
interfaces + scoped proxy keys). Simulator has no camera / NFC / BLE / barometer / motion.

## Localization
New toolbox UI strings are English-only for now (Translations falls back to English);
entry titles to be added to the 17-language tables in a follow-up.

## Status (2026-12-09)
All 8 work packages merged into main; app builds, 68/68 tests pass on iPhone 18 Pro sim
(iOS 27.2). Verified on simulator: Show-Off chrome/rail/pills, GPS denied/acquiring states,
all toolbox screens render with honest "unavailable on simulator" states.
**Needs real-device verification:** camera (all manual controls, RAW/ProRAW/ProRes, Camera
Control), NFC read/write/lock, BLE scan/GATT/advertise/Channel Sounding, traceroute ICMP
time-exceeded on iOS, Wi-Fi SSID (entitlement), motion/barometer/AirPods, AR displays with
live camera, iPhone SE + landscape fit.
**Follow-ups:** translate new toolbox/AR strings into the 17 languages; Health/Environment
SDK refresh; enable NFC + Wi-Fi-info capabilities on the App ID before device builds;
decide whether automatic reverse geocoding (sends coordinates to Apple) should be tap-only;
App Privacy / "fully on-device" wording must mention the user-initiated IP lookup.

## Status update (later 2026-12-09)
- Show-Off honesty audit merged: every non-GPS variant now shows live data, session stats,
  user-started measurements, labelled estimates, or "—" + caption (no fabricated values).
- 85/85 tests pass (17 new parser/state/deep-link tests). Full 74-variant + 10-AR sweep on
  iPhone 18 Pro sim, spot-check on iPad Pro 13" sim.
- Pre-existing (also in 4ebaa23): fresh install shows the Motion & Fitness prompt over the
  onboarding screen before "Accept All".
- Variant labels now stale: Activity "CONFIDENCE" (now time-share), Network "SPEED" (now
  live traffic) — rename in `SOSensors.all` + all 17 translation tables.
- `scripts/validate_localization.rb` flags 6 new Show-Off English literals.

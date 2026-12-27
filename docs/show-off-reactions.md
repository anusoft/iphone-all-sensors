# Show-Off reactions and the unit system

Tap a readout or the unit selector to cycle between Metric, Imperial and Scientific. A comparison beside the tap uses the same sensor sample for both values. The rest of the screen keeps updating. Tap the unit selector when a map or another control occupies most of the screen.

The implementation lives in `Views/ShowOff/ShowOffFX.swift` (tap handling and effects), `ShowOffFeedback.swift` (comparison), `ShowOffFX.metal` (background ripple) and `SOUnits.swift` (conversions).

## What a tap does

| Touch | Effect | Units |
|---|---|---|
| Readout, label, art or empty space | Brief ring, highlight and comparison | Next system |
| Unit selector | Comparison under the top bar | Next system |
| A control with its own action such as reset, pin or zero | Its own action and press feedback | Unchanged |
| Interactive surface such as a map or slider | Local feedback | Unchanged |
| Swipe or drag | Navigation or the surface’s own gesture | Unchanged |

A hard shake above 2.6 g sends a full pulse from the centre without changing units. Quick taps less than 0.65 s apart build a combo up to ×9. Full pulses can tilt the page, animate the background and send sparks outward.

## What changes on screen

- `SOStage` resolves the reading under the finger. When the tap falls between readings, it chooses the first visible reading with data. A missing reading can compare unit symbols. If there is no applicable change, the comparison names the old and new systems.
- `SOChangeOverlay` shows the change for 2.4 seconds. VoiceOver announces the result. Reduce Motion keeps the comparison static and suppresses rotation, scaling and travelling rings.
- The number stays visible throughout a conversion. A short highlight travels across the other readings. Full pulses still use the background shader on hand-drawn surfaces.
- The main `SOStack` can place groups in two columns in a wide window. Maps, 3D scenes and controls use the available window at native size.

## Rules for new screens

- Use `SOStack` for the main column and the shared primitives for text. Add `.soReactive()` to stand-alone art and `.soReadout()` to a raw `Text` that shows a converted value.
- Put `.soUnitReading(.speed, value: valid ? speed : nil, digits: 1)` on a convertible readout. Match the source value, precision, sign and delta settings used by `SOU`. Supply the original sensor value and let the formatter convert both sides.
- For a local mode selector use `.soModeFeedback(selectedLabel)` inside a stage. Observe the selected mode only. Live sensor updates should never trigger the comparison.
- A needle, bar or digit always shows the real reading.
- A control with its own action uses `SOPressStyle` or `.soTappable`, which mark their own frame. A system button, picker, switch or `onTapGesture` needs `.soControl()`. Otherwise tapping it changes units. The stage goes by the frame under the tap, not by timing, so a slow press is covered too.
- Never put a `layerEffect`, `distortionEffect`, `colorEffect` or `drawingGroup` on a screen's content. Use them on hand-drawn art only.
- Anything the user drags keeps `.soInteractive()`. That also keeps a tap on it from changing units.
- A readout that used to be its own unit button gets `.soUnitsAction()`, which keeps a VoiceOver action.

## Why only the background ripples

The first version put the ripple shader on the whole page. That broke screens in ways a simulator run can miss:

- SwiftUI draws whatever a layer effect covers into one offscreen layer, also while the effect is switched off with `isEnabled: false`. The simulator's layer tree showed a whole page as a single layer at rest.
- In that layer a UIKit-backed view is replaced by a yellow placeholder. The GPS map, a `Slider` and the altimeter's `ProgressView` all did this. The log names them: `Unable to render flattened version of PlatformViewRepresentableAdaptor<…>`.
- A `ScrollView` loses its content and nothing is logged. The Bluetooth LIST screen only has rows on a real phone, so no simulator run would have shown it.

`SOVariant` now applies `.soRippleFloor()` to its background (`SOBackground` plus `SensorBackdrop`), which is drawn by hand and holds no system views. Page content is rendered as it was before this feature and only gets transforms, brightness and opacity.

To check a screen for the placeholder problem on the simulator:

```bash
xcrun simctl spawn <udid> log stream --predicate 'process == "iPhoneSensors" AND eventMessage CONTAINS "flattened"'
```

No line does not prove a screen is fine, because a blank scroll view is silent. Look at the screen with real content in it.

## Unit systems

One choice applies to every Show-Off screen and AR display. It is stored in `so.units.system` and starts as Metric.

| Quantity | Passed in | Metric | Imperial | Scientific |
|---|---|---|---|---|
| Speed | m/s | km/h | mph | m/s |
| Vertical speed | m/s | m/s | ft/min | m/s |
| Length, altitude, accuracy | m | m | ft | m |
| Distance | m | km | mi | m |
| Pressure | kPa | hPa | inHg | kPa |
| Temperature | °C | °C | °F | K |
| Acceleration | g | g | ft/s² | m/s² |
| Rotation rate | rad/s | °/s | rpm | rad/s |
| Attitude angle | degrees | ° | ° | rad |
| Magnetic field | µT | μT | mG | nT |
| Illuminance | lux | lux | fc | lux |
| Storage and memory | bytes | GB | MB | GiB |
| Throughput | Mbit/s | Mbps | MB/s | MiB/s |

There is no imperial unit for bytes, so whole megabytes stand in.

Not converted: compass headings, bearings and coordinates, percentages, counts, times, Hz, dB and dBm.

### Scales

A tape, gauge or ring converts the reading to the unit in use first and puts its rows on a round step of that unit, so the pointer and the labels always agree. `SOU.step` turns the metric step into the nearest 1, 2 or 5 of the unit in use (5 m rows become 20 ft, 5 km/h rows become 2 mph), and `SOU.tick` prints the row labels. Fixed scales pick round values per system: the Racing Telemetry gauge reads to 300 km/h, 200 mph or 100 m/s, the GPS ORBIT rings are 10/30/100 m or 30/100/300 ft, and the elevator's ascent goal is 100 m or 300 ft. Never relabel a scale without moving its needle in the same unit.

Pitch ladders and compass scales stay in degrees, as on a real head-up display.

Format through `SOU` (`value`, `text`, `accuracy`, `symbol`, `bytes`). `digits` is the number of decimals wanted in the metric unit; other units adjust it. Pass `delta: true` for a difference or an accuracy, so a temperature change is scaled but not offset.

`SOUnits` is `@Observable`, so any view body that formats through `SOU` re-renders when the system changes.

### Labels that name a unit

Keep the label's source text, which is its translation key, and name the quantity:

```swift
SOLabel(text: "Ground Speed · km/h", unit: .speed)
SOFormattedLabel(format: "SPEED · km/h · session time %@", value: time, unit: .speed, unitPart: 1)
```

The " · " part that holds the unit is replaced by the symbol in use. The symbol keeps its case, because upper-casing "μT" gives "ΜT". If a translation has a different number of parts than the source, the source text is used.

## Tests

- Unit: `testTapConversionUsesOneSampleAndDropsUnavailableValues`, `testUnitSystemsConvertEveryQuantityAndCycleBackToTheStart`, `testUnitChoiceIsStoredAndLabelsNameTheUnitInUse`, `testScalesStepOnRoundNumbersInEveryUnitSystem`, `testPulseReachesFartherComponentsLaterAndBurstsAreRepeatable`.
- UI: `testGPSActivityControlsAndDestination`, `testTappingTheScreenChangesEveryReadoutUnit`, `testEveryShowOffScreenAnswersATap`, `testARDisplaysAnswerATap`. `testSwipeAcrossTappableArtDoesNotTriggerItsTap` also checks that tappable art keeps the units. The shared `launch()` helper passes `-so.units.system 0`, so every test starts in Metric whatever an earlier test left stored.

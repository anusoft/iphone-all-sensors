# Show-Off reactions and the unit system

Every Show-Off screen and every AR display answers a tap. The tap becomes a pulse that travels outward from the finger, and every component on the screen reacts when the pulse reaches it. A tap on plain content also moves every readout to the next unit system.

Code: `Views/ShowOff/ShowOffFX.swift` (pulse, stage, effects), `ShowOffFX.metal` (ripple shader), `SOUnits.swift` (unit system).

## What a tap does

| Where the tap lands | Pulse | Units |
|---|---|---|
| Plain content: a readout, a label, art, empty space | Full | Next system |
| A control with its own action (reset, pin, zero, torch, pills) | Full | Unchanged |
| An element that owns its touches (map, slider, scrub chart, 3D view) | Ring only | Unchanged |
| A swipe or drag | None | Unchanged |

A hard shake of the device (total acceleration above 2.6 g) sends a full pulse from the centre of the screen. It never changes units.

Quick repeated taps (less than 0.65 s apart) build a combo up to ×9. The combo adds sparks, tilt and ripple strength, shows a "×N" counter at the finger and strengthens the haptic. From ×4 the sparks turn rainbow.

## What reacts

- **The page** dips toward the tap in 3D and springs back (`SOStage`).
- **The background art** (grid and sensor backdrop) bends and lights up as the wave passes (`SORipple` shader, `.soRippleFloor()`). Screens without that background (the two GPS maps) and the AR displays have no ripple. See "Why only the background ripples" below.
- **A ring, a flash and sparks** are drawn over the screen (`SOBurst`). The ring travels at `SOWave.speed` (1,500 pt/s), the same speed the components answer at.
- **Each component** kicks when the ring reaches it: it scales up, leans away from the tap and brightens (`.soReactive()`).
- **Each readout with a unit** folds away, changes unit while hidden and folds back (`.soReadout()`).
- **A toast** under the top bar names the new system for 1.5 s (`SOUnitToast`, identifier `showoff.units`). It sits at the top so it never covers a ticker bar.

The shared primitives react on their own: `SOLabel`, `SOFormattedLabel`, `SOHero`, `SOMono`, `SOTickerBar` values, `SORadialGauge`, `SOCompassRose`, `SOSpark`, and in AR every `.arPanel(...)` and `ARDataCell`. Each variant lays out its main column with `SOStack`, a `VStack` whose children each react.

With Reduce Motion on, nothing moves: the ring still shows, components brighten briefly and units change without the fold.

## Rules for new screens

- Use `SOStack` for the main column and the shared primitives for text. Add `.soReactive()` to stand-alone art and `.soReadout()` to a raw `Text` that shows a converted value.
- Only containers are animated. A needle, a bar or a digit always shows the real reading.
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

- Unit: `testUnitSystemsConvertEveryQuantityAndCycleBackToTheStart`, `testUnitChoiceIsStoredAndLabelsNameTheUnitInUse`, `testScalesStepOnRoundNumbersInEveryUnitSystem`, `testPulseReachesFartherComponentsLaterAndBurstsAreRepeatable`.
- UI: `testTappingTheScreenChangesEveryReadoutUnit`, `testEveryShowOffScreenAnswersATap`, `testARDisplaysAnswerATap`. `testSwipeAcrossTappableArtDoesNotTriggerItsTap` also checks that tappable art keeps the units. The shared `launch()` helper passes `-so.units.system 0`, so every test starts in Metric whatever an earlier test left stored.

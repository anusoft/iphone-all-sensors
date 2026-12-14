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
- **The picture** bends as the wave passes (`SORipple` shader). This is off on the four screens that host a map, a SceneKit view or RealityKit: GPS TRACK, GPS MAP, magnetometer 3D MAP and 3D MODELS. A layer effect cannot draw those views. `SOPage.hostsUIKit` holds the list.
- **A ring, a flash and sparks** are drawn over the screen (`SOBurst`). The ring travels at `SOWave.speed` (1,500 pt/s), the same speed the components answer at.
- **Each component** kicks when the ring reaches it: it scales up, leans away from the tap and brightens (`.soReactive()`).
- **Each readout with a unit** folds away, changes unit while hidden and folds back (`.soReadout()`).
- **A toast** under the top bar names the new system for 1.5 s (`SOUnitToast`, identifier `showoff.units`). It sits at the top so it never covers a ticker bar.

The shared primitives react on their own: `SOLabel`, `SOFormattedLabel`, `SOHero`, `SOMono`, `SOTickerBar` values, `SORadialGauge`, `SOCompassRose`, `SOSpark`, and in AR every `.arPanel(...)` and `ARDataCell`. Each variant lays out its main column with `SOStack`, a `VStack` whose children each react.

With Reduce Motion on, nothing moves: the ring still shows, components brighten briefly and units change without the fold.

## Rules for new screens

- Use `SOStack` for the main column and the shared primitives for text. Add `.soReactive()` to stand-alone art and `.soReadout()` to a raw `Text` that shows a converted value.
- Only containers are animated. A needle, a bar or a digit always shows the real reading.
- A control with its own action uses `SOPressStyle` or `.soTappable`, which report the touch. A system button, picker, switch or `onTapGesture` needs `.soControl()`, which marks its frame. Otherwise tapping it changes units.
- Anything the user drags keeps `.soInteractive()`. That also keeps a tap on it from changing units.
- A readout that used to be its own unit button gets `.soUnitsAction()`, which keeps a VoiceOver action.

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

- Unit: `testUnitSystemsConvertEveryQuantityAndCycleBackToTheStart`, `testUnitChoiceIsStoredAndLabelsNameTheUnitInUse`, `testPulseReachesFartherComponentsLaterAndBurstsAreRepeatable`.
- UI: `testTappingTheScreenChangesEveryReadoutUnit`, `testEveryShowOffScreenAnswersATap`, `testARDisplaysAnswerATap`. `testSwipeAcrossTappableArtDoesNotTriggerItsTap` also checks that tappable art keeps the units. The shared `launch()` helper passes `-so.units.system 0`, so every test starts in Metric whatever an earlier test left stored.

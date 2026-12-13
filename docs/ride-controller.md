# Using the iPhone as a controller

Open **Sensors → Ride Cockpits** and pick a ride, or open **Solar Flight**. Tap the steering gauge above the pedals, or the **×** chip at the top, to pause and open the controller panel.

| Mode | How to steer |
| --- | --- |
| Wheel | Turn the screen clockwise to go right and counterclockwise to go left. |
| Aim | Point the rear camera toward the turn. |
| Touch | Drag on the scene. The accelerometer and gyro no longer control the ride. |

The practice pad follows your steering input. In either motion mode the push and pull meter uses gravity-free acceleration along the screen normal. With no fresh motion signal, drag to steer. In flight and underwater, tip up or down to change height. Closing the panel sets neutral again. **Center** resets it during a ride.

Hold the right pedal to accelerate. Slide up to increase power or down to ease off. Hold **Brake** to slow down. In the motion modes a short push away from you adds power and pulling toward you increases braking. Keep a secure grip and use small movements. Releasing the controls lets the ride coast.

## Input scale

Every input is converted to SI units first, then multiplied by one scale: ×1, ×10, ×100 or ×1,000. The model is `ControlScale` in `Views/ShowOff/ControlScale.swift`.

| Input | Raw reading | Becomes |
| --- | --- | --- |
| Accelerometer | Gravity-free acceleration in g | m/s² (× 9.80665), times the **push** scale |
| Touch | Finger travel in points | Metres on the glass (nominal 163 points per inch on iPhone, 132 on iPad), times the **drag** scale |
| Gyroscope | Attitude since neutral, plus rotation rate | Steering angle. The rate adds 50 ms of look-ahead in Wheel mode, which offsets the smoothing delay |

- **×1 is an identity.** Open **Human movement → Virtual phone**. Hold **Move** and push the device away. The virtual phone follows the device's own estimated velocity, so it gains the same speed and stops when your hand stops. It cannot travel backward along the path. Its on-screen model also rotates 1:1 with the device.
- The scale you choose is remembered per ride, and separately for Solar Flight.
- **Auto** picks the scale per ride. Push uses top speed ÷ 6 m/s, rounded to the nearest power of ten. Drag uses path half-width ÷ 3 cm. A taxi gets push ×10 and drag ×100. Solar Flight uses ×10.
- **Mass never shrinks a push.** A literal force model would make a car immovable and an electron uncontrollable. Mass only adds response lag: none up to the device's own mass, 30 ms per power of ten above it, capped at 360 ms. For rides measured in metres, the panel also shows the force that would give that mass the current acceleration, labelled as an estimate.
- A reading below 0.04 g counts as a still hand. Above it the reading passes whole. Acceleration is clamped at ±2 g.
- In Solar Flight the push applies on all three axes, and the speed ceiling rises with the scale: 12 u/s up to ×10, 30 u/s at ×100 and 60 u/s at ×1,000.
- A drag places the ride: finger travel times the drag scale sets a target position, and steering closes the gap. Grip and speed still limit how fast it gets there.

## Ride physics

Speeds are in m/s for real-world rides and in scene units for particles and space. `RideDynamics` gives each group a full-pedal acceleration and braking rate from representative times, such as about one second to reach pace on foot and about five for a car.

- The pedal sets a cruise speed. Thrust falls with the square of speed, so 100% settles at top speed and 20% at about 45% of it.
- Sideways speed grows with forward speed and levels off, so a stationary car cannot slide sideways.
- Two-wheelers, boards, aircraft and swimmers bank into a turn. Other vehicles roll slightly outward. The view tips back under power and forward under braking, and widens with speed. Reduce Motion turns these off.
- Solar Flight turns with inertia: the commanded rate is approached over about 0.1 s. Movement is sub-stepped so a fast pass cannot skip through a planet.

## Two ways to score

- While moving, steer the white dot into the mint zone for about 0.4 seconds. Each hit scores 25 points and moves the target. This measures steering precision, so it works with touch as well. The fixed treadmill and the Virtual phone have no lateral target.
- Reach 30% of top speed, then use Brake to come to a full stop for 100 points. Reset starts a new score.

## Rendering

`RideLook` in `RideCourse.swift` holds the look shared by every ride: physically based materials, a generated sky that also lights the scene, a low sun with soft shadows, haze, distant hills, HDR bloom and a vignette. Change it there, not per ride. Solar Flight has its own lens in `SolarArt.lens()`, with one light at the Sun so each planet has a day and a night side, atmosphere rims, a corona, and drifting dust that shows speed against the fixed stars.

To review every ride without launching the app, set `TEST_RUNNER_RIDE_PREVIEWS=<dir>` and `TEST_RUNNER_SOLAR_PREVIEWS=<dir>` and run `SmokeTests/testRideCoursesAndControls` and `SmokeTests/testSolarFlightRendering`. Each writes PNG files to that folder.

## Design references

[GRID Autosport for mobile](https://www.feralinteractive.com/en/faqs/gridautosport/latest/ios/?error_code=404) informed the separate left and right pedals. [Mario Kart Tour](https://faq.mariokarttour.com/hc/en-us/articles/4409330910233-Can-I-change-the-controls) informed optional motion steering. [Epic's gyro controls guide](https://www.fortnite.com/news/gyro-aiming-and-flick-stick-come-to-fortnite-in-v19-30-more-controller-options?lang=en-US) informed sensitivity adjustment and touch overrides.

The controller requests 60 Hz device motion while active. The shared logger keeps its normal publication schedule. Low-power and thermal throttling take priority. The requested frequency is a target. [Apple's Core Motion documentation](https://developer.apple.com/documentation/coremotion/cmmotionmanager/devicemotionupdateinterval) explains why actual sample timestamps matter.

## Physical-device checks

The simulator has no motion sensors, so everything below is unverified on hardware.

- Virtual phone at ×1: push about 20 cm and compare **Device peak** with the ride's speed. They should match. Stop your hand and the speed should return to zero.
- Switch to ×10 and ×100 and repeat. **Motion gain** should scale with the multiplier until the ride's top speed caps it.
- In portrait and both landscape orientations, check that Center holds still, Wheel and Aim turn in the expected directions, and raising sensitivity shortens the movement needed for a full turn.
- Check that the gyro look-ahead makes Wheel steering feel immediate without jitter when the device is held still.
- In Touch mode, drag 1 cm and compare the ride's sideways travel with the drag scale. Verify that moving the device alone no longer steers.
- Solar Flight: push sideways and upward while holding Thrust and check the direction of travel. Try ×1,000 and confirm the pilot stops at each planet's surface.
- Frame rate with shadows and bloom on the oldest supported device, and thermal state after five minutes.
- On an iPad, hold a pedal for a counted two seconds and compare with the speed gained. The iPad simulator delivers a synthesized press about 0.75 s late. This was already true before the redesign and may be a simulator artifact.
- Check haptics on a supported device, then switch them off. Lock and unlock the device, resume and check the neutral position.

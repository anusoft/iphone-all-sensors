# Using the iPhone as a controller

Open **Sensors → Ride Cockpits** and pick a ride, or open **Solar Flight**. Tap the steering gauge just above the pedals to pause and practice.

| Mode | How to steer |
| --- | --- |
| Wheel | Turn the screen clockwise to go right and counterclockwise to go left. |
| Aim | Point the rear camera toward the turn. |
| Touch | Drag on the scene. The accelerometer and gyro no longer control the ride. |

The practice pad follows your steering input. In either motion mode the push and pull meter uses gravity-free acceleration along the screen normal. With no fresh motion signal, drag to steer. In flight and underwater, tip up or down to change height. Closing the panel sets neutral again. **Center** resets it during a ride.

Hold the right pedal to accelerate. Slide up to increase power or down to ease off. Hold **Brake** to slow down. In the motion modes a short push away from you adds power and pulling toward you increases braking. Keep a secure grip and use small movements. Releasing the controls lets the ride coast.

## Two ways to score

- While moving, steer the white dot into the mint zone for about 0.4 seconds. Each hit scores 25 points and moves the target. This measures steering precision, so it works with touch as well. The fixed treadmill has no lateral target.
- Reach 30% of top speed, then use Brake to come to a full stop for 100 points. Reset starts a new score.

## Design references

[GRID Autosport for mobile](https://www.feralinteractive.com/en/faqs/gridautosport/latest/ios/?error_code=404) informed the separate left and right pedals. [Mario Kart Tour](https://faq.mariokarttour.com/hc/en-us/articles/4409330910233-Can-I-change-the-controls) informed optional motion steering. [Epic's gyro controls guide](https://www.fortnite.com/news/gyro-aiming-and-flick-stick-come-to-fortnite-in-v19-30-more-controller-options?lang=en-US) informed sensitivity adjustment and touch overrides.

The controller requests 60 Hz device motion while active. The shared logger keeps its normal publication schedule. Low-power and thermal throttling take priority. The requested frequency is a target. [Apple's Core Motion documentation](https://developer.apple.com/documentation/coremotion/cmmotionmanager/devicemotionupdateinterval) explains why actual sample timestamps matter.

## Physical-device checks

In portrait and both landscape orientations, check that Center holds still, Wheel and Aim turn in the expected directions, and raising sensitivity shortens the movement needed for a full turn. Compare holding each pedal still with a gentle push or pull. Check haptics on a supported device, then switch them off. Switch to Touch and verify that moving the device alone no longer steers. Lock and unlock the device, resume and check the neutral position.

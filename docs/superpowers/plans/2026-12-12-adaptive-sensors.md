# Adaptive sensors implementation plan

> **For agentic workers:** Use superpowers:executing-plans to implement this plan task-by-task.

**Goal** Make readings, controls and demo captures legible across window sizes.
**Architecture** Change shared SwiftUI primitives first. Keep synthetic data isolated and reuse localized store assets.
**Tech Stack** SwiftUI, XCTest, AppKit, Python
**Spec** CLAUDE.md and docs/appstore/15-screenshots-aeo.md

## Global constraints
iOS 17+, five tabs, respect Dynamic Type, one owned simulator, no release submission.

## Review focus
Narrow windows, long localized labels, large type, repeated demo launches and unsupported hardware.

- [x] Check DemoSensorFeed lifecycle in ToolboxParserTests, stop timers in SensorManager and verify restart with XCTest.
- [x] Remove forced scaling in ContentView and adapt SensorComponents and ToolboxComponents. Inspect narrow, Duo, tablet and Mac layouts where available.
- [x] Check source claims and caption fit, update docs/appstore metadata and Scripts/store compositor, verify 15 × 20 opaque outputs.
- [x] Run xcodebuild tests and signed Designed for iPad build, document gaps, commit and push.

## Checks and decisions

- The iPhone 17e simulator ran 153 unit tests successfully. The iPad Pro 13-inch (M5) simulator passed the 153-test suite after the follow-up fixes, including HealthKit quantity compatibility. The iPad also passed rotation and playback checks. The Thai dashboard used two columns. A follow-up screenshot review caught a clipped recording button, missing Health readings displayed as zero and unavailable pressure displayed as zero. The new captures show the short label, dashes and availability messages.
- NavigationUITests passed for search to Thermal State, five root tabs with three System sections, AI Pipelines rotation, Show-Off playback, swipes and all five Toolbox destinations. The first Toolbox run stalled at voice enumeration. A main-thread sample identified `AVSpeechSynthesisVoice.speechVoices()`. The same navigation test passed after background discovery with a four-second caller timeout.
- The width check exercises ReadingPair at 280, 320, 390, 540, 768, 1024 and 1366 points with Large and Accessibility 2. It measures rows, not full devices.
- Show-Off play cycles the current sensor every eight seconds while active. A manual selection stops it. Only Debug simulator launches with `--demo-sensors` run the synthetic motion feed.
- The project disables Catalyst. The signed Designed for iPad build succeeded, but a direct Mac launch was rejected and Xcode could not locate a Mac test host. CoreSimulator rejected iPhone Duo on iOS 27.2 as incompatible.
- Existing raw store captures were recomposed with revised captions, natural-width headline sizing and localized demo labels. All 300 files passed dimensions, RGB and PNG integrity checks. Re-capture changed in-app screens before publishing. Product version, signing configuration and App Store submission were left unchanged.

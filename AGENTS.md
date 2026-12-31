# AGENTS.md — All Sensors

**Starting a session? Read [`docs/handoff.md`](docs/handoff.md)** (current release state, open work, release commands),
then [`CLAUDE.md`](CLAUDE.md), which is the full project guide: build commands, hand-written `project.pbxproj` rules,
navigation and Show-Off rules, Toolbox / AR / depth architecture, and the App Store Connect workflow.

## Quick facts
- App: All Sensors · bundle id `com.1moby.allsensors` · team `D62Y8JVXB9` · ASC app id `6776145177`
- Project: `iPhoneSensors/iPhoneSensors.xcodeproj`, scheme `iPhoneSensors`, iOS 17.0+, iPhone and iPad
- Live on the App Store: **1.3 (21)** (as of 2026-12-31). See [`docs/handoff.md`](docs/handoff.md) for what is in review
- Git: single-developer repo — commit and push finished work without asking
- This Mac: run one simulator at a time and shut it down afterwards; simulators booted by other projects are not yours

## Apple Developer configuration
- HealthKit must be enabled for this bundle identifier in Certificates, Identifiers & Profiles.
- The app target must keep the `com.apple.developer.healthkit` entitlement enabled.
- Do not enable Clinical Health Records unless the app is changed to read clinical records.

## Rules that are easy to break
- Never show fabricated sensor data; use the honest no-data states described in `CLAUDE.md`.
- Never claim a feature is device-verified when it has only run on the simulator. The list of unverified features is in `docs/handoff.md`.
- Never commit `.p8` keys, and never type passwords or 2FA codes.
- Five root tabs only; adding a file means editing four sections of `project.pbxproj` by hand.

## Sister project
Standard Camera + Lidar lives in `~/Projects/standard-camera-lidar` with its own `AGENTS.md` and `docs/15-handoff.md`.


## Shared Apple release workflow

Read `~/Projects/1moby-app-catelog/docs/runbooks/apple-release.md` for Apple development, TestFlight, App Store review, App Store Connect API, fastlane and browser paths. The private project map key is `all-sensors`. Start with `node "$HOME/Projects/1moby-app-catelog/scripts/apple-release.mjs" map all-sensors`.

Use this repository's build, privacy and release scope for app-specific decisions. When a verified release step changes, fix the shared runbook and any affected native instructions. For a change to shipped behavior, check the catalog map and update the corresponding product information and translations when the public claim is verified.

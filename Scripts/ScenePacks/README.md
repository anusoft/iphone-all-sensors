# On-demand graphics for All Sensors

All 12 ride groups can start immediately. The first road ride includes the front of the SimReady bicycle. The other starter models, including Starship and the explorer, are lightweight meshes built in Swift. A 96 px set of tileable materials and small Earth, Sun, Saturn and sky maps keep the offline experience consistent. The app creates the rest of the standard scenes from code. Only `SceneStarter` belongs in Copy Bundle Resources. Never add the high-detail `SceneAssets` source tree to a target.

Use **Ride Cockpits → 3D Downloads**, **Controller → 3D Downloads** or **Settings → 3D Downloads**. Select a pack, wait for completion and reopen the ride. Removal also takes effect on reopening. The standard scenes still work if the network is unavailable or the system purges a pack. Systems earlier than iOS and iPadOS 26 use standard graphics. Managed downloads require version 26 or later.

| On-demand pack | Payload | Selection |
| --- | --- | --- |
| scenes-vehicles-v1 | 16 USDZ files | Cockpit parts, wheels, moped and roadside objects |
| scenes-landscape-v1 | 24 PNG files | Eight terrain and water surfaces |
| scenes-interiors-v1 | 24 PNG files | Eight character, cockpit and vehicle finishes |
| scenes-solar-v1 | 16 maps | Solar Flight and the space rides |

The [NVIDIA inventory](https://huggingface.co/datasets/nvidia/simready-assets) contains industrial, household and automotive assets. We used matching visual geometry, removed physics and internal payloads and simplified it for real-time use. The motor scooter is parked beside the road because the ride uses a kick scooter. Use the custom articulated models for animals, anatomy, other vehicles and the spacecraft. Planets use [Solar System Scope](https://www.solarsystemscope.com/textures/) imagery. The app displays attribution and details of the adaptations in **3D Art Credits**.

## Rebuild and inspect

From the repository root, run any source bakes you need. The inputs to packaging are checked in. Xcode builds need no additional generators.

```sh
uv run Scripts/SimReady/bake.py
bash Scripts/SceneTextures/bake.sh
bash Scripts/SceneTextures/solar.sh
python3 Scripts/ScenePacks/package.py
python3 Scripts/ScenePacks/check.py
```

The packager uses ImageMagick 7 and Xcode's `ba-package` tool. It enforces truecolor PNGs for SceneKit's color and normal channels. Grayscale color maps caused a Metal pixel format assertion on the iOS 27.2 simulator. The checker extracts each archive, verifies policy, platform, byte counts and contents, and assembles the shared namespace under `build/scene-packs/verified`. Files in separate packs must never share a destination. Keep the original archives and private receipts outside the repository. Repackaging may change archive metadata.

Run `SmokeTests/testSceneAssets`, `testRideCoursesAndControls` and `testSolarFlightRendering` on the simulator. The default uses the offline starter. Set `TEST_RUNNER_SCENE_FIXTURES=$PWD/build/scene-packs/verified` for the second run against the extracted archives. This override is compiled only for Debug simulator builds. Set `TEST_RUNNER_RIDE_PREVIEWS`, `TEST_RUNNER_SOLAR_PREVIEWS` and `TEST_RUNNER_SCENE_HEROES` to existing absolute output directories to save the views. Use `NavigationUITests/testSceneDownloads` for the management UI.

## Apple delivery

The app and the ExtensionKit `SceneDownloader` target share `group.com.1moby.allsensors`. Keep HealthKit on the app. The app sets `BAUsesAppleHosting`, `BAHasManagedAssetPacks` and `BAAppGroupID`. All manifests use `onDemand` and target iOS. Code reads directly from the managed URLs and keeps the starter available if a file is missing.

[Version receipts](2026-12-27.json) are for the first four uploads to All Sensors (6776145177). Each processed as version 1. A repeated upload creates a new version. For a future authorized upload, check current versions, review the diff and use a new identifier for an incompatible format. Keep the matched log with the original archive.

```sh
xcrun altool --upload-asset-pack "$ARCHIVE" --apple-id 6776145177 \
  --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID" --wait > "$ARCHIVE.log" 2>&1
python3 Scripts/ScenePacks/verify.py
```

[Apple's managed download guide](https://developer.apple.com/documentation/backgroundassets/downloading-apple-hosted-asset-packs) describes the StoreKit extension. Test delivery on a signed TestFlight build. Check one download, offline reopening, removal, failed-network recovery and redownload. Direct development installs can use [Apple's mock server](https://developer.apple.com/documentation/backgroundassets/testing-asset-packs-locally) with a trusted development certificate. Confirm [asset review](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-apple-hosted-asset-packs) before external distribution.

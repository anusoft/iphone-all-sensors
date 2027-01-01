# 14 - Build, upload, and submit for review

This is the operator checklist for turning the current All Sensors source tree into an
App Store Connect build and submitting the editable version for review. It captures the
working flow used for the 2026-06-08 resubmission of `1.0 (2)`.

For background and API gotchas, read [13-api-publish-runbook.md](13-api-publish-runbook.md).

## Release setting for All Sensors

For every App Review submission, set `releaseType` to `AFTER_APPROVAL` on the exact iOS
app version unless the owner explicitly requests a different release mode. Verify the value
again after submission along with the attached build, review items and submission state.
A queued submission still needs Apple approval. TestFlight uploads alone do not authorize
an App Review submission.

All Sensors 1.4 (29), verified 2026-12-27. Include `CFBundleDisplayName` in the SceneDownloader ExtensionKit Info.plist and inspect the exported extension. Missing this key caused upload validation error 90360. For each new Apple-hosted pack version included with a release, create one `reviewSubmissionItems` record linking the intended draft through `reviewSubmission` and the processed version UUID through `backgroundAssetVersion`. Include the app version as a separate item on that same draft. Read back `GET /v1/reviewSubmissions/{id}/items?include=backgroundAssetVersion,appStoreVersion` and compare all version IDs before and after submitting. The combined submission reached `WAITING_FOR_REVIEW`. Verify the parent submission and app version separately from the individual item states.

## Constants

| Field | Value |
|---|---|
| Xcode project | `iPhoneSensors/iPhoneSensors.xcodeproj` |
| Scheme | `iPhoneSensors` |
| Bundle ID | `com.1moby.allsensors` |
| App Store Connect app ID | `6776145177` |
| Team ID | `D62Y8JVXB9` |
| App Store Connect key ID | `Y7U2DJCZQK` |
| Issuer ID | `69a6de71-ebf1-47e3-e053-5b8c7c11a4d1` |
| Key path | `~/.appstoreconnect/private_keys/AuthKey_Y7U2DJCZQK.p8` |

Do not commit the `.p8` key. The docs may name the key ID and path, but never the key
contents.

## 1. Pick the build number

Only change the build number the user asked for.

- Keep `MARKETING_VERSION` unchanged unless the user explicitly asks for a new app
  version.
- Update `CURRENT_PROJECT_VERSION` in both app target configurations in
  `iPhoneSensors/iPhoneSensors.xcodeproj/project.pbxproj`.
- For the June 2026 resubmission, version stayed `1.0` and build changed to `2`.

Verify:

```bash
rg -n "CURRENT_PROJECT_VERSION|MARKETING_VERSION" \
  iPhoneSensors/iPhoneSensors.xcodeproj/project.pbxproj
```

## 2. Run checks before archiving

Run the test suite on the same iPad-class simulator Apple used when practical:

```bash
xcodebuild -project iPhoneSensors/iPhoneSensors.xcodeproj -scheme iPhoneSensors \
  -destination 'platform=iOS Simulator,name=iPad Air 11-inch (M3)' test
```

For privacy-sensitive review fixes, also verify:

```bash
plutil -p iPhoneSensors/PrivacyInfo.xcprivacy
plutil -p iPhoneSensors/iPhoneSensors/iPhoneSensors.entitlements
plutil -p iPhoneSensors/iPhoneSensors/Info.plist
```

Expected invariants:

- `com.apple.developer.healthkit` remains enabled.
- `ITSAppUsesNonExemptEncryption` is `false` or absent only if you will run the
  per-build encryption declaration.
- No unused `UIBackgroundModes`.
- Permission pre-prompts use neutral action text such as `Continue`, not
  `Allow <permission> Access`.

## 3. Archive and export

Use a fresh local archive/export directory:

```bash
rm -rf build/AllSensors.xcarchive build/export

xcodebuild -project iPhoneSensors/iPhoneSensors.xcodeproj -scheme iPhoneSensors \
  -configuration Release -destination 'generic/platform=iOS' \
  -archivePath build/AllSensors.xcarchive -allowProvisioningUpdates archive
```

Export with App Store Connect signing:

```bash
xcodebuild -exportArchive \
  -archivePath build/AllSensors.xcarchive \
  -exportOptionsPlist build/ExportOptions.plist \
  -exportPath build/export \
  -allowProvisioningUpdates \
  -authenticationKeyPath "$HOME/.appstoreconnect/private_keys/AuthKey_Y7U2DJCZQK.p8" \
  -authenticationKeyID Y7U2DJCZQK \
  -authenticationKeyIssuerID 69a6de71-ebf1-47e3-e053-5b8c7c11a4d1
```

Confirm the exported build:

```bash
find build/export -maxdepth 2 -type f -print
plutil -p build/export/DistributionSummary.plist
```

The distribution summary should show:

- `versionNumber` equals the marketing version.
- `buildNumber` equals the requested build number.
- `get-task-allow` is `0`.
- `com.apple.developer.healthkit` is `1`.
- Signing certificate is an Apple distribution certificate or cloud-managed Apple
  distribution certificate.

## 4. Upload the IPA

```bash
xcrun altool --upload-app \
  -f build/export/iPhoneSensors.ipa \
  -t ios \
  --apiKey Y7U2DJCZQK \
  --apiIssuer 69a6de71-ebf1-47e3-e053-5b8c7c11a4d1
```

Keep the Delivery UUID from the successful upload. App Store Connect may list the
processed build by a build ID matching that UUID.

## 5. Prepare metadata gates

Set the API env once:

```bash
export ASC_KEY_ID=Y7U2DJCZQK
export ASC_ISSUER_ID=69a6de71-ebf1-47e3-e053-5b8c7c11a4d1
```

Refresh the automatable gates:

```bash
python3 scripts/appstore/asc.py status
python3 scripts/appstore/asc.py content-rights
python3 scripts/appstore/asc.py price-free
python3 scripts/appstore/asc.py age-rating-4plus
```

If `ITSAppUsesNonExemptEncryption` is not set to `false` in Info.plist, also run:

```bash
python3 scripts/appstore/asc.py encryption --build-version <BUILD_NUMBER>
```

App Privacy is still a UI-only gate. For this app, the published answer is "Data Not
Collected":

```text
https://appstoreconnect.apple.com/apps/6776145177/distribution/privacy
```

## 6. Wait for processing and attach the build

```bash
python3 scripts/appstore/asc.py wait-build --build-version <BUILD_NUMBER>
python3 scripts/appstore/asc.py attach-build --build-version <BUILD_NUMBER>
python3 scripts/appstore/asc.py status
```

Do not submit until `status` shows the editable version has the new build attached.

## 7. Submit for review

### After a rejection, when other items were accepted

Do not run `asc.py submit`. It cancels the `UNRESOLVED_ISSUES` submission and with it the accepted
Apple-hosted packs. Fix the version inside the same submission:

1. Attach the new build to the same app version and update the reviewer notes.
2. `PATCH /v1/reviewSubmissionItems/<app version item>` with `resolved: true`.
3. `PATCH /v1/reviewSubmissions/<submission>` with `submitted: true`.
4. Read back all items, the attached build, the submission state and `AFTER_APPROVAL`.

The reason for a rejection is not in the API. Read it in App Store Connect → App Review.

### Replace a version that is waiting for review

Ask the owner first: the version loses its place in the queue, and accepted items lose their acceptance and
must be submitted again. Apple allows one app version in review per platform.

1. Check everything the new version needs: build `VALID`, texts, screenshots, reviewer notes, links.
2. `PATCH /v1/reviewSubmissions/<old>` with `canceled: true`. Wait for the submission to be `COMPLETE` and the
   version to be `DEVELOPER_REJECTED` (10 seconds on 2027-01-01).
3. `PATCH /v1/appStoreVersions/<id>` with the new `versionString` and `releaseType: AFTER_APPROVAL`, then attach
   the build. Rename first: the Deliverfile names no version, so texts would land on the old one.
4. `fastlane metadata` (35 seconds) and `fastlane screenshots` (24 minutes for 300 pictures, with many retries).
   Compare the texts, and the `sourceFileChecksum` and order of the pictures, with the files.
5. Create a new review submission, add each pack version and the app version as items, compare the IDs, then
   `submitted: true`. Read everything back.

### First submission of a version

Try the helper first:

```bash
python3 scripts/appstore/asc.py submit
python3 scripts/appstore/asc.py status
```

Success means `status` shows the editable version state as `WAITING_FOR_REVIEW`.

### Fallback when Apple returns 409 during submit

On 2026-06-08, `asc.py submit` canceled the stale rejected submission and created a new
`READY_FOR_REVIEW` submission, but the first item add returned `409`. Retrying the
review-submission item creation manually succeeded.

Use this sequence only when `status` still shows `PREPARE_FOR_SUBMISSION` after
`asc.py submit`:

```bash
# 1. Find the open READY_FOR_REVIEW review submission.
python3 scripts/appstore/asc.py raw GET \
  '/v1/reviewSubmissions?filter[app]=6776145177&limit=10'

# 2. Confirm it has no items or does not include the target version.
python3 scripts/appstore/asc.py raw GET \
  '/v1/reviewSubmissions/<SUBMISSION_ID>/items?include=appStoreVersion'

# 3. Add the appStoreVersion item.
python3 scripts/appstore/asc.py raw POST '/v1/reviewSubmissionItems' --data \
'{"data":{"type":"reviewSubmissionItems","relationships":{"reviewSubmission":{"data":{"type":"reviewSubmissions","id":"<SUBMISSION_ID>"}},"appStoreVersion":{"data":{"type":"appStoreVersions","id":"<APP_STORE_VERSION_ID>"}}}}}'

# 4. Submit the review submission.
python3 scripts/appstore/asc.py raw PATCH '/v1/reviewSubmissions/<SUBMISSION_ID>' --data \
'{"data":{"type":"reviewSubmissions","id":"<SUBMISSION_ID>","attributes":{"submitted":true}}}'

# 5. Verify live state.
python3 scripts/appstore/asc.py status
```

Expected final state:

```text
Editable version: 1.0 state= WAITING_FOR_REVIEW
Attached build: <NEW_BUILD_ID>
```

## Known good submission record

- 2026-06-03: `1.0 (1)` submitted, later rejected under Guideline 5.1.1(iv) for
  permission pre-prompt button wording.
- 2026-06-08: permission prompt copy fixed, build number bumped to `2`, tests passed,
  archive/export/upload succeeded, build `2` processed as `VALID`, build
  `c18fc459-0bc4-4b47-9585-2a0f81713c75` attached, review submission
  `11897c83-839a-49e8-94c8-9009e0a69200` entered `WAITING_FOR_REVIEW`.
- 2026-12-31: `1.4 (31)` resubmitted inside the rejected submission
  `f095ef4a-9931-4668-b273-33eb008adb92` with the steps in "After a rejection" above. The four
  accepted packs stayed `ACCEPTED`, the app item became `READY_FOR_REVIEW` and the submission
  `WAITING_FOR_REVIEW` within seconds.
- 2027-01-01: `1.4 (31)` withdrawn on the owner's decision and `1.5 (34)` submitted in its place with the four
  packs, submission `73d51933-c1a8-4e0b-bd90-bce69532f946`, steps in "Replace a version" above.

## TestFlight only (internal testers, no review)

Used for 1.2 (4) on 2026-12-09. Stop after upload; do not run `attach-build`/`submit`.

- If the current version is `READY_FOR_SALE`, bump `MARKETING_VERSION` (1.1 → 1.2) or the upload is rejected.
- Python's urllib may fail TLS here: `export SSL_CERT_FILE=$(python3 -c "import certifi;print(certifi.where())")`.
- While a version is in review, builds 19–23 were archived with an override
  (`xcodebuild … CURRENT_PROJECT_VERSION=<n> archive`) instead of changing `project.pbxproj`.
  Read the highest build number first with `apple-release.mjs status all-sensors IOS`.
- `python3 scripts/appstore/asc.py wait-build --build-version <n>` until `VALID`
  (`ITSAppUsesNonExemptEncryption=false` in Info.plist means no compliance step).
- What to Test: Apple creates one empty `en-US` record per build. Read the new build's own ID with
  `GET /v1/builds/<build id>/betaBuildLocalizations`, then `PATCH /v1/betaBuildLocalizations/<id>`
  with `whatsNew`. Never reuse an earlier build's localization ID; that overwrites its notes.
- Internal group **"Internal"** `dbdf8707-3be3-4464-b4af-4eed4f500502` (hasAccessToAllBuilds) holds
  tester anusoft@gmail.com. New builds join it automatically; check
  `GET /v1/builds/<id>/buildBetaDetail` → `internalBuildState = IN_BETA_TESTING`.
- Add a tester: `POST /v1/betaTesters` with email + `betaGroups` relationship (adding an
  existing tester record to an internal group returns 409), then
  `POST /v1/betaTesterInvitations` (app + betaTester) to send the email.

## 2026-12-10: 1.2 (9) submitted

- A new marketing version needs a new App Store version record first
  (`POST /v1/appStoreVersions`, versionString `1.2`); it copies localizations but not new text, so push
  description / promo / whatsNew / reviewer notes for every locale (keywords max 100 chars).
- A new version creates a second appInfo; the age-rating declaration id equals the **editable** appInfo id.
  Apple added a required `socialMedia` age-rating attribute (set `false`); `asc.py age-rating-4plus` now
  sends it and targets the editable appInfo. A `409 ... associatedErrors` on adding the review item names the
  missing attribute.
- Result: build 9 attached, submission `7d4aa683-6974-46aa-9154-f483206076f6` -> `WAITING_FOR_REVIEW`.
- 2026-12-11: version 1.2 is `READY_FOR_SALE`. The next upload needs a new `MARKETING_VERSION`.

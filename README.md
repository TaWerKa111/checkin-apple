# Check-in for Apple devices

Native garage for macOS 15+ and iOS/iPadOS 18+. The app opens an empty local garage without an account. Add a car, then use its overview, journal and analytics. The studio car and brand image come from the Check-in web client. Replace the illustration with a local photo in Edit car.

## 2.0 preview

The macOS preview targets Apple silicon. The ad hoc signed build keeps data local and has no CloudKit entitlement. It has not been notarized. macOS may block a downloaded copy. You can build it from source using the commands below.

The [design studies](Design/Mockups/) use synthetic data. They are separate from the app and never open your garage.

## Running on Mac

Use Xcode with Swift 6.4 and XcodeGen. Run from the repository root.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test
./build-local.sh
open .build/local/Build/Products/Release/CheckInMac.app
```

Run `scripts/package.sh preview` for a ZIP and SHA-256 file under `.build/releases`. The local script builds for Apple silicon and ad hoc signs the sandboxed app with file access for user-selected files and opt-in outbound network access for Check-in Pro server sync (`PRO_ENABLED`, via DADG ID or Telegram) and Trips Apple Maps search. It omits Associated Domains, CloudKit and widgets. Use this build for local use or opt-in server sync. Native DADG ID sign-in via `ASWebAuthenticationSession` (`webcredentials:drivein.dadg.ru`), iCloud sync and widgets are enabled in the provisioned `CheckIn.xcodeproj` builds. Running the SwiftPM executable directly uses a different, unsandboxed Application Support directory. For a temporary, synthetic UI check run `swift run CheckIn --visual-check` and optionally append `--light`. The debug command writes `.build/garage.png` and quits.

## Mac garage

The Mac window opens a fuel inspector beside the selected car. Click the inspector title to change entry type, add notes or manage an existing record. Click the car name to switch vehicles or import a CSV file. The camera opens the car editor. The subtitle is optional. Settings contains system, light and dark appearance choices.

Use Command-F for journal search, Command-N for a new expense, Shift-Command-N for a car and Command-Return to save. Closing the inspector reveals quick actions. Partial fills count toward consumption only after a full-to-full interval.

For an isolated UI smoke test, run `swift run CheckIn --visual-check --save-check` and `swift run CheckIn --visual-check --edit-check`. Both use a temporary garage. The visual check also accepts `--light`, `--compact`, `--empty`, `--journal`, `--analytics` or `--service`. Use `--commands` to exercise Command-K or `--showroom` to load the USDZ with RealityKit, exercise each environment and check the door hinges. The window bitmap used by the smoke test omits the Metal layer. Use `--photo` to run the bundled studio car through foreground segmentation. The packaged Mac target includes the Russian localization for shared views.

## Quick capture and ownership

- Open a menu bar draft, use a Shortcuts action or choose text capture in a new entry. For example, enter “Вчера заправился на 3500, 95-й, пробег 124500”. Capture never saves without review. Repeating a fill clears the previous mileage and attachment.
- A photo dropped on the car opens its editor. Dropping a receipt on the inspector runs local Vision recognition. On iPhone, scan one page per entry. Once the entry is saved, its attachment travels with that entry when private sync is enabled.
- The car editor processes at most 30 MiB, re-encodes the image without source metadata and offers a foreground cutout when available. Choose the frame before positioning the headlights. Only the selected version is saved.
- Undo and redo apply to local garage changes. Remote updates that change the snapshot clear the app's undo actions. Service reminders use the earlier available calendar or estimated mileage deadline. Notifications are opt-in and use generic text.
- Recorded monthly averages use months containing expenses. Forecasts require three consecutive completed months with expenses. Mileage predictions depend on recent odometer observations. Trip cost uses litres per 100 km and price per litre. Depreciation assumptions stay in local preferences. Inspect the recap before sharing it.

## Garage tools

Open the grid button or press Command-K on Mac. On mobile, use the grid menu in the toolbar. Choose a favorite and adjust overview sections in the layout tool.

- The passport combines the journal with manually added ownership, parts, tires, documents, warranties and dated events. Review the sale PDF before sharing. Name, VIN and history require opt-in.
- Finance includes period selection, a monthly budget, replacement scenarios and upcoming maintenance costs. The assistant answers four question families using local calculations. For unrecognized wording it can use Foundation Models on a supported device and language. No remote model is used.
- The 3D studio is a separate demonstrator with an original coupe. Drag to orbit and change the paint, wheels, lights, doors or environment. To regenerate the mesh, set `COUPE_USDZ` to the absolute path of `Sources/CheckIn/Media/Coupe.usdz` and run Blender 4.5 with `--background --python scripts/build_coupe.py`.
- Use the iPhone button in a new Mac journal entry to import a receipt with Continuity Camera. Only the first page of a scan is processed. Check the recognized fields before saving.
- Start or stop a trip in Trips. Link a place to a fuel or service entry to see its pin. Map search uses Apple Maps and can require network access. Trip state and map links stay on this installation. iPhone Live Activities display time and optionally spending. App lock disables spending on the Lock Screen.
- Provision the companion identifier `tech.dadg.CheckIn.watchkitapp` for watchOS 11+. Watch drafts stay queued until acknowledged by the paired phone. Review and assign each draft to a car inside the unlocked app.
- Spotlight is off by default. Opting in exposes categories, document and warranty titles and dates to system search. Avoid private identifiers in these fields. Locking the garage disables indexing and requests removal of the index.

## Vehicle card

The Wallet tool exports the vehicle name, UUID and odometer as JSON. To make a pass, provide a Pass Type ID certificate for `pass.tech.dadg.CheckIn`, its key, the issuing WWDR certificate (all PEM) and the issuing team ID. Set `PASS_CERT`, `PASS_KEY`, `WWDR_CERT` and `DEVELOPMENT_TEAM` outside the repository. Run `scripts/sign-pass.sh /path/to/Check-in-card.json /path/to/new.pkpass` on a Mac with Python 3 and OpenSSL. Transfer the signed result privately and open it in the Wallet tool for the same car on iPhone. A card is a snapshot. The issuer key is never embedded in the app.

## Data and recovery

- GarageCore uses a Core Data SQLite store in the app container under Application Support/tech.dadg.CheckIn. All reports use local records. On iOS the directory is excluded from automatic device backups.
- App lock gates the UI using device authentication. It does not separately encrypt the SQLite file. Use device-level storage protection.
- In Storage and backups, prepare an encrypted backup, save the newly generated recovery key separately, and export the file. Restore into an empty garage with sync off. The archive includes photos and receipts. The 512 MiB limit applies to the encoded archive. Keep a separate backup before changing builds or accounts. Sync propagates deletions.
- The CSV importer accepts the web expense export and Russian example. It previews counts and up to eight rows before saving. Matching uses day, amount, category, notes, volume, mileage and fill flags. Repeated rows are matched by count. Month-only dates become the first day. Linked records, receipt files and itemized details are outside the CSV import. Units are RUB, km and litres.
- Cost per km divides recorded spending by the span of logged odometer readings. Consumption uses full-to-full intervals with intermediate partial fills. A missed fill resets measurement. Service reminders use the most recent service in each category.

Optional automatic backups run daily while the garage is open. Up to seven encrypted copies are retained for 30 days within a 1 GiB budget. Each key stays in the device Keychain. Keep a separate export and key for disaster recovery. The on-device history stores change counts. Trash retains deleted journal entries for up to 30 days within 64 MiB and restores into the original car with iCloud off. The archive covers cars, passports, entries and Pro bindings. It excludes trip place links, local planning preferences, trash and Keychain credentials.

## Private iCloud sync

Run `xcodegen generate`, then open CheckIn.xcodeproj. Use the CheckInMac or CheckInMobile scheme, set a team, and provision the app identifier tech.dadg.CheckIn with private CloudKit container iCloud.tech.dadg.CheckIn and push notifications. Provision the app and Overview extension for App Group `group.tech.dadg.CheckIn`. Register the extension identifier `tech.dadg.CheckIn.Overview` and include this App Group in both the host and extension profiles. Opt in to showing the selected car's widget summary in Settings. Only an overview with a small image is shared, without receipts or journal notes. The mobile target also declares background remote notifications. Use developer-signed builds on both devices with the same account and CloudKit environment.

Sync is opt-in from Storage and backups. The app checks the account before consent and verifies it again before persisting the binding. Each store remains tied to that account across opt-out. Changing accounts pauses sync. Local writes remain available offline. The sync engine stores its cursor and unsent changes in SQLite. Concurrent versions are held for review in Storage and backups.

Before distribution, exercise development sync and deploy the GarageItem record type to production with fields payload (Asset), revision (String), position (Int64) and deleted (Int64). Check that new cars, attached receipts, offline changes and deletions propagate. Edit the same record offline on both devices and check the version picker. Switch accounts and verify that no uploads start. Test disabling sync and relaunching with no network.

## Distribution

`client.yml` defines the applications. `local.yml` generates a separate project for the ad hoc Mac build. `project.yml` embeds the widgets in both full builds. After replacing the opaque 1024 × 1024 iOS icon at `Resources/Brand.xcassets/AppIcon.appiconset/mobile.png`, run `swift scripts/icons.swift` to regenerate the macOS and watchOS icons.

Use the following commands with a configured Apple team and local signing profiles. Set `DEVELOPMENT_TEAM` in the environment. For direct Mac distribution, also set `NOTARY_PROFILE` to a notarytool Keychain profile name. Keep credentials outside this repository.

- `scripts/package.sh store-ios` and `scripts/package.sh store-mac` export archives for App Store Connect. Upload and review are separate. Store installations use the user's system update settings.
- `scripts/package.sh developer-id` exports a signed Mac app, submits it to Apple for notarization, staples the ticket and verifies the extracted archive. Run it only when ready to submit. Direct downloads require manual updates.
- Before publishing, test an upgrade with a disposable garage, OCR, Siri invocation with the app locked, widget opt-out, notification delivery, receipt transfer, conflicting offline changes and account switching on two signed devices. Confirm production CloudKit access and verify the final ZIP on a clean Mac.

## Check-in Pro and family

Both the Mac preview (`PRO_ENABLED`) and the full Xcode targets (`CLOUD_ENABLED PRO_ENABLED`) include an opt-in client for the Check-in server (`drivein.dadg.ru`). The Mac preview omits CloudKit, widgets and Associated Domains. No migration runs on launch. Private iCloud and Pro bindings are mutually exclusive. Turning off iCloud keeps local copies. Review all rows before connecting a shared car.

Open Pro, sign in via **DADG ID** (`/api/v1/auth/dadg/login`, once enabled on the server; the preview's embedded `WKWebView` supports email OTP, password and Telegram, not passkeys) or **Telegram** (`/api/v1/auth/telegram/login`), and choose an existing server car or explicitly create one by name. The app uses the existing account membership and family permissions. The preview reads available years of expense, service and manual odometer history, excluding generated duplicate readings and linked payments. Confirm the preview to upload selected new records and import new or safely changed records. The server enforces authorization. Conflicts, possible duplicates, local edits to previously uploaded records, unsupported items, attachments and deletions are left for manual reconciliation. A shared car's journal may include notes from family members. Disconnecting a session keeps local data and its binding. Removing bindings in storage settings requires explicit confirmation and resets matching history.

Before distributing the full build, verify Telegram login, subscription status, invite redemption, network interruption during upload, lock behavior, private CloudKit sync and conflict handling using disposable accounts. Test Continuity Camera, Spotlight removal, Watch delivery, Live Activities, Wallet and on-device language support on provisioned hardware.

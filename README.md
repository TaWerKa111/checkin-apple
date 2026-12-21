# Check-in for Apple devices

Native garage for macOS 15+ and iOS/iPadOS 18+. The app opens an empty local garage without an account. Add a car, then use its overview, journal and analytics. The studio car and brand image come from the Check-in web client. Replace the illustration with a local photo in Edit car.

## First preview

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

The local script builds for Apple silicon and ad hoc signs the sandboxed app with file access for user-selected files. It omits networking and CloudKit. Use this build for local use. Running the SwiftPM executable directly uses a different, unsandboxed Application Support directory. For a temporary, synthetic UI check run `swift run CheckIn --visual-check` and optionally append `--light`. The debug command writes `.build/garage.png` and quits.

## Mac garage

The Mac window opens a fuel inspector beside the selected car. Click the inspector title to change entry type, add notes or manage an existing record. Click the car name to switch vehicles or import a CSV file. The camera opens the car editor. The subtitle is optional. Settings contains system, light and dark appearance choices.

Use Command-F for journal search, Command-N for a new expense, Shift-Command-N for a car and Command-Return to save. Closing the inspector reveals quick actions. Partial fills count toward consumption only after a full-to-full interval.

For an isolated UI smoke test, run `swift run CheckIn --visual-check --save-check` and `swift run CheckIn --visual-check --edit-check`. Both use a temporary garage. The visual check also accepts `--light`, `--compact`, `--empty`, `--journal`, `--analytics` or `--service`. The packaged Mac target includes the Russian localization for shared views.

## Data and recovery

- GarageCore uses a Core Data SQLite store in the app container under Application Support/tech.dadg.CheckIn. All reports use local records. On iOS the directory is excluded from automatic device backups.
- App lock gates the UI using device authentication. It does not separately encrypt the SQLite file. Use device-level storage protection.
- In Storage and backups, prepare an encrypted backup, save the newly generated recovery key separately, and export the file. Restore into an empty garage with sync off. The archive includes photos and receipts. The 512 MiB limit applies to the encoded archive. Keep a separate backup before changing builds or accounts. Sync propagates deletions.
- The CSV importer accepts the web expense export and Russian example. It previews counts and up to eight rows before saving. Matching uses day, amount, category, notes, volume, mileage and fill flags. Repeated rows are matched by count. Month-only dates become the first day. Linked records, receipt files and itemized details are outside the CSV import. Units are RUB, km and litres.
- Cost per km divides recorded spending by the span of logged odometer readings. Consumption uses full-to-full intervals with intermediate partial fills. A missed fill resets measurement. Service reminders use the most recent service in each category.

## Private iCloud sync

Run `xcodegen generate`, then open CheckIn.xcodeproj. Use the CheckInMac or CheckInMobile scheme, set a team, and provision the app identifier tech.dadg.CheckIn with private CloudKit container iCloud.tech.dadg.CheckIn and push notifications. The mobile target also declares background remote notifications. Use developer-signed builds on both devices with the same account and CloudKit environment.

Sync is opt-in from Storage and backups. The app checks the account before consent and verifies it again before persisting the binding. Each store remains tied to that account across opt-out. Changing accounts pauses sync. Local writes remain available offline. The sync engine stores its cursor and unsent changes in SQLite. Concurrent versions are held for review in Storage and backups.

Before distribution, exercise development sync and deploy the GarageItem record type to production with fields payload (Asset), revision (String), position (Int64) and deleted (Int64). Check that new cars, attached receipts, offline changes and deletions propagate. Edit the same record offline on both devices and check the version picker. Switch accounts and verify that no uploads start. Test disabling sync and relaunching with no network.

## Server boundary

This repository contains the Apple app and shared Swift code. The separate car repository owns the Go server. There is no Check-in login, subscription billing, server archive, or cross-platform sync in this release. A future paid provider must use explicit enrollment and a verified migration before switching a garage away from iCloud. Local reports and local access stay available without a subscription.

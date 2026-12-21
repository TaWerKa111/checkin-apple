# Check-in 0.1.0 preview 1

A native, offline garage for Apple silicon Macs running macOS 15 or newer.

- Track fuel, mileage, expenses and service in a light or dark garage.
- Search the journal and calculate running costs and fuel economy locally.
- Attach receipts, read text on device, import Check-in CSV files and make encrypted backups.
- Use Command-Return to save a record and Command-F to search.

## Before testing

The ZIP contains a sandboxed, ad hoc signed Mac app. It has no Developer ID signature or Apple notarization. If macOS blocks the download, follow the source build instructions in the README. Verify the archive against its SHA-256 file before use.

The app starts empty on a new device. Back up any existing garage and keep the recovery key separately before testing. This package has no iCloud sync or server connection. The Apple mobile target and private CloudKit integration are available in source for developer provisioning and testing.

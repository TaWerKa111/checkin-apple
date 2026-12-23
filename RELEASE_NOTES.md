# Check-in 2.0 preview 1

This preview runs on Apple silicon Macs with macOS 15 or newer. The ad hoc ZIP is sandboxed and keeps your garage local. It has no networking entitlement, Associated Domains, CloudKit, widget extension, automatic updater, Developer ID signature or Apple notarization. macOS may prevent a downloaded copy from opening. The source build instructions are in the README.

## Before opening an existing garage

Use the previous app to make an encrypted backup and save its recovery key separately. The preview opens the existing local store on the same Mac.

## What's new in 2.0 preview 1

- **DADG ID sign-in (`dadg-id-swift`, provisioned builds):** Optional OIDC + PKCE sign-in via system browser (`ASWebAuthenticationSession`) in **Storage and backups**, with optional passkey-only mode (`urn:dadg:acr:passkey-uv`) and local Keychain storage. Requires a provisioned build with `webcredentials:drivein.dadg.ru` and a matching Apple App Site Association on `drivein.dadg.ru`.
- **DADG Loose Ink identity:** Updated app icons, studio palette, and shared control colors (`dadg-brand`).
- **Local recovery & backups:** Automatic daily encrypted backups (up to 7 copies / 30 days / 1 GiB) with Keychain keys, plus a 30-day Trash for deleted journal entries.
- **Garage tools (`⌘K`):** Vehicle passport with opt-in sale PDF export, finance & budget planner with an on-device assistant, 3D RealityKit coupe showroom, Continuity Camera receipt import, Trips (with user-initiated Apple Maps search), opt-in Spotlight indexing, and Apple Wallet vehicle card export.
- **Check-in Pro & family (provisioned builds):** Opt-in sync with Check-in Pro servers (mutually exclusive with private iCloud sync).

## Provisioned builds

The full Xcode targets (`CheckIn.xcodeproj`) include the iPhone/iPad app, watchOS companion drafts, widgets, DADG ID sign-in (`webcredentials:drivein.dadg.ru`), private iCloud sync, and Check-in Pro sync. Provisioning, Developer ID notarization, Apple App Site Association, production CloudKit deployment, and real-device checks are required before public distribution.

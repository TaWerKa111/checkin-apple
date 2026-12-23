# Check-in 2.0 preview 2

This preview runs on Apple silicon Macs with macOS 15 or newer. The ad hoc ZIP is sandboxed and keeps your garage local by default, with opt-in Check-in Pro server sync (`drivein.dadg.ru` via DADG ID or Telegram). It has no Associated Domains, CloudKit, widget extension, automatic updater, Developer ID signature or Apple notarization. macOS may prevent a downloaded copy from opening. The source build instructions are in the README.

## Before opening an existing garage

Use the previous app to make an encrypted backup and save its recovery key separately. The preview opens the existing local store on the same Mac.

## What's new in 2.0 preview 2

- **Check-in Pro server sync in macOS preview (`PRO_ENABLED`):** Decoupled Check-in Pro from CloudKit so macOS preview builds can connect to `drivein.dadg.ru` via **DADG ID** (`/api/v1/auth/dadg/login`, once deployed on the server; embedded `WKWebView` supports email OTP, password, and Telegram — passkeys require Associated Domains in provisioned builds) or **Telegram**, open the Pro subscription/support link, check access, and preview/apply cross-device server sync.
- **DADG ID sign-in (`dadg-id-swift`):** Supported via web login in Check-in Pro (`/api/v1/auth/dadg/login`) and via native `ASWebAuthenticationSession` (`webcredentials:drivein.dadg.ru`) in provisioned Xcode builds.
- **DADG Loose Ink identity:** Updated app icons, studio palette, and shared control colors (`dadg-brand`).
- **Local recovery & backups:** Automatic daily encrypted backups (up to 7 copies / 30 days / 1 GiB) with Keychain keys, plus a 30-day Trash for deleted journal entries.
- **Garage tools (`⌘K`):** Vehicle passport with opt-in sale PDF export, finance & budget planner with an on-device assistant, 3D RealityKit coupe showroom, Continuity Camera receipt import, Trips (with user-initiated Apple Maps search), opt-in Spotlight indexing, Apple Wallet vehicle card export, and Check-in Pro & family sync.

## Provisioned builds

The full Xcode targets (`CheckIn.xcodeproj`) additionally include the iPhone/iPad app, watchOS companion drafts, widgets, native DADG ID Associated Domains (`webcredentials:drivein.dadg.ru`), and private iCloud sync. Provisioning, Developer ID notarization, Apple App Site Association, production CloudKit deployment, and real-device checks are required before public distribution.

# Check-in for Apple

Native personal garage for **macOS 15+**, **iOS/iPadOS 18+**, and **watchOS 11+**. Track fuel, service, ownership costs, and vehicle history locally with zero account required — or opt in to private iCloud sync or [Check-in](https://github.com/dadg-tech/checkin) Pro server sync.

[Website](https://drivein.dadg.ru/) · [Live demo](https://drivein.dadg.ru/demo) · [Mac installation](https://drivein.dadg.ru/install/mac) · [Documentation](https://drivein.dadg.ru/docs)

## Features

- **Fast capture** — Fuel inspector on Mac (`⌘N`, `⌘F`, `⌘K`), menu bar drafts, Shortcuts/Siri, natural-language entry parsing, local Vision receipt OCR, and Continuity Camera scanning.
- **Multi-currency & regional units** — 19 ledger currencies per car with foreign-purchase FX conversion, plus km/mi, L/US gal/UK gal, and L/100 km / km/L / mpg preferences.
- **Analytics, health & calculators** — Full-to-full consumption, cost per km, monthly budgets, 3-month forecasts, replacement & repair-vs-sell scenarios, vehicle health score (0–100), oil engine hours, Russian transport tax, year-in-review cards, and an on-device finance assistant (with optional Foundation Models).
- **Maintenance, passport & VIN** — Calendar and mileage service reminders, vehicle passport (ownership, parts, tires, documents, warranties) with opt-in sale PDF export, local VIN/BMW decoder, and Russian STS text parser.
- **Trips, parking & Apple tools** — Trips with Apple Maps place links and iPhone Live Activities, parking tracker with Moscow/SPb/Kazan SMS helpers, trip expense splitter, Apple Watch quick drafts, Home/Lock Screen widgets, opt-in Spotlight indexing, Apple Wallet `.pkpass` export, foreground car cutout, and a 3D RealityKit coupe showroom.
- **Imports & local recovery** — Core Data SQLite store, App Lock, encrypted manual and daily automatic backups, 30-day Trash, Check-in CSV, Excel (`.xlsx`), Fuelio, LubeLogger, bank statements, and SHA-256 Owner Journal JSON transfer.
- **Opt-in sync & sharing** — Choose private **iCloud (CloudKit)** sync or **Check-in Pro / self-hosted server** (`drivein.dadg.ru` or custom HTTPS URL via DADG ID or Telegram) with family access, opt-in deletion & receipt sync, public buyer/mechanic share links, and personal iCal feeds.

## Installation

### 1. Download macOS Preview (Apple Silicon)

Grab the latest `Check-in-*-preview-macOS.zip` from [GitHub Releases](https://github.com/dadg-tech/checkin-apple/releases):

```sh
shasum -a 256 --check Check-in-*-preview-macOS.zip.sha256
unzip Check-in-*-preview-macOS.zip
```

Move `CheckInMac.app` to `/Applications`. Preview builds are ad-hoc signed and not notarized — if macOS blocks launch, remove the quarantine attribute or right-click → **Open**:

```sh
xattr -dr com.apple.quarantine /Applications/CheckInMac.app
```

> The preview build runs locally and includes opt-in Check-in Pro sync (`PRO_ENABLED`) and Trips map search. iCloud sync, widgets, and Associated Domains require a provisioned Xcode build.

### 2. Build from source (macOS)

Requires **Xcode** (Swift 6.3+) and **XcodeGen** (`brew install xcodegen`).

```sh
git clone https://github.com/dadg-tech/checkin-apple.git
cd checkin-apple
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
./build-local.sh
open .build/local/Build/Products/Release/CheckInMac.app
```

### 3. Full Xcode build (macOS, iOS, iPadOS, watchOS)

For private iCloud sync (`iCloud.tech.dadg.CheckIn`), widgets (`group.tech.dadg.CheckIn`), Apple Watch (`tech.dadg.CheckIn.watchkitapp`), Live Activities, and native DADG ID sign-in (`webcredentials:drivein.dadg.ru`):

```sh
xcodegen generate
open CheckIn.xcodeproj
```

Select the `CheckInMac` or `CheckInMobile` scheme, configure your Apple Development Team and signing profiles, and run.

### 4. Packaging & distribution

```sh
scripts/package.sh preview       # Ad-hoc Apple silicon ZIP + SHA-256 in .build/releases/
scripts/package.sh developer-id  # Signed & notarized Mac ZIP (requires DEVELOPMENT_TEAM, NOTARY_PROFILE)
scripts/package.sh store-mac     # Mac App Store archive (requires DEVELOPMENT_TEAM)
scripts/package.sh store-ios     # iOS App Store archive (requires DEVELOPMENT_TEAM)
```

## Development

```sh
swift test                                        # Run GarageCore & app tests
swift run CheckIn --visual-check                  # Synthetic UI snapshot -> .build/garage.png
swift scripts/icons.swift                         # Regenerate iOS/macOS/watchOS icons from Sources/CheckIn/Media/CheckIn.png
```

- **Visual smoke flags:** `--light`, `--compact`, `--empty`, `--journal`, `--analytics`, `--service`, `--commands`, `--showroom`, `--photo`, `--save-check`, `--edit-check`.
- **Wallet pass signing:** export the vehicle JSON from the Wallet tool, set `PASS_CERT`, `PASS_KEY`, `WWDR_CERT`, and `DEVELOPMENT_TEAM`, and run `scripts/sign-pass.sh card.json card.pkpass`.
- **3D coupe mesh:** set `COUPE_USDZ` to `Sources/CheckIn/Media/Coupe.usdz` and run Blender 4.5 with `--background --python scripts/build_coupe.py`.
- **Design studies:** synthetic mockups live in [Design/Mockups/](Design/Mockups/) and never touch your garage.

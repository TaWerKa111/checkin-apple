<p align="center">
  <img src="Sources/CheckIn/Media/CheckIn.png" width="88" height="88" alt="Check-in" />
</p>

<h1 align="center">Check-in for Apple</h1>

<p align="center">
  <a href="README.md">Русский</a> · <strong>English</strong>
</p>

<p align="center">
  Native local-first garage for <strong>macOS</strong>, <strong>iOS</strong>, and <strong>watchOS</strong>.
</p>

<p align="center">
  <a href="https://github.com/dadg-tech/checkin-apple/releases/latest"><img src="https://img.shields.io/github/v/release/dadg-tech/checkin-apple?include_prereleases&label=Download&color=007AFF&style=for-the-badge" alt="Download" /></a>
  <a href="https://drivein.dadg.ru/demo"><img src="https://img.shields.io/badge/Live_Demo-drivein.dadg.ru-111827?style=for-the-badge" alt="Live Demo" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-AGPLv3-blue?style=for-the-badge" alt="AGPLv3" /></a>
  <a href="https://github.com/dadg-tech/checkin-apple/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/dadg-tech/checkin-apple/ci.yml?branch=dev&style=for-the-badge" alt="CI" /></a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/garage-mac.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/garage-light.png" />
    <img src="docs/screenshots/garage-mac.png" alt="Check-in for macOS" width="860" />
  </picture>
</p>

<p align="center">
  <img src="docs/screenshots/analytics.png" alt="Analytics" width="49%" />
  <img src="docs/screenshots/journal.png" alt="Journal" width="49%" />
</p>

---

| ⛽ Fast Capture | 📊 Analytics | 📘 Passport & Tools | 🔒 Local-first |
| --- | --- | --- | --- |
| Mac inspector `⌘N` / `⌘K` | Full-to-full & cost/km | Vehicle passport + PDF | Local SQLite store |
| Vision receipt OCR | 19 currencies + FX | VIN / BMW + STS parser | Encrypted backups |
| Siri · Watch · NLP | Forecasts & 0–100 health | Oil hours · parking · split | Excel · Fuelio · LubeLogger |

```mermaid
flowchart LR
  In["📥 Excel · Fuelio · LubeLogger · Bank · OCR"] --> App["🚗 Check-in (SQLite · offline)"]
  App --> Out["📄 Sale PDF · Apple Wallet · 3D"]
  App -.-> Cloud["☁️ iCloud (opt-in)"]
  App -.-> Pro["🌐 Check-in Pro / self-hosted"]
```

## Install (macOS Apple Silicon)

```sh
brew tap dadg-tech/tap
brew install --cask checkin
```

> Or grab the ZIP from [Releases](https://github.com/dadg-tech/checkin-apple/releases). If Gatekeeper blocks the ad-hoc build: `xattr -dr com.apple.quarantine /Applications/CheckInMac.app`.

<details>
<summary><strong>Build from source, Xcode (iOS / watchOS / iCloud) &amp; packaging</strong></summary>

```sh
./build-local.sh                                # Local macOS build (Xcode + xcodegen)
xcodegen generate && open CheckIn.xcodeproj     # Full project (macOS, iOS, watchOS, iCloud, widgets)
CHECKIN_CORE_ONLY=1 swift test -c release       # GarageCore tests
scripts/package.sh preview                      # preview | developer-id | store-mac | store-ios
```

</details>

---

<p align="center">
  <a href="https://drivein.dadg.ru/">Website</a> ·
  <a href="https://drivein.dadg.ru/docs">Docs</a> ·
  <a href="CONTRIBUTING.md">Contributing</a> ·
  <a href="SECURITY.md">Security</a> ·
  <a href="CODE_OF_CONDUCT.md">Code of Conduct</a> ·
  <a href="THIRD_PARTY_NOTICES.md">Notices</a>
</p>

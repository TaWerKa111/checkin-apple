<p align="center">
  <img src="Sources/CheckIn/Media/CheckIn.png" width="88" height="88" alt="Чек-ин" />
</p>

<h1 align="center">Чек-ин для Apple</h1>

<p align="center">
  <strong>Русский</strong> · <a href="README.en.md">English</a>
</p>

<p align="center">
  Нативный local-first гараж для <strong>macOS</strong>, <strong>iOS</strong> и <strong>watchOS</strong>.
</p>

<p align="center">
  <a href="https://github.com/dadg-tech/checkin-apple/releases/latest"><img src="https://img.shields.io/github/v/release/dadg-tech/checkin-apple?include_prereleases&label=Download&color=007AFF&style=for-the-badge" alt="Скачать" /></a>
  <a href="https://drivein.dadg.ru/demo"><img src="https://img.shields.io/badge/Live_Demo-drivein.dadg.ru-111827?style=for-the-badge" alt="Веб-демо" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-AGPLv3-blue?style=for-the-badge" alt="AGPLv3" /></a>
  <a href="https://github.com/dadg-tech/checkin-apple/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/dadg-tech/checkin-apple/ci.yml?branch=dev&style=for-the-badge" alt="CI" /></a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/garage-mac.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/garage-light.png" />
    <img src="docs/screenshots/garage-mac.png" alt="Чек-ин для macOS" width="860" />
  </picture>
</p>

<p align="center">
  <img src="docs/screenshots/analytics.png" alt="Аналитика" width="49%" />
  <img src="docs/screenshots/journal.png" alt="Журнал" width="49%" />
</p>

---

| ⛽ Быстрый ввод | 📊 Аналитика | 📘 Паспорт и авто | 🔒 Local-first |
| --- | --- | --- | --- |
| Инспектор `⌘N` / `⌘K` | Расход и цена км/мили | Паспорт + PDF для продажи | Локальный SQLite |
| Vision OCR чеков | 19 валют + FX | VIN / BMW + разбор СТС | Шифрованные бэкапы |
| Siri · Watch · текст | Прогноз и здоровье 0–100 | Налог РФ · моточасы · парковка | Импорт Excel · Fuelio · банки |

```mermaid
flowchart LR
  In["📥 Excel · Fuelio · LubeLogger · Банки · OCR"] --> App["🚗 Чек-ин (SQLite · офлайн)"]
  App --> Out["📄 PDF-паспорт · Apple Wallet · 3D"]
  App -.-> Cloud["☁️ iCloud (опционально)"]
  App -.-> Pro["🌐 Check-in Pro / свой сервер"]
```

## Установка (macOS Apple Silicon)

```sh
brew tap dadg-tech/tap
brew install --cask checkin
```

> Или скачайте ZIP из [Releases](https://github.com/dadg-tech/checkin-apple/releases). Если Gatekeeper заблокирует ad-hoc сборку: `xattr -dr com.apple.quarantine /Applications/CheckInMac.app`.

<details>
<summary><strong>Сборка из исходников, Xcode (iOS / watchOS / iCloud) и упаковка</strong></summary>

```sh
./build-local.sh                                # Локальная сборка macOS (Xcode + xcodegen)
xcodegen generate && open CheckIn.xcodeproj     # Полный проект (macOS, iOS, watchOS, iCloud, виджеты)
CHECKIN_CORE_ONLY=1 swift test -c release       # Тесты GarageCore
scripts/package.sh preview                      # preview | developer-id | store-mac | store-ios
```

</details>

---

<p align="center">
  <a href="https://drivein.dadg.ru/">Сайт</a> ·
  <a href="https://drivein.dadg.ru/docs">Документация</a> ·
  <a href="CONTRIBUTING.md">Участие</a> ·
  <a href="SECURITY.md">Безопасность</a> ·
  <a href="CODE_OF_CONDUCT.md">Кодекс поведения</a> ·
  <a href="THIRD_PARTY_NOTICES.md">Лицензии</a>
</p>

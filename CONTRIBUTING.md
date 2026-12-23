# Contributing to Check-in for Apple

Thank you for helping improve Check-in for Apple. Open an issue before starting a large feature so we can align on design and scope. For security vulnerabilities, use the [private security channel](SECURITY.md) instead of public issues.

## Branch workflow

- Branch all new work from `origin/dev` (`feature/*` → `dev` → `main` → release tag `v*`).
- Before opening or merging a pull request into `dev`, rebase onto `origin/dev`:
  ```sh
  git fetch origin && git rebase origin/dev
  git push --force-with-lease
  ```
- Pull requests are merged with **Rebase and merge**.

## Prerequisites

- macOS 15+ on Apple silicon (or Xcode 16+ / Swift 6.3+)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Local verification

Run these checks from the repository root before opening a pull request:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
CHECKIN_CORE_ONLY=1 swift test -c release
./build-local.sh
```

For UI changes, run the isolated visual smoke check (writes `.build/garage.png` against a temporary garage):

```sh
swift run -Xswiftc -O CheckIn --visual-check
```

## Guidelines

- Keep core business logic pure and unit-tested inside `Sources/GarageCore` (`Tests/GarageCoreTests`).
- Preserve backward compatibility for existing Core Data stores, encrypted backups, and `ProJournal` bindings.
- Never commit secrets, Apple signing certificates, provisioning profiles, or personal garage exports.
- By contributing, you agree that your contributions are licensed under the [GNU AGPLv3](LICENSE).

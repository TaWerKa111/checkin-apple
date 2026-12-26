# Security Policy

## Reporting a vulnerability

Report security issues privately through [GitHub Security Advisories](https://github.com/dadg-tech/checkin-apple/security/advisories/new). Please include:

- Affected version or commit SHA
- Impact and reproduction steps
- Any relevant logs with credentials, cookies, recovery keys, and personal vehicle data removed

Do not open public GitHub Issues for undisclosed security vulnerabilities.

## Security model notes

- **Local-first storage:** Garage data stays on-device in a sandboxed Core Data SQLite store. App Lock gates the UI with device authentication; rely on FileVault (macOS) or iOS Data Protection for disk encryption.
- **Encrypted backups:** Manual and automatic backups are encrypted with unique keys; keep manual recovery keys outside the app.
- **Opt-in network features:** Outbound network access is only used when you explicitly connect Check-in Pro / a self-hosted Check-in server or search places in Trips.
- After you connect Pro, the app remembers one HTTPS Check-in session in the local Keychain. Opening Pro checks that session, consent and account identity with the original server before listing vehicles. Provider cookies stay in the temporary sign-in window. Disconnecting clears the saved session before requesting server logout. If the server is unreachable, you can forget the session on this device. A server session may remain valid until it expires or is revoked.
- **Wallet passes:** Apple Wallet signing keys are never embedded in the app; passes are signed externally via `scripts/sign-pass.sh`.

# Changelog

All notable changes to VaultX will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [4.0.0] - 2026-12-22

A rewrite. Version 3 could be opened by patching the app; the details are in
[SECURITY.md](SECURITY.md).

### Security
- The limit of eight tries is enforced by single-use keys in the Android
  keystore. The app no longer counts anything that matters.
- Fingerprint and face unlock release a keystore key. Only strong (class 3)
  biometrics are accepted, and the PIN is no longer stored.
- Argon2id replaces 100,000 rounds of SHA-256, and XChaCha20-Poly1305 replaces
  AES-CBC, which did not notice changed files.
- Photos and videos are encrypted. Version 3 only copied them.
- The clock can no longer be changed to skip a waiting time.
- A leak check that fails says so. Version 3 reported "no leaks".
- A recovery key, so that a forgotten PIN is not the end.

### Added
- New design, light and dark, with a 3D lock that answers to your typing.
- Passphrases as an alternative to a PIN, and a keypad that can be shuffled.
- Encrypted backups of passwords.
- Notes and websites for logins, search, and undo after deleting.
- A checkup for weak, reused and leaked passwords.
- An access log. Photos after wrong tries are now optional and are encrypted
  into it.

### Changed
- The application ID is now `io.github.d0tahmed.vaultx`. Version 4 installs next
  to version 3. Read [docs/UPGRADING.md](docs/UPGRADING.md) before removing it.
- A rooted phone gives a warning. Refusing to open on one is a setting.
- Android 8 is the oldest supported version.

### Removed
- Renaming media albums.

---

## [3.0.0] — 2026-04-10

### Added
- Complete UI overhaul with "Vaulted Horizon" design system
- Security dashboard with real-time vault health analytics
- Password strength distribution charts (fl_chart)
- Encrypted media vault with separate PIN protection
- In-app secure photo & video player (decrypted in RAM only)
- Intruder selfie capture on failed authentication
- Environment integrity check (root detection)
- Biometric authentication support

### Changed
- Migrated encryption key derivation to zero-knowledge PBKDF2 (100K iterations)
- Upgraded cryptographic shredding to trigger after 8 failed attempts
- Improved RAM watchdog — session keys flushed on app lifecycle change

### Security
- AES-256-CBC encryption with runtime-only key derivation
- k-Anonymity breach scanning via Have I Been Pwned API
- 15-second auto-wipe clipboard on password copy

---

## [2.0.0] — 2025

### Added
- Red-Team security architecture
- Poison Pill (cryptographic shredding)
- Honeypot (intruder selfie)
- Hardware-level RAM Watchdog
- Ghost Protocol (UUID file naming + `.nomedia`)

### Changed
- Full architectural rewrite focusing on memory safety

---

## [1.0.0] — 2024

### Added
- Initial release
- Basic password vault with AES encryption
- PIN-based authentication
- Secure storage integration

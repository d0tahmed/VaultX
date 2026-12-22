# Contributing

Bug reports and pull requests are welcome. Security problems go through
[SECURITY.md](SECURITY.md), not a public issue.

## Reporting a bug

Say which phone and Android version you use, which version of VaultX, what you
did, and what happened. Please do not post screenshots of your own vault.

## Making a change

```bash
flutter pub get
dart analyze lib test
flutter test
```

Both have to pass. Keep a pull request to one subject and explain why the change
is needed. For anything larger than a fix, open an issue first.

A few rules follow from what this app is:

- No decision about access may rest on a value that code could simply return.
  If the vault should not open, the key must be missing.
- Cryptography comes from libsodium or the Android keystore. Nothing home-made.
- Never log a secret, not even in a debug build.
- Keep secrets as bytes and overwrite them. A Dart `String` cannot be wiped.
- An error must never look like good news. "Could not check" is not "no leaks".
- No analytics, no crash reporting, and no dependency that is not free software.
- A change to a file format needs a new version number and a test that reads the
  old one.

## Where things are

| | |
| :--- | :--- |
| `lib/crypto` | Keys, the PIN lock, file encryption |
| `lib/services` | The vault on disk, backups, the leak check |
| `lib/state` | When the vault opens and locks |
| `lib/ui` | Screens |
| `android/app/src/main/kotlin` | Keystore, biometrics, media, camera |
| `tool/dial` | The 3D lock, in three.js |
| `tool/icon` | The launcher icon |

By contributing you agree to publish your work under the [MIT licence](LICENSE).

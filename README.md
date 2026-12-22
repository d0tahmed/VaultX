<p align="center">
  <img src="assets/icon.svg" width="96" alt="">
</p>

<h1 align="center">VaultX</h1>

<p align="center">An offline vault for passwords, photos and videos on Android.</p>

VaultX keeps everything on the phone. There is no account and no server, and
nothing is sent anywhere unless you turn on the leak check.

<p align="center">
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/1.png" width="24%" alt="The lock screen with its dial">
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/2.png" width="24%" alt="Saved logins">
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/3.png" width="24%" alt="One login, opened">
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/4.png" width="24%" alt="The password checkup">
</p>

## What it does

- Saves logins with notes and folders, and makes new passwords.
- Encrypts photos and videos. Videos play straight from the encrypted file.
- Finds weak and reused passwords on the phone. If you ask it to, it also looks
  them up in Have I Been Pwned without sending the password.
- Opens with a PIN, a passphrase, or a strong fingerprint or face.
- Gives photos and videos their own PIN if you want one.
- Makes encrypted backups of your passwords. Photos and videos are not included.

## How the lock works

Eight wrong PINs and the PIN is finished. That limit is not a counter in the
app, because a counter can be patched out.

When you set a PIN, VaultX puts eight keys into the Android keystore. Each can
be used once. Every try needs an answer from one of them, and the key is
destroyed as it answers. A changed copy of the app has the same eight keys and
no way to get more.

Fingerprint and face unlock follow the same idea. The keystore holds a key that
it only uses after a match, so there is no yes or no for a patched app to fake.

[SECURITY.md](SECURITY.md) has the details, and says plainly what VaultX cannot
protect you from.

| | |
| :--- | :--- |
| Encryption | XChaCha20-Poly1305 |
| PIN and passphrase | Argon2id, 64 to 512 MB, measured on your phone |
| Library | libsodium, compiled from source with the app |
| Try limit | Single-use keys in the Android keystore |
| Recovery | A random 128-bit key that you write down |

## Install

Needs Android 8 or later. Android 12 or later is better, because older versions
cannot make single-use keys and VaultX has to delete them itself.

If you have VaultX 3, read [docs/UPGRADING.md](docs/UPGRADING.md) first.

## Build

You need Flutter 3.47 or later, and the Android SDK with its NDK.

```bash
git clone https://github.com/d0tahmed/VaultX.git
cd VaultX
flutter test
flutter build apk --release
```

To sign the APK, copy `android/key.properties.example` to
`android/key.properties` and fill it in. Without that file the APK is unsigned.

The 3D lock is a three.js scene in `tool/dial`. Its built page is checked in as
`assets/dial/index.html`. To build it again:

```bash
cd tool/dial
npm ci
npm run build
```

## Permissions

| Permission | Used for |
| :--- | :--- |
| Internet | The leak check. Off until you turn it on. |
| Biometrics | Fingerprint and face unlock. |
| Camera | A photo after wrong PINs. Off until you turn it on. |
| Hide overlays | Stops other apps from drawing over the keypad. |
| Network state, wake lock | Declared by the video player. They reveal nothing. |

## Licence

VaultX is under the [MIT licence](LICENSE). The typefaces are
[Archivo](assets/licenses/Archivo.txt) and
[B612 Mono](assets/licenses/B612Mono.txt), both under the SIL Open Font License.
three.js is under the MIT licence and libsodium under the ISC licence.

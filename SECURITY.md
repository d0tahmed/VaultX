# Security

## Reporting a problem

Please report it privately through
[GitHub's advisory form](https://github.com/d0tahmed/VaultX/security/advisories/new)
and not in a public issue. Say which version and phone you used and how to
repeat it. An attack that needs root is still worth reporting if this page says
VaultX should withstand it.

## What was wrong in version 3

Version 3 could be broken with a decompiler, and was:

- The app asked Android whether the fingerprint or face matched and got back
  yes or no. Patching that one answer opened the vault, because the PIN itself
  was stored for this purpose.
- Wrong tries were counted by the app, and the lockout used the phone's clock.
  A patched app does not count, and a clock can be changed.
- The PIN was stretched with 100,000 rounds of SHA-256. A copied vault file with
  a 6-digit PIN falls to one graphics card in under a minute.
- Photos and videos were copied into the app's folder without encryption.
- A leak check that failed was shown as "no leaks".

Obfuscating the code would only have hidden this. In version 4 none of these
decisions are made by code that can be patched: without the right input, the key
does not exist.

## Keys

A random 256-bit master key encrypts everything, through a separate subkey for
each purpose. It is stored only in wrapped form, and there are three ways to
unwrap it.

### PIN or passphrase

```
stretched = Argon2id(secret, salt)
answer    = HMAC-SHA256(K, id, salt, cost, stretched)     inside the keystore
master    = open(sealed copy, answer)
```

There are eight keys `K` in the Android keystore and eight sealed copies of the
master key, one for each. The keystore destroys a key as it answers. A right PIN
replaces the used keys with new ones. After eight wrong ones no key is left to
ask.

The vault files alone are useless for guessing. Even the right PIN cannot be
confirmed without an answer from this phone's keystore.

What enforces the limit depends on the phone. VaultX tests this and shows it in
Settings:

| Phone | Who destroys the key | What it takes to get more tries |
| :--- | :--- | :--- |
| Android 12 or later, with single-use keys in hardware | The security chip | Breaking the chip |
| Android 12 or later, without | Android's keystore service | Root, and restoring the keystore's own files |
| Android 8 to 11 | VaultX | A changed VaultX running on the phone as VaultX, which takes root or an exploit |

If your phone is in the last two rows and you worry about someone with those
abilities, use a passphrase. Argon2id then protects you even without a limit.

### Fingerprint or face

The keystore holds an AES key that needs a match for every single use, and only
a strong (class 3) one counts. Without a match there is nothing to decrypt with.
The key is lost when a new fingerprint or face is added to the phone, and the PIN
is asked for once a week. The PIN is never stored.

### Recovery key

A random 128-bit key, shown once, to write on paper. The master key is sealed to
its public half (X25519). It cannot be guessed, so it has no try limit. Whoever
finds the paper and has the phone can open the vault.

## Files

- Everything is encrypted with XChaCha20-Poly1305, so changed files are refused
  and not misread.
- The cost settings are part of what is authenticated. Lowering them in the file
  makes it unreadable, not cheaper to guess.
- Photos and videos are encrypted in chunks with one key per file. Chunks that
  are swapped, dropped or cut off are noticed. Videos are decrypted in memory
  while they play, and no readable copy is written.
- Each password is encrypted again inside the vault and only decrypted when you
  look at it, copy it or back it up.
- A media PIN has its own eight keys. Without it, the open vault cannot decrypt
  photos and videos.
- Backups contain passwords only, under a passphrase and Argon2id. They have to
  open on another phone, so no keystore protects them. VaultX refuses weak
  passphrases for this reason.

## While the vault is open

- It locks when the screen turns off, after three minutes without a touch, and
  after you leave the app. How long after is up to you.
- Screenshots, screen recording and the preview in the recent apps are blocked.
- From Android 12, other apps cannot draw over VaultX.
- A copied password is marked as sensitive and cleared after 30 seconds. VaultX
  cannot clear it if Android has closed the app by then.
- The 3D lock runs in a WebView without network, storage or file access. It is
  told that a key was pressed, never which one.

## What VaultX cannot do

- **Protect an open vault on a compromised phone.** Malware with root can read
  the memory of any app, and a changed VaultX can record your PIN as you type
  it. Install it from a source you trust.
- **Wipe memory for certain.** Keys are held in locked memory that is
  overwritten after use. Text you see on the screen passes through Dart and
  Android, which make copies that VaultX cannot reach.
- **Erase flash storage for certain.** Phones may keep old blocks. Erasing the
  vault destroys its keys, and that is what makes the rest unreadable.
- **Detect root reliably.** VaultX looks for the common signs and warns you, but
  this can be fooled. Nothing depends on it.
- **Help if you lose everything.** Without the PIN, the fingerprint and the
  recovery key, nobody can open the vault.

## Leak check

Off until you turn it on. VaultX sends the first five characters of the
password's SHA-1 hash to `api.pwnedpasswords.com` and compares the answers on the
phone. The service sees your IP address and those five characters. VaultX has no
other network code; this part is in `lib/services/leak_check.dart`.

## State of review

There has been no independent audit. The cryptography comes from libsodium and
the Android keystore; how VaultX combines them has automated tests in
`test/crypto` but has not been reviewed by a third party.

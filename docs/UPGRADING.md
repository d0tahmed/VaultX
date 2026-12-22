# Moving from VaultX 3

VaultX 4 has a new application ID, `io.github.d0tahmed.vaultx`. Version 3 was
`com.example.vaultx`, a placeholder that app stores do not accept. Android
treats the two as different apps, so version 4 installs next to version 3 and
cannot see its data.

**Do not uninstall version 3 until your passwords are in version 4.**
Uninstalling deletes the old vault.

## If you build VaultX yourself

Version 4 can read a version 3 vault, but only as an update of the same app.
That takes a build with the old ID, signed with the same key as your version 3.
Add this line to `android/gradle.properties`, then build as usual:

```
vaultx.applicationId=com.example.vaultx
```

1. Install that APK over version 3.
2. Open it and enter your old PIN. Passwords, photos and videos are moved and
   encrypted, and the old files are erased.
3. In Settings, back up your passwords. Export photos and videos from Media.
4. Install the normal version 4, restore the backup and add the media again.
5. Uninstall the build with the old ID.

## If you do not

Copy your passwords over by hand, and export photos and videos from version 3.

## Change your important passwords

Version 3 protected the vault with a PIN and a fast hash, and stored photos and
videos unencrypted in the app's private folder. If somebody could have copied
the files of a version 3 vault, for example from a rooted phone, treat the
passwords in it as known.

<img src="docs/icon.png" width="96" alt="Bang Bang icon">

# Bang Bang

A skin manager for Mobile Legends: Bang Bang on Android. Install the APK and it works: no account, token or login.

Inspired by [groovyrey/yuyu](https://github.com/groovyrey/yuyu), with its own design, skin list and install engine.

## How it works

- **Skins** download straight from public source repos. Every link is pinned to a commit and every file is checked against its checksum. When a link is gone the app tries other links to the identical file.
- **New skins** arrive by themselves: the app looks for a newer skin list when it opens, at most every 30 minutes. Offline, it keeps using the list it has.
- **Game safety:** files never change while Mobile Legends runs. The app asks once, closes the game, confirms it is gone, then writes. Without Shizuku it cannot see other apps, so there is no such check.
- **Labels:** each skin shows its size, build date and whether the package is complete.

## Use

1. Install the APK from the [Releases page](https://github.com/Hehe1111111/bang-bang-app/releases/latest).
2. Allow storage access when asked.
3. Install and start Shizuku, then allow Bang Bang in Settings.
4. Open **Heroes**, pick a hero and tap **Install** on a skin. Search finds heroes, skins and types like Starlight, small typos included.
5. Tap the heart to keep a skin in **Saved**. Install all of them there, or hold one to pick a few.

An orange square marks what is in the game, and its button splits in two: **Reinstall** applies it again, **Restore** puts back the game files the app saved before the first install. When a fixed package of an installed skin is out, the Heroes page offers **Update all**.

This repo holds the app and its APK releases. The skins and the skin list are in [bang-bang](https://github.com/Hehe1111111/bang-bang).

## Build

Nothing builds on push. Start `.github/workflows/build.yml` by hand when an APK is needed:

1. It runs the analyzer, the tests and an arm64 release build. Problems appear in the run summary instead of failing the run.
2. `tool/check_dex.sh` fails if R8 removed the Shizuku service.
3. With **release** ticked, and only if everything passed, it publishes the APK. Raise `version` in `pubspec.yaml` first.

Builds are signed with a permanent key from the `ANDROID_KEYSTORE_*` secrets, so updates install over each other.

## Disclaimer

Not affiliated with Moonton. Game data and skins belong to their owners. Changing game files is against the game's rules, so use it at your own risk.

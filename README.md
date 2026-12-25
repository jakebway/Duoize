<div align="center">
  <img src="docs/icon.png" width="128" alt="Duoize icon">

# Duoize

### Give it an app. Get it back filling your iPhone Duo.

[Install](#install-no-computer-needed) •
[Use](#use) •
[How it works](#how-it-works) •
[Limits](#limits) •
[Building](#building)

</div>

Many apps open on the iPhone Duo as a phone-sized window with black bars, because iOS gives the whole screen only to apps built with the iOS 27.1 SDK. Duoize takes an unsigned IPA and makes a copy that gets the whole screen. It runs entirely on your iPhone, and nothing is uploaded.

## Install (no computer needed)

1. Open **Releases** and download `Duoize.ipa`. Only the newest build is kept.
2. Open it in FlareStore, or any sideloader, to sign and install it. Needs iOS 17 or later.

To build it again: **Actions**, **Build IPA**, **Run workflow**. It also runs on every push.

## Use

1. Tap **Choose IPA**. It has to be decrypted ("clean"); copies still locked by the App Store are turned away.
2. Duoize says what the app needs. Tap **Make it fill the Duo**.
3. Tap **Share to install** and send it to FlareStore.

If an app doesn't look right, open it under **Your Duo apps** and choose **Try other settings**:

| What you see | Setting |
| --- | --- |
| Buttons end up under the camera or clock | **Clear of camera** |
| Full screen, but the content is small or cut off | **Fix the app's size** |

## How it works

| Change | Why |
| --- | --- |
| The SDK version in the app's main program and `Info.plist` becomes 27.1 (27.0 for Clear of camera) | iOS picks the screen size from it |
| `UIRequiresFullScreen` is removed, and an empty launch screen is added if there was none | Both can bring the black bars back |
| Older apps get `Duo.dylib`, a small helper | iOS won't open an app that claims SDK 27 but doesn't use scenes. The helper adds one and passes on the app's events |
| With the size fix, `UIScreen` answers with the app's real size | On an open Duo it otherwise reports the small outer screen |

Everything else is copied across still compressed, byte for byte. App extensions (widgets, keyboards, share sheets) are left alone.

## Limits

- Apps with fixed layouts can still look stretched or have gaps. Full screen isn't the same as redesigned.
- Claiming a newer SDK can also switch on Apple's newer look (Liquid Glass) in the app.
- Apps that check whether they've been changed may refuse to run, as with any re-signed app.

## Building

```
Duoize/Engine    the patching: macho.c (program header), ipazip.c (IPA reading and copying), Patcher.swift (decisions)
Duoize/App       app entry, model, file picker and share sheet
Duoize/Views     the one screen
Helper           DuoHelper.m, the library added to older apps
Scripts          build-ipa.sh, build-helper.sh, make_icon.py
Tests/Engine     run.py, engine tests for Linux or Mac
Tests/Duo        check.py, opens patched sample apps on the Duo simulator
```

The simulator check is a separate workflow, **Duo check**, that never runs with a normal build. Its results go to the `ci-report` branch.

## Credits

[duo-fold-control](https://github.com/tosbaha/duo-fold-control) (MIT) folds the simulator in the tests.

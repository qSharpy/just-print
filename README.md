<img src="docs/icon.png" width="88" alt="">

# Just Print

Print documents and photos from your phone. No ads, no account, your files never leave your Wi-Fi.

**[qsharpy.github.io/just-print](https://qsharpy.github.io/just-print/)** has the video, the download and the install steps.

<p>
<img src="docs/screens/01-home.png" width="19%" alt="Home screen with the chosen printer">
<img src="docs/screens/02-preview.png" width="19%" alt="Preview of a PDF page on paper">
<img src="docs/screens/12-place.png" width="19%" alt="Moving a photo on the paper">
<img src="docs/screens/14-light.png" width="19%" alt="Brightness, contrast and colour">
<img src="docs/screens/05-printed.png" width="19%" alt="The printed page coming out of the slot">
</p>

- Finds printers on your Wi-Fi, or connects to an address you type
- Helps when the printer is on another Wi-Fi in the house: change it from the app, and the printer is back by itself
- Opens PDFs and photos, or receives them from the share menu
- Shows every page on the paper it will print on
- Prints only the pages you choose, for example 1-3, 5
- Moves, sizes and turns the content, and adjusts greyscale, colour, brightness and contrast
- Keeps a list of your prints on the phone, ready to print again
- On Android, tells you when there is a new version and installs it for you
- Speaks English and Romanian: it follows the phone, or tap the globe on the home screen

## Install on Android

Needs Android 7 or newer.

1. On the phone, open [Releases](https://github.com/qSharpy/just-print/releases) and download the **.apk** file from the newest one, such as **JustPrint-0.4.1.apk**.
2. Tap the downloaded file.
3. Android asks whether your browser or file app may install apps. Allow it, go back and tap **Install**. If Play Protect warns that it does not know the app, choose to install anyway.

From version 0.2.0 on, an **Update** button appears in the corner of the home screen when there is a newer version. It downloads the file and opens Android's installer. The first time, Android asks you to allow Just Print to install apps. Your printers and prints stay.

Google is adding [developer verification](https://developer.android.com/developer-verification/guides) for apps from outside its store. It started in four countries in September 2026 and is due everywhere in 2027. After that, installing will need extra steps on the phone unless this app is registered.

## Install on iPhone

The app has run in the iPhone simulator, but not yet on a real iPhone.

Apple only runs apps signed with an Apple account, so the file built here is unsigned and has to be signed as you install it. You need a Mac or PC once, and it works with a free Apple account.

1. Download **JustPrint-unsigned.ipa** from [Releases](https://github.com/qSharpy/just-print/releases).
2. Install [AltStore Classic](https://altstore.io) on your computer and use it to put AltStore on the iPhone.
3. On the iPhone, turn on **Settings > Privacy & Security > Developer Mode** and trust your account under **Settings > General > VPN & Device Management**.
4. Copy the `.ipa` to the iPhone, open it in Files, and share it to AltStore.
5. At the first search for printers, allow Just Print to find devices on your network.

With a free account the app stops opening after 7 days unless AltStore renews it, and you can have three such apps at a time. A paid Apple Developer account (99 USD a year) removes that and allows TestFlight.

## Printers

| Printer | State |
|---|---|
| Xerox WorkCentre 3025BI | Works. Printed on from an Android phone and from the iPhone simulator on 24 December 2026. |
| Epson L18050 | Untested. Built to a guess at what it reports. |
| Other network printers | Should work if they support AirPrint, Mopria or IPP Everywhere. |
| Older printers without those | Use **More > Use the phone's print dialog**, with the maker's print plug-in on Android. |

USB printers are not supported.

If a printer is not found, check that the phone is not on mobile data or a guest network, then try **Search deeper** or **Enter address**.

### Report your printer

Whether your printer works or not, a report helps: tap the printer on the home screen, then **Send printer report**. The app shows what is in it, and opens it on GitHub as a filled-in issue that you can read and change. Nothing is public until you post it there, which needs a free GitHub account.

It holds the printer's model and abilities, and the settings and outcome of the last print. It leaves out addresses, the serial number, the printer's name and the names of your documents.

### More than one Wi-Fi at home

When the chosen printer does not answer, tap it. On Android, **Change Wi-Fi** opens the phone's own list on top of the app; on an iPhone, choose the Wi-Fi in the Settings app and come back. Just Print looks again on each Wi-Fi, and says so when the printer answers.

While the printer works, **Note which Wi-Fi it is on** keeps the name of its Wi-Fi on the phone, and from then on the app tells you which one to choose.

The app cannot try every Wi-Fi by itself: neither [Android](https://developer.android.com/about/versions/10/privacy/changes) nor [iOS](https://developer.apple.com/documentation/technotes/tn3111-ios-wifi-api-overview) lets an app see the saved networks or switch between them. The name has to be typed because Android only tells it to apps that may see your exact location, which a printing app should not need.

## How it prints

The app draws each page itself, in the exact pixels the printer asks for, and sends it over IPP. Before printing it asks the printer which formats, resolutions, papers and margins it has. In order of preference it sends Apple Raster (`image/urf`), PWG Raster, PDF or JPEG. The preview and the print share one layout, so they match.

    lib/engine   IPP, raster formats, page layout, printer discovery, the print job
    lib/data     printers, settings and history on the phone
    lib/ui       the screens
    lib/l10n     the texts, one file per language
    tool/        stand-ins for both printers, the icon and test files
    test/        engine tests and walk-throughs of the whole app

## Develop

    flutter pub get
    flutter run
    sudo apt install cups-ipp-utils   # a simulated printer for the tests, on Linux
    flutter test

`JUST_PRINT_SHOTS=/tmp/shots flutter test test/flow_test.dart` saves a picture of every step.

### Add a printer from a report

The lines that start with `ATTR` in a printer report describe that printer to `ippeveprinter`. Read them, save them as `tool/<model>.conf`, and `flutter test test/engine/print_test.dart` prints a page on a stand-in for it. That shows whether the pages arrive in a form the printer says it takes, not how they look on paper.

### The website

`docs/index.html` is the website, served by GitHub Pages from the `docs` folder on `main`. It finds the newest release by itself. When a printer is confirmed, add it to the list there as well as to the table above.

### Add a language

1. Copy `lib/l10n/app_en.arb` to `app_xx.arb`, where `xx` is the language code, set `@@locale` and translate the texts. The entries that start with `@` are notes and can go. `flutter pub get` turns the file into code, and the language shows up in the app's list.
2. For Android, add the code to `android/app/src/main/res/xml/locales_config.xml`.
3. For iOS, add it to `CFBundleLocalizations` in `ios/Runner/Info.plist`, and add a translated `InfoPlist.strings` in Xcode.

`flutter test test/l10n_test.dart` says what is missing.

### Release

To release, publish a new release on GitHub with a tag such as `v0.2.0`; the build adds both files to it. Raise `version` in `pubspec.yaml` to the same number first: phones compare it with the tag, and offer the update once the build has attached **JustPrint-X.Y.Z.apk**. Keep the 0.2.1 release: phones with 0.2.0 only know the old file name **JustPrint.apk** and update through it. Pre-releases count. Pushing to `main` builds the APK. Put `[ios]` in the commit message, or start the workflow by hand to build for iPhone too.

GitHub sometimes has no free Mac and gives up on the iPhone file after 15 minutes. The Android app is released all the same. Press **Re-run failed jobs** on the run's page later, or build the file on your own Mac: check out the release's tag, run `tool/build_ios.sh`, and add **JustPrint-unsigned.ipa** to the release. It is unsigned, so no key is involved. Do not connect your Mac to this repository as a self-hosted runner: the repository is public, and [GitHub advises against it](https://docs.github.com/en/actions/reference/security/secure-use), because a stranger's pull request could run code on it.

### Signing the Android app

Android only updates an app that is signed with the same key. Add two repository secrets, `ANDROID_KEYSTORE_BASE64` and `ANDROID_KEYSTORE_PASSWORD`, for a keystore whose key is named `justprint`. Without them each build gets a throwaway key, and installing a newer one means removing the old one first, which also clears the print history.

## Privacy

The app sends what you print only to printers on your network. On Android it also asks GitHub for the list of releases when it starts and when you come back to it, at most every 15 minutes, to see if there is a newer version. That request holds nothing about you or your prints, though GitHub sees your internet address as any website does. The app has no analytics. A printer report leaves the phone only when you open it on GitHub or copy it. Copies of what you printed stay in the app's own storage; swipe an entry away or use **Clear all** to delete them. After a swipe, **Undo** can bring the entry back for a few seconds.

The typeface is [Instrument Sans](https://github.com/Instrument/instrument-sans), under the SIL Open Font License.

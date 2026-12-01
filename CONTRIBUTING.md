# Contributing to Meconomics

Use a fictional ledger in issues, tests and screenshots. Include the app version, Android version and the steps to reproduce a bug. Report security issues privately. [Security](SECURITY.md)

## Local development

Use Flutter **3.47.7 stable** (Dart 3.13.5), JDK 21 and the Android SDK. Install these components with the Android command-line tools and run the checks from the project root.

```sh
sdkmanager 'platform-tools' 'platforms;android-36' 'build-tools;36.0.0' 'ndk;28.2.13676358' 'cmake;3.22.1'
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed lib test
flutter analyze --no-pub
flutter test --no-pub
```

Connect an Android device or start an emulator and run `flutter run`. The first build needs network access for toolchains and dependencies. The app runs offline.

## Build for Android

```sh
flutter build apk --release --no-pub
```

The default release build is unsigned. For distribution, align the APK with Android Build Tools’ `zipalign`, sign it with the maintainer’s release key using `apksigner`, then run `apksigner verify --verbose --print-certs`. Keep the keystore and its passwords outside the repository. Android requires the same signing identity and a compatible version code for an in-place update. [Android APK signing](https://developer.android.com/tools/apksigner)

## Financial and storage changes

Keep amounts in integer cents. Include a worked example for a change to a financial calculation. Exercise the public entry point and cover the effect on balances, budgets or reports. [Financial rules](docs/FINANCIAL_MODEL.md)

Preserve the Android ID `app.recorder`, the database name `recorder.sqlite`, and historical backup identifiers. Older ledgers can contain savings goal reservations and dated inventory reports. Preserve them on upgrade and backup restore. Test changes to storage against new and upgraded databases, including rollback on failure. For an Android upgrade check, create a fictional ledger on a disposable emulator, install the new APK with `adb install -r` using matching signatures, and compare balances and entries after restarting offline.

Keep each pull request focused. For visible changes, include a screenshot from a fictional ledger. Identify the source and license of new assets or dependencies. Submit code under GPL-3.0-only.

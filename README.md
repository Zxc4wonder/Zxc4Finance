<p align="center"><img src="assets/brand/meconomics.png" width="88" alt="Meconomics mascot"></p>
<h1 align="center">Meconomics</h1>
<p align="center"><em>The economics of being you.</em></p>
<p align="center"><strong>English</strong> · <a href="README.zh-CN.md" lang="zh-CN">简体中文</a></p>
<p align="center">
  <a href="LICENSE"><img alt="GPL-3.0-only" src="https://img.shields.io/badge/license-GPL--3.0--only-76606f"></a>
  <img alt="Android 7.0 and later" src="https://img.shields.io/badge/Android-7.0%2B-426453">
  <a href="https://github.com/Zxc4wonder/Zxc4Finance/actions/workflows/check.yml"><img alt="Build and tests" src="https://github.com/Zxc4wonder/Zxc4Finance/actions/workflows/check.yml/badge.svg?branch=main"></a>
</p>

Meconomics is a fully offline Android app by Zxc4 for keeping a personal ledger in yuan. Record a purchase today, check what you own at the end of the month, and see how much you saved over the year. No sign-up, ads or bank connection. The app interface is in Simplified Chinese.

| Assets · 资产 | Ledger · 账本 | Analysis · 分析 |
|:---:|:---:|:---:|
| [![Net worth and asset history](docs/screenshots/assets.png)](docs/screenshots/assets.png) | [![Monthly spending and daily entries](docs/screenshots/ledger.png)](docs/screenshots/ledger.png) | [![Savings and spending trends](docs/screenshots/analysis.png)](docs/screenshots/analysis.png) |

These screens show one fictional ledger in the mauve theme. [Balance check](docs/screenshots/stocktake.png) · [Another theme](docs/screenshots/theme.png)

## What you can do

- **Keep a daily ledger.** Record income, spending and transfers. Set up recurring entries for payments such as rent or salary.
- **Check what you own and owe.** Manage cash, investments, deposits and debts. Enter an investment’s market value manually, then reconcile account balances and save a dated report.
- **Plan the year.** Follow net worth, spending and savings trends. Set an annual savings or year-end net worth target and track your remaining monthly spending allowance.
- **Make it yours.** Choose from four color themes with light, dark or system mode. Export a local backup and restore it when you change phones.

## Install and start

[Android releases and downloads](https://github.com/Zxc4wonder/Zxc4Finance/releases). The APK requires Android 7.0 or later. On first launch, open **资产 → 管理 → 添加账户** to add an account and its opening balance. Record your first purchase in **账本**.

**Coming from a preview build?** Export a financial backup to a location outside the app before replacing it. Android requires matching signing certificates for an in-place update. If your preview uses a different certificate, restore the exported backup after installing the official build.

## Run from source

Use Flutter 3.47.7, JDK 21 and the Android SDK. With an Android device connected or an emulator running, use the following commands.

```sh
flutter pub get --enforce-lockfile
flutter run
```

Build a release APK with `flutter build apk --release --no-pub`. The default release build produces an unsigned APK. [Build, test and signing instructions](CONTRIBUTING.md)

## Privacy

Your ledger stays in the app’s local database. The app has no Internet permission, analytics or cloud sync. In **设置 → 导出财务备份**, choose where to save a copy before uninstalling or changing phones. Financial backups are unencrypted and readable by anyone who can open the file. [Security](SECURITY.md)

## License

Zxc4 licenses the project’s code under GPL-3.0-only. The AI-generated mascot and bundled fonts have separate terms. [Code license](LICENSE) · [Artwork](docs/ARTWORK.md) · [Third-party notices](docs/THIRD_PARTY.md) · [Financial calculations](docs/FINANCIAL_MODEL.md)

*Keep track of your money, or eat grass.*

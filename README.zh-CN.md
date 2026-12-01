<p align="center"><img src="assets/brand/meconomics.png" width="88" alt="Meconomics 吉祥物"></p>
<h1 align="center">Meconomics</h1>
<p align="center"><em>The economics of being you.</em></p>
<p align="center"><a href="README.md" lang="en">English</a> · <strong>简体中文</strong></p>
<p align="center">
  <a href="LICENSE"><img alt="GPL-3.0-only" src="https://img.shields.io/badge/license-GPL--3.0--only-76606f"></a>
  <img alt="Android 7.0 及以上" src="https://img.shields.io/badge/Android-7.0%2B-426453">
  <a href="https://github.com/Zxc4wonder/Zxc4Finance/actions/workflows/check.yml"><img alt="构建与测试" src="https://github.com/Zxc4wonder/Zxc4Finance/actions/workflows/check.yml/badge.svg?branch=main"></a>
</p>

Meconomics 是 Zxc4 开发的 Android 离线人民币账本。平时记下一顿饭、一笔工资，月底核对手头的资产，年底回看这一年攒了多少钱。打开就能用，无需注册，没有广告，也无需绑定银行账户。

| 资产 | 账本 | 分析 |
|:---:|:---:|:---:|
| [![净资产与资产趋势](docs/screenshots/assets.png)](docs/screenshots/assets.png) | [![月度消费与每日流水](docs/screenshots/ledger.png)](docs/screenshots/ledger.png) | [![储蓄与消费趋势](docs/screenshots/analysis.png)](docs/screenshots/analysis.png) |

三张截图来自同一本虚构账本，使用藕紫主题。[查看资产盘点](docs/screenshots/stocktake.png) · [查看另一种主题](docs/screenshots/theme.png)

## 可以用来做什么

- **随手记账。** 记录收入、消费和转账。工资、房租等固定收支可以设置为定期发生。
- **盘清家底。** 一起管理现金、投资、押金和负债。手动填写投资账户的实际市值，定期逐户核对余额，留下有日期的盘点报告。
- **安排储蓄与消费。** 回看净资产、消费和储蓄趋势。给自己定下年度储蓄或年底净资产目标，随时查看本月还剩多少消费额度。
- **按自己的习惯使用。** 四种配色都支持浅色、深色和跟随系统。账本可导出到本地，换手机后再从备份恢复。

## 下载与上手

[Android 版本与下载](https://github.com/Zxc4wonder/Zxc4Finance/releases)。APK 适用于 Android 7.0 及以上。首次打开时，前往 **资产 → 管理 → 添加账户**，填入期初余额，再到 **账本** 记下第一笔消费。

**从预览版迁移？** 请先把财务备份导出到应用之外。Android 覆盖安装要求新旧签名一致。如果预览版与正式版使用不同证书，请在装好正式版后从备份恢复。

## 从源码运行

准备 Flutter 3.47.7、JDK 21 和 Android SDK，连接 Android 设备或启动模拟器，在仓库根目录运行以下命令。

```sh
flutter pub get --enforce-lockfile
flutter run
```

运行 `flutter build apk --release --no-pub` 可构建未签名的 Release APK。[构建、测试与签名说明](CONTRIBUTING.md)

## 隐私

账本保存在应用的本机数据库中。应用没有联网权限、使用统计或云同步。卸载或换机前，可在 **设置 → 导出财务备份** 选择保存位置。财务备份为明文，能打开文件的人也能读取其中的内容。[安全说明](SECURITY.md)

## 开源许可

项目自有代码采用 GPL-3.0-only。AI 生成的吉祥物和随包字体有各自的使用条款。[代码许可证](LICENSE) · [标志来源与使用](docs/ARTWORK.md) · [第三方声明](docs/THIRD_PARTY.md) · [财务计算口径](docs/FINANCIAL_MODEL.md)

*Keep track of your money, or eat grass.*

# LabNote · 实验记录本

**在实验室用 Android 手机记实验，回到办公室用 Windows 电脑整理数据。**

LabNote 是一款面向个人的离线实验记录工具。手机和电脑各自保存一份实验记录，回到同一局域网后可以双向同步。无需注册账号，也无需搭建常驻服务器。仪器导出的原始数据可以留在电脑上。

[在线阅读使用手册](docs/manual.md) · [下载离线图文手册](https://github.com/haonanqumingz/LabNote/releases/download/v1.4.0/LabNote-1.4.0-Manual.html)

## 下载安装

| 平台 | 直接下载 | 如何安装 |
| --- | --- | --- |
| Android 7.0 及以上 | [**下载 Android APK**](https://github.com/haonanqumingz/LabNote/releases/download/v1.4.0/LabNote-1.4.0-Android.apk) | 在手机上打开 APK。已有旧版时选「更新」，保留应用数据。 |
| Windows x64 | [**下载 Windows 便携版 ZIP**](https://github.com/haonanqumingz/LabNote/releases/download/v1.4.0/LabNote-1.4.0-Windows-x64.zip) | 完整解压后，进入 `Windows` 文件夹，双击 `LabNote.exe`。请保留同目录的 DLL 和 `data` 文件夹。 |

当前版本 **v1.4.0** · [查看更新说明和文件校验值](https://github.com/haonanqumingz/LabNote/releases/tag/v1.4.0) · [全部版本](https://github.com/haonanqumingz/LabNote/releases)

<details>
<summary>手机扫码下载 Android v1.4.0</summary>

![GitHub 正式版 Android APK 下载二维码](docs/screenshots/android-download.png)

此码只用于下载 APK。设备配对请使用自己电脑上「设备同步」生成的一次性二维码。

</details>

**更新时请保留旧数据。** 先保存草稿，在手机和电脑上分别[备份并校验](#备份与换机)。Android 直接打开本仓库的新版 APK 覆盖安装，无需先卸载。遇到签名冲突或要求先卸载时，请取消安装，保留原应用和备份。Windows 先退出旧版，再将新版解压到新目录，用原来的 Windows 账户打开。核对旧记录和附件后再继续同步。

### v1.4.0 新功能

- **检查更新。** 手机点「备份」→「检查更新」，电脑可直接点顶部「检查更新」。手动检查 GitHub 正式版，确认后下载并校验。Android 由系统确认安装，Windows 自动解压到下载文件夹的新目录，退出旧版后从新目录启动。检查时不会上传实验数据。
- **随时记录。** 新建实验时可以一起写下第一条观察。去掉开始、结束和自动累计实验时长，旧记录也能直接续写。手机的工艺步骤计时器仍可按需使用。
- **按样品跟进进度。** Windows 在「样品库」里按项目查看卡片，点开一片只看它的履历，可直接添加记录。样品封面保存在本机，原图请另存。
- **三步新手引导与离线手册。** 空实验库首次打开时可练习选择样品，示例不会保存。电脑点右上角「使用手册」，手机点首页右上角的问号，随时搜索或重看引导。

### 平台适配进度

| 平台 | 当前状态 | 验证范围 |
| --- | --- | --- |
| Android、Windows | 已发布 v1.4.0 | 可从上表下载安装 |
| HarmonyOS（鸿蒙） | 提供手机 ARM64 工程源码 | 旧版已完成签名验证，v1.4.0 暂未发布安装包，待真机验证 |

目前可以直接下载安装 Android 和 Windows 版。鸿蒙版计划通过华为应用市场邀请测试，暂未开放下载。[查看移植进度与验证范围](#鸿蒙开发与验证)

[界面预览](#界面预览) · [记录一次实验](#记录一次实验) · [配对与同步](#配对与同步) · [仪器文件归档](#仪器文件归档) · [备份与换机](#备份与换机) · [从源码运行](#从源码运行)

## 界面预览

![Windows 端按项目查看样品卡片](docs/screenshots/sample-gallery.png)

点开一片样品后可直接追加记录，也可以[查看整个实验的时间线](docs/screenshots/desktop.png)。

![单片样品履历及添加记录入口](docs/screenshots/sample-detail.png)

| 手机首页 | 新手引导 | 搜索离线手册 |
| :---: | :---: | :---: |
| ![快速记录、待归档提醒和最近实验](docs/screenshots/mobile.png) | ![练习选择单片和共同步骤](docs/screenshots/guide.png) | ![离线搜索配对步骤](docs/screenshots/manual.png) |

截图来自演示库，样品、读数和实验内容均为虚构数据。

## 记录一次实验

以两片样品一起做光刻、分别测量膜厚为例。

1. **建一条实验。** 在手机首页点「新实验」，选择项目，把 `SOI-03` 和 `SOI-04` 加入参与名单。实验列表可以按项目或时间查看。
2. **共同步骤只记一次。** 在「记一步」里填写匀胶、曝光和显影参数，选择两片样品。常用工艺可以保存成模板。
3. **分别记录读数和观察。** 在「实测」里选择一片样品，记录指标、方法、测点、数值和单位。只给 `SOI-04` 拍的显微照片可以单独关联到它。还可以添加语音、计时记录和照片标注。
4. **回看与导出。** 从样品库打开 `SOI-03`，查看它参与过的实验、共同步骤和单片测量。打开实验报告可以导出 HTML 或 CSV，也可以用浏览器把 HTML 打印成 PDF。

## 配对与同步

> **只配对自己的手机和电脑。** 首次同步会合并两端已有的实验和附件。分享软件时，每个人使用自己的设备和 Windows 用户账户，分别进行配对。

1. 两台设备接入能互相访问的局域网。电脑打开「设备同步」，选中手机能访问的地址，点击「生成配对二维码」。
2. 手机打开「同步」→「扫描电脑配对码」。核对两端的六位数字，完全一致后在电脑上确认。也可以手动填写地址和配对码。
3. 想让记录自动同步，在**两端**打开「连接后自动同步」。电脑端保持运行，手机打开 LabNote 并停留在前台。手机会立即尝试连接，之后每 60 秒重试。也可以随时手动同步。
4. 在「设备同步」查看上次成功时间和当前实验的同步状态。若两端分别修改了同一条内容，留意「冲突副本」，核对后再整理。

手机退到后台、电脑休眠或网络隔离都会影响自动同步。连接失败时，先核对电脑 IP 是否改变，再检查两台设备是否可直连，以及 Windows 防火墙是否允许 LabNote 在受信任的专用网络接收 TCP 48536 连接。

## 仪器文件归档

仪器电脑无需安装 LabNote。可以在手机先登记仪器、样品、步骤和预计文件名，用 U 盘把文件带回办公室。同步后在电脑的「数据归档」里找到对应记录，点「补充原件」。也可以在电脑直接选择文件，再核对归属。

| 文件在哪里 | 选择哪项 | 保存后会怎样 |
| --- | --- | --- |
| 文件还在 U 盘里 | 复制归档 | 逐批复制并核验，默认放入 Windows 文档目录下的 `LabNote\仪器原件`，保留 U 盘原件 |
| 文件已经整理在电脑上 | 原位关联 | 登记选中的文件，沿用原目录。以后新增的文件需要另行登记 |
| 文件暂时只能留在仪器电脑 | 仅记位置 | 记录便于查找的存放说明，免去待归档提醒 |

支持 CSV、TXT、Excel、PDF、TIFF、JPG、PNG 等格式。归档前请核对清单、重复提示、样品和实验步骤。不同样品各自独立的文件可以分批勾选。

**手机同步文件信息和归档状态，仪器原件与电脑路径留在电脑上。** 手机显示最近一次同步的清单。需要确认原件是否仍然完整时，在电脑点「核对原件」。移动文件夹后，点「重新定位」，程序会核对文件名、大小和 SHA-256 校验值。

## 备份与换机

同步会传递删除操作。重要实验结束后，建议将以下两部分分别备份到另一台设备或硬盘。

- **实验库**　手机点「备份」，电脑点「备份与恢复」，选择「备份全部实验」，将 `.labnote` 文件保存到应用外，并用「仅校验备份」检查文件。它包含已保存的记录、照片、录音、模板、回收站、历史版本和仪器文件清单。草稿、样品封面和配对信息只留在本机。
- **仪器原件**　另外复制「仪器原件」目录和所有原位关联的目录。仅靠 `.labnote` 文件无法还原这些原件。

换机后先恢复实验库，再重新定位仪器文件并配对设备。误删的实验和步骤可以从回收站恢复，改错的记录可以查看历史版本。

**从 v1.2.0 或 v1.3.0 升级**时，v1.4.0 会直接打开原来的实验库，沿用同一同步格式。已用两个旧版分别建立独立测试库，验证原库打开、备份恢复和跨版本双向同步。电脑会按新版格式重新生成实验记录 Markdown 文件。

**从 v1.1.0 或更早版本升级**时，请先备份并升级两端再同步。首次启动会复制并核对旧库，请预留存储空间。Android 必须使用相同签名才能覆盖安装。如果使用自己的签名构建，请先在独立设备或模拟器上试用。

## 从源码运行

本仓库提供 Flutter 源码、平台工程和测试。开发时使用 Flutter 3.50.4（Dart 3.14.4）和 JDK 21。安装对应平台的开发环境后，可用以下命令检查依赖。

```sh
git clone https://github.com/haonanqumingz/LabNote.git
cd LabNote
flutter doctor -v
flutter pub get
flutter test
```

### Android

配置 Android SDK，连接已开启 USB 调试的手机或启动模拟器。用 `flutter devices` 找到设备 ID，替换命令中的 `ANDROID_DEVICE_ID`。

```sh
flutter devices
flutter run -d ANDROID_DEVICE_ID
flutter build apk --debug
```

调试包位于 `build/app/outputs/flutter-apk/app-debug.apk`。仓库不包含发布签名和口令。调试包不能直接覆盖原签名的正式版，请先保护好已有数据。

### Windows

在 Windows 上安装 Visual Studio 的「使用 C++ 的桌面开发」工作负载和 Windows SDK，然后运行以下命令。

```powershell
flutter run -d windows
flutter build windows --release
```

构建后保留 `build/windows/x64/runner/Release/` 整个目录，启动其中的 `LabNote.exe`。分发时需要一起保留 DLL 和 `data` 目录。

仓库中的 `scripts/build_*.ps1` 用于维护者的本地打包环境，依赖未随源码分发的 `work/` 工具目录。普通开发使用上面的 Flutter 命令即可。

## 鸿蒙开发与验证

**测试同学**　邀请测试暂未开放。准备参加时，请先在「设置 → 关于手机」查看机型和系统版本。当前工程的最低运行要求为 HarmonyOS 26.0.0（API 26），手机能否安装仍需实测。无需提供账号、验证码或设备序列号。

收到邀请并安装后，在「备份 → 邀请测试说明」里查看步骤。建议用虚构实验测试拍照、录音、重启后找回记录，以及导出并校验备份。配对会合并双方实验和附件，仅在自己的空白测试库之间尝试。反馈模板只包含版本和空白问题项，请勿发送真实备份、配对码或未遮挡的截图。

**开发与验证**　Windows x64 上使用 [OH-Flutter 3.50.0+ohos-1.4.3](https://gitcode.com/oh-flutter/flutter_flutter/blob/bb9d925b9ef471de9a13e266bf6567a390a98d1f/release-notes/Flutter%203.50.0%2Bohos%201.4.3%20ReleaseNote.md) 和 [华为 Command Line Tools](https://developer.huawei.com/consumer/cn/download/) 26.0.1.450 编译了 v1.3.0+8 手机端 Release 包。以下命令仅生成未签名的构建产物。请在独立的工程副本中使用 OH-Flutter，设置 `DEVECO_SDK_HOME` 指向命令行工具的 `sdk` 目录，并将工具的 `bin`、`tool/node`、`tool/jre/bin` 和 OH-Flutter 的 `bin` 加入当前终端的 PATH。这个 Flutter 版本会将测试依赖 `test_api` 解析为 0.7.12，保留 Android 和 Windows 工程原有的锁文件。

```sh
flutter pub get
flutter build app --release --no-codesign --target-platform=ohos-arm64 --no-pub
```

- [鸿蒙工程](ohos/) 的 Release 配置只打包 ARM64。检查 `build/ohos/app/ohos-default-unsigned.app` 内的 `entry-default.hap`，确认 `libs/arm64-v8a/` 包含 `libapp.so`、`libflutter.so` 和 `libsqlite3.so`。已核对数据库的 ARM64 架构、主要函数和 `NativeAssetsManifest.json` 中 `ohos_arm64` 的动态加载路径。
- [OH-Flutter 构建钩子](https://gitcode.com/oh-flutter/flutter_flutter/blob/bb9d925b9ef471de9a13e266bf6567a390a98d1f/packages/flutter_tools/lib/src/isolated/native_assets/targets.dart) 将 OHOS 以 Linux 目标传入第三方构建脚本。`pubspec.yaml` 为此配置 SQLite 动态加载，Linux 主机测试也会使用系统 SQLite。[entry 模块](ohos/entry/oh-package.json5) 引入 `sqlite3-native-library` 3.54.0，它使用字节码 HAR，需在[工程配置](ohos/build-profile.json5)开启 `useNormalizedOHMUrl`。
- [文件选择与目录访问](ohos/entry/src/main/ets/entryability/LabNoteDocuments.ets)、[拍照、相册多选和扫码](ohos/entry/src/main/ets/entryability/LabNoteCapture.ets)、[录音和播放](ohos/entry/src/main/ets/entryability/LabNoteAudio.ets) 已通过 ArkTS 编译。用 Node.js 24 在开发机上运行下列模拟测试，检查通道调用、取消、权限拒绝、录音中断和文件清理。仍需在真机上验证数据库读写、权限、备份恢复及与 Windows 的局域网同步。

```sh
node test/harmony_documents_test.cjs
node test/harmony_capture_test.cjs
node test/harmony_audio_test.cjs
```

维护者曾为 v1.3.0 的鸿蒙包 `org.labnote.mobile` 单独完成[发布签名](https://developer.huawei.com/consumer/cn/doc/harmonyOS-guides/ide-hmos-publish-app/)。华为 SDK 的 `verify-app` 和 `verify-profile` 已分别核对该版本的 `.app` 和独立 `.hap`。两者使用应用市场发布 Profile，测试同学需等 [AppGallery 邀请测试](https://developer.huawei.com/consumer/cn/doc/app/agc-help-invite-test-overview-0000002287701773/)审核通过后再从邀请入口安装。签名密钥和口令未纳入仓库。

## 源码导航

| 功能 | 主要文件 |
| --- | --- |
| 应用入口与两端界面 | [main.dart](lib/main.dart) · [mobile.dart](lib/mobile.dart) · [desktop.dart](lib/desktop.dart) |
| 样品卡片与新手引导 | [desktop_sample_library.dart](lib/desktop_sample_library.dart) · [help.dart](lib/help.dart) · [手册正文](docs/manual.md) |
| 版本检查与下载 | [updates.dart](lib/updates.dart) · [update_dialog.dart](lib/update_dialog.dart) |
| 实验、样品与本机数据 | [model.dart](lib/model.dart) · [sample_data.dart](lib/sample_data.dart) · [migration.dart](lib/migration.dart) |
| 设备同步 | [sync_channel.dart](lib/sync_channel.dart) · [auto_sync.dart](lib/auto_sync.dart) |
| 仪器原件与归档 | [instrument_archive.dart](lib/instrument_archive.dart) · [instrument_io.dart](lib/instrument_io.dart) |
| 备份与导出 | [backup.dart](lib/backup.dart) · [report.dart](lib/report.dart) |
| 自动化测试 | [test/](test/) |

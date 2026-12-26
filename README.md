# LabNote · 实验记录本

**在实验室用 Android 手机记实验，回到办公室用 Windows 电脑整理数据。**

LabNote 是一款面向个人的离线实验记录工具。手机和电脑各自保存一份实验记录，回到同一局域网后可以双向同步。无需注册账号，也无需搭建常驻服务器。仪器导出的原始数据可以留在电脑上。

## 下载安装

| 平台 | 直接下载 | 如何安装 |
| --- | --- | --- |
| Android 7.0 及以上 | [**下载 Android APK**](https://github.com/haonanqumingz/LabNote/releases/download/v1.3.0/LabNote-1.3.0-Android.apk) · 78.7 MiB | 在手机上打开 APK，按系统提示安装。 |
| Windows x64 | [**下载 Windows 便携版 ZIP**](https://github.com/haonanqumingz/LabNote/releases/download/v1.3.0/LabNote-1.3.0-Windows-x64.zip) · 14.3 MiB | 完整解压后，进入 `Windows` 文件夹，双击 `LabNote.exe`。请保留同目录的 DLL 和 `data` 文件夹。 |

当前版本 **v1.3.0** · [查看更新说明和文件校验值](https://github.com/haonanqumingz/LabNote/releases/tag/v1.3.0) · [全部版本](https://github.com/haonanqumingz/LabNote/releases)

已有实验记录时，请先[备份两端数据](#备份与换机)。Android 手机请直接覆盖安装，Windows 请先退出旧版，再把新版解压到新目录。建议手机和电脑都更新到 v1.3.0。

### 平台适配进度

| 平台 | 当前状态 | 验证范围 |
| --- | --- | --- |
| Android、Windows | 已发布 v1.3.0 | 可从上表下载安装 |
| iOS | 适配中，暂未提供安装包 | 已通过 iPhone 模拟器启动、实验库检查、原生测试步骤和无签名设备版编译。待签名与真机验证 |
| HarmonyOS（鸿蒙） | 原生应用适配中，暂未提供安装包 | 已接入私有存储、文件选择、拍照、相册、录音、播放和扫码。模拟接口测试通过，待原生编译和真机验证 |

v1.3.0 的安装包只面向 Android 和 Windows。源码包含 iOS 与 HarmonyOS 工程，暂时没有 IPA 或 HAP 下载。[查看移植进度与验证范围](#新平台开发与验证)

[界面预览](#界面预览) · [记录一次实验](#记录一次实验) · [配对与同步](#配对与同步) · [仪器文件归档](#仪器文件归档) · [备份与换机](#备份与换机) · [从源码运行](#从源码运行)

## 界面预览

![Windows 端同时展示实验时间线、参与样品和本地归档](docs/screenshots/desktop.png)

| 手机首页 | 单片样品履历 | 仪器数据清单 |
| :---: | :---: | :---: |
| ![快速记录、待归档提醒和最近实验](docs/screenshots/mobile.png) | ![追溯 SOI-03 的共同步骤和单片读数](docs/screenshots/lineage-mobile.png) | ![查看待归档的显微镜图像和已归档的测厚文件](docs/screenshots/archive-mobile.png) |

截图来自演示库，样品、读数和实验内容均为虚构数据。

## 记录一次实验

以两片样品一起做光刻、分别测量膜厚为例。

1. **建一条实验。** 在手机点「新建实验」，选择项目，把 `SOI-03` 和 `SOI-04` 加入参与名单。实验列表可以按项目或时间查看。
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

- **实验库**　打开「备份与恢复」→「备份全部实验」，保存 `.labnote` 文件。它包含已保存的记录、照片、录音、模板、回收站、历史版本和仪器文件清单。草稿及设备配对信息留在本机。
- **仪器原件**　另外复制「仪器原件」目录和所有原位关联的目录。仅靠 `.labnote` 文件无法还原这些原件。

换机后先恢复实验库，再重新定位仪器文件并配对设备。误删的实验和步骤可以从回收站恢复，改错的记录可以查看历史版本。

**从 v1.2.0 升级**时，v1.3.0 会直接打开原来的实验库，沿用同一同步格式。已用独立测试库验证原库打开、备份恢复和两版之间的双向同步。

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

## 新平台开发与验证

两端复用现有的实验、样品、仪器登记和同步逻辑。手机导入备份时先取得私有临时副本，导出时使用系统文件选择器。自动化测试通过模拟系统接口检查文件选择、取消、临时副本清理、备份校验以及 HTML 和 CSV 导出。这些测试运行在开发机上，仍需用真实设备确认权限、文件提供方和网络行为。

### iOS

- [iOS 工程](ios/) 面向 iOS 15.0 及以上，已配置相机、相册、麦克风和局域网访问说明。系统文件选择代码在 [AppDelegate.swift](ios/Runner/AppDelegate.swift)。
- v1.3.0 使用 Flutter 3.50.4 和 Xcode 26.3 验证。[模拟器任务](https://github.com/haonanqumingz/LabNote/actions/runs/51961193559/job/160654636512)的编译、启动开库检查和 Swift 测试步骤通过。该任务在后续设备编译阶段超时，随后用相同应用源码[单独完成了无签名设备版编译](https://github.com/haonanqumingz/LabNote/actions/runs/51969065931/job/160679529184)。生成的 `Runner.app` 仅用于编译验证。
- [iOS 自动验证](https://github.com/haonanqumingz/LabNote/actions/workflows/ios.yml) 手动触发，在 macOS 上编译模拟器应用、启动并检查空实验库、运行 Swift 测试、编译无签名设备版本。工作流不使用签名证书，也不分发安装包。若需单独复验无签名设备版，手动运行时可勾选 `device_only`。
- [录音中断测试](test/ios_recording_test.dart) 覆盖切到后台、系统暂停、停止失败和停止时收到中断通知。遇到中断，先点「保留录音，稍后处理」，回到原实验的「语音」入口试听，确认内容后再恢复。
- 原生构建需要 [macOS 与 Xcode](https://docs.flutter.dev/deployment/ios)。在 Mac 上运行 `flutter pub get` 和 `flutter build ios --debug --no-codesign`，再用 Xcode 打开 `ios/Runner.xcworkspace`，运行 [RunnerTests](ios/RunnerTests/RunnerTests.swift)。真机签名需配置自己的开发团队。
- 待实机验证的操作包括拍照、相册导入、录音、配对扫码、与 Windows 同步、从「文件」恢复备份和保存报告。

### HarmonyOS

- [HarmonyOS 工程](ohos/) 使用 [OH-Flutter 3.50.0+ohos-1.4.3](https://gitcode.com/oh-flutter/flutter_flutter/blob/oh-3.50-dev/release-notes/Flutter%203.50.0%2Bohos%201.4.3%20ReleaseNote.md) 的模板。构建目标沿用模板的 26.0.0，设备兼容范围尚待验证。请使用独立的 OH-Flutter 工具链及配套的 DevEco Studio 或命令行工具。其他平台沿用上游 Flutter。
- [文件选择与目录访问](ohos/entry/src/main/ets/entryability/LabNoteDocuments.ets)、[拍照、相册多选和扫码](ohos/entry/src/main/ets/entryability/LabNoteCapture.ets)、[录音和播放](ohos/entry/src/main/ets/entryability/LabNoteAudio.ets) 均已接入。扫码不可用时，可手动输入电脑地址和配对码。
- 该版本的 [OH-Flutter 构建工具](https://gitcode.com/oh-flutter/flutter_flutter/blob/bb9d925b9ef471de9a13e266bf6567a390a98d1f/packages/flutter_tools/lib/src/isolated/native_assets/targets.dart) 将 OHOS 以 Linux 目标传入第三方构建钩子。`pubspec.yaml` 为这个目标配置 SQLite 动态加载，[entry 模块](ohos/entry/oh-package.json5) 依赖 `sqlite3-native-library` 3.54.0。此配置在 Linux 主机运行测试时也会使用系统 SQLite。
- 在独立的 OH-Flutter 工作副本中运行 `flutter pub get` 和 `flutter build hap --debug --no-codesign --target-platform=ohos-arm64` 进行无签名编译。请检查 HAP 内的 `libs/arm64-v8a/libsqlite3.so` 和 `NativeAssetsManifest.json` 中的 SQLite 映射。上机调试要在本地签名，切勿提交密钥或带签名信息的 `build-profile.json5`。先用测试库验证新建、保存、重启、查询、备份恢复与同步。
- 在项目根目录用 Node.js 24 运行下列测试可检查通道调用、取消、权限拒绝、录音中断和资源释放。测试使用内存模拟的系统接口，尚未经过 ArkTS 编译或鸿蒙模拟器验证。

```sh
node test/harmony_capture_test.cjs
node test/harmony_audio_test.cjs
```

## 源码导航

| 功能 | 主要文件 |
| --- | --- |
| 应用入口与两端界面 | [main.dart](lib/main.dart) · [mobile.dart](lib/mobile.dart) · [desktop.dart](lib/desktop.dart) |
| 实验、样品与本机数据 | [model.dart](lib/model.dart) · [sample_data.dart](lib/sample_data.dart) · [migration.dart](lib/migration.dart) |
| 设备同步 | [sync_channel.dart](lib/sync_channel.dart) · [auto_sync.dart](lib/auto_sync.dart) |
| 仪器原件与归档 | [instrument_archive.dart](lib/instrument_archive.dart) · [instrument_io.dart](lib/instrument_io.dart) |
| 备份与导出 | [backup.dart](lib/backup.dart) · [report.dart](lib/report.dart) |
| 自动化测试 | [test/](test/) |

# LabNote · 实验记录本

在实验室用 Android 手机记录工艺、拍照和录音，回到办公室用 Windows 电脑整理原始数据、比较样品、导出报告。两端都能离线使用，回到同一局域网后再同步，无需注册账号或搭建常驻服务器。

[在线使用手册](docs/manual.md) · [下载离线图文手册](https://github.com/haonanqumingz/LabNote/releases/download/v2.4.0/LabNote-2.4.0-Manual.html) · [更新说明与文件校验值](https://github.com/haonanqumingz/LabNote/releases/tag/v2.4.0) · [全部版本](https://github.com/haonanqumingz/LabNote/releases)

## 下载安装

**升级前请在手机和电脑上分别[备份并校验](#备份与换机)。** 两端都更新到 v2.4.0，确认原有项目、样品和附件齐全后再同步。删除和恢复操作也会同步。

| 平台 | v2.4.0 正式版 | 备用下载（第三方） | 安装方法 |
| --- | --- | --- | --- |
| Android 7.0 及以上 | [**下载 Android APK**](https://github.com/haonanqumingz/LabNote/releases/download/v2.4.0/LabNote-2.4.0-Android.apk) | [备用 APK](https://gh-proxy.com/https://github.com/haonanqumingz/LabNote/releases/download/v2.4.0/LabNote-2.4.0-Android.apk) | 在手机上打开 APK，已有旧版时选「更新」。如提示先卸载，请取消并保留旧版数据。 |
| Windows x64 | [**下载 Windows 便携版 ZIP**](https://github.com/haonanqumingz/LabNote/releases/download/v2.4.0/LabNote-2.4.0-Windows-x64.zip) | [备用 ZIP](https://gh-proxy.com/https://github.com/haonanqumingz/LabNote/releases/download/v2.4.0/LabNote-2.4.0-Windows-x64.zip) | 退出旧版，完整解压到新目录，打开 `Windows` 文件夹中的 `LabNote.exe`。保留同目录的 DLL 和 `data` 文件夹。 |

<details>
<summary>手机扫码下载 Android v2.4.0</summary>

| GitHub 直连 | 备用下载（gh-proxy.com） |
| --- | --- |
| <img src="docs/screenshots/android-download.png" width="212" alt="GitHub 直连下载 APK"> | <img src="docs/screenshots/android-alternate.png" width="212" alt="通过第三方备用线路下载 APK"> |

这两个码仅用于下载 APK。配对时请扫描自己电脑「设备同步」页面生成的一次性二维码。

</details>

从 v2.0.8 或更早版本升级时，首次启动会复制旧库并核对附件，请预留空间。旧版保留升级前的库，无法看到新记录，请避免两边交替录入。v2.3.0 正式版和 v2.2.0、v2.3.x 试用版沿用现有 v9 实验库。

如果 GitHub 下载缓慢，可选择上表的备用线路。浏览器下载后，请与[发布页的 SHA-256](https://github.com/haonanqumingz/LabNote/releases/tag/v2.4.0) 核对，一致后再安装。

HarmonyOS 暂时只提供[工程源码与验证说明](#鸿蒙开发与验证)，本次没有发布鸿蒙安装包。

## v2.4.0 更新内容

| 常用操作 | 在哪里找到 |
| --- | --- |
| 继续记录 | 打开「项目」就能看到最近使用的样品卡片，手机可左右滑动。点「记录下一步」直接填写。 |
| 看进度、找样品 | 项目内的样品列表可以按状态筛选，支持卡片和精简列表。跨项目查找时进入「样品库」，可按项目、位置筛选或按母片归组。 |
| 调整流程 | 工艺单上添加和排序模块，展开模块后添加和排序步骤，进入步骤再选择配方。点步骤可直接修改参数、加备注或图片，未完成的输入自动保存在本机。 |
| 返工与补做 | 打开步骤菜单「再做一次」。重做时可自选范围，原记录按轮次保留。补做时，每次操作排在所属记录后面，累计值按轮计算。 |
| 复用模板 | 在「Flow 库」管理流程、模块、步骤和配方。原有项目方案仍可在项目右上角「⋮ → 已有项目方案」中查看、编辑和套用。 |
| 找对比结论 | 电脑左侧、手机底部都能进入「样品对比」。以前的实验分组与新保存的结论统一列在「已保存的对比」。 |
| Windows 快速搜索 | 浏览时按 Ctrl+K，查找项目、样品、流程、模块、步骤或配方。用上下键选择，回车打开。弹窗和编辑页中暂停快捷搜索。 |

## 检查更新与备用下载

Windows 点右上角「检查更新」，Android 点「我的」→「检查更新」。发现新版后，可点「下载更新」直连 GitHub，或点「备用下载」通过第三方 gh-proxy.com 获取同一份公开安装包。只有主动选择备用线路时才会联系该服务，不上传实验数据。

版本信息、文件大小和 SHA-256 均直接从 GitHub 获取。两条线路都会自动校验安装包，校验失败会停止安装。如果连版本信息都查不到，请更换网络或使用上方链接手动下载。

## 项目和样品管理

| 想做什么 | 操作方法 |
| --- | --- |
| 给整个项目改名 | 进入「项目」页，点项目名旁的「⋮」，手机也可长按项目名。选「编辑项目」可修改名称、研究目的和颜色。样品、方案、独立实验及已保存的对比会一起更新。 |
| 暂时收起项目 | 选「归档项目」，项目会从日常列表和提醒中隐藏。需要继续时，展开「项目」页的「已归档项目」，点「⋮」→「取消归档」。 |
| 修改样品编号 | 点样品卡片右上角「⋮」→「编辑样品」。可修改材料、批次、母片和备注，用曾用编号仍能找到这片样品。 |
| 给新样品套用同一方案 | 选「复制样品方案」并输入新编号。新样品从零进度开始，原片的记录、附件和封面留在原片。 |
| 把样品移到另一个项目 | 先保存涉及多片样品的草稿，再选「移动到其他项目」。工艺、进度、返工历史和附件随样品移动。共同做过的步骤在两个项目中各自保留，之后独立编辑。 |
| 删除或找回项目、样品 | 选「删除项目」或「删除样品」，核对影响范围后移入回收站。电脑从「设置」、手机从「我的」打开「回收站」恢复。若两者都已删除，先恢复项目，再恢复样品。 |

例如，S01 和 S02 一起做了清洗，随后单独删除 S01。S02 仍保留这次清洗。即使后来修改了 S02 的清洗参数，从回收站恢复 S01 时也能找回它原来的参数。

## 日常记录与对比

- **按项目管理样品。** 先建项目、添加样品，再选择工艺方案或直接记录。每片样品独立显示进度，步骤可以跳着记、补记或在中间插入。
- **只返工需要重做的步骤。** 支持单步、整段和自选范围。保留每次执行的参数与附件，导出时可以选当前工艺或完整履历。
- **手机快捷录音。** 工艺和随记表单里可以拍照、录音、试听和恢复中断的录音。取消新建计时和单独登记仪器的入口，历史记录仍可查看。
- **电脑关联原始文件。** 点开已保存的工艺步骤，选择或拖入文件、文件夹。重做工艺后，原件仍归属当时的记录。
- **跨项目对比。** 从多个项目选取样品，核对工艺与参数差异，保存对比结论。

## 界面预览

| Windows 项目总览 | Android 项目样品列表 |
| :---: | :---: |
| <img src="docs/screenshots/v240-windows.png" alt="从最近使用的样品卡片继续记录，或打开项目" width="690"> | <img src="docs/screenshots/v240-phone.png" alt="按状态筛选样品，在卡片上查看工艺进度" width="245"> |

[电脑工艺单与补做记录](docs/screenshots/v240-sheet.png) · [手机跨项目样品库](docs/screenshots/v240-catalog.png) · [手机样品对比](docs/screenshots/v240-compare.png) · [Windows 快速搜索](docs/screenshots/v240-search.png)

预览由 v2.4.0 界面测试生成，项目和样品均为示例。

## 记录一次实验

1. 在「项目」页点「新建项目」，填写项目名称。添加样品 `S01` 和 `S02`，可以先选工艺方案，也可以直接记录。
2. 两片一起清洗时，在 S01 打开这一步，在「适用样品」中同时选中 S02，填好实际参数后保存。单独检查 S01 时只选 S01。
3. 在手机上点「录音」→「开始录音」→「停止并添加」，试听后点「保存记录」。只想记现象时可写「随记」，保留下一步的进度。
4. 如果 S01 只需重做第 2 和第 4 步，打开第 2 步的「⋮ → 再做一次」，点「仅当前步骤」后再勾选第 4 步，点「确认再做」。第 3 步和 S02 的进度保持不变。
5. 在样品详情点「导出工艺」，选择 CSV 或 HTML。可用 Excel 整理参数，也可以在浏览器中把 HTML 打印成 PDF。

## 配对与同步

**只配对自己的设备。** 首次同步会合并两端的记录和附件。分享软件时只需分发安装包，每位使用者独立保存和配对自己的实验库。

1. 手机和电脑接入可以互相访问的局域网。电脑点「设置」→「设备同步」，选择手机能访问的地址，点「生成配对二维码」。
2. 手机点「我的」→「设备同步」→「扫描电脑配对码」。核对两端的六位数字，完全一致后在电脑上确认。
3. 需要自动同步时，在两端开启「连接后自动同步」。保持电脑运行、手机上的 LabNote 在前台。也可手动同步，完成后查看上次成功时间。
4. 若两端分别改了同一条记录，留意「冲突副本」。连接失败时，检查地址、网络隔离和 Windows 防火墙对受信任专用网络 TCP 48536 端口的设置。

## 仪器文件归档

仪器电脑无需安装 LabNote。将原件带回办公室，在工艺单展开已完成的步骤，点「记录详情与附件」，再选「添加文件」「关联文件夹」，也可把多个文件或一个文件夹拖入窗口。核对样品、步骤和文件清单后再确认。

| 文件位置 | 选择 | 保存结果 |
| --- | --- | --- |
| U 盘 | 复制归档 | 把文件复制到电脑并校验，保留 U 盘原件 |
| 电脑固定目录 | 原位关联 | 沿用原位置。文件夹后续新增的文件需另行添加 |

手机同步文件清单，原件和本机路径留在电脑上。文件移动后，在步骤详情的文件菜单中选择「核对或重新定位」。旧版仪器登记可从电脑「设置」→「数据归档」查看并补充原件。

## 备份与换机

同步会传递删除操作。请将实验库和仪器原件分别备份。

- **实验库**　先保存草稿。手机从「我的」、电脑从「设置」打开「备份与恢复」，点「备份全部实验」。将 `.labnote` 文件另存到应用之外，再用「仅校验备份」检查。备份包含已保存的记录、照片、录音、模板、返工历史、回收站和文件清单。
- **仪器原件**　另外复制「仪器原件」和所有原位关联目录。请单独保存样品封面原图。草稿、封面和配对信息留在本机。

换机时先恢复实验库，再重新定位原件、配对设备。升级后可从项目的「样品库」打开原样品。有旧实验或尚未归属样品的记录时，从电脑「设置」或手机「我的」进入「旧版与待归属记录」。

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

收到邀请并安装后，在「备份与恢复 → 邀请测试说明」里查看步骤。建议用虚构实验测试拍照、录音、重启后找回记录，以及导出并校验备份。配对会合并双方实验和附件，仅在自己的空白测试库之间尝试。反馈模板只包含版本和空白问题项，请勿发送真实备份、配对码或未遮挡的截图。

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
| 项目、样品和工艺 | [notebook_home.dart](lib/notebook_home.dart) · [flow_projects.dart](lib/flow_projects.dart) · [flow_detail.dart](lib/flow_detail.dart) · [flow.dart](lib/flow.dart) |
| 项目和样品管理 | [management_menu.dart](lib/management_menu.dart) · [project_management.dart](lib/project_management.dart) · [trash.dart](lib/trash.dart) |
| Flow 库与样品对比 | [flow_library.dart](lib/flow_library.dart) · [template_usage.dart](lib/template_usage.dart) · [sample_process_view.dart](lib/sample_process_view.dart) |
| 现场记录与文件关联 | [flow_entry.dart](lib/flow_entry.dart) · [media.dart](lib/media.dart) · [step_files.dart](lib/step_files.dart) |
| 样品卡片与新手引导 | [desktop_sample_library.dart](lib/desktop_sample_library.dart) · [help.dart](lib/help.dart) · [手册正文](docs/manual.md) |
| 版本检查与下载 | [updates.dart](lib/updates.dart) · [update_dialog.dart](lib/update_dialog.dart) |
| 实验、样品与本机数据 | [model.dart](lib/model.dart) · [sample_data.dart](lib/sample_data.dart) · [migration.dart](lib/migration.dart) |
| 设备同步 | [sync_channel.dart](lib/sync_channel.dart) · [auto_sync.dart](lib/auto_sync.dart) |
| 仪器原件与归档 | [instrument_archive.dart](lib/instrument_archive.dart) · [instrument_io.dart](lib/instrument_io.dart) |
| 备份与导出 | [backup.dart](lib/backup.dart) · [report.dart](lib/report.dart) |
| 自动化测试 | [test/](test/) |

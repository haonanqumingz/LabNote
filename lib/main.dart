import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'desktop.dart';
import 'backup.dart';
import 'backup_page.dart' show pickBackupFile;
import 'mobile.dart';
import 'device_files.dart';
import 'lab_platform.dart';
import 'model.dart';
import 'migration.dart';
import 'sync.dart' show SyncScope;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _OpenNotebook());
}

class _OpenNotebook extends StatefulWidget {
  const _OpenNotebook();
  @override
  State<_OpenNotebook> createState() => _OpenNotebookState();
}

class _OpenNotebookState extends State<_OpenNotebook> {
  LabStore? store;
  bool busy = true, canRepair = false;
  String text = '正在打开实验库…';

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open({bool chooseFile = false}) async {
    File? source;
    final last = text;
    setState(() {
      busy = true;
      text = chooseFile ? '请选择完整的 .labnote 备份' : '正在打开实验库…';
    });
    try {
      if (chooseFile) {
        source = await pickBackupFile();
        if (source == null) {
          text = last;
          return;
        }
      }
      final base = await DeviceFiles.current.support();
      final folder = LabPlatform.current.desktop
          ? Directory(
              p.join(
                (await getApplicationDocumentsDirectory()).path,
                'LabNote',
                '实验记录',
              ),
            )
          : null;
      final opened = await openApplicationNotebook(
        base,
        archiveDir: folder,
        repairBackup: source,
        progress: (message) {
          if (mounted) setState(() => text = message);
        },
      );
      if (!mounted) {
        opened.dispose();
        return;
      }
      store = opened;
      if (LabPlatform.current.desktop) startDailyBackup(opened);
    } catch (e) {
      canRepair = chooseFile || e is UpgradeMediaIssue;
      text = switch (e) {
        StateError() => e.message,
        FormatException() => e.message,
        _ => '请保留原数据，检查剩余存储空间与文件权限后再试。\n\n$e',
      };
    } finally {
      if (LabPlatform.current.mobile && source != null) {
        try {
          await source.delete();
        } on FileSystemException {
          // The system can reclaim this temporary copy.
        }
      }
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (store != null) return LabNoteApp(store: store!);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (busy)
                      const CircularProgressIndicator()
                    else
                      const Text('实验库尚未打开', style: TextStyle(fontSize: 20)),
                    const SizedBox(height: 18),
                    SelectableText(text),
                    if (!busy) ...[
                      const SizedBox(height: 16),
                      if (canRepair)
                        FilledButton(
                          onPressed: () => _open(chooseFile: true),
                          child: const Text('从备份补回附件'),
                        ),
                      TextButton(
                        onPressed: () => _open(),
                        child: const Text('重新检查'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class LabNoteApp extends StatelessWidget {
  const LabNoteApp({super.key, required this.store});
  final LabStore store;
  ThemeData _theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: const Color(0xff007964),
          brightness: brightness,
        ).copyWith(
          primary: dark ? const Color(0xff69dfc1) : const Color(0xff007964),
          surface: dark ? const Color(0xff192322) : Colors.white,
        );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: LabPlatform.current.desktop ? 'Microsoft YaHei UI' : null,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dark ? const Color(0xff263130) : const Color(0xfff4f7f7),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(60, 44),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SyncScope(
    store: store,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'LabNote',
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('zh', 'CN')],
      locale: const Locale('zh', 'CN'),
      home: ListenableBuilder(
        listenable: store,
        builder: (context, child) => LabPlatform.current.desktop
            ? DesktopShell(store: store, guideOnLaunch: true)
            : MobileShell(store: store, guideOnLaunch: true),
      ),
    ),
  );
}

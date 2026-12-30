import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'lab_platform.dart';

// The runner has one drop channel per window. A dialog can temporarily
// cover an inline editor, so restore the previous target when it closes.
mixin WindowsFileDrop<T extends StatefulWidget> on State<T> {
  static const _channel = MethodChannel('org.labnote/step-files');
  static final _targets = <WindowsFileDrop>[];
  static bool _enabled = false;
  bool get dropsEnabled => _enabled && _targets.contains(this);
  Future<void> onFilesDropped(List<String> paths);

  @override
  void initState() {
    super.initState();
    if (!LabPlatform.current.desktop) return;
    _targets.add(this);
    if (_targets.length != 1) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'drop' || _targets.isEmpty) return;
      final target = _targets.last;
      if (!target.mounted || ModalRoute.isCurrentOf(target.context) != true)
        return;
      await target.onFilesDropped(List<String>.from(call.arguments));
    });
    _enable(true);
  }

  static Future<void> _enable(bool accept) async {
    try {
      await _channel.invokeMethod<void>('acceptDrops', accept);
      if (accept && _targets.isNotEmpty) {
        _enabled = true;
        for (final target in _targets) {
          target.setState(() {});
        }
      }
    } on MissingPluginException {
      // File pickers also work in a host without the Windows runner.
    } on PlatformException {
      // Keep the picker available if the OS did not enable drops.
    }
  }

  @override
  void dispose() {
    if (_targets.remove(this) && _targets.isEmpty) {
      _channel.setMethodCallHandler(null);
      _enabled = false;
      _enable(false);
    }
    super.dispose();
  }
}

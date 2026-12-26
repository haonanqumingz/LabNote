import 'dart:io';
import 'package:flutter/foundation.dart';

enum LabPlatform {
  android('Android'),
  harmony('HarmonyOS'),
  windows('Windows'),
  other('其他设备');

  const LabPlatform(this.label);
  final String label;

  static LabPlatform fromSystem(String os) => switch (os) {
    'android' => android,
    'ohos' => harmony,
    'windows' => windows,
    _ => other,
  };

  static final _host = fromSystem(Platform.operatingSystem);
  @visibleForTesting
  static LabPlatform? debugOverride;
  static LabPlatform get current =>
      kDebugMode ? (debugOverride ?? _host) : _host;

  bool get desktop => this == windows;

  bool get mobile => this == android || this == harmony;
}

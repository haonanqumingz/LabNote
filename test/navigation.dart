import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/actions.dart';
import 'package:labnote/desktop.dart';
import 'package:labnote/mobile.dart';
import 'package:labnote/notebook_home.dart';

Future<void> pressNav(WidgetTester t, Finder f) async {
  await t.ensureVisible(f.first);
  await t.pumpAndSettle();
  await t.tap(f.first);
  await t.pumpAndSettle();
}

bool get _phone => find.byType(MobileShell).evaluate().isNotEmpty;

Future<void> openSettings(WidgetTester t) async {
  await t.pumpAndSettle();
  if (find.byType(NotebookSettings).evaluate().isNotEmpty) return;
  if (_phone) {
    await pressNav(t, find.text('我的'));
    return;
  }
  final menu = find.byTooltip('导航菜单');
  if (menu.evaluate().isNotEmpty) await pressNav(t, menu);
  await pressNav(t, find.byTooltip('设置'));
}

Future<void> openLegacy(WidgetTester t) async {
  await t.pumpAndSettle();
  if (find.byTooltip('按样品浏览').evaluate().isNotEmpty) return;
  await openSettings(t);
  await pressNav(t, find.text('旧版与待归属记录'));
}

Future<void> openCurrent(WidgetTester t) async {
  final store = _phone
      ? t.widget<MobileShell>(find.byType(MobileShell)).store
      : t.widget<DesktopShell>(find.byType(DesktopShell)).store;
  final id = store.current!.id;
  await openLegacy(t);
  await pressNav(t, find.byKey(ValueKey(('legacy', id))));
}

Future<void> browseHistory(WidgetTester t, {String? project}) async {
  await openLegacy(t);
  await pressNav(t, find.byTooltip('按样品浏览'));
  if (project != null) {
    await pressNav(t, find.byTooltip('切换项目'));
    await pressNav(t, find.widgetWithText(CheckedPopupMenuItem<int>, project));
  }
}

// Exercise the editor still used to resume pre-upgrade experiment drafts.
Future<void> openLegacyEditor(WidgetTester t) async {
  final shell = find.byType(_phone ? MobileShell : DesktopShell);
  final store = _phone
      ? t.widget<MobileShell>(shell).store
      : t.widget<DesktopShell>(shell).store;
  unawaited(editExperiment(t.element(shell), store));
  await t.pumpAndSettle();
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:morg/about_screen.dart';
import 'package:morg/error_log.dart';
import 'package:morg/main.dart';
import 'package:morg/settings_screen.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../helpers.dart';

void main() {
  testWidgets('settings show the version and the developer', (tester) async {
    PackageInfo.setMockInitialValues(
      appName: 'Morg',
      packageName: 'dev.morg.morg',
      version: '1.2.3',
      buildNumber: '24',
      buildSignature: '',
    );
    await pumpApp(tester, const SettingsScreen());
    await tester.scrollUntilVisible(
      find.text('About Morg'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester);
    expect(find.text('Version 1.2.3 (24)'), findsOneWidget);
    await tester.tap(find.text('About Morg'));
    await settle(tester);
    expect(find.text('Developed by Crag'), findsOneWidget);
    expect(find.text('Source code'), findsOneWidget);
    expect(find.text('Report a problem'), findsOneWidget);
    expect(find.text('Error log'), findsOneWidget);
    expect(find.text('Licenses'), findsOneWidget);
  });

  testWidgets('the error log shows recorded errors, newest first', (
    tester,
  ) async {
    final folder = (await tester.runAsync(temporaryFolder))!;
    addTearDown(() => folder.deleteSync(recursive: true));
    errorLog.open(folder);
    errorLog.record(StateError('first'), null, context: 'test');
    errorLog.record(StateError('second'), StackTrace.current, context: 'test');
    await pumpApp(tester, const ErrorLogScreen());
    await settle(tester);
    final shown = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .map((text) => text.data!)
        .toList();
    expect(shown, hasLength(2));
    expect(shown.first, contains('Bad state: second'));
    expect(shown.last, contains('Bad state: first'));
  });

  testWidgets('the home screen opens About', (tester) async {
    await pumpApp(tester, const HomeScreen());
    await tester.tap(find.byTooltip('About Morg'));
    await settle(tester);
    expect(find.byType(AboutScreen), findsOneWidget);
  });
}

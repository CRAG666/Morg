import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:morg/main.dart';

import '../helpers.dart';

const _drive = 'content://com.google.android.apps.docs.storage/tree/notes';

Future<List<String>> removeDrive(
  WidgetTester tester, {
  required bool granted,
  required Map<String, String> workspaces,
}) async {
  final released = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('saf_util'),
    (call) async => switch (call.method) {
      'hasPersistedPermission' => granted,
      'releasePersistedPermission' =>
        granted
            ? released.add(call.arguments['uri'] as String)
            : throw PlatformException(
                code: 'PluginError',
                message: 'No persistable permission grants found',
              ),
      _ => null,
    },
  );
  final controller = await pumpApp(tester, const HomeScreen());
  await tester.runAsync(() async {
    for (final MapEntry(:key, :value) in workspaces.entries) {
      await controller.setWorkspace(key, value);
    }
  });
  await settle(tester);
  await tester.longPress(find.text('Drive'));
  await settle(tester);
  await tester.tap(find.text('Remove'));
  await settle(tester);
  await tester.tap(find.text('Remove').last);
  await settle(tester);
  return released;
}

class _FolderPicker extends FilePickerPlatform {
  _FolderPicker(this.folder);

  final String folder;
  var opened = 0;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    opened++;
    return folder;
  }
}

Future<_FolderPicker> _pickFolder(String folder) async {
  final previous = FilePickerPlatform.instance;
  addTearDown(() => FilePickerPlatform.instance = previous);
  return FilePickerPlatform.instance = _FolderPicker(folder);
}

Future<void> _createWorkspace(WidgetTester tester, String name) async {
  await tester.tap(find.text('Add workspace'));
  await settle(tester);
  await tester.tap(find.text('New workspace'));
  await settle(tester);
  await tester.enterText(find.byType(TextField), name);
  await tester.tap(find.text('Create'));
  await settle(tester);
}

void main() {
  testWidgets('a new workspace gets its own folder and index', (tester) async {
    final parent = (await tester.runAsync(temporaryFolder))!;
    addTearDown(() => parent.deleteSync(recursive: true));
    mockSupportDirectory(parent.path);
    await _pickFolder(parent.path);
    final controller = await pumpApp(tester, const HomeScreen());
    await _createWorkspace(tester, 'Research');
    final folder = '${parent.path}/Research';
    expect(controller.value.config.workspaces['Research'], folder);
    final index = File('$folder/index.norg');
    expect(index.existsSync(), isTrue);
    expect(index.readAsStringSync(), startsWith('@document.meta'));
  });

  testWidgets('a new workspace never takes the name of another one', (
    tester,
  ) async {
    final picker = await _pickFolder('/nowhere');
    final controller = await pumpApp(tester, const HomeScreen());
    await tester.runAsync(() => controller.setWorkspace('notes', '/notes'));
    await settle(tester);
    await _createWorkspace(tester, 'notes');
    expect(picker.opened, 0);
    expect(controller.value.config.workspaces['notes'], '/notes');
    expect(find.text('A workspace named notes already exists'), findsOneWidget);
  });

  testWidgets('a workspace name cannot contain a slash', (tester) async {
    final picker = await _pickFolder('/nowhere');
    final controller = await pumpApp(tester, const HomeScreen());
    await _createWorkspace(tester, 'notes/work');
    expect(picker.opened, 0);
    expect(controller.value.config.workspaces, isEmpty);
  });

  testWidgets('a Drive workspace whose permission was lost is removed', (
    tester,
  ) async {
    await removeDrive(tester, granted: false, workspaces: {'Drive': _drive});
    expect(find.text('Drive'), findsNothing);
  });

  testWidgets('removing a Drive workspace releases its permission', (
    tester,
  ) async {
    final released = await removeDrive(
      tester,
      granted: true,
      workspaces: {'Drive': _drive},
    );
    expect(find.text('Drive'), findsNothing);
    expect(released, [_drive]);
  });

  testWidgets('a folder shared with another workspace keeps its permission', (
    tester,
  ) async {
    final released = await removeDrive(
      tester,
      granted: true,
      workspaces: {'Drive': _drive, 'Drive copy': _drive},
    );
    expect(find.text('Drive'), findsNothing);
    expect(find.text('Drive copy'), findsOneWidget);
    expect(released, isEmpty);
  });
}

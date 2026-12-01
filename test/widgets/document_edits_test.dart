import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:morg/document_screen.dart';
import 'package:morg/workspace/store.dart';

import '../helpers.dart';

class _CloudStore extends MemoryStore {
  _CloudStore(super.location, super.files, {this.delay = Duration.zero});

  final Duration delay;
  var failWrites = 0;
  var slowExists = false;

  @override
  bool get persistent => true;

  @override
  Future<void> writeBytes(String path, Uint8List bytes) async {
    await Future<void>.delayed(delay);
    if (failWrites > 0) {
      failWrites--;
      throw const FileSystemException('offline');
    }
    await super.writeBytes(path, bytes);
  }

  @override
  Future<bool> exists(String path) async {
    if (slowExists) await Future<void>.delayed(const Duration(seconds: 2));
    return super.exists(path);
  }
}

Finder _text(String text) => find.textContaining(text, findRichText: true);

// Opens the note from a first screen, so it can be left with Back.
Future<void> _open(WidgetTester tester, NoteStore store, String path) async {
  await pumpApp(
    tester,
    Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => DocumentScreen(note: NoteRef(store, path)),
            ),
          ),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await settle(tester);
}

Future<void> _wait(WidgetTester tester, Duration time) async {
  await tester.pump(time);
  await settle(tester);
}

// Frames without letting slow store calls finish (settle advances the clock by seconds).
Future<void> _frames(WidgetTester tester, [int count = 6]) async {
  for (var frame = 0; frame < count; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('a note deleted while a save is running stays deleted', (
    tester,
  ) async {
    final store = _CloudStore('cloud', {
      'n.norg': '* ( ) Alpha\n',
    }, delay: const Duration(seconds: 2));
    await _open(tester, store, 'n.norg');
    await tester.drag(_text('Alpha'), const Offset(600, 0));
    await _frames(tester, 3);
    await tester.tap(find.byTooltip('Show menu'));
    await _frames(tester);
    await tester.tap(find.text('Delete note'));
    await _frames(tester);
    // Confirm as soon as asked; Morg only asks once the running save is done.
    if (find.text('Delete').evaluate().isEmpty) {
      await tester.pump(const Duration(seconds: 2));
      await _frames(tester);
    }
    await tester.tap(find.text('Delete').last);
    await _wait(tester, const Duration(seconds: 3));
    expect(await store.exists('n.norg'), isFalse);
  });

  testWidgets('Undo on a notice undoes only the change it announced', (
    tester,
  ) async {
    final store = _CloudStore('cloud', {
      'n.norg': '* ( ) Alpha\n* ( ) Bravo\n* ( ) Charlie\n',
    }, delay: const Duration(seconds: 2));
    await pumpApp(tester, DocumentScreen(note: NoteRef(store, 'n.norg')));
    await tester.drag(_text('Charlie'), const Offset(-600, 0));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.drag(_text('Alpha'), const Offset(600, 0));
    await _wait(tester, const Duration(seconds: 5));
    final ticked = await store.read('n.norg');
    if (find.text('Undo').evaluate().isNotEmpty) {
      await tester.tap(find.text('Undo'));
      await _wait(tester, const Duration(seconds: 5));
    }
    expect(await store.read('n.norg'), ticked);
    expect(ticked, contains('(x) Alpha'));
  });

  testWidgets('a failed save is reported, not hidden by the notice', (
    tester,
  ) async {
    final store = _CloudStore('cloud', {'n.norg': '* ( ) Alpha\n* ( ) Bravo\n'})
      ..failWrites = 1;
    await pumpApp(tester, DocumentScreen(note: NoteRef(store, 'n.norg')));
    await tester.drag(_text('Bravo'), const Offset(-600, 0));
    await _wait(tester, const Duration(milliseconds: 500));
    expect(find.textContaining('Could not save'), findsOneWidget);
  });

  testWidgets('an unsaved edit survives a visit to a linked note', (
    tester,
  ) async {
    final store = _CloudStore('cloud', {
      'a.norg': '* ( ) Alpha\n  Go to {:b:}[Bee] now.\n',
      'b.norg': '* In B\n',
    })..failWrites = 1;
    await pumpApp(tester, DocumentScreen(note: NoteRef(store, 'a.norg')));
    await tester.drag(_text('Alpha'), const Offset(600, 0));
    await settle(tester);
    await tester.tapOnText(find.textRange.ofSubstring('Bee'));
    await settle(tester);
    await tester.pageBack();
    await settle(tester);
    await tester.tap(find.byTooltip('Show menu'));
    await settle(tester);
    await tester.tap(find.text('Edit'));
    await settle(tester);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, contains('(x) Alpha'));
  });

  testWidgets('an inline edit whose save fails after Back is reported', (
    tester,
  ) async {
    final store = _CloudStore('cloud', {
      'n.norg': '* A\n  First paragraph.\n',
    }, delay: const Duration(seconds: 2))..failWrites = 1;
    await _open(tester, store, 'n.norg');
    await tester.tap(_text('First paragraph').first);
    await tester.pump(const Duration(milliseconds: 300));
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '  First paragraph, edited.',
        selection: TextSelection.collapsed(offset: 26),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pageBack();
    await _frames(tester, 10);
    expect(find.byType(DocumentScreen), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    await _frames(tester);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Could not save'), findsOneWidget);
  });

  testWidgets('leaving while a missing link is checked does not throw', (
    tester,
  ) async {
    final store = _CloudStore('cloud', {
      'a.norg': '* Alpha\n  Go to {:missing:}[Gone] now.\n',
    })..slowExists = true;
    await _open(tester, store, 'a.norg');
    await tester.tapOnText(find.textRange.ofSubstring('Gone'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pageBack();
    await _frames(tester, 10);
    expect(find.byType(DocumentScreen), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    await _frames(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping another element while editing opens it', (tester) async {
    final store = _CloudStore('cloud', {
      'n.norg':
          '@document.meta\nupdated: 2026-01-01T00:00:00+0000\n@end\n'
          '* First\n  First paragraph.\n* Second\n  Second paragraph.\n',
    });
    await pumpApp(tester, DocumentScreen(note: NoteRef(store, 'n.norg')));
    await tester.tap(_text('Second paragraph').first);
    await tester.pump(const Duration(milliseconds: 300));
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '  Second paragraph, edited.',
        selection: TextSelection.collapsed(offset: 27),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(_text('First paragraph').first);
    await settle(tester);
    final editors = tester.widgetList<EditableText>(find.byType(EditableText));
    expect(editors.map((editor) => editor.controller.text), [
      '  First paragraph.',
    ]);
    expect(await store.read('n.norg'), contains('Second paragraph, edited.'));
  });

  testWidgets('a held tap opens a task while another one is edited', (
    tester,
  ) async {
    final store = _CloudStore('cloud', {
      'n.norg':
          '* Week\n  - ( ) First task\n  - ( ) Second task\n'
          '  - ( ) Third task\n',
    });
    await pumpApp(tester, DocumentScreen(note: NoteRef(store, 'n.norg')));
    await tester.tap(_text('Second task').first);
    await tester.pump(const Duration(milliseconds: 300));
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '  - ( ) Second task, edited',
        selection: TextSelection.collapsed(offset: 27),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    // A finger rests on the screen for several frames before it lifts.
    final finger = await tester.startGesture(
      tester.getCenter(_text('Third task').first),
    );
    await _frames(tester, 2);
    await finger.up();
    await settle(tester);
    expect(tester.takeException(), isNull);
    final editors = tester.widgetList<EditableText>(find.byType(EditableText));
    expect(editors.map((editor) => editor.controller.text), [
      '  - ( ) Third task',
    ]);
    expect(await store.read('n.norg'), contains('Second task, edited'));
  });

  testWidgets('a held tap opens a task below an edit that adds a line', (
    tester,
  ) async {
    final store = _CloudStore('cloud', {
      'n.norg':
          '* Week\n  - ( ) First task\n  - ( ) Second task\n'
          '  - ( ) Third task\n',
    });
    await pumpApp(tester, DocumentScreen(note: NoteRef(store, 'n.norg')));
    await tester.tap(_text('First task').first);
    await tester.pump(const Duration(milliseconds: 300));
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '  - ( ) First task\n  - ( ) Added task',
        selection: TextSelection.collapsed(offset: 37),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    final finger = await tester.startGesture(
      tester.getCenter(_text('Third task').first),
    );
    await _frames(tester, 2);
    await finger.up();
    await settle(tester);
    expect(tester.takeException(), isNull);
    final editors = tester.widgetList<EditableText>(find.byType(EditableText));
    expect(editors.map((editor) => editor.controller.text), [
      '  - ( ) Third task',
    ]);
    expect(await store.read('n.norg'), contains('Added task'));
  });
}

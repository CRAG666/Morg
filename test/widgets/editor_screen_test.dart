import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:morg/editor_screen.dart';
import 'package:re_editor/re_editor.dart';

import '../helpers.dart';

// Long enough for the line-virtualized editor.
final _padding = '\n' * 2000;

Future<void> _open(
  WidgetTester tester,
  String source, {
  Future<void> Function(String source)? onSave,
}) => pumpApp(
  tester,
  EditorScreen(
    title: 'note',
    source: source,
    onSave: onSave ?? (_) async {},
    completions: (query) => [':notes:', ':other:'],
  ),
);

// What Android's keyboard sends: a text delta to the focused input client.
Future<void> _imeInsert(
  WidgetTester tester, {
  required String oldText,
  required String inserted,
  required int offset,
}) async {
  final setClient = tester.testTextInput.log.lastWhere(
    (call) => call.method == 'TextInput.setClient',
  );
  final client = (setClient.arguments as List<Object?>)[0]! as int;
  final end = offset + inserted.length;
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.textInput.name,
    SystemChannels.textInput.codec.encodeMethodCall(
      MethodCall('TextInputClient.updateEditingStateWithDeltas', [
        client,
        {
          'deltas': [
            {
              'oldText': oldText,
              'deltaText': inserted,
              'deltaStart': offset,
              'deltaEnd': offset,
              'selectionBase': end,
              'selectionExtent': end,
              'selectionAffinity': 'TextAffinity.downstream',
              'selectionIsDirectional': false,
              'composingBase': -1,
              'composingExtent': -1,
            },
          ],
        },
      ]),
    ),
    (_) {},
  );
}

CodeLineEditingController _lines(WidgetTester tester) =>
    tester.widget<CodeEditor>(find.byType(CodeEditor)).controller!;

void main() {
  testWidgets('a note of normal size is edited in a text field', (
    tester,
  ) async {
    await _open(tester, 'short note');
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byType(CodeEditor), findsNothing);
  });

  testWidgets('a long note is edited line by line', (tester) async {
    await _open(tester, 'long$_padding');
    expect(find.byType(CodeEditor), findsOneWidget);
    await settle(tester);
  });

  testWidgets(
    'Enter continues a list item, tabs included, and ends an empty one',
    (tester) async {
      await _open(tester, '\t- ( ) item$_padding');
      final lines = _lines(tester);
      lines.selection = const CodeLineSelection.collapsed(index: 0, offset: 11);
      lines.applyNewLine();
      expect(lines.text, startsWith('\t- ( ) item\n\t- ( ) \n'));
      lines.applyNewLine();
      expect(lines.text, startsWith('\t- ( ) item\n\n'));
      await settle(tester);
    },
  );

  testWidgets('a long CRLF note keeps its line endings when saved', (
    tester,
  ) async {
    String? saved;
    await _open(
      tester,
      'a\r\nb${'\r\n' * 2000}',
      onSave: (source) async => saved = source,
    );
    final lines = _lines(tester);
    lines.selection = const CodeLineSelection.collapsed(index: 0, offset: 1);
    lines.replaceSelection('x');
    await tester.pump();
    await tester.tap(find.byTooltip('Save'));
    await settle(tester);
    expect(saved, 'ax\r\nb${'\r\n' * 2000}');
  });

  testWidgets('typing quotes in a long note does not pair them', (
    tester,
  ) async {
    await _open(tester, "don$_padding");
    await tester.tap(find.byType(CodeEditor));
    await tester.pump();
    final lines = _lines(tester);
    lines.selection = const CodeLineSelection.collapsed(index: 0, offset: 3);
    await tester.pump();
    await _imeInsert(tester, oldText: 'don', inserted: "'", offset: 3);
    await tester.pump();
    expect(lines.codeLines[0].text, "don'");
    await settle(tester);
  });

  testWidgets('edits show as unsaved until saved', (tester) async {
    String? saved;
    await _open(tester, 'text', onSave: (source) async => saved = source);
    expect(find.text('note'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'text more');
    await tester.pump();
    expect(find.text('note •'), findsOneWidget);
    await tester.tap(find.byTooltip('Save'));
    await settle(tester);
    expect(saved, 'text more');
    expect(find.text('note'), findsOneWidget);
  });

  testWidgets('a link suggestion completes the link and keeps the keyboard', (
    tester,
  ) async {
    await _open(tester, 'see {:no$_padding');
    await tester.tap(find.byType(CodeEditor));
    await tester.pump();
    final lines = _lines(tester);
    lines.selection = const CodeLineSelection.collapsed(index: 0, offset: 8);
    await tester.pump();
    await tester.tap(find.text(':notes:'));
    await tester.pump();
    expect(lines.codeLines[0].text, 'see {:notes:}');
    expect(lines.selection.extentOffset, 13);
    expect(tester.testTextInput.isVisible, isTrue);
    await settle(tester);
  });
}

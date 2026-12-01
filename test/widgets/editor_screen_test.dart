import 'package:flutter_test/flutter_test.dart';
import 'package:morg/editor_screen.dart';
import 'package:re_editor/re_editor.dart';

import '../helpers.dart';

Future<CodeLineEditingController> _open(
  WidgetTester tester,
  String source, {
  Future<void> Function(String source)? onSave,
}) async {
  await pumpApp(
    tester,
    EditorScreen(
      title: 'note',
      source: source,
      onSave: onSave ?? (_) async {},
      completions: (query) => [':notes:', ':other:'],
    ),
  );
  return tester.widget<CodeEditor>(find.byType(CodeEditor)).controller!;
}

void main() {
  testWidgets('Enter continues a list item and ends an empty one', (
    tester,
  ) async {
    final controller = await _open(tester, '  - ( ) item');
    controller.selection = const CodeLineSelection.collapsed(
      index: 0,
      offset: 12,
    );
    controller.applyNewLine();
    expect(controller.text, '  - ( ) item\n  - ( ) ');
    controller.applyNewLine();
    expect(controller.text, '  - ( ) item\n');
    await settle(tester);
  });

  testWidgets('edits show as unsaved until saved', (tester) async {
    String? saved;
    final controller = await _open(
      tester,
      'text',
      onSave: (source) async => saved = source,
    );
    expect(find.text('note'), findsOneWidget);
    controller.selection = const CodeLineSelection.collapsed(
      index: 0,
      offset: 4,
    );
    controller.replaceSelection(' more');
    await tester.pump();
    expect(find.text('note •'), findsOneWidget);
    await tester.tap(find.byTooltip('Save'));
    await settle(tester);
    expect(saved, 'text more');
    expect(find.text('note'), findsOneWidget);
  });

  testWidgets('a link suggestion completes the open link', (tester) async {
    final controller = await _open(tester, 'see {:no');
    controller.selection = const CodeLineSelection.collapsed(
      index: 0,
      offset: 8,
    );
    await tester.pump();
    await tester.tap(find.text(':notes:'));
    await tester.pump();
    expect(controller.text, 'see {:notes:}');
    expect(controller.selection.extentOffset, 13);
    await settle(tester);
  });
}

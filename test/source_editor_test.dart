import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:morg/source_editor.dart';

(String, int) enter(String line) {
  final cursor = line.length;
  final value = const ListContinuation().formatEditUpdate(
    TextEditingValue(
      text: line,
      selection: TextSelection.collapsed(offset: cursor),
    ),
    TextEditingValue(
      text: '$line\n',
      selection: TextSelection.collapsed(offset: cursor + 1),
    ),
  );
  return (value.text, value.selection.baseOffset);
}

void main() {
  test('lists, tasks and quotes continue on Enter', () {
    expect(enter('- (x) first'), ('- (x) first\n- ( ) ', 18));
    expect(enter('~~ second'), ('~~ second\n~~ ', 13));
    expect(enter('> quote'), ('> quote\n> ', 10));
  });

  test('an empty item ends the list', () {
    expect(enter('- '), ('', 0));
  });

  test('plain lines are left alone', () {
    expect(enter('plain'), ('plain\n', 6));
  });

  test('Enter right after a bullet keeps the item text', () {
    final value = const ListContinuation().formatEditUpdate(
      const TextEditingValue(
        text: '- foo',
        selection: TextSelection.collapsed(offset: 2),
      ),
      const TextEditingValue(
        text: '- \nfoo',
        selection: TextSelection.collapsed(offset: 3),
      ),
    );
    expect(value.text, endsWith('foo'));
    expect(value.text, startsWith('- '));
  });

  testWidgets('a cursor reported beyond the text does not break the editor', (
    tester,
  ) async {
    final controller = TextEditingController(text: '- (x) Develop');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: CompletionBar.forText(
            controller: controller,
            completions: (query) => [':notes:'],
          ),
        ),
      ),
    );
    controller.value = const TextEditingValue(
      text: '- (x) Develop {',
      selection: TextSelection.collapsed(offset: 40),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  test('a stale cursor from the keyboard does not break list continuation', () {
    final value = const ListContinuation().formatEditUpdate(
      const TextEditingValue(
        text: '- a',
        selection: TextSelection.collapsed(offset: 40),
      ),
      const TextEditingValue(
        text: '- ab',
        selection: TextSelection.collapsed(offset: 41),
      ),
    );
    expect(value.text, '- ab');
  });
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:morg/selection_group.dart';

void main() {
  testWidgets('a group holding the selection can stop being selectable', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    final enabled = ValueNotifier(true);
    addTearDown(enabled.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SelectionArea(
            child: ValueListenableBuilder(
              valueListenable: enabled,
              builder: (context, enabled, _) => ListView(
                children: [
                  for (final text in ['one', 'two', 'three'])
                    SelectionGroup(
                      enabled: enabled,
                      copied: (text) => '$text\n',
                      child: Text(text),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final region = tester.state<SelectableRegionState>(
      find.byType(SelectableRegion),
    );
    Future<String?> copyAll() async {
      copied = null;
      region.selectAll(SelectionChangedCause.keyboard);
      await tester.pump();
      Actions.invoke(
        tester.element(find.byType(Scrollable).first),
        CopySelectionTextIntent.copy,
      );
      await tester.pump();
      return copied;
    }

    expect(await copyAll(), 'one\ntwo\nthree\n');
    enabled.value = false;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(await copyAll(), isNull);
    enabled.value = true;
    await tester.pumpAndSettle();
    expect(await copyAll(), 'one\ntwo\nthree\n');
  });
}

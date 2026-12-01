import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:morg/find_screen.dart';
import 'package:morg/norg/dates.dart';
import 'package:morg/workspace/store.dart';
import 'package:morg/workspace/workspace.dart';

import '../helpers.dart';

void main() {
  testWidgets('search, agenda and tasks come from the workspace', (
    tester,
  ) async {
    final tomorrow = norgDate(DateTime.now().add(const Duration(days: 1)));
    final notes = MemoryStore('find', {
      'a.norg': '* (-) Launch plan\n** ( |< $tomorrow) Record the demo\n',
      'sub/b.norg': '* Shopping\n  - (!) Mangoes\n\n  launch party\n',
    });
    await pumpApp(
      tester,
      FindScreen(
        workspace: Workspace('find', notes),
        initialTab: FindTab.agenda,
      ),
    );
    expect(tester.widgetList<Tab>(find.byType(Tab)).map((tab) => tab.text), [
      'Search',
      'Agenda',
      'Tasks',
    ]);
    expect(find.text('Tomorrow'), findsOneWidget);
    expect(find.text('Record the demo'), findsOneWidget);
    await tester.tap(find.text('Tasks'));
    await settle(tester);
    expect(find.text('Mangoes'), findsOneWidget);
    await tester.tap(find.text('Search'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'party');
    await settle(tester);
    expect(find.text('launch party'), findsOneWidget);
  });

  testWidgets('a task changed elsewhere is not saved over', (tester) async {
    const changed = '* ( ) Old task\n* ( ) Added in Neovim\n';
    final notes = MemoryStore('stale', {'a.norg': '* ( ) Old task\n'});
    await pumpApp(
      tester,
      FindScreen(
        workspace: Workspace('stale', notes),
        initialTab: FindTab.tasks,
      ),
    );
    await tester.runAsync(() => notes.write('a.norg', changed));
    final status = find.descendant(
      of: find.widgetWithText(ListTile, 'Old task'),
      matching: find.byType(GestureDetector),
    );
    await tester.tap(status.last);
    await settle(tester);
    expect(await tester.runAsync(() => notes.read('a.norg')), changed);
    expect(find.textContaining('was not applied'), findsOneWidget);
    await tester.tap(status.last);
    await settle(tester);
    final saved = (await tester.runAsync(() => notes.read('a.norg')))!;
    expect(saved, isNot(changed));
    expect(saved, contains('Added in Neovim'));
  });

  testWidgets('search matches whole lines and note titles', (tester) async {
    final notes = MemoryStore('find-lines', {
      'apart.norg': '* One\n  alpha here\n  beta there\n',
      'together.norg': '* Two\n  alpha and beta\n',
      'shopping list.norg': 'nothing relevant\n',
    });
    await pumpApp(tester, FindScreen(workspace: Workspace('find', notes)));
    await tester.enterText(find.byType(TextField), 'alpha beta');
    await settle(tester);
    expect(find.text('alpha and beta'), findsOneWidget);
    expect(find.text('alpha here'), findsNothing);
    expect(find.text('One'), findsNothing);
    await tester.enterText(find.byType(TextField), 'shopping');
    await settle(tester);
    expect(find.text('shopping list'), findsOneWidget);
  });
}

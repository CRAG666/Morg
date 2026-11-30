import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:morg/norg/ast.dart';
import 'package:morg/norg/parser.dart';
import 'package:morg/norg/structure.dart';
import 'package:morg/norg_view.dart';

import '../helpers.dart';

final _host = GlobalKey<_HostState>();

class _Host extends StatefulWidget {
  _Host(this.initial) : super(key: _host);

  final String initial;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late String source = widget.initial;
  late List<Block> blocks = parseNorg(source);

  void apply(String? Function(String source, List<Block> blocks) edit) =>
      setState(() {
        source = edit(source, blocks)!;
        blocks = parseNorg(source);
      });

  @override
  Widget build(BuildContext context) => Scaffold(
    body: NorgDocumentView(blocks: blocks, source: source),
  );
}

const _two = '* Alpha\n  alpha body\n* Beta\n  beta body\n';

Finder _text(String text) => find.textContaining(text, findRichText: true);

void _toggleFold(WidgetTester tester, String heading) {
  final paragraph = tester.widget<RichText>(_text(heading).first);
  TapGestureRecognizer? fold;
  paragraph.text.visitChildren((span) {
    if (span is TextSpan && span.recognizer is TapGestureRecognizer) {
      fold ??= span.recognizer! as TapGestureRecognizer;
    }
    return true;
  });
  fold!.onTap!();
}

Future<void> _focus(WidgetTester tester, String heading) async {
  await tester.longPressAt(
    tester.getTopLeft(_text(heading).first) + const Offset(4, 8),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Focus'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a folded heading stays folded when it moves', (tester) async {
    await pumpApp(tester, _Host(_two));
    _toggleFold(tester, 'Alpha');
    await tester.pump();
    expect(_text('alpha body'), findsNothing, reason: 'folded before the move');
    _host.currentState!.apply((source, blocks) => move(source, blocks, 0, 1));
    await tester.pump();
    expect(_text('alpha body'), findsNothing);
    expect(_text('beta body'), findsOneWidget);
  });

  testWidgets('focus stays on a heading that moves', (tester) async {
    await pumpApp(tester, _Host(_two));
    await _focus(tester, 'Alpha');
    _host.currentState!.apply((source, blocks) => move(source, blocks, 0, 1));
    await tester.pump();
    expect(_text('alpha body'), findsOneWidget);
    expect(_text('beta body'), findsNothing);
  });

  testWidgets('deleting the focused heading shows the whole note', (
    tester,
  ) async {
    await pumpApp(tester, _Host(_two));
    await _focus(tester, 'Alpha');
    _host.currentState!.apply(
      (source, blocks) => deleteElement(source, blocks, 0),
    );
    await tester.pump();
    expect(_text('beta body'), findsOneWidget);
    expect(_text('Focused on'), findsNothing);
  });

  testWidgets('an open details block stays with its text', (tester) async {
    await pumpApp(
      tester,
      _Host(
        '- (x) chore\n|details First\nfirst body\n|end\n'
        '|details Second\nsecond body\n|end\n',
      ),
    );
    await tester.tap(find.text('First'));
    await tester.pumpAndSettle();
    _host.currentState!.apply(
      (source, blocks) => deleteElement(source, blocks, 0),
    );
    await tester.pumpAndSettle();
    expect(_text('first body'), findsOneWidget);
    expect(_text('second body'), findsNothing);
  });

  testWidgets('code the highlighter chokes on is shown in full', (
    tester,
  ) async {
    await pumpApp(tester, _Host('@code css\np[x<\n@end\n'));
    expect(_text('p[x<'), findsOneWidget);
  });
}

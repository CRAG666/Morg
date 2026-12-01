import 'package:flutter_test/flutter_test.dart';
import 'package:morg/edit_history.dart';

void main() {
  test('undo and redo walk the recorded versions', () {
    final history = EditHistory()..record('v1');
    expect(history.undo('v2'), 'v1');
    expect(history.redo('v1'), 'v2');
    expect(history.canRedo, isFalse);
  });

  test('a new edit clears the redo stack', () {
    final history = EditHistory()..record('v1');
    history.undo('v2');
    history.record('v1');
    expect(history.canRedo, isFalse);
  });

  test('only the most recent versions are kept', () {
    final history = EditHistory(limit: 2);
    for (final version in ['v1', 'v2', 'v3']) {
      history.record(version);
    }
    expect(
      [history.undo('v4'), history.undo('v3'), history.undo('v2')],
      ['v3', 'v2', null],
    );
  });

  test('a huge note keeps fewer versions, the newest ones', () {
    final history = EditHistory(maxCharacters: 25);
    for (final version in ['a' * 10, 'b' * 10, 'c' * 10]) {
      history.record(version);
    }
    expect(history.undo('d' * 10), 'c' * 10);
    expect(history.undo('c' * 10), 'b' * 10);
    expect(history.undo('b' * 10), isNull);
  });

  test('undo and redo keep the size accounting right', () {
    final history = EditHistory(maxCharacters: 30);
    history
      ..record('a' * 10)
      ..record('b' * 10);
    history.undo('c' * 10);
    history.redo('b' * 10);
    history.record('c' * 10);
    expect(
      [history.undo('d' * 10), history.undo('c' * 10), history.undo('b' * 10)],
      ['c' * 10, 'b' * 10, 'a' * 10],
    );
  });

  test('a new edit drops the redo steps before trimming undo', () {
    final history = EditHistory(maxCharacters: 10);
    history
      ..record('aaaa')
      ..record('bbbb');
    history.undo('cccc');
    history.record('bbbb');
    expect(history.undo('dddd'), 'bbbb');
    expect(history.undo('bbbb'), 'aaaa');
  });
}

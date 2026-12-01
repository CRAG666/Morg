import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:morg/workspace/index.dart';
import 'package:morg/workspace/store.dart';

import '../helpers.dart';

class CountingStore extends LocalStore {
  CountingStore(super.root);

  var reads = 0;
  final unreadable = <String>{};
  // Holds reads back while set, as a slow cloud folder would.
  Completer<void>? gate;

  @override
  Future<Uint8List> readBytes(String path) async {
    reads++;
    await gate?.future;
    if (unreadable.contains(path)) {
      throw FileSystemException('Not available offline', path);
    }
    return super.readBytes(path);
  }
}

void main() {
  late Directory root;
  late CountingStore store;
  late WorkspaceIndex index;

  setUp(() async {
    final support = await temporaryFolder();
    mockSupportDirectory(support.path);
    root = await temporaryFolder();
    addTearDown(() async {
      await root.delete(recursive: true);
      await support.delete(recursive: true);
    });
    for (var i = 0; i < 12; i++) {
      File('${root.path}/folder${i % 3}/note$i.norg')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('* (-) Task $i\n');
    }
    File('${root.path}/.hidden/skip.norg')
      ..parent.createSync()
      ..writeAsStringSync('* hidden');
    store = CountingStore(root);
    index = WorkspaceIndex.of(store);
  });

  String title(String path) =>
      index.notes.value!.firstWhere((note) => note.ref.path == path).title;

  test('the first scan reads every note, skipping hidden folders', () async {
    await index.refresh();
    expect(index.notes.value, hasLength(12));
    expect(store.reads, 12);
  });

  test('a note saved before the index loads keeps the saved text', () async {
    index.updated('folder0/note0.norg', '* Saved');
    await index.refresh();
    expect(index.notes.value, hasLength(12));
    expect(title('folder0/note0.norg'), 'Saved');
  });

  test('a change synced after a save in the app is picked up', () async {
    await index.refresh();
    index.updated('folder0/note0.norg', '* Saved');
    File('${root.path}/folder0/note0.norg').writeAsStringSync('* Synced');
    await index.refresh();
    expect(title('folder0/note0.norg'), 'Synced');
  });

  test(
    'a scan publishes a few times, and nothing when nothing changed',
    () async {
      for (var i = 12; i < 300; i++) {
        File('${root.path}/many/note$i.norg')
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('* (-) Task $i\n');
      }
      var published = 0;
      index.notes.addListener(() => published++);
      await index.refresh();
      expect(index.notes.value, hasLength(300));
      expect(published, lessThan(300 ~/ 24));
      published = 0;
      await index.refresh();
      expect(published, 0);
    },
  );

  test('an unreadable note does not stop the others being indexed', () async {
    store.unreadable.add('folder0/note0.norg');
    await index.refresh();
    expect(index.notes.value, hasLength(11));
    store.unreadable.clear();
    await index.refresh();
    expect(index.notes.value, hasLength(12));
  });

  test('later scans read only what changed', () async {
    await index.refresh();
    store.reads = 0;
    await index.refresh();
    expect(store.reads, 0);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    File('${root.path}/folder1/note4.norg').writeAsStringSync('* Edited\n');
    await index.refresh();
    expect(store.reads, 1);
    expect(title('folder1/note4.norg'), 'Edited');
  });

  test('deleted notes disappear', () async {
    await index.refresh();
    File('${root.path}/folder2/note5.norg').deleteSync();
    await index.refresh();
    expect(index.notes.value, hasLength(11));
  });

  test('an edit made during a scan is kept', () async {
    await index.refresh();
    File('${root.path}/folder0/note3.norg').writeAsStringSync('* Old\n');
    final scan = index.refresh();
    index.updated('folder0/note3.norg', '* In Morg\n');
    await scan;
    expect(title('folder0/note3.norg'), 'In Morg');
  });

  group('cache', () {
    Future<File> log() async {
      final folder = Directory(
        '${(await getApplicationSupportDirectory()).path}/index',
      );
      return folder.listSync().whereType<File>().single;
    }

    WorkspaceIndex reopen() {
      WorkspaceIndex.forget(store);
      return WorkspaceIndex.of(store);
    }

    test(
      'a reopened index comes from the cache without reading notes',
      () async {
        await index.refresh();
        store.reads = 0;
        final reopened = reopen();
        await reopened.load();
        expect(reopened.notes.value, hasLength(12));
        expect(store.reads, 0);
      },
    );

    test('changes and deletions are appended and survive reopening', () async {
      await index.refresh();
      final written = (await log()).readAsLinesSync().length;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      File('${root.path}/folder0/note0.norg').writeAsStringSync('* Edited\n');
      File('${root.path}/folder1/note1.norg').deleteSync();
      await index.refresh();
      expect((await log()).readAsLinesSync(), hasLength(written + 2));
      final reopened = reopen();
      await reopened.load();
      final paths = {for (final note in reopened.notes.value!) note.ref.path};
      expect(paths, hasLength(11));
      expect(paths, isNot(contains('folder1/note1.norg')));
      expect(
        reopened.notes.value!
            .firstWhere((note) => note.ref.path == 'folder0/note0.norg')
            .title,
        'Edited',
      );
    });

    test('a line cut short by a crash is ignored', () async {
      await index.refresh();
      (await log()).writeAsStringSync(
        '["folder0/note0.norg", 1, 2, "* Tor',
        mode: FileMode.append,
      );
      final reopened = reopen();
      await reopened.load();
      expect(reopened.notes.value, hasLength(12));
    });

    test('a log cut inside a multi-byte character still loads', () async {
      await index.refresh();
      final bytes = utf8.encode('["folder0/note0.norg", 1, 2, "* Tarea ú');
      (await log()).writeAsBytesSync(
        bytes.sublist(0, bytes.length - 1),
        mode: FileMode.append,
      );
      final reopened = reopen();
      await reopened.load();
      expect(reopened.notes.value, hasLength(12));
      await reopened.refresh();
      expect(reopened.notes.value, hasLength(12));
    });

    test('changes saved after a torn line are kept', () async {
      await index.refresh();
      (await log()).writeAsStringSync('["torn', mode: FileMode.append);
      final restarted = reopen();
      await restarted.load();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      File('${root.path}/folder0/note0.norg').writeAsStringSync('* After\n');
      await restarted.refresh();
      final reopened = reopen();
      await reopened.load();
      expect(
        reopened.notes.value!
            .firstWhere((note) => note.ref.path == 'folder0/note0.norg')
            .title,
        'After',
      );
    });

    test(
      'a note deleted in the app does not come back from the cache',
      () async {
        await index.refresh();
        File('${root.path}/folder2/note2.norg').deleteSync();
        index.removed('folder2/note2.norg');
        await index.refresh();
        final reopened = reopen();
        await reopened.load();
        expect({
          for (final note in reopened.notes.value!) note.ref.path,
        }, isNot(contains('folder2/note2.norg')));
      },
    );

    test(
      'the log is compacted once superseded lines outnumber notes',
      () async {
        await index.refresh();
        for (var round = 0; round < 7; round++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          for (var i = 0; i < 12; i++) {
            File('${root.path}/folder${i % 3}/note$i.norg')
                .writeAsStringSync('* Round $round $i\n');
          }
          await index.refresh();
        }
        final lines = (await log()).readAsLinesSync().length;
        expect(lines, lessThanOrEqualTo(1 + 12 + 64));
        final reopened = reopen();
        await reopened.load();
        expect(
          {for (final note in reopened.notes.value!) note.title},
          {for (var i = 0; i < 12; i++) 'Round 6 $i'},
        );
      },
    );
  });

  test('tasks change only when the index publishes', () async {
    await index.refresh();
    final tasks = index.tasksFor(DateTime(2026, 11, 30));
    int count() => tasks.byStatus.values.fold<int>(
      0,
      (total, list) => total + list.length,
    );
    final before = count();
    store.gate = Completer<void>();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    File('${root.path}/folder0/note0.norg')
        .writeAsStringSync('* (-) Changed\n');
    File('${root.path}/folder1/note1.norg').deleteSync();
    final scan = index.refresh();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(count(), before);
    store.gate!.complete();
    await scan;
    expect(count(), before - 1);
  });
}

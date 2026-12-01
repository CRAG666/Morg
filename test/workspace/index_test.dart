import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:morg/workspace/index.dart';
import 'package:morg/workspace/store.dart';

import '../helpers.dart';

class CountingStore extends LocalStore {
  CountingStore(super.root);

  var reads = 0;
  final unreadable = <String>{};

  @override
  Future<Uint8List> readBytes(String path) {
    reads++;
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
}

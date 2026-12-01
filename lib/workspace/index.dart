import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pool/pool.dart';

import '../norg/ast.dart';
import '../norg/parser.dart';
import '../norg/structure.dart';
import '../norg/targets.dart';
import 'store.dart';
import 'task_index.dart';
import 'trigrams.dart';

class IndexedNote {
  IndexedNote(this.ref, this.source, this.blocks, [this._signature]);

  final NoteRef ref;
  final String source;
  final List<Block> blocks;

  late final List<String> lines = source.split('\n');

  late final String lowerSource = source.toLowerCase();

  // Computed with the parse in the indexing isolate when the note is scanned.
  final Uint32List? _signature;

  late final Uint32List signature = _signature ?? trigramSignature(lowerSource);

  late final Uint32List taskSignature = trigramSignature(
    tasks.map((task) => task.title.toLowerCase()).join('\n'),
  );

  late final List<TaskEntry> tasks = tasksOf(blocks).toList();

  late final Map<String, String> meta =
      blocks.whereType<DocumentMeta>().firstOrNull?.fields ?? const {};

  late final String title = switch (meta['title']) {
    final title? when title.isNotEmpty => title,
    _ => switch (headingsOf(blocks).firstOrNull) {
      final heading? => plainText(heading.title),
      null => ref.name,
    },
  };

  List<String> get categories {
    final value = meta['categories']?.trim() ?? '';
    if (value.isEmpty) return const [];
    final inline = value.startsWith('[') && value.endsWith(']');
    return (inline
            ? value.substring(1, value.length - 1).split(RegExp(r'[\s,]+'))
            : value.split(', '))
        .where((category) => category.isNotEmpty)
        .toList();
  }
}

const _concurrency = 8;
const _publishEvery = 24;
const _publishInterval = Duration(milliseconds: 300);
const _cacheVersion = 2;

typedef _Stamp = (int? modified, int? size);
typedef _Cached = (String path, int? modified, int? size, String source);
typedef _Parsed = (List<Block> blocks, Uint32List signature);

bool _ignored(NoteEntry entry) =>
    entry.name.startsWith('.') || entry.name.contains('.sync-conflict-');

// An unreadable subfolder or note (e.g. a cloud file that cannot be fetched now)
// is skipped, so it does not stop the rest of the workspace from being indexed.
Future<List<NoteEntry>> _norgEntries(
  NoteFolder store,
  Pool pool, [
  String directory = '',
]) async {
  final entries = await pool.withResource(() => store.list(directory));
  final nested = await Future.wait([
    for (final entry in entries)
      if (entry.isDirectory && !_ignored(entry))
        _norgEntries(
          store,
          pool,
          entry.path,
        ).onError<FileSystemException>((_, _) => const []),
  ]);
  return [
    for (final entry in entries)
      if (!entry.isDirectory &&
          !_ignored(entry) &&
          entry.name.endsWith('.norg'))
        entry,
    for (final list in nested) ...list,
  ];
}

class WorkspaceIndex {
  WorkspaceIndex._(this.store);

  factory WorkspaceIndex.of(NoteFolder store) =>
      _indexes.putIfAbsent(store.id, () => WorkspaceIndex._(store));

  static WorkspaceIndex? peek(NoteStore store) => _indexes[store.id];

  static final _indexes = <String, WorkspaceIndex>{};

  // Lets a test open the index again as after a restart.
  @visibleForTesting
  static void forget(NoteStore store) => _indexes.remove(store.id);

  final NoteFolder store;
  final notes = ValueNotifier<List<IndexedNote>?>(null);
  final refreshing = ValueNotifier(false);
  final _byPath = SplayTreeMap<String, IndexedNote>();
  // The published notes in path order. Replacing a saved note is a binary
  // search and one slot, and publishing wraps the list instead of copying it,
  // so a save costs O(log N); adding or removing notes rebuilds it on publish.
  var _list = <IndexedNote>[];
  var _listStale = true;
  TaskIndex? _tasks;
  var _superseded = 0;
  // Notes changed since the last publish; the task index follows them when the
  // notes are published, so a screen never sees it change between its builds.
  final _unpublished = <String>{};
  // Notes removed in the app and not yet written to the cache log.
  final _unsavedRemovals = <String>{};
  final _stamps = <String, _Stamp>{};
  Future<void>? _loaded;
  Future<void>? _scanning;
  final _touched = <String>{};

  // A cache that cannot be read is deleted, so the index loads by scanning.
  Future<void> load() => _loaded ??= _loadCache().catchError((Object _) async {
    if (await _cacheFile() case final file? when await file.exists()) {
      await file.delete();
    }
  }, test: (error) => error is FileSystemException || error is FormatException);

  // Marked as scanning from the call on, so edits made while the cache loads are kept too.
  Future<void> refresh() => _scanning ??= () async {
    await load();
    await _scan();
  }().whenComplete(() => _scanning = null);

  // While the cache loads or a scan runs, a touched note keeps this version:
  // neither the cache nor the scan's older read replaces it. Otherwise the next
  // scan reads it again, so a later change from a sync is picked up.
  void _touch(String path) {
    if (notes.value == null || _scanning != null) _touched.add(path);
  }

  void updated(String path, String source, [List<Block>? parsed]) {
    _touch(path);
    _unsavedRemovals.remove(path);
    _put(
      IndexedNote(NoteRef(store, path), source, parsed ?? parseNorg(source)),
    );
    _stamps.remove(path);
    if (notes.value != null) _publish();
  }

  void removed(String path) {
    _touch(path);
    _stamps.remove(path);
    _unsavedRemovals.add(path);
    if (_drop(path) && notes.value != null) _publish();
  }

  // The tasks for a day, kept up to date as notes change; built on first use
  // and again when the day changes, since relative dates move with it.
  TaskIndex tasksFor(DateTime now) {
    final day = DateTime(now.year, now.month, now.day);
    if (_tasks case final tasks? when tasks.day == day) return tasks;
    _unpublished.clear();
    return _tasks = TaskIndex(day, _byPath.values);
  }

  void _put(IndexedNote note) {
    final path = note.ref.path;
    final replacing = _byPath.containsKey(path);
    _byPath[path] = note;
    _unpublished.add(path);
    if (!replacing || _listStale) {
      _listStale = true;
      return;
    }
    var low = 0;
    var high = _list.length - 1;
    while (low <= high) {
      final middle = (low + high) >> 1;
      final order = _list[middle].ref.path.compareTo(path);
      if (order == 0) {
        _list[middle] = note;
        return;
      }
      order < 0 ? low = middle + 1 : high = middle - 1;
    }
    _listStale = true;
  }

  bool _drop(String path) {
    if (_byPath.remove(path) == null) return false;
    _unpublished.add(path);
    _listStale = true;
    return true;
  }

  void _publish() {
    if (_tasks case final tasks?) {
      for (final path in _unpublished) {
        switch (_byPath[path]) {
          case final note?:
            tasks.add(note);
          case null:
            tasks.remove(path);
        }
      }
    }
    _unpublished.clear();
    if (_listStale) {
      _list = _byPath.values.toList();
      _listStale = false;
    }
    notes.value = UnmodifiableListView(_list);
  }

  void _add(_Cached note, _Parsed parsed) {
    final (path, modified, size, source) = note;
    final (blocks, signature) = parsed;
    _put(IndexedNote(NoteRef(store, path), source, blocks, signature));
    _stamps[path] = (modified, size);
  }

  Future<void> _scan() async {
    refreshing.value = true;
    final pool = Pool(_concurrency);
    try {
      final entries = await _norgEntries(store, pool);
      final present = {for (final entry in entries) entry.path};
      final gone = [
        for (final path in _byPath.keys)
          if (!present.contains(path) && !_touched.contains(path)) path,
      ];
      for (final path in gone) {
        _drop(path);
        _stamps.remove(path);
      }
      final changed = [
        for (final entry in entries)
          if (entry.modified == null ||
              _stamps[entry.path] != (entry.modified, entry.size))
            entry,
      ];
      // Screens recompute on every publish, so publishing per batch made the
      // first scan O(n²) in total; the first batch shows at once, later ones at
      // most every _publishInterval, and nothing is republished unchanged.
      var unpublished = gone.isNotEmpty;
      final sincePublished = Stopwatch();
      for (var start = 0; start < changed.length; start += _publishEvery) {
        final group = changed.sublist(
          start,
          min(start + _publishEvery, changed.length),
        );
        final sources = await Future.wait([
          for (final entry in group)
            pool
                .withResource<String?>(() => store.read(entry.path))
                .onError<FileSystemException>((_, _) => null),
        ]);
        final parsed = await compute(_parseAll, sources);
        for (final (index, entry) in group.indexed) {
          if (sources[index] == null || _touched.contains(entry.path)) continue;
          _add((
            entry.path,
            entry.modified,
            entry.size,
            sources[index]!,
          ), parsed[index]!);
          unpublished = true;
        }
        if (!sincePublished.isRunning ||
            sincePublished.elapsed >= _publishInterval) {
          _publish();
          unpublished = false;
          sincePublished
            ..reset()
            ..start();
        }
      }
      if (unpublished || notes.value == null) _publish();
      final removals = {...gone, ..._unsavedRemovals};
      if (changed.isNotEmpty || removals.isNotEmpty) {
        await _saveCache(changed, [...removals]);
        _unsavedRemovals.clear();
      }
    } finally {
      _touched.clear();
      refreshing.value = false;
      await pool.close();
    }
  }

  Future<File?> _cacheFile() async {
    if (kIsWeb || !store.persistent) return null;
    final directory = await getApplicationSupportDirectory();
    final name = sha1.convert(utf8.encode(store.id));
    return File(p.join(directory.path, 'index', '$name.log'));
  }

  Future<void> _loadCache() async {
    final file = await _cacheFile();
    if (file == null) return;
    // The cache before 1.3.3 was one JSON file per workspace.
    final legacy = File(p.setExtension(file.path, '.json'));
    if (await legacy.exists()) await legacy.delete();
    if (!await file.exists()) return;
    // A crash can cut the last line anywhere, even inside a UTF-8 character.
    final (cached, superseded, torn) = await compute(
      _decodeCache,
      utf8.decode(await file.readAsBytes(), allowMalformed: true),
    );
    if (cached == null) {
      await file.delete();
      return;
    }
    // Lines appended after a torn one are unreadable: rewrite on the next save.
    _superseded = torn ? 1 << 30 : superseded;
    for (final (note, parsed) in cached) {
      if (!_touched.contains(note.$1)) _add(note, parsed);
    }
    _publish();
  }

  // The cache is a log: a scan appends the notes it read and the ones that are
  // gone, O(changed) instead of rewriting the workspace. Once the superseded
  // lines outnumber the notes it is rewritten whole, so the log stays under
  // about twice the live notes and rewriting costs O(1) per appended line,
  // amortized.
  Future<void> _saveCache(List<NoteEntry> changed, List<String> gone) async {
    final file = await _cacheFile();
    if (file == null) return;
    final puts = [
      for (final entry in changed)
        if ((_byPath[entry.path], _stamps[entry.path]) case (
          final note?,
          (final modified, final size),
        ))
          (entry.path, modified, size, note.source),
    ];
    _superseded += puts.length + gone.length;
    if (_superseded > max(64, _byPath.length) || !await file.exists()) {
      _superseded = 0;
      await compute(_writeCache, (
        file.path,
        [
          for (final note in _byPath.values)
            if (_stamps[note.ref.path] case (final modified, final size))
              (note.ref.path, modified, size, note.source),
        ],
      ));
    } else {
      await compute(_appendCache, (file.path, puts, gone));
    }
  }
}

_Parsed _parse(String source) =>
    (parseNorg(source), trigramSignature(source.toLowerCase()));

List<_Parsed?> _parseAll(List<String?> sources) => [
  for (final source in sources) source == null ? null : _parse(source),
];

// Replays the log: a later line for a path replaces an earlier one, a
// one-element line removes it. A torn last line (cut short by a crash) ends
// the replay with what was read before it. Also counts superseded lines.
// Replays the log: a later line for a path replaces an earlier one, a
// one-element line removes it. A torn line (cut short by a crash) ends the
// replay with what was read before it. Also counts superseded lines.
(List<(_Cached, _Parsed)>?, int, bool) _decodeCache(String log) {
  final lines = const LineSplitter().convert(log);
  if (lines.isEmpty || lines.first != _cacheHeader) return (null, 0, false);
  final notes = <String, _Cached>{};
  var entries = 0;
  var torn = false;
  for (final line in lines.skip(1)) {
    final Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException {
      torn = true;
      break;
    }
    entries++;
    switch (decoded) {
      case [final String path]:
        notes.remove(path);
      case [
        final String path,
        final int? modified,
        final int? size,
        final String source,
      ]:
        notes[path] = (path, modified, size, source);
      default:
        return (null, 0, false);
    }
  }
  return (
    [for (final note in notes.values) (note, _parse(note.$4))],
    entries - notes.length,
    torn,
  );
}

final _cacheHeader = jsonEncode({'version': _cacheVersion});

String _cacheLine(_Cached note) {
  final (path, modified, size, source) = note;
  return jsonEncode([path, modified, size, source]);
}

void _appendCache((String, List<_Cached>, List<String>) changes) {
  final (path, puts, gone) = changes;
  File(path).writeAsStringSync(
    [
      for (final note in puts) _cacheLine(note),
      for (final removed in gone) jsonEncode([removed]),
    ].map((line) => '$line\n').join(),
    mode: FileMode.append,
    flush: true,
  );
}

void _writeCache((String, List<_Cached>) cache) {
  final (path, notes) = cache;
  final file = File('$path.tmp')..parent.createSync(recursive: true);
  file.writeAsStringSync(
    [
      _cacheHeader,
      for (final note in notes) _cacheLine(note),
    ].map((line) => '$line\n').join(),
    flush: true,
  );
  file.renameSync(path);
}

class _Category {
  final notes = <IndexedNote>[];
  final children = SplayTreeMap<String, _Category>();
}

String _capitalized(String text) =>
    text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);

String workspaceSummary(
  List<IndexedNote> notes, {
  required String uncategorized,
}) {
  final root = _Category();
  for (final note in notes) {
    final categories = note.categories;
    for (final category in categories.isEmpty ? [uncategorized] : categories) {
      var node = root;
      for (final part in category.split('.')) {
        node = node.children.putIfAbsent(_capitalized(part), _Category.new);
      }
      node.notes.add(note);
    }
  }
  final lines = <String>[];
  void write(_Category category, int depth) {
    for (final MapEntry(key: name, value: child) in category.children.entries) {
      lines.add('${'*' * (depth + 1)} $name');
      for (final note in child.notes) {
        final path = p.posix.withoutExtension(note.ref.path);
        final description = note.meta['description'] ?? '';
        lines.add(
          '${' ' * (depth + 1)} - {:\$/$path:}[${_capitalized(note.title)}]'
          '${description.isEmpty ? '' : ' - $description'}',
        );
      }
      write(child, depth + 1);
    }
  }

  write(root, 0);
  return lines.join('\n');
}

import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

final errorLog = ErrorLog();

class ErrorLog {
  static const _limit = 256 * 1024;
  static const _stackLines = 60;
  static final separator = '\n${'=' * 40}\n';

  File? _file;
  var _writing = Future<void>.value();

  File? get file => _file;

  void open(Directory directory) =>
      _file = File(p.join(directory.path, 'errors.log'));

  // Framework errors (build, layout, gestures) and errors nothing awaited,
  // such as a failing tap handler that would otherwise just do nothing.
  void catchErrors() {
    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      record(
        details.exception,
        details.stack,
        context: [
          details.library,
          details.context?.toDescription(),
        ].nonNulls.join(': '),
      );
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      record(error, stack, context: 'uncaught');
      return false;
    };
  }

  void record(Object error, StackTrace? stack, {required String context}) {
    final file = _file;
    if (file == null) return;
    final trace = '${stack ?? ''}'.trimRight().split('\n').take(_stackLines);
    final entry = [
      '${DateTime.now().toIso8601String()}  $context',
      '$error',
      ...trace,
    ].join('\n').trimRight();
    _writing = _writing.then((_) => _append(file, '$entry$separator'));
  }

  // Entries are only appended (and the oldest half dropped past the limit), so
  // recording costs O(entry) and the file stays small enough to send.
  Future<void> _append(File file, String entry) async {
    try {
      if (await file.exists() && await file.length() + entry.length > _limit) {
        final text = await file.readAsString();
        // The limit is in bytes and the text in characters: never start before 0.
        final cut = text.indexOf(separator, max(0, text.length - _limit ~/ 2));
        await file.writeAsString(
          cut < 0 ? '' : text.substring(cut + separator.length),
          flush: true,
        );
      }
      await file.writeAsString(entry, mode: FileMode.append, flush: true);
    } on FileSystemException {
      // The log cannot report its own failures without looping through the error handlers.
    }
  }

  Future<List<String>> entries() async {
    await _writing;
    final file = _file;
    if (file == null || !await file.exists()) return const [];
    return [
      for (final entry in (await file.readAsString()).split(separator).reversed)
        if (entry.trim().isNotEmpty) entry,
    ];
  }

  Future<void> clear() async {
    await _writing;
    if (_file case final file? when await file.exists()) await file.delete();
  }
}

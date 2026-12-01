import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:morg/error_log.dart';

void main() {
  late Directory folder;
  late ErrorLog log;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('morg_log');
    log = ErrorLog()..open(folder);
  });

  tearDown(() => folder.delete(recursive: true));

  test('errors are kept with their context and stack, newest first', () async {
    log.record(StateError('one'), null, context: 'storage: a.norg');
    log.record(StateError('two'), StackTrace.current, context: 'uncaught');
    final entries = await log.entries();
    expect(entries, hasLength(2));
    expect(entries.first, contains('uncaught\nBad state: two'));
    expect(entries.first, contains('error_log_test.dart'));
    expect(entries.last, contains('storage: a.norg\nBad state: one'));
  });

  test('the log keeps only its newest part past the size limit', () async {
    for (var index = 0; index < 400; index++) {
      log.record(StateError('error $index ${'x' * 1000}'), null, context: 'c');
    }
    final entries = await log.entries();
    expect(await log.file!.length(), lessThan(256 * 1024));
    expect(entries.first, contains('error 399'));
    expect(entries.any((entry) => entry.contains('error 0 ')), isFalse);
    expect(
      entries.every((entry) => entry.startsWith(RegExp(r'\d{4}-'))),
      isTrue,
    );
  });

  test('clearing empties the log', () async {
    log.record(StateError('one'), null, context: 'c');
    await log.clear();
    expect(await log.entries(), isEmpty);
  });

  test('framework and uncaught errors are recorded', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final dispatcher = PlatformDispatcher.instance;
    final (flutterHandler, platformHandler) = (
      FlutterError.onError,
      dispatcher.onError,
    );
    final presented = FlutterError.presentError;
    FlutterError.presentError = (_) {};
    addTearDown(() {
      FlutterError.onError = flutterHandler;
      dispatcher.onError = platformHandler;
      FlutterError.presentError = presented;
    });
    log.catchErrors();
    FlutterError.onError!(
      FlutterErrorDetails(
        exception: StateError('build'),
        library: 'widgets library',
        context: ErrorDescription('building Row'),
      ),
    );
    dispatcher.onError!(StateError('tap'), StackTrace.empty);
    final entries = await log.entries();
    expect(entries.first, contains('uncaught\nBad state: tap'));
    expect(entries.last, contains('widgets library: building Row'));
  });

  test('a log of mostly multi-byte text keeps recording', () async {
    log.file!.writeAsStringSync('${'€' * 90000}${ErrorLog.separator}');
    log.record(StateError('after'), null, context: 'c');
    final entries = await log.entries();
    expect(entries.first, contains('Bad state: after'));
  });
}

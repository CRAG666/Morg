import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:morg/settings.dart';
import 'package:morg/theme/norg_theme.dart';

void main() {
  test('defaults apply when keys are missing', () {
    final config = MorgConfig.parse('{"load": {}}');
    expect(config.journalStrategy, JournalStrategy.nested);
    expect(config.indexFile, 'index.norg');
    expect(config.formatOnEdit, isTrue);
  });

  test('wrong types are reported with the key', () {
    expect(
      () => MorgConfig.parse(
        '{"load":{"core.journal":{"config":{"strategy":5}}}}',
      ),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('"strategy"'),
        ),
      ),
    );
  });

  test('malformed themes are rejected', () {
    expect(
      () => NorgThemeFamily.fromJson({'name': 'x'}),
      throwsFormatException,
    );
    expect(
      () => NorgThemeFamily.fromJson({
        'name': 'x',
        'variants': {
          'dark': {'Normal': 3},
          'light': <String, Object?>{},
        },
      }),
      throwsFormatException,
    );
  });

  test('icon lists must hold text and not be empty', () {
    for (final icons in ['[]', '["◉", 1]']) {
      expect(
        () => MorgConfig.parse(
          '{"load":{"core.concealer":{"config":{"icons":'
          '{"heading":{"icons":$icons}}}}}}',
        ),
        throwsFormatException,
      );
    }
  });

  test('a theme needs the Normal colors in both variants', () {
    final normal = {'fg': '#ffffff', 'bg': '#000000'};
    expect(
      () => NorgThemeFamily.fromJson({
        'name': 'transparent',
        'variants': {
          'dark': {
            'Normal': {'fg': '#ffffff'},
          },
          'light': {'Normal': normal},
        },
      }),
      throwsFormatException,
    );
  });

  group('saved settings', () {
    late Directory folder;
    late SettingsController controller;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      folder = await Directory.systemTemp.createTemp('morg_settings');
      final store = SettingsStore(directory: folder, bundle: rootBundle);
      controller = SettingsController(store, await store.load());
    });

    tearDown(() => folder.delete(recursive: true));

    test('changes made at once are all kept', () async {
      await Future.wait([
        controller.setValue(['theme_mode'], 'dark'),
        controller.setValue(['language'], 'es'),
      ]);
      final saved = jsonDecode(
        File('${folder.path}/morg.json').readAsStringSync(),
      );
      expect(saved['theme_mode'], 'dark');
      expect(saved['language'], 'es');
    });

    test('a value of the wrong type is a format error', () {
      expect(
        () => MorgConfig.parse(
          '{"load":{"core.concealer":{"config":{"icons":'
          '{"code_block":{"conceal":"yes"}}}}}}',
        ),
        throwsFormatException,
      );
      expect(controller.importTheme('[1]'), throwsFormatException);
    });

    test('an imported theme is offered and applied at once', () async {
      final eyes = jsonDecode(
        File('assets/themes/eyes.json').readAsStringSync(),
      ) as Map<String, Object?>;
      final name = await controller.importTheme(
        jsonEncode({...eyes, 'name': 'copy'}),
      );
      expect(await controller.store.themeNames(), contains(name));
      await controller.setValue(['theme'], name);
      expect(controller.value.theme.name, 'copy');
    });
  });
}

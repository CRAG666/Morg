import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jovial_svg/jovial_svg.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'dialogs.dart';
import 'error_log.dart';
import 'l10n/l10n.dart';

const _developer = 'Crag';
const _profile = 'https://github.com/CRAG666';
const _repository = '$_profile/Morg';
final packageInfo = PackageInfo.fromPlatform();

String versionOf(PackageInfo info) => '${info.version} (${info.buildNumber})';

String get _system => kIsWeb
    ? 'Web'
    : '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';

Future<String> _summary() async =>
    'Morg ${versionOf(await packageInfo)} · $_system';

Future<void> _open(BuildContext context, Uri url) async {
  final opened = await launchUrl(url, mode: LaunchMode.externalApplication);
  if (!opened && context.mounted) {
    context.notify((l10n) => l10n.couldNotOpen('$url'));
  }
}

Widget _icon(double size) => SizedBox.square(
  dimension: size,
  child: ScalableImageWidget.fromSISource(
    si: ScalableImageSource.fromSvg(rootBundle, 'assets/icon/icon.svg'),
  ),
);

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.aboutMorg)),
      body: FutureBuilder(
        future: packageInfo,
        builder: (context, snapshot) {
          final version = switch (snapshot.data) {
            final info? => versionOf(info),
            null => '',
          };
          return ListView(
            children: [
              const SizedBox(height: 24),
              Center(child: _icon(72)),
              const SizedBox(height: 12),
              Center(
                child: Text(
                  'Morg',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
                child: Text(l10n.appDescription, textAlign: TextAlign.center),
              ),
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text(l10n.appVersion(version)),
                subtitle: Text(_system),
              ),
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text(l10n.developedBy(_developer)),
                subtitle: const Text('github.com/CRAG666'),
                onTap: () => _open(context, Uri.parse(_profile)),
              ),
              ListTile(
                leading: const Icon(Icons.code),
                title: Text(l10n.sourceCode),
                subtitle: const Text('github.com/CRAG666/Morg'),
                onTap: () => _open(context, Uri.parse(_repository)),
              ),
              ListTile(
                leading: const Icon(Icons.bug_report_outlined),
                title: Text(l10n.reportProblem),
                subtitle: Text(l10n.reportProblemSubtitle),
                onTap: () async {
                  final url = Uri.parse('$_repository/issues/new').replace(
                    queryParameters: {'body': '\n\n---\n${await _summary()}'},
                  );
                  if (context.mounted) await _open(context, url);
                },
              ),
              ListTile(
                leading: const Icon(Icons.receipt_long_outlined),
                title: Text(l10n.errorLog),
                subtitle: Text(l10n.errorLogSubtitle),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ErrorLogScreen(),
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.gavel_outlined),
                title: Text(l10n.licenses),
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: 'Morg',
                  applicationVersion: version,
                  applicationIcon: _icon(56),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class ErrorLogScreen extends StatefulWidget {
  const ErrorLogScreen({super.key});

  @override
  State<ErrorLogScreen> createState() => _ErrorLogScreenState();
}

class _ErrorLogScreenState extends State<ErrorLogScreen> {
  var _entries = errorLog.entries();

  Future<String> _report() async =>
      '${await _summary()}${ErrorLog.separator}'
      '${(await _entries).join(ErrorLog.separator)}';

  Future<void> _share() async {
    final file = File(
      p.join((await getTemporaryDirectory()).path, 'morg-errors.txt'),
    );
    await file.writeAsString(await _report());
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'text/plain')],
        subject: 'Morg error log',
      ),
    );
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: await _report()));
    if (mounted) context.notify((l10n) => l10n.logCopied);
  }

  Future<void> _clear() async {
    final clear = await confirm(
      context,
      content: context.l10n.clearLogQuestion,
      accept: context.l10n.clear,
    );
    if (!(clear ?? false)) return;
    await errorLog.clear();
    if (mounted) setState(() => _entries = errorLog.entries());
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _entries,
    builder: (context, snapshot) {
      final l10n = context.l10n;
      final entries = snapshot.data ?? const <String>[];
      return Scaffold(
        appBar: AppBar(
          title: Text(l10n.errorLog),
          actions: [
            if (entries.isNotEmpty) ...[
              IconButton(
                tooltip: l10n.share,
                onPressed: _share,
                icon: const Icon(Icons.share),
              ),
              IconButton(
                tooltip: l10n.copy,
                onPressed: _copy,
                icon: const Icon(Icons.copy),
              ),
              IconButton(
                tooltip: l10n.clear,
                onPressed: _clear,
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ],
        ),
        body: snapshot.connectionState != ConnectionState.done
            ? const Center(child: CircularProgressIndicator())
            : entries.isEmpty
            ? Center(child: Text(l10n.noErrors))
            : ListView.separated(
                padding: const EdgeInsets.all(12),
                itemCount: entries.length,
                separatorBuilder: (_, _) => const Divider(height: 24),
                itemBuilder: (context, index) => SelectableText(
                  entries[index],
                  style: const TextStyle(fontSize: 11),
                ),
              ),
      );
    },
  );
}

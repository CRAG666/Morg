import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:pool/pool.dart';
import 'package:url_launcher/url_launcher.dart';

import 'edit_history.dart';
import 'editor_screen.dart';
import 'find_screen.dart';
import 'norg/ast.dart';
import 'norg/edits.dart';
import 'norg/indent.dart';
import 'norg/markdown.dart';
import 'norg/parser.dart';
import 'norg/targets.dart';
import 'heading_outline.dart';
import 'norg_view.dart';
import 'notes.dart';
import 'settings.dart';
import 'svg_image.dart';
import 'workspace/index.dart';
import 'workspace/store.dart';
import 'workspace/workspace.dart';
import 'workspace_screen.dart';
import 'dialogs.dart';
import 'l10n/l10n.dart';

final _queryPrefix = RegExp(r'^([*#$^:/]+)\s*');

enum _DocumentAction {
  newNote,
  editFile,
  browse,
  journalToday,
  journalDate,
  previousDay,
  nextDay,
  exportMarkdown,
  format,
  delete,
}

final _lowered = Expando<List<(String, String)>>();

List<(String, String)> _lowerCased(
  Object version,
  Iterable<String> Function() items,
) => _lowered[version] ??= [
  for (final item in items()) (item, item.toLowerCase()),
];

class DocumentScreen extends StatefulWidget {
  const DocumentScreen({
    super.key,
    required this.note,
    this.initialLocation,
    this.initialLine,
  });

  DocumentScreen.memory(String source, {super.key, required String name})
    : note = NoteRef(MemoryStore(name, {name: source}), name),
      initialLocation = null,
      initialLine = null;

  final NoteRef note;
  final String? initialLocation;
  final int? initialLine;

  @override
  State<DocumentScreen> createState() => _DocumentScreenState();
}

class _DocumentScreenState extends State<DocumentScreen> {
  String? _source;
  List<Block> _blocks = const [];
  DocumentTargets _targets = DocumentTargets(const []);
  Object? _error;
  final _history = EditHistory();
  // One at a time, so a slow cloud save never lands after a newer one.
  final _io = Pool(1);
  final _svgs = <NoteRef, Future<Uint8List>>{};
  String? _onDisk;
  final _view = GlobalKey<NorgDocumentViewState>();
  late MorgConfig _config;
  late ScaffoldMessengerState _messenger;
  late AppLocalizations _l10n;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _config = MorgSettingsScope.of(context).config;
    _messenger = ScaffoldMessenger.of(context);
    _l10n = context.l10n;
  }

  @override
  void initState() {
    super.initState();
    _load();
    WidgetsBinding.instance.addPostFrameCallback((_) => _prepareIndex());
  }

  late final WorkspaceIndex? _index = switch (_workspaces.containing(
    widget.note,
  )) {
    final workspace? => WorkspaceIndex.of(workspace.store),
    null => null,
  };

  Future<void> _prepareIndex() async {
    final index = _index;
    if (index == null) return;
    await index.load();
    if (index.notes.value != null) return;
    try {
      await index.refresh();
    } on FileSystemException {
      return;
    }
  }

  // Candidates are lowercased once per version of the targets or the note
  // list, not on every keystroke, and produced lazily so the bar stops at
  // the first matches it shows.
  Iterable<String> _completions(String query) sync* {
    final match = _queryPrefix.firstMatch(query);
    final prefix = match?[1] ?? '';
    final needle = query.substring(match?.end ?? 0).toLowerCase();
    final first = prefix.isEmpty ? '' : prefix[0];
    Iterable<String> matching(List<(String, String)> candidates) => candidates
        .where((c) => c.$1.startsWith(first) && c.$2.contains(needle))
        .map((c) => c.$1);
    if (!prefix.startsWith(':')) {
      final targets = _targets;
      yield* matching(_lowerCased(targets, () => targets.locations));
    }
    final notes = _index?.notes.value;
    if (notes != null && (prefix.isEmpty || prefix.startsWith(':'))) {
      yield* matching(
        _lowerCased(
          notes,
          () => [
            for (final note in notes)
              ':\$/${p.posix.withoutExtension(note.ref.path)}:',
          ],
        ),
      );
    }
  }

  Future<void> _load() async {
    final shown = _source;
    try {
      final note = widget.note;
      final source = await _io.withResource(() => note.store.read(note.path));
      if (!identical(_source, shown) || _source != _onDisk) return;
      _onDisk = source;
      _show(source);
    } on FileSystemException catch (error) {
      if (!mounted) return;
      if (_source == null) {
        setState(() => _error = error);
      } else {
        context.notify((l10n) => l10n.couldNotRead('$error'));
      }
    }
  }

  void _show(String source, [List<Block>? parsed]) {
    if (!mounted) return;
    final blocks = parsed ?? parseNorg(source);
    setState(() {
      _source = source;
      _blocks = blocks;
      _targets = DocumentTargets(blocks);
      _error = null;
    });
  }

  // A status or date change (format: false) cannot move indentation, so it
  // skips the formatter's parse and pass over the note.
  Future<void> _write(
    String edited, {
    bool record = true,
    bool format = true,
  }) async {
    final note = widget.note;
    final previous = _source;
    final source = record && format && previous != null && _config.formatOnEdit
        ? reindentChanges(
            previous,
            edited,
            dedentExcess: _config.dedentExcess,
            beforeBlocks: _blocks,
          )
        : edited;
    final written = touchUpdated(source, DateTime.now());
    if (record && previous != null) _history.record(previous);
    // Only the blocks the edit touched are parsed again.
    final blocks = previous == null
        ? parseNorg(written)
        : reparseNorg(_blocks, previous, written);
    _show(written, blocks);
    WorkspaceIndex.peek(note.store)?.updated(note.path, written, blocks);
    await _io.withResource(() => note.store.write(note.path, written));
    _onDisk = written;
  }

  Future<void> _restore(String? Function(String current) step) async {
    final source = _source;
    if (source == null) return;
    if (step(source) case final restored?) {
      await _guarded(() => _write(restored, record: false));
    }
  }

  // Reported through the app's messenger, so a save that fails after the
  // screen closed (an inline edit committed by going back) is still shown.
  Future<bool> _guarded(Future<void> Function() action) async {
    try {
      await action();
      return true;
    } on FileSystemException catch (error) {
      _messenger.showSnackBar(
        SnackBar(content: Text(_l10n.saveFailed('$error'))),
      );
      return false;
    }
  }

  Future<void> _save(String edited) async {
    if (edited != _source) {
      await _write(edited);
    } else if (_source != _onDisk) {
      await _write(edited, record: false);
    }
  }

  Future<void> _replaceLines(SourceRange range, String text) {
    final lines = _source!.split('\n')
      ..replaceRange(range.start, range.end, text.split('\n'));
    return _guarded(() => _write(lines.join('\n')));
  }

  Future<void> _transform(
    SourceEdit edit, {
    String? notice,
    bool format = true,
  }) async {
    final edited = edit(_source!);
    if (edited == _source) return;
    final saved = _guarded(() => _write(edited, format: format));
    final announced = _source;
    if (!await saved || notice == null || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(notice),
          action: SnackBarAction(
            label: context.l10n.undo,
            onPressed: () {
              if (mounted && identical(_source, announced)) {
                _restore(_history.undo);
              }
            },
          ),
        ),
      );
  }

  Workspaces get _workspaces =>
      Workspaces.of(MorgSettingsScope.of(context).config);

  Future<void> _openLink(String target) async {
    try {
      await _followTarget(_workspaces.resolve(target, from: widget.note));
    } on FileSystemException catch (error) {
      if (mounted) {
        context.notify((l10n) => l10n.couldNotOpenBecause(target, '$error'));
      }
    }
  }

  Future<void> _followTarget(LinkTarget target) async {
    switch (target) {
      case UrlTarget(:final uri) when uri.isScheme('file') && !kIsWeb:
        await openWithSystem(uri.toFilePath());
      case UrlTarget(:final uri):
        if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
          if (mounted) context.notify((l10n) => l10n.couldNotOpen('$uri'));
        }
      case NorgFileTarget(:final ref, :final location):
        if (!await ref.store.exists(ref.path) && !await _confirmCreate(ref)) {
          return;
        }
        if (!mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                DocumentScreen(note: ref, initialLocation: location),
          ),
        );
        await _load();
      case ExternalFileTarget(:final ref):
        await ref.store.openExternally(ref.path);
      case LocalTarget(:final location):
        context.notify((l10n) => l10n.notFound(location));
      case UnsupportedTarget(:final target):
        context.notify((l10n) => l10n.unsupportedLink(target));
    }
  }

  Future<bool> _confirmCreate(NoteRef ref) async {
    if (!mounted) return false;
    final create = await confirm(
      context,
      title: context.l10n.noteMissingTitle,
      content: context.l10n.createNoteQuestion(ref.path, ref.store.location),
      accept: context.l10n.create,
    );
    if (!(create ?? false) || !mounted) return false;
    await createNote(ref, author: MorgSettingsScope.of(context).config.author);
    return true;
  }

  Widget? _image(String path) {
    final isSvg = p.extension(path).toLowerCase() == '.svg';
    if (Uri.tryParse(path) case final uri? when uri.hasScheme) {
      return isSvg ? svgFromUrl(path) : Image.network(path);
    }
    final ref = _workspaces.resolvePath(path, from: widget.note);
    if (ref == null) return null;
    if (!isSvg) return Image(image: StoreImage(ref));
    return FutureBuilder(
      future: _svgs.putIfAbsent(ref, () => ref.store.readBytes(ref.path)),
      builder: (context, snapshot) => snapshot.hasData
          ? svgFromBytes(
              snapshot.data!,
              errorStyle: TextStyle(color: Theme.of(context).colorScheme.error),
            )
          : const SizedBox.shrink(),
    );
  }

  Future<void> _edit() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => EditorScreen(
        title: widget.note.name,
        source: _source!,
        onSave: _save,
        completions: _completions,
      ),
    ),
  );

  void _push(Widget screen) =>
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => screen));

  Future<void> _openJournal(Workspace workspace, DateTime date) async {
    final config = MorgSettingsScope.of(context).config;
    final ref = await journalEntry(workspace.store, config, date);
    if (mounted) _push(DocumentScreen(note: ref));
  }

  Future<void> _exportMarkdown() async {
    final markdown = toMarkdown(_source!, _blocks);
    final saved = await FilePicker.saveFile(
      fileName: '${widget.note.name}.md',
      bytes: utf8.encode(markdown),
      mimeType: 'text/markdown',
      dialogTitle: context.l10n.exportMarkdown,
    );
    if (saved != null && mounted) context.notify((l10n) => l10n.exported);
  }

  Future<void> _act(_DocumentAction action, Workspace? workspace) async {
    final config = MorgSettingsScope.of(context).config;
    final journalDate = journalDateOf(config, widget.note.path);
    switch (action) {
      case _DocumentAction.newNote:
        final ref = await askNewNote(context, workspace!.store);
        if (ref != null && mounted) _push(DocumentScreen(note: ref));
      case _DocumentAction.editFile:
        await _edit();
      case _DocumentAction.browse:
        _push(
          WorkspaceScreen(
            workspace: workspace!,
            directory: widget.note.directory,
          ),
        );
      case _DocumentAction.journalToday:
        await _openJournal(workspace!, DateTime.now());
      case _DocumentAction.journalDate:
        final now = DateTime.now();
        final date = await showDatePicker(
          context: context,
          initialDate: journalDate ?? now,
          firstDate: DateTime(now.year - 30),
          lastDate: DateTime(now.year + 10),
        );
        if (date != null) await _openJournal(workspace!, date);
      case _DocumentAction.previousDay:
        await _openJournal(
          workspace!,
          journalDate!.subtract(const Duration(days: 1)),
        );
      case _DocumentAction.nextDay:
        await _openJournal(
          workspace!,
          journalDate!.add(const Duration(days: 1)),
        );
      case _DocumentAction.exportMarkdown:
        await _exportMarkdown();
      case _DocumentAction.delete:
        await _io.withResource(() async {});
        if (!mounted) return;
        if (await deleteNote(context, widget.note) && mounted) {
          Navigator.of(context).pop();
        }
      case _DocumentAction.format:
        await _transform(
          (source) => reindent(source, dedentExcess: config.dedentExcess),
          notice: context.l10n.formatted,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final meta = _blocks.whereType<DocumentMeta>().firstOrNull;
    final editable = _source != null;
    final workspace = _workspaces.containing(widget.note);
    final isJournal =
        journalDateOf(MorgSettingsScope.of(context).config, widget.note.path) !=
        null;
    return Scaffold(
      appBar: AppBar(
        title: Text(meta?.fields['title'] ?? widget.note.name),
        actions: [
          IconButton(
            tooltip: l10n.undo,
            onPressed: _history.canUndo ? () => _restore(_history.undo) : null,
            icon: const Icon(Icons.undo),
          ),
          IconButton(
            tooltip: l10n.redo,
            onPressed: _history.canRedo ? () => _restore(_history.redo) : null,
            icon: const Icon(Icons.redo),
          ),
          if (workspace != null)
            IconButton(
              tooltip: l10n.search,
              onPressed: () => _push(FindScreen(workspace: workspace)),
              icon: const Icon(Icons.search),
            ),
          Builder(
            builder: (context) => IconButton(
              tooltip: l10n.outline,
              onPressed: Scaffold.of(context).openEndDrawer,
              icon: const Icon(Icons.toc),
            ),
          ),
          PopupMenuButton<_DocumentAction>(
            onSelected: (action) => _act(action, workspace),
            itemBuilder: (context) => [
              for (final (action, icon, label, enabled) in [
                (
                  _DocumentAction.newNote,
                  Icons.note_add,
                  l10n.newNote,
                  workspace != null,
                ),
                (_DocumentAction.editFile, Icons.edit, l10n.edit, editable),
                (
                  _DocumentAction.format,
                  Icons.format_align_left,
                  l10n.formatFile,
                  editable,
                ),
                (
                  _DocumentAction.browse,
                  Icons.folder_open,
                  l10n.browseFiles,
                  workspace != null,
                ),
                (
                  _DocumentAction.journalToday,
                  Icons.today,
                  l10n.journalToday,
                  workspace != null,
                ),
                (
                  _DocumentAction.journalDate,
                  Icons.calendar_month,
                  l10n.journalOnDate,
                  workspace != null,
                ),
                (
                  _DocumentAction.previousDay,
                  Icons.chevron_left,
                  l10n.previousDay,
                  workspace != null && isJournal,
                ),
                (
                  _DocumentAction.nextDay,
                  Icons.chevron_right,
                  l10n.nextDay,
                  workspace != null && isJournal,
                ),
                (
                  _DocumentAction.exportMarkdown,
                  Icons.ios_share,
                  l10n.exportMarkdown,
                  editable,
                ),
                (
                  _DocumentAction.delete,
                  Icons.delete_outline,
                  l10n.deleteNote,
                  editable && widget.note.store.persistent,
                ),
              ])
                if (enabled)
                  PopupMenuItem(
                    value: action,
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(icon),
                      title: Text(label),
                    ),
                  ),
            ],
          ),
        ],
      ),
      endDrawerEnableOpenDragGesture: false,
      endDrawer: Drawer(
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                child: Text(
                  l10n.outline,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Expanded(
                child: Builder(
                  builder: (context) => HeadingOutline(
                    blocks: _blocks,
                    scrollable: true,
                    onSelect: (line) {
                      Navigator.pop(context);
                      _view.currentState?.jumpToLine(line);
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      body: switch ((_error, _source)) {
        (final error?, _) => Center(child: Text(l10n.couldNotRead('$error'))),
        (_, null) => const Center(child: CircularProgressIndicator()),
        (_, final source?) => NorgDocumentView(
          key: _view,
          blocks: _blocks,
          source: source,
          onEdit: editable ? _replaceLines : null,
          onLink: _openLink,
          onTransform: editable ? _transform : null,
          completions: _completions,
          buildImage: _image,
          initialLocation: widget.initialLocation,
          initialLine: widget.initialLine,
          targets: _targets,
        ),
      },
    );
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import 'package:saf_util/saf_util.dart';

import 'about_screen.dart';
import 'document_screen.dart';
import 'error_log.dart';
import 'notes.dart';
import 'dialogs.dart';
import 'settings.dart';
import 'settings_screen.dart';
import 'theme/norg_theme.dart';
import 'theme_toggle.dart';
import 'workspace/store.dart';
import 'workspace/workspace.dart';
import 'workspace_screen.dart';
import 'l10n/l10n.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  errorLog.catchErrors();
  // Release builds draw a failed widget as a grey box as tall as its constraints
  // allow, which in a note hides every element below it; a line of text keeps
  // the rest of the note usable and says what went wrong.
  if (kReleaseMode) {
    ErrorWidget.builder = (details) => Directionality(
      textDirection: TextDirection.ltr,
      child: Text(
        '${details.exception}',
        style: const TextStyle(color: Color(0xFFE06C75), fontSize: 12),
      ),
    );
  }
  final store = await SettingsStore.open(rootBundle);
  if (store.directory case final directory?) errorLog.open(directory);
  final controller = SettingsController(store, await store.load());
  runApp(MorgSettingsScope(controller: controller, child: const MorgApp()));
}

class MorgApp extends StatelessWidget {
  const MorgApp({super.key});

  ThemeData _theme(NorgTheme norg, Brightness brightness) => ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: norg['@neorg.headings.1.prefix'].foreground ?? norg.foreground,
      brightness: brightness,
      surface: norg.background,
      onSurface: norg.foreground,
    ),
    scaffoldBackgroundColor: norg.background,
    appBarTheme: AppBarTheme(
      backgroundColor:
          norg['@neorg.tags.ranged_verbatim.code_block'].background,
      foregroundColor: norg.foreground,
    ),
    fontFamily: 'JetBrainsMono',
    fontFamilyFallback: const ['SymbolsNerdFontMono', 'Noto Color Emoji'],
  );

  @override
  Widget build(BuildContext context) {
    final settings = MorgSettingsScope.of(context);
    return MaterialApp(
      title: 'Morg',
      debugShowCheckedModeBanner: false,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: _theme(settings.theme.light, Brightness.light),
      darkTheme: _theme(settings.theme.dark, Brightness.dark),
      themeMode: settings.config.themeMode,
      locale: settings.config.locale,
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static final _isAndroid = !kIsWeb && Platform.isAndroid;
  var _storageGranted = !_isAndroid;
  // Before Android 11 all-files access does not exist; folders are then picked through SAF.
  var _storageRestricted = false;
  final _saf = SafUtil();

  @override
  void initState() {
    super.initState();
    if (!_storageGranted) _checkStorage();
  }

  Future<void> _checkStorage({bool request = false}) async {
    final permission = Permission.manageExternalStorage;
    final status = request
        ? await permission.request()
        : await permission.status;
    if (!mounted) return;
    setState(() {
      _storageGranted = status.isGranted;
      _storageRestricted = status.isRestricted;
    });
  }

  void _push(Widget screen) =>
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => screen));

  Future<void> _openFile() async {
    if (_isAndroid) {
      final document = await _saf.pickFile();
      if (document == null || !mounted) return;
      final store = SafFileStore(document.uri, document.name);
      _push(DocumentScreen(note: NoteRef(store, document.name)));
      return;
    }
    final file = await FilePicker.pickFile(
      dialogTitle: context.l10n.pickNorgFile,
    );
    if (file == null || !mounted) return;
    final path = kIsWeb ? null : file.path;
    if (path != null) {
      final store = LocalStore(File(path).parent);
      _push(DocumentScreen(note: NoteRef(store, p.basename(path))));
      return;
    }
    final source = utf8.decode(await file.readAsBytes(), allowMalformed: true);
    _push(DocumentScreen.memory(source, name: file.name));
  }

  Future<void> _openDocs(String document) async {
    final docs = {
      for (final name in ['neorg.norg', 'cheatsheet.norg'])
        name: await rootBundle.loadString('assets/docs/$name'),
    };
    _push(DocumentScreen(note: NoteRef(MemoryStore('Neorg', docs), document)));
  }

  Future<String?> _pickFolder({String? initialUri, String? title}) async {
    if (!_isAndroid) {
      return FilePicker.getDirectoryPath(
        dialogTitle: title ?? context.l10n.addWorkspace,
      );
    }
    final folder = await _saf.pickDirectory(
      initialUri: initialUri,
      writePermission: true,
      persistablePermission: true,
    );
    if (folder == null) return null;
    final local = _storageGranted ? localPathForTree(folder.uri) : null;
    return local ?? folder.uri;
  }

  Future<String?> _askName({
    required String initial,
    required String confirm,
    String? title,
    String? hint,
    String? renaming,
  }) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => PromptDialog(
        title: title ?? context.l10n.workspaceName,
        hint: hint ?? context.l10n.workspaceNameHint,
        confirm: confirm,
        initial: initial,
      ),
    );
    final trimmed = name?.trim() ?? '';
    if (trimmed.isEmpty || !mounted) return null;
    if (trimmed.contains('/')) {
      context.notify((l10n) => l10n.workspaceNameSlash);
      return null;
    }
    final taken =
        trimmed != renaming &&
        MorgSettingsScope.of(context).config.workspaces.containsKey(trimmed);
    if (taken) context.notify((l10n) => l10n.workspaceExists(trimmed));
    return taken ? null : trimmed;
  }

  Future<void> _addWorkspace() async {
    final create = await showModalBottomSheet<bool>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.create_new_folder),
              title: Text(context.l10n.newWorkspace),
              onTap: () => Navigator.pop(context, true),
            ),
            ListTile(
              leading: const Icon(Icons.folder_open),
              title: Text(context.l10n.existingFolder),
              onTap: () => Navigator.pop(context, false),
            ),
          ],
        ),
      ),
    );
    if (create == null || !mounted) return;
    await (create ? _newWorkspace() : _existingWorkspace());
  }

  Future<void> _newWorkspace() async {
    final controller = MorgSettingsScope.controllerOf(context);
    final name = await _askName(
      initial: '',
      confirm: context.l10n.create,
      title: context.l10n.newWorkspace,
      hint: context.l10n.newWorkspaceHint,
    );
    if (name == null || !mounted) return;
    final parent = await _pickFolder(title: context.l10n.newWorkspaceLocation);
    if (parent == null || !mounted) return;
    try {
      await controller.setWorkspace(
        name,
        await createWorkspaceFolder(parent, name),
      );
      final config = controller.value.config;
      final index = NoteRef(
        Workspaces.of(config).all[name]!.store,
        config.indexFile,
      );
      await createNote(index, author: config.author);
      if (mounted) _push(DocumentScreen(note: index));
    } on FileSystemException catch (error) {
      if (mounted) context.notify((l10n) => l10n.createFailed('$error'));
    }
  }

  Future<void> _existingWorkspace() async {
    final controller = MorgSettingsScope.controllerOf(context);
    final location = await _pickFolder();
    if (location == null || !mounted) return;
    final name = await _askName(
      initial:
          (isContentUri(location) ? Uri.decodeComponent(location) : location)
              .split(RegExp('[:/]'))
              .last,
      confirm: context.l10n.add,
    );
    if (name != null) await controller.setWorkspace(name, location);
  }

  Future<Workspace?> _relocate(Workspace workspace) async {
    final controller = MorgSettingsScope.controllerOf(context);
    final store = workspace.store;
    final location = await _pickFolder(
      initialUri: store is SafStore ? store.treeUri : null,
    );
    if (location == null) return null;
    await controller.setWorkspace(workspace.name, location);
    return Workspaces.of(controller.value.config).all[workspace.name];
  }

  void _notifyUnreadable(Workspace workspace, FileSystemException error) {
    if (mounted) {
      context.notify(
        (l10n) => l10n.couldNotReadAt(workspace.store.location, '$error'),
      );
    }
  }

  Future<Workspace?> _accessible(Workspace workspace) async {
    final bool reachable;
    try {
      reachable = await workspace.store.isReachable();
    } on FileSystemException catch (error) {
      _notifyUnreadable(workspace, error);
      return null;
    }
    return reachable ? workspace : _relocate(workspace);
  }

  Future<void> _openWorkspace(Workspace workspace) async {
    final target = await _accessible(workspace);
    if (target == null || !mounted) return;
    final config = MorgSettingsScope.of(context).config;
    final index = NoteRef(target.store, config.indexFile);
    final bool hasIndex;
    try {
      hasIndex = await target.store.exists(index.path);
    } on FileSystemException catch (error) {
      _notifyUnreadable(target, error);
      return;
    }
    if (hasIndex) {
      if (mounted) _push(DocumentScreen(note: index));
      return;
    }
    if (!mounted) return;
    final create = await confirm(
      context,
      title: context.l10n.noIndexTitle(config.indexFile),
      content: context.l10n.noIndexBody,
      accept: context.l10n.create,
      cancel: context.l10n.browseFiles,
    );
    if (create == null || !mounted) return;
    if (create) {
      try {
        await createNote(index, author: config.author);
      } on FileSystemException catch (error) {
        if (mounted) context.notify((l10n) => l10n.createFailed('$error'));
        return;
      }
      if (mounted) _push(DocumentScreen(note: index));
    } else {
      _push(WorkspaceScreen(workspace: target));
    }
  }

  Future<void> _workspaceMenu(Workspace workspace) async {
    final action = await showModalBottomSheet<_WorkspaceAction>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                workspace.name,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              subtitle: _WorkspaceLocation(workspace),
            ),
            for (final (action, icon, label) in [
              (
                _WorkspaceAction.browse,
                Icons.folder_open,
                context.l10n.browseFiles,
              ),
              (
                _WorkspaceAction.relocate,
                Icons.drive_file_move,
                context.l10n.changeFolder,
              ),
              (_WorkspaceAction.rename, Icons.edit, context.l10n.rename),
              (
                _WorkspaceAction.remove,
                Icons.delete_outline,
                context.l10n.remove,
              ),
            ])
              ListTile(
                leading: Icon(icon),
                title: Text(label),
                onTap: () => Navigator.pop(context, action),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case _WorkspaceAction.browse:
        if (await _accessible(workspace) case final target? when mounted) {
          _push(WorkspaceScreen(workspace: target));
        }
      case _WorkspaceAction.relocate:
        await _relocate(workspace);
      case _WorkspaceAction.rename:
        final controller = MorgSettingsScope.controllerOf(context);
        final name = await _askName(
          initial: workspace.name,
          confirm: context.l10n.rename,
          renaming: workspace.name,
        );
        if (name != null && name != workspace.name) {
          await controller.renameWorkspace(workspace.name, name);
        }
      case _WorkspaceAction.remove:
        await _removeWorkspace(workspace);
      case null:
    }
  }

  Future<void> _removeWorkspace(Workspace workspace) async {
    final controller = MorgSettingsScope.controllerOf(context);
    final remove = await confirm(
      context,
      title: context.l10n.removeWorkspace(workspace.name),
      content: context.l10n.removeWorkspaceBody,
      accept: context.l10n.remove,
    );
    if (!(remove ?? false)) return;
    await controller.setWorkspace(workspace.name, null);
    final remaining = Workspaces.of(controller.value.config).all.values;
    if (!remaining.any(
      (other) => _grantOf(other.store) == _grantOf(workspace.store),
    )) {
      await workspace.store.release();
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = MorgSettingsScope.of(context).config;
    final workspaces = kIsWeb ? null : Workspaces.of(config);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Morg'),
        actions: [
          IconButton(
            tooltip: context.l10n.aboutMorg,
            onPressed: () => _push(const AboutScreen()),
            icon: const Icon(Icons.info_outline),
          ),
          IconButton(
            tooltip: context.l10n.settings,
            onPressed: () => _push(const SettingsScreen()),
            icon: const Icon(Icons.settings),
          ),
          const ThemeToggleButton(),
        ],
      ),
      floatingActionButton: workspaces == null
          ? null
          : FloatingActionButton.extended(
              onPressed: _addWorkspace,
              icon: const Icon(Icons.add),
              label: Text(context.l10n.addWorkspace),
            ),
      body: ListView(
        children: [
          if (!_storageGranted && !_storageRestricted)
            Card(
              margin: const EdgeInsets.all(12),
              child: ListTile(
                leading: const Icon(Icons.folder_off),
                title: Text(context.l10n.fileAccess),
                subtitle: Text(context.l10n.fileAccessBody),
                trailing: FilledButton(
                  onPressed: () => _checkStorage(request: true),
                  child: Text(context.l10n.grant),
                ),
              ),
            ),
          if (workspaces != null) ...[
            ListTile(dense: true, title: Text(context.l10n.workspaces)),
            if (workspaces.all.isEmpty)
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text(context.l10n.noWorkspaces),
              ),
            for (final workspace in workspaces.all.values)
              _WorkspaceTile(
                key: ValueKey((workspace.store.id, _storageGranted)),
                workspace: workspace,
                isDefault: workspace.name == config.defaultWorkspace,
                onTap: () => _openWorkspace(workspace),
                onLongPress: () => _workspaceMenu(workspace),
              ),
            const Divider(),
          ],
          ListTile(
            leading: const Icon(Icons.file_open),
            title: Text(context.l10n.openFile),
            subtitle: _isAndroid ? Text(context.l10n.alsoFromCloud) : null,
            onTap: _openFile,
          ),
          ListTile(
            leading: const Icon(Icons.menu_book),
            title: Text(context.l10n.norgGuide),
            onTap: () => _openDocs('neorg.norg'),
          ),
          ListTile(
            leading: const Icon(Icons.bolt),
            title: Text(context.l10n.norgCheatsheet),
            onTap: () => _openDocs('cheatsheet.norg'),
          ),
        ],
      ),
    );
  }
}

enum _WorkspaceAction { browse, relocate, rename, remove }

String _grantOf(NoteFolder store) =>
    store is SafStore ? store.grantUri : store.id;

class _WorkspaceTile extends StatefulWidget {
  const _WorkspaceTile({
    super.key,
    required this.workspace,
    required this.isDefault,
    required this.onTap,
    required this.onLongPress,
  });

  final Workspace workspace;
  final bool isDefault;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  State<_WorkspaceTile> createState() => _WorkspaceTileState();
}

class _WorkspaceTileState extends State<_WorkspaceTile> {
  late final _missing = widget.workspace.store.isMissing();

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _missing,
    builder: (context, snapshot) {
      final missing = snapshot.data ?? false;
      final store = widget.workspace.store;
      return ListTile(
        leading: Icon(
          store.remote
              ? Icons.cloud
              : widget.isDefault
              ? Icons.folder_special
              : Icons.folder,
        ),
        title: Text(widget.workspace.name),
        subtitle: _HomeScreenState._isAndroid && missing
            ? Text(context.l10n.workspaceMissing)
            : _WorkspaceLocation(widget.workspace),
        enabled: _HomeScreenState._isAndroid || !missing,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
      );
    },
  );
}

class _WorkspaceLocation extends StatelessWidget {
  const _WorkspaceLocation(this.workspace);

  final Workspace workspace;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: workspace.store.label(),
    builder: (context, snapshot) =>
        Text(snapshot.data ?? workspace.store.location),
  );
}

import 'dart:io';

import 'package:flutter/material.dart';

import 'document_screen.dart';
import 'dialogs.dart';
import 'l10n/l10n.dart';
import 'norg/ast.dart';
import 'norg/edits.dart';
import 'norg/structure.dart';
import 'todo_menu.dart';
import 'workspace/index.dart';
import 'workspace/store.dart';
import 'workspace/workspace.dart';

enum FindTab { search, agenda, tasks }

const _statusOrder = [
  TodoStatus.urgent,
  TodoStatus.pending,
  TodoStatus.undone,
  TodoStatus.needsInput,
  TodoStatus.onHold,
  TodoStatus.recurring,
  TodoStatus.done,
  TodoStatus.cancelled,
];
const _closed = {TodoStatus.done, TodoStatus.cancelled};
const _maxMatches = 300;

class _Match {
  const _Match(this.note, this.line, this.text);
  final IndexedNote note;
  final int line;
  final String text;
}

class _NoteTask {
  const _NoteTask(this.note, this.task);
  final IndexedNote note;
  final TaskEntry task;
}

class _Dated {
  const _Dated(this.entry, this.marker, this.date);
  final _NoteTask entry;
  final String marker;
  final DateTime date;
}

int _rank(TodoStatus? status) =>
    status == null ? _statusOrder.length : _statusOrder.indexOf(status);

class _Query {
  _Query(String query)
    : _alternatives = [
        for (final term in query.trim().split(RegExp(r'\s+')))
          if (term.isNotEmpty)
            [
              for (final option in term.split('|'))
                if (option.isNotEmpty) option,
            ],
      ];

  // Every term (one of its | options) must appear; a lowercase option ignores case.
  final List<List<String>> _alternatives;

  bool _contains(String text, String lower) => _alternatives.every(
    (options) => options.any(
      (option) => option.toLowerCase() == option
          ? lower.contains(option)
          : text.contains(option),
    ),
  );

  bool matches(String text) => _contains(text, text.toLowerCase());

  // What a line matches, the whole note contains: notes that cannot match are
  // skipped without scanning their lines one by one.
  bool mayMatch(IndexedNote note) => _contains(note.source, note.lowerSource);
}

class FindScreen extends StatefulWidget {
  const FindScreen({
    super.key,
    required this.workspace,
    this.initialTab = FindTab.search,
  });

  final Workspace workspace;
  final FindTab initialTab;

  @override
  State<FindScreen> createState() => _FindScreenState();
}

class _FindScreenState extends State<FindScreen> {
  late final _index = WorkspaceIndex.of(widget.workspace.store);
  final _query = TextEditingController();
  final _statuses = {..._statusOrder}..removeAll(_closed);
  Widget? _shown;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      await _index.refresh();
    } on FileSystemException catch (error) {
      if (mounted) {
        context.notify(
          (l10n) =>
              l10n.couldNotReadAt(widget.workspace.store.location, '$error'),
        );
      }
    }
  }

  Future<void> _open(IndexedNote note, int line) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => DocumentScreen(note: note.ref, initialLine: line),
    ),
  );

  Future<void> _edit(IndexedNote note, SourceEdit edit) async {
    final NoteRef(:store, :path) = note.ref;
    try {
      final current = await store.read(path);
      if (current != note.source) {
        _index.updated(path, current);
        if (mounted) context.notify((l10n) => l10n.editNotApplied);
        return;
      }
      final source = touchUpdated(edit(current), DateTime.now());
      await store.write(path, source);
      _index.updated(path, source);
    } on FileSystemException catch (error) {
      if (mounted) context.notify((l10n) => l10n.saveFailed('$error'));
    }
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: FindTab.values.length,
    initialIndex: widget.initialTab.index,
    child: Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _query,
          autofocus: widget.initialTab == FindTab.search,
          decoration: InputDecoration(
            hintText: context.l10n.searchHint(widget.workspace.name),
            border: InputBorder.none,
          ),
          onChanged: (_) => setState(() {}),
        ),
        actions: [
          if (_query.text.isNotEmpty)
            IconButton(
              tooltip: context.l10n.clear,
              icon: const Icon(Icons.clear),
              onPressed: () => setState(_query.clear),
            ),
          ValueListenableBuilder(
            valueListenable: _index.refreshing,
            builder: (context, refreshing, _) => IconButton(
              tooltip: context.l10n.refresh,
              icon: const Icon(Icons.sync),
              onPressed: refreshing ? null : _refresh,
            ),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(kTextTabBarHeight + 2),
          child: Column(
            children: [
              TabBar(
                tabs: [
                  Tab(text: context.l10n.search),
                  Tab(text: context.l10n.agenda),
                  Tab(text: context.l10n.tasks),
                ],
              ),
              ValueListenableBuilder(
                valueListenable: _index.refreshing,
                builder: (context, refreshing, _) => refreshing
                    ? const LinearProgressIndicator(minHeight: 2)
                    : const SizedBox(height: 2),
              ),
            ],
          ),
        ),
      ),
      body: ValueListenableBuilder(
        valueListenable: _index.notes,
        builder: (context, notes, _) {
          // A note saved from a screen opened on top updates the index; this
          // screen catches up when it is shown again instead of recomputing unseen.
          if (!(ModalRoute.of(context)?.isCurrent ?? true)) {
            if (_shown case final shown?) return shown;
          }
          return _shown = notes == null
              ? const Center(child: CircularProgressIndicator())
              : TabBarView(
                  children: [
                    for (final tab in [_searchResults, _agenda, _taskList])
                      Builder(builder: (_) => tab(notes)),
                  ],
                );
        },
      ),
    ),
  );

  Widget _empty() => Center(child: Text(context.l10n.noResults));

  Widget _searchResults(List<IndexedNote> notes) {
    final query = _query.text.trim();
    if (query.isEmpty) return const SizedBox.shrink();
    final search = _Query(query);
    final results = <_Match>[];
    for (final note in notes) {
      if (results.length >= _maxMatches) break;
      if (search.matches(note.title)) {
        results.add(_Match(note, 0, note.title));
      }
      if (!search.mayMatch(note)) continue;
      for (final (line, text) in note.lines.indexed) {
        if (results.length >= _maxMatches) break;
        if (text.trim().isNotEmpty && search.matches(text)) {
          results.add(_Match(note, line, text.trim()));
        }
      }
    }
    if (results.isEmpty) return _empty();
    return ListView.builder(
      itemCount: results.length,
      itemBuilder: (context, index) {
        final match = results[index];
        final first = index == 0 || results[index - 1].note != match.note;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (first)
              ListTile(
                dense: true,
                leading: const Icon(Icons.description_outlined),
                title: Text(
                  match.note.title,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                subtitle: Text(match.note.ref.path),
                onTap: () => _open(match.note, 0),
              ),
            if (match.line > 0 || match.text != match.note.title)
              ListTile(
                contentPadding: const EdgeInsets.only(left: 56, right: 16),
                title: Text(match.text, maxLines: 2),
                trailing: Text('${match.line + 1}'),
                onTap: () => _open(match.note, match.line),
              ),
          ],
        );
      },
    );
  }

  Iterable<_NoteTask> _tasks(List<IndexedNote> notes) sync* {
    final search = _Query(_query.text);
    for (final note in notes) {
      for (final task in note.tasks) {
        if (search.matches(task.title)) yield _NoteTask(note, task);
      }
    }
  }

  Widget _taskTile(_NoteTask entry, {String? date}) {
    final _NoteTask(:note, :task) = entry;
    final status = task.status;
    final details = [
      note.title,
      ?date,
      if (task.priority case final priority?) context.l10n.priority(priority),
    ];
    return ListTile(
      leading: SizedBox(
        width: 48,
        child: status == null
            ? const Icon(Icons.event_outlined)
            : GestureDetector(
                onTap: () => _edit(
                  note,
                  (source) => cycleTodo(source, note.blocks, task.line),
                ),
                onLongPressStart: (press) async {
                  final edit = await pickTaskEdit(
                    context,
                    position: press.globalPosition,
                    blocks: note.blocks,
                    line: task.line,
                    status: status,
                    due: task.date('<', today: DateTime.now()),
                  );
                  if (edit != null) await _edit(note, edit);
                },
                child: Text(
                  todoIcon(context, status),
                  style: todoStyle(context, status),
                ),
              ),
      ),
      title: Text(task.title),
      subtitle: Text(details.join(' · ')),
      onTap: () => _open(note, task.line),
    );
  }

  Widget _taskList(List<IndexedNote> notes) {
    final today = DateTime.now();
    final far = DateTime(9999);
    // Sort keys computed once per task, not per comparison.
    final keyed = [
      for (final entry in _tasks(notes))
        if (_statuses.contains(entry.task.status))
          (
            _rank(entry.task.status),
            entry.task.date('<', today: today) ?? far,
            entry,
          ),
    ]..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2.compareTo(b.$2));
    final tasks = [for (final (_, _, entry) in keyed) entry];
    return Column(
      children: [
        SizedBox(
          height: 56,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            children: [
              for (final status in _statusOrder)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    label: Text(
                      '${todoIcon(context, status)} '
                      '${todoLabel(context.l10n, status)}',
                    ),
                    selected: _statuses.contains(status),
                    onSelected: (selected) => setState(() {
                      selected
                          ? _statuses.add(status)
                          : _statuses.remove(status);
                    }),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: tasks.isEmpty
              ? _empty()
              : ListView.builder(
                  itemCount: tasks.length,
                  itemBuilder: (context, index) => _taskTile(tasks[index]),
                ),
        ),
      ],
    );
  }

  String _dateLabel(_Dated dated) {
    final l10n = context.l10n;
    final day = formatWhen(context, dated.date);
    return switch (dated.marker) {
      '<' => l10n.dueOn(day),
      '>' => l10n.startsOn(day),
      '+' => l10n.repeatsOn(day),
      _ => l10n.happensOn(day),
    };
  }

  String _dayHeader(DateTime day, DateTime today) {
    final l10n = context.l10n;
    if (DateUtils.isSameDay(day, today)) return l10n.today;
    if (DateUtils.isSameDay(day, DateUtils.addDaysToDate(today, 1))) {
      return l10n.tomorrow;
    }
    return MaterialLocalizations.of(context).formatFullDate(day);
  }

  Widget _agenda(List<IndexedNote> notes) {
    final today = DateUtils.dateOnly(DateTime.now());
    final dated = [
      for (final entry in _tasks(notes))
        if (!_closed.contains(entry.task.status))
          for (final marker in dateMarkers)
            if (entry.task.date(marker, today: today) case final date?)
              _Dated(entry, marker, date),
    ]..sort((a, b) => a.date.compareTo(b.date));
    final overdue = [
      for (final item in dated)
        if (item.marker == '<' && item.date.isBefore(today)) item,
    ];
    final upcoming = [
      for (final item in dated)
        if (!item.date.isBefore(today)) item,
    ];
    if (overdue.isEmpty && upcoming.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(context.l10n.noDatedTasks, textAlign: TextAlign.center),
        ),
      );
    }
    Widget header(String text, {Color? color}) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(color: color),
      ),
    );
    // Rows are described first and built only when scrolled into view.
    final rows = <Widget Function()>[
      if (overdue.isNotEmpty) ...[
        () => header(
          context.l10n.overdue,
          color: Theme.of(context).colorScheme.error,
        ),
        for (final item in overdue)
          () => _taskTile(item.entry, date: _dateLabel(item)),
      ],
      for (final (index, item) in upcoming.indexed) ...[
        if (index == 0 ||
            !DateUtils.isSameDay(upcoming[index - 1].date, item.date))
          () => header(_dayHeader(item.date, today)),
        () => _taskTile(item.entry, date: _dateLabel(item)),
      ],
    ];
    return ListView.builder(
      itemCount: rows.length,
      itemBuilder: (context, index) => rows[index](),
    );
  }
}

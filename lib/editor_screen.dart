import 'dart:io';

import 'package:flutter/material.dart';
import 'package:re_editor/re_editor.dart';

import 'dialogs.dart';
import 'l10n/l10n.dart';
import 'source_editor.dart';

// Up to this many lines the whole file is a TextField, which keeps the
// keyboard's autocorrect, suggestions and capitalization; a keystroke there
// lays out the whole text, O(n), cheap at this size. Longer files use
// re_editor, which lays out only the visible lines, O(line + visible).
const _largeFile = 2000;

// Enter continues list and quote items as in the inline editor. The new line
// is written whole (indentation included, tabs too), as the TextField does.
class _NorgLines extends CodeLineEditingControllerDelegate {
  _NorgLines(String text)
    : super(
        delegate: CodeLineEditingController.fromText(
          text,
          // re_editor splits on any line break; joining keeps the note's.
          CodeLineOptions(
            lineBreak: text.contains('\r\n')
                ? TextLineBreak.crlf
                : TextLineBreak.lf,
          ),
        ),
      );

  @override
  void applyNewLine() {
    final selection = this.selection;
    if (!selection.isCollapsed) return super.applyNewLine();
    final index = selection.extentIndex;
    final line = codeLines[index].text;
    final offset = selection.extentOffset;
    final prefix = listContinuation(
      line.substring(0, offset),
      line.substring(offset),
    );
    if (prefix == null) return super.applyNewLine();
    if (prefix.isEmpty) {
      replaceSelection(
        '',
        CodeLineSelection(
          baseIndex: index,
          baseOffset: 0,
          extentIndex: index,
          extentOffset: offset,
        ),
      );
      return;
    }
    replaceSelection('\n$prefix');
  }
}

final _toolbar = MobileSelectionToolbarController(
  builder:
      ({
        required context,
        required anchors,
        required controller,
        required onDismiss,
        required onRefresh,
      }) {
        void run(VoidCallback action) {
          action();
          onDismiss();
        }

        return AdaptiveTextSelectionToolbar.buttonItems(
          anchors: anchors,
          buttonItems: [
            if (!controller.selection.isCollapsed) ...[
              ContextMenuButtonItem(
                type: ContextMenuButtonType.cut,
                onPressed: () => run(controller.cut),
              ),
              ContextMenuButtonItem(
                type: ContextMenuButtonType.copy,
                onPressed: () => run(controller.copy),
              ),
            ],
            ContextMenuButtonItem(
              type: ContextMenuButtonType.paste,
              onPressed: () => run(controller.paste),
            ),
            ContextMenuButtonItem(
              type: ContextMenuButtonType.selectAll,
              onPressed: () {
                controller.selectAll();
                onRefresh();
              },
            ),
          ],
        );
      },
);

class EditorScreen extends StatefulWidget {
  const EditorScreen({
    super.key,
    required this.title,
    required this.source,
    required this.onSave,
    this.completions,
  });

  final String title;
  final String source;
  final Future<void> Function(String source) onSave;
  final LinkCompletions? completions;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  late final _large = '\n'.allMatches(widget.source).length >= _largeFile;
  late final _field = _large
      ? null
      : TextEditingController(text: widget.source);
  late final _lines = _large ? _NorgLines(widget.source) : null;
  // What was saved: the text for the TextField; for re_editor the lines
  // object, so "unsaved" is an O(1) identity check per keystroke.
  late Object _saved;
  var _saving = false;
  // Only the title and save button follow it, so a keystroke does not rebuild the screen.
  final _dirty = ValueNotifier(false);

  Listenable get _changes => (_field ?? _lines)!;

  Object get _version => _field?.text ?? _lines!.codeLines;

  @override
  void initState() {
    super.initState();
    _saved = _version;
    _changes.addListener(_updateDirty);
  }

  void _updateDirty() =>
      _dirty.value = _large ? !identical(_version, _saved) : _version != _saved;

  @override
  void dispose() {
    _field?.dispose();
    _lines?.dispose();
    _dirty.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final version = _version;
    try {
      await widget.onSave(_field?.text ?? _lines!.text);
      if (mounted) {
        setState(() => _saved = version);
        _updateDirty();
      }
    } on FileSystemException catch (error) {
      if (mounted) context.notify((l10n) => l10n.saveFailed('$error'));
    } on FormatException catch (error) {
      if (mounted) context.notify((l10n) => l10n.invalidFile('$error'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _confirmDiscard() async {
    final discard = await confirm(
      context,
      title: context.l10n.unsavedChangesTitle,
      content: context.l10n.discardChangesQuestion,
      accept: context.l10n.discard,
      cancel: context.l10n.keepEditing,
    );
    if ((discard ?? false) && mounted) Navigator.of(context).pop();
  }

  Caret? _caret() {
    final lines = _lines!;
    final selection = lines.selection;
    if (!selection.isCollapsed) return null;
    return (
      line: lines.codeLines[selection.extentIndex].text,
      offset: selection.extentOffset,
    );
  }

  void _replace(int start, int end, String text, int cursorAfter) {
    final lines = _lines!;
    final index = lines.selection.extentIndex;
    lines
      ..replaceSelection(
        text,
        CodeLineSelection(
          baseIndex: index,
          baseOffset: start,
          extentIndex: index,
          extentOffset: end,
        ),
      )
      ..selection = CodeLineSelection.collapsed(
        index: index,
        offset: cursorAfter,
      );
  }

  Widget _textField(TextEditingController field) => Column(
    children: [
      if (widget.completions case final completions?)
        CompletionBar.forText(controller: field, completions: completions),
      Expanded(
        child: TextField(
          controller: field,
          expands: true,
          maxLines: null,
          keyboardType: TextInputType.multiline,
          inputFormatters: const [ListContinuation()],
          style: Theme.of(context).textTheme.bodyMedium,
          decoration: const InputDecoration(
            border: InputBorder.none,
            contentPadding: EdgeInsets.all(12),
          ),
        ),
      ),
    ],
  );

  Widget _codeEditor(_NorgLines lines) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      children: [
        Expanded(
          child: CodeEditor(
            controller: lines,
            toolbarController: _toolbar,
            wordWrap: true,
            // Pairing quotes and brackets would double them in prose and JSON.
            autocompleteSymbols: false,
            padding: const EdgeInsets.all(12),
            style: CodeEditorStyle(
              fontSize: theme.textTheme.bodyMedium?.fontSize,
              fontFamily: 'JetBrainsMono',
              fontFamilyFallback: const ['SymbolsNerdFontMono'],
              textColor: colors.onSurface,
              backgroundColor: colors.surface,
              cursorColor: colors.primary,
              selectionColor: colors.primary.withValues(alpha: 0.3),
            ),
          ),
        ),
        // Below the editor, just above the keyboard: built after the editor,
        // which notifies its controller's listeners while it is set up, and
        // inside its tap region, so picking a link keeps the keyboard open.
        if (widget.completions case final completions?)
          CodeEditorTapRegion(
            child: CompletionBar(
              listenable: lines,
              caret: _caret,
              replace: _replace,
              completions: completions,
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _dirty,
    builder: (context, dirty, body) => PopScope(
      canPop: !dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmDiscard();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(dirty ? '${widget.title} •' : widget.title),
          actions: [
            IconButton(
              tooltip: context.l10n.save,
              onPressed: dirty && !_saving ? _save : null,
              icon: const Icon(Icons.save),
            ),
          ],
        ),
        body: body,
      ),
    ),
    child: switch ((_field, _lines)) {
      (final field?, _) => _textField(field),
      (_, final lines?) => _codeEditor(lines),
      _ => const SizedBox.shrink(),
    },
  );
}

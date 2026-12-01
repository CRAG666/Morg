import 'dart:io';

import 'package:flutter/material.dart';
import 'package:re_editor/re_editor.dart';

import 'dialogs.dart';
import 'l10n/l10n.dart';
import 'source_editor.dart';

// Enter continues list and quote items as in the inline editor; re_editor
// already carries the line's indentation over.
class _NorgLines extends CodeLineEditingControllerDelegate {
  _NorgLines(String text)
    : super(delegate: CodeLineEditingController.fromText(text));

  @override
  void applyNewLine() {
    final selection = this.selection;
    if (!selection.isCollapsed) return super.applyNewLine();
    final index = selection.extentIndex;
    final line = codeLines[index].text;
    final offset = selection.extentOffset;
    final before = line.substring(0, offset);
    final prefix = listContinuation(before, line.substring(offset));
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
    super.applyNewLine();
    replaceSelection(
      prefix.substring(before.length - before.trimLeft().length),
    );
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

// The whole file in re_editor, which keeps text in segments of lines and lays
// out only the visible ones: a keystroke costs O(line + visible lines), not
// O(file) as a TextField over the whole text did. The text is joined only to
// save, and "unsaved" compares the lines object, O(1) per keystroke.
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
  late final _controller = _NorgLines(widget.source);
  late CodeLines _saved = _controller.codeLines;
  var _saving = false;
  // Only the title and save button follow it, so a keystroke does not rebuild the screen.
  final _dirty = ValueNotifier(false);

  @override
  void initState() {
    super.initState();
    _controller.addListener(_updateDirty);
  }

  void _updateDirty() =>
      _dirty.value = !identical(_controller.codeLines, _saved);

  @override
  void dispose() {
    _controller.dispose();
    _dirty.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final lines = _controller.codeLines;
    try {
      await widget.onSave(_controller.text);
      if (mounted) {
        setState(() => _saved = lines);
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
    final selection = _controller.selection;
    if (!selection.isCollapsed) return null;
    return (
      line: _controller.codeLines[selection.extentIndex].text,
      offset: selection.extentOffset,
    );
  }

  void _replace(int start, int end, String text, int cursorAfter) {
    final index = _controller.selection.extentIndex;
    _controller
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ValueListenableBuilder(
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
      child: Column(
        children: [
          Expanded(
            child: CodeEditor(
              controller: _controller,
              toolbarController: _toolbar,
              wordWrap: true,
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
          // Below the editor, just above the keyboard; built after the editor,
          // which notifies its controller's listeners while it is set up.
          if (widget.completions case final completions?)
            CompletionBar(
              listenable: _controller,
              caret: _caret,
              replace: _replace,
              completions: completions,
            ),
        ],
      ),
    );
  }
}

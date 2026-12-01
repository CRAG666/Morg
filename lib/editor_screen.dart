import 'dart:io';

import 'package:flutter/material.dart';

import 'dialogs.dart';
import 'l10n/l10n.dart';
import 'source_editor.dart';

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
  late final _controller = TextEditingController(text: widget.source);
  late String _saved = widget.source;
  var _saving = false;
  // Only the title and save button follow it, so a keystroke does not rebuild the screen.
  final _dirty = ValueNotifier(false);

  @override
  void initState() {
    super.initState();
    _controller.addListener(_updateDirty);
  }

  void _updateDirty() => _dirty.value = _controller.text != _saved;

  @override
  void dispose() {
    _controller.dispose();
    _dirty.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final source = _controller.text;
    try {
      await widget.onSave(source);
      if (mounted) {
        setState(() => _saved = source);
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
    child: Column(
      children: [
        if (widget.completions case final completions?)
          CompletionBar(controller: _controller, completions: completions),
        Expanded(
          child: TextField(
            controller: _controller,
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
    ),
  );
}

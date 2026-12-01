import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

typedef LinkCompletions = Iterable<String> Function(String query);

final _iterable = RegExp(r'^(\s*)(-+|~+|>+)(\s+)(\([^)]*\)\s+)?(.*)$');
final _openLink = RegExp(r'\{([^{}\n]*)$');

// What Enter does at the end of [before] (the cursor's line up to the cursor),
// with [after] the rest of that line: the prefix that continues a list or
// quote item, '' to end the list (the item was empty), or null for a plain
// new line.
String? listContinuation(String before, String after) {
  final match = _iterable.firstMatch(before);
  if (match == null) return null;
  if (match[5]!.trim().isEmpty && after.trim().isEmpty) return '';
  return '${match[1]}${match[2]}${match[3]}${match[4] == null ? '' : '( ) '}';
}

class ListContinuation extends TextInputFormatter {
  const ListContinuation();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final cursor = newValue.selection.baseOffset;
    final text = newValue.text;
    final insertedNewline =
        cursor > 0 &&
        cursor <= text.length &&
        newValue.selection.isCollapsed &&
        oldValue.selection.isCollapsed &&
        text.length == oldValue.text.length + 1 &&
        oldValue.selection.baseOffset == cursor - 1 &&
        text[cursor - 1] == '\n';
    if (!insertedNewline) return newValue;
    final lineStart = cursor < 2 ? 0 : text.lastIndexOf('\n', cursor - 2) + 1;
    final lineEnd = text.indexOf('\n', cursor);
    final prefix = listContinuation(
      text.substring(lineStart, cursor - 1),
      text.substring(cursor, lineEnd < 0 ? text.length : lineEnd),
    );
    if (prefix == null) return newValue;
    if (prefix.isEmpty) {
      return TextEditingValue(
        text: text.replaceRange(lineStart, cursor, ''),
        selection: TextSelection.collapsed(offset: lineStart),
      );
    }
    return TextEditingValue(
      text: text.replaceRange(cursor, cursor, prefix),
      selection: TextSelection.collapsed(offset: cursor + prefix.length),
    );
  }
}

// The cursor's line and its offset in that line.
typedef Caret = ({String line, int offset});

class CompletionBar extends StatelessWidget {
  const CompletionBar({
    super.key,
    required this.listenable,
    required this.caret,
    required this.replace,
    required this.completions,
  });

  // For a text field. An open link never spans lines, so only the cursor's
  // line is read: O(line) per keystroke instead of O(text before the cursor).
  factory CompletionBar.forText({
    required TextEditingController controller,
    required LinkCompletions completions,
  }) {
    int lineStart(String text, int cursor) =>
        cursor > 0 ? text.lastIndexOf('\n', cursor - 1) + 1 : 0;
    return CompletionBar(
      listenable: controller,
      completions: completions,
      caret: () {
        final value = controller.value;
        final text = value.text;
        final cursor = value.selection.baseOffset;
        // The keyboard can report a cursor beyond the text right after switching fields.
        if (cursor < 0 ||
            cursor > text.length ||
            !value.selection.isCollapsed) {
          return null;
        }
        final start = lineStart(text, cursor);
        final end = text.indexOf('\n', cursor);
        return (
          line: text.substring(start, end < 0 ? text.length : end),
          offset: cursor - start,
        );
      },
      replace: (start, end, replacement, cursorAfter) {
        final text = controller.text;
        final line = lineStart(text, controller.selection.baseOffset);
        controller.value = TextEditingValue(
          text: text.replaceRange(line + start, line + end, replacement),
          selection: TextSelection.collapsed(offset: line + cursorAfter),
        );
      },
    );
  }

  final Listenable listenable;
  final Caret? Function() caret;
  // Replaces [start, end) of the cursor's line, then puts the cursor at
  // [cursorAfter] in that line.
  final void Function(int start, int end, String text, int cursorAfter) replace;
  final LinkCompletions completions;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: listenable,
    builder: (context, _) {
      final position = caret();
      final match = position == null
          ? null
          : _openLink.firstMatch(position.line.substring(0, position.offset));
      final options = match == null
          ? const <String>[]
          : completions(match[1]!).take(12).toList();
      if (position == null || match == null || options.isEmpty) {
        return const SizedBox.shrink();
      }
      final (:line, :offset) = position;
      final closed = offset < line.length && line[offset] == '}';
      return SizedBox(
        height: 48,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          children: [
            for (final option in options)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ActionChip(
                  label: Text(option),
                  onPressed: () => replace(
                    match.start + 1,
                    offset,
                    closed ? option : '$option}',
                    match.start + 1 + option.length + 1,
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

class SourceEditor extends StatefulWidget {
  const SourceEditor({
    super.key,
    required this.source,
    required this.style,
    required this.highlight,
    required this.readOnly,
    required this.onDone,
    this.completions,
  });

  final String source;
  final TextStyle style;
  final TextSpan Function(String text) highlight;
  final bool readOnly;
  final void Function(String original, String text) onDone;
  final LinkCompletions? completions;

  @override
  State<SourceEditor> createState() => _SourceEditorState();
}

class _SourceEditorState extends State<SourceEditor> {
  late final _controller = HighlightingController(
    widget.highlight,
    text: widget.source,
  );
  final _focus = FocusNode();
  var _done = false;
  late final String _original;

  @override
  void initState() {
    super.initState();
    _original = widget.source;
    _focus.addListener(() {
      if (!_focus.hasFocus) _finish();
    });
  }

  void _finish() {
    if (_done) return;
    _done = true;
    widget.onDone(_original, _controller.text);
  }

  @override
  void dispose() {
    _finish();
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest
          .withValues(alpha: 0.5),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.completions case final completions?)
          TextFieldTapRegion(
            child: CompletionBar.forText(
              controller: _controller,
              completions: completions,
            ),
          ),
        TextField(
          controller: _controller,
          focusNode: _focus,
          autofocus: true,
          readOnly: widget.readOnly,
          maxLines: null,
          style: widget.style,
          inputFormatters: const [ListContinuation()],
          // Left when the finger lifts, not when it lands: closing on touch
          // down rebuilds the note under a finger that is still tapping it.
          onTapOutside: (_) {},
          onTapUpOutside: (_) => _focus.unfocus(),
          decoration: const InputDecoration.collapsed(hintText: ''),
        ),
      ],
    ),
  );
}

class HighlightingController extends TextEditingController {
  HighlightingController(this.highlight, {super.text});

  final TextSpan Function(String text) highlight;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) => highlight(text);
}

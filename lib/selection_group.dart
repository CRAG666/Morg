import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show Selectable, SelectedContent, SelectionRegistrar;

// Where a group that is not selectable registers. Its container is never
// built disabled: Flutter updates a disabled one in place, tells the selection
// before unregistering it and then calls its missing delegate, which breaks
// every frame after it whenever that group held the selection.
class _Unregistered implements SelectionRegistrar {
  const _Unregistered();

  @override
  void add(Selectable selectable) {}

  @override
  void remove(Selectable selectable) {}
}

class _MappedSelectionDelegate extends StaticSelectionContainerDelegate {
  _MappedSelectionDelegate(this.copied);

  String Function(String text) copied;

  @override
  SelectedContent? getSelectedContent() => switch (super.getSelectedContent()) {
    final content? => SelectedContent(plainText: copied(content.plainText)),
    null => null,
  };
}

class SelectionGroup extends StatefulWidget {
  const SelectionGroup({
    super.key,
    required this.copied,
    required this.child,
    this.enabled = true,
  });

  final String Function(String text) copied;
  final Widget child;
  final bool enabled;

  @override
  State<SelectionGroup> createState() => _SelectionGroupState();
}

class _SelectionGroupState extends State<SelectionGroup> {
  late final _delegate = _MappedSelectionDelegate(widget.copied);

  @override
  void dispose() {
    _delegate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _delegate.copied = widget.copied;
    return SelectionContainer(
      registrar: widget.enabled
          ? SelectionContainer.maybeOf(context)
          : const _Unregistered(),
      delegate: _delegate,
      child: widget.child,
    );
  }
}

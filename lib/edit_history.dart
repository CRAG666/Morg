import 'dart:collection';

// Whole versions, not diffs: a reload from disk can never make an undo apply
// to text it was not recorded on. Memory is bounded by count and by total size
// (oldest out first), so a huge note keeps fewer steps instead of 100 copies.
class EditHistory {
  EditHistory({this.limit = 100, this.maxCharacters = 4 << 20});

  final int limit;
  final int maxCharacters;
  final _undo = ListQueue<String>();
  final _redo = <String>[];
  var _characters = 0;

  bool get canUndo => _undo.isNotEmpty;

  bool get canRedo => _redo.isNotEmpty;

  void record(String previous) {
    _push(previous);
    _characters -= _redo.fold(0, (total, version) => total + version.length);
    _redo.clear();
  }

  String? undo(String current) {
    if (_undo.isEmpty) return null;
    final previous = _undo.removeLast();
    _redo.add(current);
    _characters += current.length - previous.length;
    return previous;
  }

  String? redo(String current) {
    if (_redo.isEmpty) return null;
    final next = _redo.removeLast();
    _characters -= next.length;
    _push(current);
    return next;
  }

  void _push(String version) {
    _undo.addLast(version);
    _characters += version.length;
    while (_undo.length > 1 &&
        (_undo.length > limit || _characters > maxCharacters)) {
      _characters -= _undo.removeFirst().length;
    }
  }
}

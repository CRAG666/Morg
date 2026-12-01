import 'dart:math';

// A sorted collection with O(log n) expected add, remove and access by
// position: a treap whose nodes count their subtree, so a list view can show
// the k-th element without the collection ever being copied or re-sorted.
// Elements that compare equal are the same element.
class OrderedList<E> extends Iterable<E> {
  OrderedList(this._compare);

  final int Function(E a, E b) _compare;
  final _random = Random();
  _Node<E>? _root;

  @override
  int get length => _root?.size ?? 0;

  @override
  bool get isEmpty => _root == null;

  E operator [](int index) {
    RangeError.checkValidIndex(index, this);
    var node = _root!;
    var position = index;
    while (true) {
      final leftSize = node.left?.size ?? 0;
      if (position < leftSize) {
        node = node.left!;
      } else if (position == leftSize) {
        return node.value;
      } else {
        position -= leftSize + 1;
        node = node.right!;
      }
    }
  }

  void add(E value) {
    final (less, rest) = _split(_root, value, inclusive: false);
    final (_, greater) = _split(rest, value, inclusive: true);
    _root = _merge(
      _merge(less, _Node(value, _random.nextInt(1 << 30))),
      greater,
    );
  }

  bool remove(E value) {
    final (less, rest) = _split(_root, value, inclusive: false);
    final (equal, greater) = _split(rest, value, inclusive: true);
    _root = _merge(less, greater);
    return equal != null;
  }

  // Splits into (< value, >= value), or (<= value, > value) when inclusive.
  (_Node<E>?, _Node<E>?) _split(
    _Node<E>? node,
    E value, {
    required bool inclusive,
  }) {
    if (node == null) return (null, null);
    final order = _compare(node.value, value);
    if (order < 0 || (inclusive && order == 0)) {
      final (left, right) = _split(node.right, value, inclusive: inclusive);
      node.right = left;
      return (node..update(), right);
    }
    final (left, right) = _split(node.left, value, inclusive: inclusive);
    node.left = right;
    return (left, node..update());
  }

  _Node<E>? _merge(_Node<E>? left, _Node<E>? right) {
    if (left == null) return right;
    if (right == null) return left;
    if (left.priority > right.priority) {
      left.right = _merge(left.right, right);
      return left..update();
    }
    right.left = _merge(left, right.left);
    return right..update();
  }

  @override
  Iterator<E> get iterator => _inOrder(_root).iterator;

  Iterable<E> _inOrder(_Node<E>? node) sync* {
    final stack = <_Node<E>>[];
    var current = node;
    while (current != null || stack.isNotEmpty) {
      while (current != null) {
        stack.add(current);
        current = current.left;
      }
      final next = stack.removeLast();
      yield next.value;
      current = next.right;
    }
  }
}

class _Node<E> {
  _Node(this.value, this.priority);

  final E value;
  final int priority;
  var size = 1;
  _Node<E>? left;
  _Node<E>? right;

  void update() => size = 1 + (left?.size ?? 0) + (right?.size ?? 0);
}

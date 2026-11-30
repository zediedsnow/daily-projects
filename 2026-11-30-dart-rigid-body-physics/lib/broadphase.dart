/// Broad phase: a dynamic AABB tree (bounding volume hierarchy) with
/// surface-area-heuristic insertion and AVL-style rotations, as in Box2D.
library;

import 'dart:math' as m;
import 'math.dart';
import 'settings.dart';

class _Node {
  AABB aabb = const AABB(0, 0, 0, 0);
  int parent = -1, child1 = -1, child2 = -1;
  int height = 0; // leaf = 0, free = -1
  Object? userData;
  bool moved = false;
  bool get isLeaf => child1 == -1;
}

class DynamicTree {
  final List<_Node> _nodes = [];
  final List<int> _free = [];
  int _root = -1;
  int get root => _root;

  int _alloc() {
    if (_free.isNotEmpty) {
      final id = _free.removeLast();
      _nodes[id] = _Node();
      return id;
    }
    _nodes.add(_Node());
    return _nodes.length - 1;
  }

  void _freeNode(int id) {
    _nodes[id].height = -1;
    _free.add(id);
  }

  AABB fatAABB(int proxy) => _nodes[proxy].aabb;
  Object? userData(int proxy) => _nodes[proxy].userData;

  int createProxy(AABB aabb, Object userData) {
    final id = _alloc();
    _nodes[id]
      ..aabb = aabb.inflate(aabbExtension)
      ..userData = userData
      ..height = 0
      ..moved = true;
    _insertLeaf(id);
    return id;
  }

  void destroyProxy(int proxy) {
    _removeLeaf(proxy);
    _freeNode(proxy);
  }

  /// Returns true if the proxy had to be re-inserted.
  bool moveProxy(int proxy, AABB aabb, Vec2 displacement) {
    final node = _nodes[proxy];
    if (node.aabb.contains(aabb)) {
      // Still contained; but re-insert if the fat box has become far too big
      // so it doesn't produce endless false pairs.
      final huge = aabb.inflate(4 * aabbExtension);
      if (huge.contains(node.aabb)) return false;
    }
    _removeLeaf(proxy);
    var fat = aabb.inflate(aabbExtension);
    final d = displacement * aabbMultiplier;
    fat = AABB(
      d.x < 0 ? fat.minX + d.x : fat.minX,
      d.y < 0 ? fat.minY + d.y : fat.minY,
      d.x > 0 ? fat.maxX + d.x : fat.maxX,
      d.y > 0 ? fat.maxY + d.y : fat.maxY,
    );
    node.aabb = fat;
    _insertLeaf(proxy);
    node.moved = true;
    return true;
  }

  bool wasMoved(int proxy) => _nodes[proxy].moved;
  void clearMoved(int proxy) => _nodes[proxy].moved = false;

  void _insertLeaf(int leaf) {
    if (_root == -1) {
      _root = leaf;
      _nodes[leaf].parent = -1;
      return;
    }
    final leafBox = _nodes[leaf].aabb;
    // Descend choosing the child that minimises the SAH cost increase.
    var index = _root;
    while (!_nodes[index].isLeaf) {
      final n = _nodes[index];
      final area = n.aabb.perimeter;
      final combinedArea = n.aabb.union(leafBox).perimeter;
      final cost = 2 * combinedArea;
      final inheritance = 2 * (combinedArea - area);
      double childCost(int c) {
        final cn = _nodes[c];
        final u = leafBox.union(cn.aabb);
        return cn.isLeaf
            ? u.perimeter + inheritance
            : (u.perimeter - cn.aabb.perimeter) + inheritance;
      }

      final c1 = childCost(n.child1), c2 = childCost(n.child2);
      if (cost < c1 && cost < c2) break;
      index = c1 < c2 ? n.child1 : n.child2;
    }
    final sibling = index;
    final oldParent = _nodes[sibling].parent;
    final newParent = _alloc();
    _nodes[newParent]
      ..parent = oldParent
      ..aabb = leafBox.union(_nodes[sibling].aabb)
      ..height = _nodes[sibling].height + 1
      ..child1 = sibling
      ..child2 = leaf;
    _nodes[sibling].parent = newParent;
    _nodes[leaf].parent = newParent;
    if (oldParent != -1) {
      final op = _nodes[oldParent];
      if (op.child1 == sibling) {
        op.child1 = newParent;
      } else {
        op.child2 = newParent;
      }
    } else {
      _root = newParent;
    }
    _refit(_nodes[leaf].parent);
  }

  void _removeLeaf(int leaf) {
    if (leaf == _root) {
      _root = -1;
      return;
    }
    final parent = _nodes[leaf].parent;
    final grand = _nodes[parent].parent;
    final sibling = _nodes[parent].child1 == leaf
        ? _nodes[parent].child2
        : _nodes[parent].child1;
    if (grand != -1) {
      final g = _nodes[grand];
      if (g.child1 == parent) {
        g.child1 = sibling;
      } else {
        g.child2 = sibling;
      }
      _nodes[sibling].parent = grand;
      _freeNode(parent);
      _refit(grand);
    } else {
      _root = sibling;
      _nodes[sibling].parent = -1;
      _freeNode(parent);
    }
  }

  void _refit(int index) {
    while (index != -1) {
      index = _balance(index);
      final n = _nodes[index];
      final a = _nodes[n.child1], b = _nodes[n.child2];
      n.height = 1 + m.max(a.height, b.height);
      n.aabb = a.aabb.union(b.aabb);
      index = n.parent;
    }
  }

  /// Rotate if the subtree at [iA] is imbalanced; returns the new subtree root.
  int _balance(int iA) {
    final a = _nodes[iA];
    if (a.isLeaf || a.height < 2) return iA;
    final iB = a.child1, iC = a.child2;
    final b = _nodes[iB], c = _nodes[iC];
    final balance = c.height - b.height;
    if (balance > 1) return _rotate(iA, iC, iB, true);
    if (balance < -1) return _rotate(iA, iB, iC, false);
    return iA;
  }

  /// Promote [iUp] (a child of [iA]) above [iA]. [iOther] is the other child.
  int _rotate(int iA, int iUp, int iOther, bool upIsChild2) {
    final a = _nodes[iA], up = _nodes[iUp];
    final iF = up.child1, iG = up.child2;
    final f = _nodes[iF], g = _nodes[iG];
    // Swap A and Up.
    up.child1 = iA;
    up.parent = a.parent;
    a.parent = iUp;
    if (up.parent != -1) {
      final p = _nodes[up.parent];
      if (p.child1 == iA) {
        p.child1 = iUp;
      } else {
        p.child2 = iUp;
      }
    } else {
      _root = iUp;
    }
    final other = _nodes[iOther];
    // Keep the taller grandchild under Up, give the shorter one to A.
    final keepF = f.height > g.height;
    final iKeep = keepF ? iF : iG, iGive = keepF ? iG : iF;
    up.child2 = iKeep;
    if (upIsChild2) {
      a.child2 = iGive;
    } else {
      a.child1 = iGive;
    }
    _nodes[iGive].parent = iA;
    a.aabb = other.aabb.union(_nodes[iGive].aabb);
    up.aabb = a.aabb.union(_nodes[iKeep].aabb);
    a.height = 1 + m.max(other.height, _nodes[iGive].height);
    up.height = 1 + m.max(a.height, _nodes[iKeep].height);
    return iUp;
  }

  /// Calls [cb] for every leaf whose fat AABB overlaps [aabb].
  void query(AABB aabb, bool Function(int proxy) cb) {
    if (_root == -1) return;
    final stack = <int>[_root];
    while (stack.isNotEmpty) {
      final id = stack.removeLast();
      final n = _nodes[id];
      if (!n.aabb.overlaps(aabb)) continue;
      if (n.isLeaf) {
        if (!cb(id)) return;
      } else {
        stack
          ..add(n.child1)
          ..add(n.child2);
      }
    }
  }

  int get height => _root == -1 ? 0 : _nodes[_root].height;

  /// Checks parent links, heights, enclosing boxes and leaf count.
  /// Returns the number of leaves.
  int validate() {
    if (_root == -1) return 0;
    if (_nodes[_root].parent != -1) throw StateError('root has parent');
    var leaves = 0;
    void walk(int i) {
      final n = _nodes[i];
      if (n.isLeaf) {
        if (n.height != 0) throw StateError('leaf height');
        leaves++;
        return;
      }
      final a = _nodes[n.child1], b = _nodes[n.child2];
      if (a.parent != i || b.parent != i) throw StateError('parent link');
      if (n.height != 1 + m.max(a.height, b.height)) {
        throw StateError('height');
      }
      if (!n.aabb.contains(a.aabb) || !n.aabb.contains(b.aabb)) {
        throw StateError('aabb not enclosing');
      }
      walk(n.child1);
      walk(n.child2);
    }

    walk(_root);
    return leaves;
  }
}

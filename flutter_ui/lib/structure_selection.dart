import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 字段表格的行选择。用对象身份跟随插入、删除及移动，复制时读取当前草稿名。
class StructureColumnSelection extends StatefulWidget {
  final List<Object> rows;
  final List<String> names;
  final Widget Function(
    Set<int> selectedRows,
    void Function(int index, {required bool secondary}) selectRow,
  ) builder;

  const StructureColumnSelection({
    super.key,
    required this.rows,
    required this.names,
    required this.builder,
  });

  @override
  State<StructureColumnSelection> createState() =>
      _StructureColumnSelectionState();
}

class _StructureColumnSelectionState extends State<StructureColumnSelection> {
  final _focus = FocusNode();
  final _selected = Set<Object>.identity();
  Object? _anchor;

  @override
  void didUpdateWidget(StructureColumnSelection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final currentRows = Set<Object>.identity()..addAll(widget.rows);
    _selected.retainAll(currentRows);
    if (!currentRows.contains(_anchor)) _anchor = null;
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _select(int index, {required bool secondary}) {
    final row = widget.rows[index];
    final keyboard = HardwareKeyboard.instance;
    final anchorIndex = widget.rows.indexWhere((row) => identical(row, _anchor));
    if (!secondary || !_selected.contains(row)) {
      setState(() {
        if (!secondary && keyboard.isShiftPressed && anchorIndex >= 0) {
          _selected
            ..clear()
            ..addAll(widget.rows.getRange(
              math.min(anchorIndex, index),
              math.max(anchorIndex, index) + 1,
            ));
        } else if (!secondary &&
            (keyboard.isMetaPressed || keyboard.isControlPressed)) {
          if (!_selected.remove(row)) _selected.add(row);
          _anchor = _selected.isEmpty ? null : row;
        } else {
          _selected
            ..clear()
            ..add(row);
          _anchor = row;
        }
      });
    }
    // 输入框已经在此焦点子树中时，让它继续处理文本选择和复制。
    if (!_focus.hasFocus) _focus.requestFocus();
  }

  void _copy(Set<int> selectedRows) {
    if (selectedRows.isNotEmpty) {
      final names = selectedRows.map((index) => widget.names[index]);
      Clipboard.setData(ClipboardData(text: names.join('\n')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedRows = {
      for (var i = 0; i < widget.rows.length; i++)
        if (_selected.contains(widget.rows[i])) i,
    };
    return Focus(
      focusNode: _focus,
      onKeyEvent: (node, event) {
        final keyboard = HardwareKeyboard.instance;
        if (node.hasPrimaryFocus &&
            event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.keyC &&
            (keyboard.isMetaPressed || keyboard.isControlPressed) &&
            !keyboard.isAltPressed && !keyboard.isShiftPressed) {
          _copy(selectedRows);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: widget.builder(selectedRows, _select),
    );
  }
}

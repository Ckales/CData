import 'dart:async';
import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 无模态屏障的右键菜单。
///
/// showMenu 会铺一层全屏模态屏障：菜单开着时，在别处（比如另一列）再按右键，
/// 事件被屏障吃掉，结果只是关掉旧菜单，新位置不会重新弹出。
/// 这里用 OverlayEntry 直接挂菜单、不铺屏障，指针事件照常落到下面的界面上：
/// 新位置的右键在按下时先关掉旧菜单（TapRegion），松开时新菜单直接出现在新位置。
/// 点菜单外任意处或按 Esc 关闭并返回 null；上下键移动高亮，回车选中。
Future<T?> showContextMenu<T>({
  required BuildContext context,
  required RelativeRect position,
  required List<PopupMenuEntry<T>> items,
  BoxConstraints? constraints,
}) {
  assert(items.isNotEmpty);
  final overlay = Overlay.of(context);
  final mediaQuery = MediaQuery.of(context);
  final inheritedThemes =
      InheritedTheme.capture(from: context, to: overlay.context);
  final focusBefore = FocusManager.instance.primaryFocus;
  final completer = Completer<T?>();

  late final OverlayEntry entry;
  void close(T? value) {
    if (completer.isCompleted) return;
    entry.remove();
    completer.complete(value);
    // 菜单开着时可能换了标签、原焦点已不在树上；焦点回不去就算了，别抛错
    final previous = focusBefore;
    if (previous != null && previous.context != null) {
      previous.requestFocus();
    }
  }

  entry = OverlayEntry(
    builder: (context) => inheritedThemes.wrap(
      MediaQuery.removePadding(
        context: context,
        removeTop: true,
        removeBottom: true,
        removeLeft: true,
        removeRight: true,
        child: CustomSingleChildLayout(
          delegate: _ContextMenuLayout(
            position,
            Directionality.of(context),
            mediaQuery.padding,
          ),
          child: _ContextMenuCard<T>(
            items: items,
            constraints: constraints,
            onClose: close,
          ),
        ),
      ),
    ),
  );
  overlay.insert(entry);
  return completer.future;
}

/// 定位逻辑照抄 showMenu 的 _PopupMenuRouteLayout：
/// 优先贴在参考点右下，放不下就往左上方翻，始终离屏幕边 8px
class _ContextMenuLayout extends SingleChildLayoutDelegate {
  _ContextMenuLayout(this.position, this.textDirection, this.padding);

  static const double _screenPadding = 8.0;

  final RelativeRect position;
  final TextDirection textDirection;
  final EdgeInsets padding;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    return BoxConstraints.loose(constraints.biggest)
        .deflate(const EdgeInsets.all(_screenPadding) + padding);
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final double x;
    if (position.left > position.right) {
      // 参考点偏右半屏：往左长，右缘对齐参考点
      x = size.width - position.right - childSize.width;
    } else if (position.left < position.right) {
      x = position.left;
    } else {
      // 右键菜单的参考点是一个点，按阅读方向长
      x = textDirection == TextDirection.rtl
          ? size.width - position.right - childSize.width
          : position.left;
    }
    var wanted = Offset(x, position.top);
    if (wanted.dx < _screenPadding + padding.left) {
      wanted = Offset(_screenPadding + padding.left, wanted.dy);
    } else if (wanted.dx + childSize.width >
        size.width - _screenPadding - padding.right) {
      wanted = Offset(
        size.width - childSize.width - _screenPadding - padding.right,
        wanted.dy,
      );
    }
    if (wanted.dy < _screenPadding + padding.top) {
      wanted = Offset(wanted.dx, _screenPadding + padding.top);
    } else if (wanted.dy + childSize.height >
        size.height - _screenPadding - padding.bottom) {
      wanted = Offset(
        wanted.dx,
        size.height - childSize.height - _screenPadding - padding.bottom,
      );
    }
    return wanted;
  }

  @override
  bool shouldRelayout(_ContextMenuLayout oldDelegate) =>
      position != oldDelegate.position ||
      textDirection != oldDelegate.textDirection ||
      padding != oldDelegate.padding;
}

class _ContextMenuCard<T> extends StatefulWidget {
  const _ContextMenuCard({
    required this.items,
    required this.onClose,
    this.constraints,
  });

  final List<PopupMenuEntry<T>> items;
  final ValueChanged<T?> onClose;
  final BoxConstraints? constraints;

  @override
  State<_ContextMenuCard<T>> createState() => _ContextMenuCardState<T>();
}

class _ContextMenuCardState<T> extends State<_ContextMenuCard<T>>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 120),
  )..forward();
  final FocusNode _focus = FocusNode(debugLabel: 'context-menu');

  /// 键盘高亮在可选中条目里的下标，-1 表示没有
  int _highlight = -1;

  List<PopupMenuItem<T>> get _enabled {
    final result = <PopupMenuItem<T>>[];
    for (final item in widget.items) {
      if (item is PopupMenuItem<T> && item.enabled && item.value != null) {
        result.add(item);
      }
    }
    return result;
  }

  @override
  void dispose() {
    _fade.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _select(PopupMenuItem<T> item) {
    widget.onClose(item.value);
    item.onTap?.call();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final enabled = _enabled;
    if (key == LogicalKeyboardKey.escape) {
      widget.onClose(null);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp) {
      if (enabled.isEmpty) return KeyEventResult.handled;
      var next = _highlight;
      if (next < 0) {
        next = key == LogicalKeyboardKey.arrowDown ? 0 : enabled.length - 1;
      } else {
        next += key == LogicalKeyboardKey.arrowDown ? 1 : -1;
        next = (next + enabled.length) % enabled.length;
      }
      setState(() => _highlight = next);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (_highlight >= 0 && _highlight < enabled.length) {
        _select(enabled[_highlight]);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  Widget _buildItem(
    ThemeData theme,
    PopupMenuThemeData popupMenuTheme,
    PopupMenuItem<T> item,
    int enabledIndex,
  ) {
    Widget child = ConstrainedBox(
      constraints: BoxConstraints(minHeight: item.height),
      child: Padding(
        padding: item.padding ??
            (theme.useMaterial3
                ? const EdgeInsets.symmetric(horizontal: 12)
                : const EdgeInsets.symmetric(horizontal: 16)),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: item.child,
        ),
      ),
    );
    if (!item.enabled) {
      final isDark = theme.brightness == Brightness.dark;
      child = IconTheme.merge(
        data: IconThemeData(opacity: isDark ? 0.5 : 0.38),
        child: child,
      );
    }
    if (enabledIndex >= 0 && enabledIndex == _highlight) {
      child = ColoredBox(color: theme.highlightColor, child: child);
    }
    return MergeSemantics(
      child: InkWell(
        onTap: item.enabled && item.value != null ? () => _select(item) : null,
        canRequestFocus: item.enabled,
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final popupMenuTheme = PopupMenuTheme.of(context);
    final children = <Widget>[];
    var enabledIndex = 0;
    for (final entry in widget.items) {
      if (entry is PopupMenuDivider) {
        children.add(entry);
      } else if (entry is PopupMenuItem<T>) {
        final index =
            entry.enabled && entry.value != null ? enabledIndex++ : -1;
        children.add(_buildItem(theme, popupMenuTheme, entry, index));
      } else {
        children.add(entry);
      }
    }

    final Widget menu = ConstrainedBox(
      constraints: widget.constraints ??
          const BoxConstraints(minWidth: 112, maxWidth: 280),
      child: IntrinsicWidth(
        stepWidth: 56,
        child: Semantics(
          role: SemanticsRole.menu,
          explicitChildNodes: true,
          child: SingleChildScrollView(
            padding: popupMenuTheme.menuPadding ??
                const EdgeInsets.symmetric(vertical: 8),
            child: ListBody(children: children),
          ),
        ),
      ),
    );

    return FadeTransition(
      opacity: _fade,
      child: Material(
        type: MaterialType.card,
        color: popupMenuTheme.color ?? theme.colorScheme.surfaceContainer,
        elevation: popupMenuTheme.elevation ?? 8,
        shadowColor: popupMenuTheme.shadowColor,
        surfaceTintColor: popupMenuTheme.surfaceTintColor,
        clipBehavior: Clip.antiAlias,
        shape: popupMenuTheme.shape ??
            const RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(4)),
            ),
        child: TapRegion(
          onTapOutside: (_) => widget.onClose(null),
          child: Focus(
            focusNode: _focus,
            autofocus: true,
            onKeyEvent: _onKey,
            child: menu,
          ),
        ),
      ),
    );
  }
}

// Querious / macOS 风格的通用控件。颜色都取自 MacColors 和 colorScheme，不写死。
//
// 只放跨页面复用的外观件：工具栏、工具栏按钮、侧栏行、搜索框、标签条、状态栏、窗口拖动区。
// 业务逻辑不进这里。

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind, PointerScrollEvent, PointerSignalEvent;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';

bool get _isMac => defaultTargetPlatform == TargetPlatform.macOS;

/// macOS 上红绿灯浮在工具栏左边，要给它们让出位置。Windows 用系统标题栏，不用让
double get trafficLightInset => _isMac ? 78 : 0;

const _windowChannel = MethodChannel('cdata/window');

/// 工具栏空白处：按住拖动窗口，双击缩放。只在 macOS 上有意义（标题栏被内容盖住了）
class WindowDragArea extends StatelessWidget {
  final Widget child;

  const WindowDragArea({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    if (!_isMac) return child;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: (_) => _windowChannel.invokeMethod<void>('startDrag'),
      onDoubleTap: () => _windowChannel.invokeMethod<void>('titleDoubleClick'),
      child: child,
    );
  }
}

/// 窗口顶部的标题栏：macOS 红绿灯与内容共用这一条。
class MacToolbar extends StatelessWidget {
  final List<Widget> children;

  const MacToolbar({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    final mac = MacColors.of(context);
    return WindowDragArea(
      child: Container(
        height: 45,
        padding: EdgeInsets.only(left: 12 + trafficLightInset, right: 12),
        decoration: BoxDecoration(
          color: mac.toolbar,
          border: Border(bottom: BorderSide(color: mac.separator)),
        ),
        child: Row(children: children),
      ),
    );
  }
}

/// 工具栏上的图标按钮。selected 时有一块浅色底，表示当前模式
class ToolbarButton extends StatelessWidget {
  final IconData icon;
  final String? label;
  final String tooltip;
  final bool selected;
  final VoidCallback? onPressed;

  const ToolbarButton({
    super.key,
    required this.icon,
    this.label,
    required this.tooltip,
    this.selected = false,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final mac = MacColors.of(context);
    final enabled = onPressed != null;
    return Tooltip(
      message: tooltip,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 1),
        child: Material(
          color: selected
              ? Theme.of(context).colorScheme.primaryContainer
              : Colors.transparent,
          borderRadius: BorderRadius.circular(4),
          child: InkWell(
            borderRadius: BorderRadius.circular(4),
            onTap: onPressed,
            child: Container(
              width: label == null ? 32 : null,
              height: 26,
              padding: EdgeInsets.symmetric(horizontal: label == null ? 0 : 9),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 15,
                    color: !enabled
                        ? mac.tertiaryText.withValues(alpha: 0.5)
                        : selected
                        ? Theme.of(context).colorScheme.onPrimaryContainer
                        : mac.secondaryText,
                  ),
                  if (label != null) ...[
                    const SizedBox(width: 5),
                    Text(
                      label!,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: selected
                            ? Theme.of(context).colorScheme.onPrimaryContainer
                            : mac.secondaryText,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 工具栏里的竖分隔
class ToolbarDivider extends StatelessWidget {
  const ToolbarDivider({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 22,
      margin: const EdgeInsets.symmetric(horizontal: 8),
      color: MacColors.of(context).separator,
    );
  }
}

/// 桌面弹出菜单的一行。右键菜单和连接菜单共用同一套图标、尺寸与状态色。
PopupMenuItem<T> desktopMenuItem<T>({
  required T value,
  required String label,
  required IconData icon,
  bool enabled = true,
  bool destructive = false,
  bool submenu = false,
}) {
  return PopupMenuItem<T>(
    value: value,
    enabled: enabled,
    height: 31,
    padding: const EdgeInsets.symmetric(horizontal: 10),
    child: Builder(
      builder: (context) {
        final mac = MacColors.of(context);
        final color = !enabled
            ? mac.tertiaryText
            : destructive
            ? Theme.of(context).colorScheme.error
            : mac.text;
        return Row(
          children: [
            Icon(
              icon,
              size: 15,
              color: enabled
                  ? (destructive ? color : mac.secondaryText)
                  : mac.tertiaryText,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: color),
              ),
            ),
            if (submenu)
              Icon(Icons.chevron_right, size: 15, color: mac.secondaryText),
          ],
        );
      },
    ),
  );
}

/// 侧栏的一行：图标 + 名字 + 右侧小字，选中时使用低对比蓝底。
class SidebarItem extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final bool showOverflowTooltip;
  final String? trailing;
  final bool selected;
  final VoidCallback? onTap;

  /// 双击。设了之后单击要等双击判定超时才触发，只在确实需要双击的列表上用
  final VoidCallback? onDoubleTap;
  final void Function(Offset position)? onSecondaryTap;
  final double indent;

  const SidebarItem({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.label,
    this.showOverflowTooltip = false,
    this.trailing,
    this.selected = false,
    this.onTap,
    this.onDoubleTap,
    this.onSecondaryTap,
    this.indent = 0,
  });

  @override
  Widget build(BuildContext context) {
    final mac = MacColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final foreground = selected ? scheme.onPrimaryContainer : mac.text;
    final secondaryTap = onSecondaryTap;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: GestureDetector(
        onSecondaryTapUp: secondaryTap == null
            ? null
            : (details) => secondaryTap(details.globalPosition),
        child: Material(
          color: selected ? scheme.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(4),
          child: InkWell(
            borderRadius: BorderRadius.circular(4),
            onTap: onTap,
            onDoubleTap: onDoubleTap,
            child: Container(
              height: 29,
              padding: EdgeInsets.only(left: 6 + indent, right: 8),
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: 15,
                    color: selected ? mac.accent : iconColor,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final style = DefaultTextStyle.of(context).style.merge(
                          TextStyle(
                            fontSize: 12,
                            color: foreground,
                            fontWeight: selected ? FontWeight.w600 : null,
                          ),
                        );
                        final text = Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: style,
                        );
                        if (!showOverflowTooltip) return text;
                        final painter = TextPainter(
                          text: TextSpan(text: label, style: style),
                          maxLines: 1,
                          ellipsis: '…',
                          textDirection: Directionality.of(context),
                          textScaler: MediaQuery.textScalerOf(context),
                          locale: Localizations.maybeLocaleOf(context),
                        )..layout(maxWidth: constraints.maxWidth);
                        final truncated = painter.didExceedMaxLines;
                        painter.dispose();
                        if (!truncated) return text;
                        return Tooltip(
                          message: label,
                          waitDuration: const Duration(milliseconds: 500),
                          child: text,
                        );
                      },
                    ),
                  ),
                  if (trailing != null)
                    Text(
                      trailing!,
                      style: TextStyle(
                        fontSize: 10,
                        color: selected
                            ? scheme.onPrimaryContainer
                            : mac.tertiaryText,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 圆角搜索框：左边放大镜，有内容时右边一个清除按钮
class MacSearchField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  final IconData icon;

  const MacSearchField({
    super.key,
    required this.controller,
    required this.hint,
    this.onChanged,
    this.icon = Icons.search,
  });

  @override
  Widget build(BuildContext context) {
    final mac = MacColors.of(context);
    return SizedBox(
      height: 27,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => TextField(
          controller: controller,
          onChanged: onChanged,
          style: const TextStyle(fontSize: 12),
          decoration: InputDecoration(
            hintText: hint,
            prefixIcon: Icon(icon, size: 15, color: mac.tertiaryText),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 28,
              minHeight: 24,
            ),
            suffixIcon: controller.text.isEmpty
                ? null
                : IconButton(
                    tooltip: '清除',
                    icon: Icon(Icons.cancel, size: 14, color: mac.tertiaryText),
                    onPressed: () {
                      controller.clear();
                      onChanged?.call('');
                    },
                  ),
            suffixIconConstraints: const BoxConstraints(
              minWidth: 26,
              minHeight: 24,
            ),
            contentPadding: const EdgeInsets.symmetric(vertical: 5),
            fillColor: Theme.of(context).brightness == Brightness.dark
                ? const Color(0xFF303A46)
                : const Color(0xFFE1E3E6),
            enabledBorder: OutlineInputBorder(
              borderRadius: const BorderRadius.all(Radius.circular(6)),
              borderSide: BorderSide(color: mac.separator),
            ),
          ),
        ),
      ),
    );
  }
}

/// 一个标签
class MacTab {
  final Key key;
  final String title;
  final String? tooltip;

  const MacTab({required this.key, required this.title, this.tooltip});
}

/// 一个标签的固定宽度
const _tabWidth = 132.0;

/// 工作区标签条：固定宽度，当前标签接内容区，过多时水平滚动。
///
/// 按住标签左右拖可以换位置，[canReorder] 为 false 的标签不能拖动或接收落点。
class MacTabStrip extends StatefulWidget {
  final List<MacTab> tabs;
  final int active;
  final void Function(int index) onSelect;
  final void Function(int index) onClose;
  final VoidCallback onAdd;
  final String addTooltip;

  /// 拖动换位。from、to 都是源标签还占着原位时的下标，to 是指针落下的那个槽位
  final void Function(int from, int to)? onReorder;

  /// 这个标签能不能被拖、能不能作为插入点。null 表示全部可以
  final bool Function(int index)? canReorder;

  const MacTabStrip({
    super.key,
    required this.tabs,
    required this.active,
    required this.onSelect,
    required this.onClose,
    required this.onAdd,
    required this.addTooltip,
    this.onReorder,
    this.canReorder,
  });

  @override
  State<MacTabStrip> createState() => _MacTabStripState();
}

class _MacTabStripState extends State<MacTabStrip> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// 拖到标签条左右边缘时跟着滚，不然够不着屏幕外的标签
  void _scrollWithDrag(DragUpdateDetails details) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !_scroll.hasClients) return;
    final local = box.globalToLocal(details.globalPosition).dx;
    final max = _scroll.position.maxScrollExtent;
    var target = _scroll.offset;
    if (local < 28) target -= 14;
    if (local > box.size.width - 28) target += 14;
    target = target.clamp(0.0, max);
    if (target == _scroll.offset) return;
    _scroll.jumpTo(target);
  }

  /// 悬停在标签条上滚鼠标滚轮：把纵向滚动翻译成横向滚动标签页。
  /// 触控板的横向手势（dx）本来就归滚动视图，Shift+滚轮也是，都不在这里翻，
  /// 否则同一滚一下标签跑两倍
  void _scrollWithWheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.kind != PointerDeviceKind.mouse) {
      return;
    }
    final dy = event.scrollDelta.dy;
    if (dy == 0.0 || !_scroll.hasClients) return;
    final pressed = HardwareKeyboard.instance.logicalKeysPressed;
    if (pressed.any(ScrollConfiguration.of(context).pointerAxisModifiers.contains)) {
      return;
    }
    final max = _scroll.position.maxScrollExtent;
    final target = (_scroll.offset + dy).clamp(0.0, max);
    if (target == _scroll.offset) return;
    _scroll.jumpTo(target);
    event.respond(allowPlatformDefault: false);
  }

  @override
  Widget build(BuildContext context) {
    final mac = MacColors.of(context);
    final tabs = widget.tabs;
    final onReorder = widget.onReorder;
    final canReorder = widget.canReorder;
    return Container(
      height: 32,
      decoration: BoxDecoration(
        color: mac.toolbar,
        border: Border(bottom: BorderSide(color: mac.separator)),
      ),
      child: Listener(
        onPointerSignal: _scrollWithWheel,
        child: SingleChildScrollView(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < tabs.length; i++) ...[
                SizedBox(
                  key: tabs[i].key,
                  width: _tabWidth,
                  child: _TabCell(
                    tab: tabs[i],
                    index: i,
                    selected: i == widget.active,
                    // 只有一个标签时不给关，关了就只剩空白
                    onClose: tabs.length > 1 ? () => widget.onClose(i) : null,
                    onTap: () => widget.onSelect(i),
                    onReorder: onReorder,
                    onDragUpdate: onReorder == null ? null : _scrollWithDrag,
                    canReorder: canReorder?.call(i) ?? onReorder != null,
                  ),
                ),
                // 可拖动区末尾留一个落点，方便拖到最后一格的右侧
                if (onReorder != null &&
                    (canReorder?.call(i) ?? true) &&
                    (i + 1 == tabs.length || !(canReorder?.call(i + 1) ?? true)))
                  _TabDropTail(index: i, onReorder: onReorder),
              ],
              Tooltip(
                message: widget.addTooltip,
                child: InkWell(
                  onTap: widget.onAdd,
                  child: SizedBox(
                    width: 32,
                    height: 32,
                    child: Icon(Icons.add, size: 15, color: mac.secondaryText),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 一组标签末尾的落点。拖到这里表示插到这组最后一个的位置上
class _TabDropTail extends StatelessWidget {
  final int index;
  final void Function(int from, int to) onReorder;

  const _TabDropTail({required this.index, required this.onReorder});

  @override
  Widget build(BuildContext context) {
    final mac = MacColors.of(context);
    return DragTarget<int>(
      onWillAcceptWithDetails: (details) => details.data != index,
      onAcceptWithDetails: (details) => onReorder(details.data, index),
      builder: (context, candidates, _) => SizedBox(
        width: 8,
        height: 32,
        child: candidates.isEmpty
            ? null
            : Align(
                alignment: Alignment.centerLeft,
                child: Container(width: 2, height: 24, color: mac.accent),
              ),
      ),
    );
  }
}

class _TabCell extends StatefulWidget {
  final MacTab tab;
  final int index;
  final bool selected;
  final VoidCallback? onClose;
  final VoidCallback onTap;
  final void Function(int from, int to)? onReorder;
  final void Function(DragUpdateDetails details)? onDragUpdate;

  /// 这个标签能不能拖动、能不能接收落点
  final bool canReorder;

  const _TabCell({
    required this.tab,
    required this.index,
    required this.selected,
    required this.onClose,
    required this.onTap,
    required this.onReorder,
    required this.onDragUpdate,
    required this.canReorder,
  });

  @override
  State<_TabCell> createState() => _TabCellState();
}

class _TabCellState extends State<_TabCell> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final mac = MacColors.of(context);
    final onClose = widget.onClose;
    final label = Text(
      widget.tab.title,
      textAlign: TextAlign.left,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 11,
        color: widget.selected
            ? Theme.of(context).colorScheme.onPrimaryContainer
            : mac.secondaryText,
        fontWeight: widget.selected ? FontWeight.w600 : null,
      ),
    );
    final cell = MouseRegion(
      cursor: widget.canReorder ? SystemMouseCursors.grab : MouseCursor.defer,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: InkWell(
        onTap: widget.onTap,
        child: Container(
          height: 32,
          decoration: BoxDecoration(
            color: widget.selected ? mac.content : Colors.transparent,
            border: Border(
              right: BorderSide(color: mac.separator),
              top: BorderSide(
                color: widget.selected ? mac.accent : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              SizedBox(
                width: 17,
                child: onClose != null && (_hover || widget.selected)
                    ? InkWell(
                        onTap: onClose,
                        borderRadius: BorderRadius.circular(3),
                        child: Tooltip(
                          message: '关闭标签',
                          child: Icon(
                            Icons.close,
                            size: 12,
                            color: mac.secondaryText,
                          ),
                        ),
                      )
                    : null,
              ),
              Expanded(child: label),
              const SizedBox(width: 4),
            ],
          ),
        ),
      ),
    );

    Widget tab = cell;
    final tooltip = widget.tab.tooltip;
    if (tooltip != null) {
      tab = Tooltip(
        message: tooltip,
        waitDuration: const Duration(milliseconds: 700),
        child: tab,
      );
    }
    final onReorder = widget.onReorder;
    if (onReorder == null || !widget.canReorder) return tab;

    return DragTarget<int>(
      onWillAcceptWithDetails: (details) => details.data != widget.index,
      // DragTarget 已按鼠标位置命中；details.offset 是反馈左上角，不能用来重算落点。
      onAcceptWithDetails: (details) => onReorder(details.data, widget.index),
      builder: (context, candidates, _) {
        final insertAfter =
            candidates.isNotEmpty && candidates.first! < widget.index;
        return Stack(
          children: [
            Draggable<int>(
              data: widget.index,
              axis: Axis.horizontal,
              onDragUpdate: widget.onDragUpdate,
              feedback: Material(
                elevation: 4,
                child: SizedBox(width: _tabWidth, child: cell),
              ),
              childWhenDragging: Opacity(opacity: 0.4, child: tab),
              child: tab,
            ),
            if (candidates.isNotEmpty)
              Positioned(
                left: insertAfter ? null : 0,
                right: insertAfter ? 0 : null,
                top: 4,
                bottom: 4,
                child: Container(width: 2, color: mac.accent),
              ),
          ],
        );
      },
    );
  }
}

/// 窗口底部的状态栏。
class MacStatusBar extends StatelessWidget {
  final List<Widget> children;

  const MacStatusBar({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    final mac = MacColors.of(context);
    return Container(
      height: 27,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: mac.toolbar,
        border: Border(top: BorderSide(color: mac.separator)),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(fontSize: 10, color: mac.secondaryText),
        child: Row(children: children),
      ),
    );
  }
}

/// 表单的一行：左边右对齐的标签，右边控件。macOS 偏好设置、连接表单都是这种排法
class FormRow extends StatelessWidget {
  final String label;
  final Widget child;
  final double labelWidth;

  const FormRow({
    super.key,
    required this.label,
    required this.child,
    this.labelWidth = 110,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: labelWidth,
            child: Text(
              '$label：',
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// macOS 的弹出按钮（NSPopUpButton）：白底细边框、右侧上下箭头，点开是一列紧凑的菜单项，当前项打勾。
///
/// 不用 DropdownButton：它的菜单项被断言成至少 48px 高，做不出 Mac 那种紧凑的菜单。
/// 当前值不在选项里（比如列选择器里那一列被删了）时显示 placeholder，不拿原始值冒充显示文字
class MacPopupButton<T> extends StatelessWidget {
  final T value;

  /// 选项和显示文字，按插入顺序排
  final Map<T, String> items;

  /// null 表示整个按钮不可用
  final ValueChanged<T>? onChanged;

  /// 列出来但不能选的项
  final Set<T> disabled;

  /// 撑满父级宽度；否则按内容定宽
  final bool expand;

  final String placeholder;

  /// 文字前面的小图标
  final Widget? leading;

  /// 不画文字和边框，只留右侧上下箭头。点箭头才出菜单
  final bool iconOnly;

  const MacPopupButton({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.disabled = const {},
    this.expand = false,
    this.placeholder = '—',
    this.leading,
    this.iconOnly = false,
  });

  @override
  Widget build(BuildContext context) {
    final mac = MacColors.of(context);
    final enabled = onChanged != null;
    final label = items[value];
    final text = Text(
      label ?? placeholder,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 12,
        color: enabled && label != null ? mac.text : mac.tertiaryText,
      ),
    );
    if (!expand) return _menu(context, mac, enabled, text, null);
    // 撑满时菜单至少和按钮一样宽，不然窄菜单挂在宽按钮上很怪
    return LayoutBuilder(
      builder: (context, constraints) => _menu(
        context,
        mac,
        enabled,
        text,
        BoxConstraints(minWidth: constraints.maxWidth),
      ),
    );
  }

  Widget _menu(
    BuildContext context,
    MacColors mac,
    bool enabled,
    Text text,
    BoxConstraints? constraints,
  ) {
    return PopupMenuButton<T>(
      initialValue: value,
      enabled: enabled,
      constraints: constraints,
      // 空串就不挂 Tooltip，否则悬停会冒出 Material 的「Show menu」。只留箭头时悬停显示当前类型
      tooltip: iconOnly ? (items[value] ?? '') : '',
      onSelected: onChanged,
      itemBuilder: (context) => [
        for (final entry in items.entries)
          PopupMenuItem<T>(
            value: entry.key,
            height: 24,
            enabled: !disabled.contains(entry.key),
            padding: const EdgeInsets.only(left: 4, right: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 18,
                  child: entry.key == value
                      ? Icon(Icons.check, size: 13, color: mac.text)
                      : null,
                ),
                Flexible(
                  child: Text(
                    entry.value,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
      ],
      child: iconOnly
          ? SizedBox(
              width: 24,
              height: 24,
              child: Center(
                child: Icon(
                  Icons.unfold_more,
                  size: 14,
                  color: enabled ? mac.secondaryText : mac.tertiaryText,
                ),
              ),
            )
          : Container(
              // 和主题按钮一样 24px，一排控件对得齐
              height: 24,
              padding: const EdgeInsets.only(left: 8, right: 4),
              decoration: BoxDecoration(
                color: enabled ? mac.control : mac.window,
                border: Border.all(
                  color: enabled ? mac.controlBorder : mac.separator,
                ),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Row(
                mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
                children: [
                  if (leading != null) ...[leading!, const SizedBox(width: 5)],
                  if (expand) Expanded(child: text) else Flexible(child: text),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.unfold_more,
                    size: 14,
                    color: enabled ? mac.secondaryText : mac.tertiaryText,
                  ),
                ],
              ),
            ),
    );
  }
}

/// 面板顶上的一条细工具栏，放分页和操作按钮。
///
/// 只用 colorScheme（appTheme 里 surfaceContainer 就是窗口灰），没套 appTheme 的测试里也能用
class MacPanelBar extends StatelessWidget {
  final List<Widget> children;

  const MacPanelBar({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Row(children: children),
    );
  }
}

/// 分页标签：选中项以底部蓝线与内容区连接。
/// 要放在 DefaultTabController 里面。和 MacPanelBar 一样只用 colorScheme
class MacTabBar extends StatelessWidget {
  final List<String> labels;

  const MacTabBar({super.key, required this.labels});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return TabBar(
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      dividerHeight: 0,
      padding: EdgeInsets.zero,
      labelPadding: const EdgeInsets.symmetric(horizontal: 2),
      indicatorSize: TabBarIndicatorSize.tab,
      indicator: UnderlineTabIndicator(
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      splashFactory: NoSplash.splashFactory,
      labelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      unselectedLabelStyle: const TextStyle(fontSize: 12),
      labelColor: scheme.primary,
      unselectedLabelColor: scheme.onSurfaceVariant,
      tabs: [
        for (final label in labels)
          Tab(
            height: 30,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(label),
            ),
          ),
      ],
    );
  }
}

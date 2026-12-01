// 标签条拖动换位：同一条上的标签可以左右拖，标了不能拖的不参与。

import 'package:cdata_flutter/mac_widgets.dart';
import 'package:cdata_flutter/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (from, to) in [(0, 1), (2, 0)]) {
    testWidgets('鼠标从标题右侧拖动 $from 到 $to，按指针落点换位', (tester) async {
      final moves = <(int, int)>[];
      await tester.pumpWidget(
        _strip(onReorder: (from, to) => moves.add((from, to))),
      );

      final start =
          tester.getTopLeft(find.byKey(ValueKey('tab-$from'))) +
          const Offset(112, 16);
      final end = tester.getCenter(find.byKey(ValueKey('tab-$to')));
      final gesture = await tester.startGesture(
        start,
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(Offset(to > from ? 20 : -20, 0));
      await tester.pump();
      await gesture.moveTo(end);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(moves, [(from, to)]);
    });
  }

  testWidgets('往右拖一个标签，它移动到落点位置', (tester) async {
    final moves = <(int, int)>[];
    await tester.pumpWidget(
      _strip(onReorder: (from, to) => moves.add((from, to))),
    );

    final first = tester.getCenter(find.byKey(const ValueKey('tab-0')));
    final third = tester.getCenter(find.byKey(const ValueKey('tab-2')));
    await tester.timedDragFrom(
      first,
      third - first,
      const Duration(milliseconds: 400),
    );
    await tester.pumpAndSettle();

    expect(moves, [(0, 2)]);
  });

  testWidgets('往左拖一个标签，它插到落点标签前面', (tester) async {
    final moves = <(int, int)>[];
    await tester.pumpWidget(
      _strip(onReorder: (from, to) => moves.add((from, to))),
    );

    final third = tester.getCenter(find.byKey(const ValueKey('tab-2')));
    final first = tester.getCenter(find.byKey(const ValueKey('tab-0')));
    await tester.timedDragFrom(
      third,
      first - third,
      const Duration(milliseconds: 400),
    );
    await tester.pumpAndSettle();

    expect(moves, [(2, 0)]);
  });

  testWidgets('标了不能拖的标签拖不动，也不能当落点', (tester) async {
    final moves = <(int, int)>[];
    await tester.pumpWidget(
      _strip(
        onReorder: (from, to) => moves.add((from, to)),
        canReorder: (index) => index < 2,
      ),
    );

    final locked = tester.getCenter(find.byKey(const ValueKey('tab-2')));
    await tester.timedDragFrom(
      locked,
      const Offset(-140, 0),
      const Duration(milliseconds: 400),
    );
    await tester.pumpAndSettle();
    expect(moves, isEmpty);

    final first = tester.getCenter(find.byKey(const ValueKey('tab-0')));
    await tester.timedDragFrom(
      first,
      locked - first,
      const Duration(milliseconds: 400),
    );
    await tester.pumpAndSettle();
    expect(moves, isEmpty);
  });

  testWidgets('鼠标悬停滚轮纵向滚动，标签条横向滚动', (tester) async {
    final scrollable = await pumpManyTabs(tester);

    Future<void> wheel(double dy) => tester.sendEventToBinding(
          PointerScrollEvent(
            position:
                tester.getTopLeft(find.byType(MacTabStrip)) + const Offset(400, 16),
            scrollDelta: Offset(0, dy),
            kind: PointerDeviceKind.mouse,
          ),
        );

    await wheel(120);
    await tester.pump();
    expect(scrollable.position.pixels, 120);

    await wheel(-40);
    await tester.pump();
    expect(scrollable.position.pixels, 80);
  });

  testWidgets('按住 Shift 滚轮由滚动视图自己处理，不重复滚动', (tester) async {
    final scrollable = await pumpManyTabs(tester);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position:
            tester.getTopLeft(find.byType(MacTabStrip)) + const Offset(400, 16),
        scrollDelta: const Offset(0, 120),
        kind: PointerDeviceKind.mouse,
      ),
    );
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);

    // 只由滚动视图滚一次；外层 Listener 若再翻一遍就会变成 240
    expect(scrollable.position.pixels, 120);
  });
}

Future<ScrollableState> pumpManyTabs(WidgetTester tester) async {
  await tester.pumpWidget(
    _strip(
      onReorder: (from, to) {},
      tabs: [
        for (var i = 0; i < 8; i++)
          MacTab(key: ValueKey('tab-$i'), title: '标签$i'),
      ],
    ),
  );
  final scrollable = tester.state<ScrollableState>(
    find.descendant(
      of: find.byType(MacTabStrip),
      matching: find.byType(Scrollable),
    ),
  );
  // 8 × 132 + 32 加号按钮超过 800 宽的测试窗口，标签条必然溢出
  expect(scrollable.position.maxScrollExtent, greaterThan(0));
  return scrollable;
}

Widget _strip({
  required void Function(int from, int to) onReorder,
  bool Function(int index)? canReorder,
  List<MacTab>? tabs,
}) {
  return MaterialApp(
    theme: appTheme(Brightness.light),
    home: Scaffold(
      body: MacTabStrip(
        tabs: tabs ??
            const [
              MacTab(key: ValueKey('tab-0'), title: '第一个'),
              MacTab(key: ValueKey('tab-1'), title: '第二个'),
              MacTab(key: ValueKey('tab-2'), title: '第三个'),
            ],
        active: 0,
        onSelect: (_) {},
        onClose: (_) {},
        onAdd: () {},
        addTooltip: '新标签',
        onReorder: onReorder,
        canReorder: canReorder,
      ),
    ),
  );
}

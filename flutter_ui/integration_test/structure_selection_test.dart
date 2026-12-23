// 在 macOS 原生窗口验证结构行选择和系统剪贴板，不连接数据库。
import 'package:cdata_flutter/structure_view.dart';
import 'package:cdata_flutter/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/fakes.dart';
import '../test/structure_view_test.dart' show sampleStructure;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('结构字段和 DDL 在明暗主题下复制到系统剪贴板', (tester) async {
    for (final brightness in Brightness.values) {
      final structure = sampleStructure();
      final source = FakeSchemaSource.simple()..structures['posts'] = structure;
      await tester.pumpWidget(MaterialApp(
        key: ValueKey(brightness),
        theme: appTheme(brightness),
        home: Scaffold(body: StructurePanel(source: source, database: 'shop', table: 'posts')),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('title'));
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.runAsync(() async {
        final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
        expect(clipboard?.text, 'title');
      });

      expect(find.text('查看'), findsNothing);
      await tester.tap(find.text('DDL'));
      await tester.pumpAndSettle();
      expect(find.text(structure.createSql), findsOneWidget);
      await tester.tap(find.text('复制'));
      await tester.pumpAndSettle();
      expect(find.text('复制'), findsOneWidget);
      expect(find.text('已添加到剪贴板'), findsOneWidget);
      await tester.runAsync(() async {
        final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
        expect(clipboard?.text, structure.createSql);
      });
      expect(source.applied, isEmpty);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('结构字段支持 Shift 范围选择和 Command 切换并按字段顺序复制', (tester) async {
    final structure = sampleStructure();
    final source = FakeSchemaSource.simple()..structures['posts'] = structure;
    await tester.pumpWidget(MaterialApp(
      theme: appTheme(Brightness.light),
      home: Scaffold(body: StructurePanel(source: source, database: 'shop', table: 'posts')),
    ));
    await tester.pumpAndSettle();

    final titleRow = find.byKey(const ValueKey('column-row-1'));
    final bodyRow = find.byKey(const ValueKey('column-row-2'));
    final createdAtRow = find.byKey(const ValueKey('column-row-3'));
    final idRow = find.byKey(const ValueKey('column-row-0'));

    await tester.tap(find.text('title'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(find.text('created_at'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();

    for (final row in [titleRow, bodyRow, createdAtRow]) {
      final selected = find.ancestor(
        of: row,
        matching: find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.selected == true,
        ),
      );
      expect(selected, findsOneWidget);
    }

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tap(find.text('id'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tap(find.text('title'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();

    for (final row in [idRow, bodyRow, createdAtRow]) {
      final selected = find.ancestor(
        of: row,
        matching: find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.selected == true,
        ),
      );
      expect(selected, findsOneWidget);
    }
    final deselectedTitle = find.ancestor(
      of: titleRow,
      matching: find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.selected == false,
      ),
    );
    expect(deselectedTitle, findsOneWidget);
    expect(find.byKey(const ValueKey('column-name-1')), findsNothing);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.runAsync(() async {
      final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
      expect(clipboard?.text, 'id\nbody\ncreated_at');
    });
    expect(tester.takeException(), isNull);
  });
}

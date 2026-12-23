// 表结构编辑器的 widget 测试。DDL 怎么生成、危险操作怎么判定由 cdata-core 的测试保证，
// 这里只验证界面把改动正确拼成草稿、预览和执行的流程、各种提示显示出来。

import 'package:cdata_flutter/src/rust/api/schema.dart';
import 'package:cdata_flutter/structure_editor.dart';
import 'package:cdata_flutter/structure_view.dart';
import 'package:cdata_flutter/theme.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

ColumnDef columnDef(String name, String type, DefaultValue value, {bool nullable = false, String extra = ''}) {
  return ColumnDef(
    name: name,
    columnType: type,
    nullable: nullable,
    default_: value,
    extra: extra,
    comment: '',
    collation: null,
  );
}

TableStructure postsStructure() {
  return TableStructure(
    columns: [
      columnDef('id', 'int unsigned', const DefaultValue.noDefault(), extra: 'auto_increment'),
      columnDef('title', 'varchar(100)', const DefaultValue.literal('')),
      columnDef('body', 'text', const DefaultValue.null_(), nullable: true),
    ],
    indexes: const [
      IndexDef(
        name: 'PRIMARY',
        unique: true,
        columns: ['id'],
        parts: [IndexPart(column: 'id', descending: false)],
        indexType: 'BTREE',
        comment: '',
      ),
      IndexDef(
        name: 'idx_title',
        unique: false,
        columns: ['title(10)'],
        parts: [IndexPart(column: 'title', prefix: 10, descending: false)],
        indexType: 'BTREE',
        comment: '',
      ),
    ],
    foreignKeys: const [],
    createSql: 'CREATE TABLE `posts` (…)',
    tableCollation: 'utf8mb4_0900_ai_ci',
    tableCharset: 'utf8mb4',
    engine: 'InnoDB',
    tableComment: '文章',
    autoIncrement: BigInt.from(42),
    checks: const [CheckDef(name: 'chk_title', expression: "(`title` <> '')", enforced: true)],
  );
}

/// 编辑态里 TextField 光标一直在闪，不能 pumpAndSettle，用有限次 pump
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> doubleTapCell(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  final point = tester.getCenter(finder);
  await tester.tapAt(point);
  await tester.pump(const Duration(milliseconds: 50));
  await tester.tapAt(point);
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> editColumnText(WidgetTester tester, String field, int row, String value) async {
  await doubleTapCell(tester, find.byKey(ValueKey('column-$field-display-$row')));
  await tester.enterText(find.byKey(ValueKey('column-$field-$row')), value);
  await settle(tester);
}

Future<FakeSchemaSource> openEditor(WidgetTester tester, {VoidCallback? onAltered}) async {
  tester.view.physicalSize = const Size(2000, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final source = FakeSchemaSource.simple()..structures['posts'] = postsStructure();
  await tester.pumpWidget(MaterialApp(
    theme: appTheme(Brightness.light),
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => showTableStructure(
            context,
            source: source,
            database: 'shop',
            table: 'posts',
            onAltered: onAltered,
          ),
          child: const Text('打开'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
  return source;
}

void main() {
  for (final atBottom in [false, true]) {
    testWidgets('类型选单贴着单元格${atBottom ? '向上' : '向下'}展开', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final source = FakeSchemaSource.simple()..structures['posts'] = postsStructure();
      await tester.pumpWidget(MaterialApp(
        theme: appTheme(Brightness.light),
        home: Scaffold(
          body: Align(
            alignment: atBottom ? Alignment.bottomLeft : Alignment.topLeft,
            child: SizedBox(
              height: 280,
              child: StructurePanel(source: source, database: 'shop', table: 'posts'),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      for (final row in [1, 2]) {
        final cell = find.byKey(ValueKey('column-type-display-$row'));
        final cellRect = tester.getRect(cell);
        await tester.tap(find.byKey(ValueKey('column-type-picker-$row')));
        await tester.pumpAndSettle();
        final menu = find.ancestor(
          of: find.byKey(ValueKey('column-type-filter-$row')),
          matching: find.byType(Material),
        ).first;
        final menuRect = tester.getRect(menu);
        expect(menuRect.left, closeTo(cellRect.left, 1));
        if (atBottom) {
          expect(menuRect.bottom, closeTo(cellRect.top - 2, 1));
        } else {
          expect(menuRect.top, closeTo(cellRect.bottom + 2, 1));
        }
        expect(menuRect.top, greaterThanOrEqualTo(0));
        expect(menuRect.bottom, lessThanOrEqualTo(800));
        // 筛选、点击选项仍必须在菜单的可见位置命中。
        await tester.enterText(find.byKey(ValueKey('column-type-filter-$row')), 'small');
        await tester.pump();
        await tester.tap(find.descendant(of: menu, matching: find.text('smallint')));
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey('column-type-filter-$row')), findsNothing);
        expect(find.descendant(of: cell, matching: find.text('smallint')), findsOneWidget);
      }
    });
  }

  testWidgets('行复制跟随移动和删除，编辑时只复制选中文字', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await openEditor(tester);
    Future<void> copy() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }
    await doubleTapCell(tester, find.byKey(const ValueKey('column-name-display-1')));
    await settle(tester);
    final inputFinder = find.byKey(const ValueKey('column-name-1'));
    final inputHeight = tester.getSize(inputFinder).height;
    final rowHeight = tester.getSize(find.byKey(const ValueKey('column-row-1'))).height;
    expect(inputHeight, inInclusiveRange(rowHeight - 4, rowHeight));
    final input = tester.widget<TextField>(inputFinder);
    input.controller!.selection = const TextSelection(baseOffset: 1, extentOffset: 4);
    await tester.pump();
    await copy();
    expect(copied, 'itl');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    await tester.tap(find.text('body'));
    await settle(tester);
    await copy();
    expect(copied, 'body');
    await tester.tap(find.byKey(const ValueKey('column-row-2')), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('上移'));
    await settle(tester);
    await copy();
    expect(copied, 'body');
    await tester.tap(find.byKey(const ValueKey('column-row-1')), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除列'));
    await settle(tester);
    copied = 'unchanged';
    await copy();
    expect(copied, 'unchanged');
    await tester.tap(find.text('title'));
    await settle(tester);
    await copy();
    expect(copied, 'title');
  });

  testWidgets('结构列超宽时显示可拖动的底部横向滚动条', (tester) async {
    await openEditor(tester);

    final scrollbar = tester.widget<Scrollbar>(find.byWidgetPredicate(
      (widget) => widget is Scrollbar && widget.scrollbarOrientation == ScrollbarOrientation.bottom,
    ));
    expect(scrollbar.thumbVisibility, isTrue);
    expect(scrollbar.interactive, isTrue);
    expect(scrollbar.controller!.position.maxScrollExtent, greaterThan(0));
  });

  testWidgets('改列名后索引跟着改名，预览、执行后结构页重读', (tester) async {
    var altered = 0;
    final source = await openEditor(tester, onAltered: () => altered++);
    expect(find.byKey(const ValueKey('column-name-display-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('column-name-1')), findsNothing, reason: '双击前不显示输入框');
    final loadsBefore = source.structureLoads;

    await editColumnText(tester, 'name', 1, 'headline');
    await editColumnText(tester, 'comment', 1, '标题');
    await settle(tester);

    source.plan = const AlterPlan(
      statements: ['ALTER TABLE `shop`.`posts`\n  CHANGE COLUMN `title` `headline` varchar(100) NOT NULL DEFAULT \'\''],
      dangers: ['删除列 body：这一列的数据会永久丢失'],
      notes: ['改 ROW_FORMAT 会重建整张表，大表会很久。'],
    );
    await tester.tap(find.text('预览 DDL'));
    await settle(tester);

    final draft = source.previews.single;
    final title = draft.columns[1];
    expect(title.originalName, 'title');
    expect(title.name, 'headline');
    expect(title.comment, '标题');
    expect(title.default_, const DefaultValue.literal(''), reason: '空串默认值不能变成无默认值');
    expect(draft.indexes[1].parts.single.column, 'headline', reason: '索引引用的是列本身，改名跟着走');
    expect(draft.indexes[1].parts.single.prefix, 10);

    expect(find.text('确认要执行的 DDL'), findsOneWidget);
    expect(find.textContaining('CHANGE COLUMN `title` `headline`'), findsOneWidget);
    expect(find.text('删除列 body：这一列的数据会永久丢失'), findsOneWidget);
    expect(find.textContaining('改 ROW_FORMAT'), findsOneWidget);

    await tester.tap(find.text('我已了解风险，执行'));
    await settle(tester);
    expect(find.text('执行成功'), findsOneWidget);
    await tester.tap(find.text('确定'));
    await settle(tester);
    expect(source.applied.single, source.plan.statements);
    expect(find.text('确认要执行的 DDL'), findsNothing);
    expect(find.byKey(const ValueKey('column-name-display-1')), findsOneWidget);
    expect(source.structureLoads, loadsBefore + 1, reason: '执行后结构页重读');
    expect(altered, 1, reason: '执行成功要通知外面刷新补全目录');
  });

  testWidgets('没设 ON UPDATE 的列提示「无」，不写成像值的例子', (tester) async {
    await openEditor(tester);
    expect(find.text('无'), findsWidgets);
    expect(find.text('CURRENT_TIMESTAMP'), findsNothing, reason: '没设 ON UPDATE 的列不能显示得像设了一样');
  });

  testWidgets('默认值写在一列里，只有右侧图标能切换类型', (tester) async {
    final source = await openEditor(tester);
    expect(find.text("''"), findsOneWidget, reason: '空串字面量要看得见，不能和没默认值混成空白');
    expect(find.text('无默认值'), findsOneWidget);
    expect(find.text('字面量'), findsNothing, reason: '类型不占一列');

    await tester.tap(find.text("''"));
    await tester.pumpAndSettle();
    expect(find.text('表达式'), findsNothing, reason: '点值本身不能切类型');

    await tester.tap(find.byKey(const ValueKey('column-default-kind-1')));
    await tester.pumpAndSettle();
    expect(find.text('表达式'), findsOneWidget);
    await tester.tap(find.text('表达式'));
    await settle(tester);
    await editColumnText(tester, 'default', 1, 'NOW()');

    await tester.tap(find.text('预览 DDL'));
    await settle(tester);
    expect(source.previews.single.columns[1].default_, const DefaultValue.expression('NOW()'));
  });

  testWidgets('类型下拉按类别显示、能筛选，选择后把完整类型交给草稿', (tester) async {
    final source = await openEditor(tester);
    expect(find.byKey(const ValueKey('column-type-1')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('column-type-picker-1')));
    await tester.pumpAndSettle();
    expect(find.text('Numeric'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('column-type-filter-1')), 'date');
    await tester.pump();
    expect(find.text('Date and Time'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('column-type-filter-1')), 'small');
    await tester.pump();
    expect(find.text('smallint'), findsOneWidget);
    expect(find.text('varchar'), findsNothing);
    await tester.tap(find.text('smallint'));
    await tester.pump();

    await tester.tap(find.text('预览 DDL'));
    await settle(tester);
    expect(source.previews.single.columns[1].columnType, 'smallint');
  });

  testWidgets('只打开类型下拉不改已有完整类型', (tester) async {
    final source = await openEditor(tester);
    await tester.tap(find.byKey(const ValueKey('column-type-picker-1')));
    await tester.pumpAndSettle();
    expect(find.text('当前：varchar(100)'), findsOneWidget);
    await tester.tap(find.text('预览 DDL'));
    await settle(tester);
    expect(source.previews.single.columns[1].columnType, 'varchar(100)');
  });

  testWidgets('单击类型单元格本身就能打开下拉，不用瞄准右侧箭头', (tester) async {
    await openEditor(tester);
    await tester.tap(find.byKey(const ValueKey('column-type-display-1')));
    // 和双击编辑共存：单击要等双击判定超时才触发
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('column-type-filter-1')), findsOneWidget);
  });

  testWidgets('双击类型后可输入精确长度、精度和修饰符', (tester) async {
    final source = await openEditor(tester);
    await doubleTapCell(tester, find.byKey(const ValueKey('column-type-display-1')));
    final input = find.byKey(const ValueKey('column-type-1'));
    final rowHeight = tester.getSize(find.byKey(const ValueKey('column-row-1'))).height;
    expect(tester.getSize(input).height, inInclusiveRange(rowHeight - 4, rowHeight));
    await tester.enterText(input, 'decimal(12,2) unsigned');
    await tester.tap(find.text('预览 DDL'));
    await settle(tester);
    expect(source.previews.single.columns[1].columnType, 'decimal(12,2) unsigned');
  });

  testWidgets('删列会把它从索引里拿掉，加列默认可空、默认 NULL', (tester) async {
    final source = await openEditor(tester);

    await tester.tap(find.byKey(const ValueKey('column-row-1')), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除列'));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('add-column')));
    await settle(tester);
    await editColumnText(tester, 'name', 2, 'summary');
    await settle(tester);

    await tester.tap(find.text('预览 DDL'));
    await settle(tester);
    final draft = source.previews.single;
    expect([for (final c in draft.columns) c.name], ['id', 'body', 'summary']);
    final added = draft.columns[2];
    expect(added.originalName, isNull);
    expect(added.nullable, isTrue);
    expect(added.default_, const DefaultValue.null_());
    expect(draft.indexes[1].parts, isEmpty, reason: '拿空的索引留给 core 报错，界面不偷偷删索引');
  });

  testWidgets('Shift 多选后右键删除整组选中列', (tester) async {
    final source = await openEditor(tester);
    final title = find.text('title');
    final body = find.text('body');

    await tester.tap(title);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(body);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await settle(tester);
    await tester.tap(body, buttons: kSecondaryButton);
    await tester.pumpAndSettle();

    expect(find.text('删除 2 列'), findsOneWidget);
    await tester.tap(find.text('删除 2 列'));
    await settle(tester);

    await tester.tap(find.text('预览 DDL'));
    await settle(tester);
    final draft = source.previews.single;
    expect([for (final column in draft.columns) column.name], ['id']);
    expect(draft.indexes[1].parts, isEmpty);
    expect(source.applied, isEmpty);
  });

  testWidgets('菜单打开时在别的字段右键会切换到新字段', (tester) async {
    final source = await openEditor(tester);
    final title = find.text('title');
    final body = find.text('body');
    final id = find.text('id');

    await tester.tap(title);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(body);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await settle(tester);
    await tester.tap(body, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('删除 2 列'), findsOneWidget);

    final oldMenu = tester.getRect(
      find.ancestor(of: find.text('复制列'), matching: find.byType(Material)).first,
    );
    expect(oldMenu.contains(tester.getCenter(id)), isFalse);
    await tester.tap(id, buttons: kSecondaryButton);
    await tester.pumpAndSettle();

    expect(find.text('删除 2 列'), findsNothing);
    expect(find.text('删除列'), findsOneWidget);
    final moveUp = tester.widget<InkWell>(
      find.ancestor(of: find.text('上移'), matching: find.byType(InkWell)).first,
    );
    expect(moveUp.onTap, isNull, reason: '行号为 0 的字段不能上移');
    await tester.tap(find.text('复制列'));
    await settle(tester);
    await tester.tap(find.text('预览 DDL'));
    await settle(tester);
    expect(
      [for (final column in source.previews.single.columns) column.name],
      ['id', 'id_copy', 'title', 'body'],
    );
    expect(source.applied, isEmpty);
  });

  testWidgets('右键复制列插在原列后，保留完整类型但作为新列提交', (tester) async {
    final source = await openEditor(tester);
    await tester.tap(find.byKey(const ValueKey('column-row-1')), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('复制列'));
    await settle(tester);

    await tester.tap(find.text('预览 DDL'));
    await settle(tester);
    final draft = source.previews.single;
    expect([for (final column in draft.columns) column.name], ['id', 'title', 'title_copy', 'body']);
    expect(draft.columns[2].originalName, isNull);
    expect(draft.columns[2].columnType, 'varchar(100)');
    expect(draft.columns[2].default_, const DefaultValue.literal(''));
    expect(draft.indexes[1].parts.single.column, 'title', reason: '复制列不复制旧列的索引引用');
  });

  testWidgets('右键上移只改变列顺序', (tester) async {
    final source = await openEditor(tester);
    await tester.tap(find.byKey(const ValueKey('column-row-2')), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('上移'));
    await settle(tester);

    await tester.tap(find.text('预览 DDL'));
    await settle(tester);
    final draft = source.previews.single;
    expect([for (final column in draft.columns) column.name], ['id', 'body', 'title']);
    expect(draft.indexes[1].parts.single.column, 'title');
  });

  testWidgets('没有任何改动时弹窗提示，确认后可继续编辑', (tester) async {
    final source = await openEditor(tester);
    source.previewError = '没有任何改动';
    await tester.tap(find.text('预览 DDL'));
    await settle(tester);

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.text('没有任何改动')), findsOneWidget);
    expect(find.text('确认要执行的 DDL'), findsNothing);
    expect(source.applied, isEmpty);
    await tester.tap(find.text('确定'));
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('没有任何改动'), findsNothing);
    expect(find.text('预览 DDL'), findsOneWidget);
  });

  testWidgets('PRIMARY 重复时弹窗显示 core 原因，关闭后保留索引草稿', (tester) async {
    final source = await openEditor(tester);
    await tester.tap(find.text('索引 2').last);
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'idx_title'), 'PRIMARY');
    source.previewError = '索引名 PRIMARY 重复了';

    await tester.tap(find.text('预览 DDL'));
    await settle(tester);
    expect(find.text('预览失败'), findsOneWidget);
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.text('索引名 PRIMARY 重复了')), findsOneWidget);
    expect(find.text('确认要执行的 DDL'), findsNothing);
    expect(source.applied, isEmpty);
    await tester.tap(find.text('确定'));
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('索引名 PRIMARY 重复了'), findsNothing);
    expect(find.text('添加索引'), findsOneWidget);
    expect(find.byKey(const ValueKey('column-name-display-1')), findsNothing);
    expect(find.widgetWithText(TextField, 'PRIMARY'), findsNWidgets(2));

    source.previewError = null;
    await tester.enterText(find.widgetWithText(TextField, 'PRIMARY').last, 'idx_title_fixed');
    await tester.tap(find.text('预览 DDL'));
    await settle(tester);
    expect(find.text('确认要执行的 DDL'), findsOneWidget);
    expect(source.previews.last.indexes[1].name, 'idx_title_fixed');
  });

  testWidgets('索引前缀格式错误弹窗提示，不请求 core 预览', (tester) async {
    final source = await openEditor(tester);
    await tester.tap(find.text('索引 2').last);
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, '10'), 'abc');
    await tester.tap(find.text('预览 DDL'));
    await settle(tester);
    expect(find.text('预览失败'), findsOneWidget);
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.textContaining('前缀长度「abc」不是数字')), findsOneWidget);
    expect(source.previews, isEmpty);
    expect(source.applied, isEmpty);
    await tester.tap(find.text('确定'));
    await settle(tester);
    expect(find.textContaining('前缀长度「abc」不是数字'), findsNothing);
    expect(find.widgetWithText(TextField, 'abc'), findsOneWidget);
  });

  testWidgets('索引执行成功弹窗，确认后重读结构并保留索引页', (tester) async {
    final source = await openEditor(tester);
    await tester.tap(find.text('索引 2').last);
    await settle(tester);
    final loadsBefore = source.structureLoads;
    await tester.tap(find.text('预览 DDL'));
    await settle(tester);
    await tester.tap(find.text('执行'));
    await settle(tester);

    expect(find.text('执行成功'), findsOneWidget);
    await tester.tap(find.text('确定'));
    await settle(tester);
    expect(source.structureLoads, loadsBefore + 1);
    expect(find.text('添加索引'), findsOneWidget);
    expect(find.byKey(const ValueKey('column-name-display-1')), findsNothing);
  });

  testWidgets('连续改索引名时第二次草稿使用刷新后的原名', (tester) async {
    final source = await openEditor(tester);
    await tester.tap(find.text('索引 2').last);
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'idx_title'), 'name2');
    await tester.tap(find.text('预览 DDL'));
    await settle(tester);
    // 模拟第一次执行后数据库返回的新结构，且读取在同一帧内完成。
    final old = postsStructure();
    source.structures['posts'] = TableStructure(
      columns: old.columns,
      indexes: [old.indexes.first, const IndexDef(
        name: 'name2', unique: false, columns: ['title(10)'],
        parts: [IndexPart(column: 'title', prefix: 10, descending: false)],
        indexType: 'BTREE', comment: '',
      )],
      foreignKeys: old.foreignKeys, createSql: old.createSql,
      tableCollation: old.tableCollation, tableCharset: old.tableCharset,
      engine: old.engine, tableComment: old.tableComment,
      autoIncrement: old.autoIncrement, checks: old.checks,
    );
    await tester.tap(find.text('执行'));
    await settle(tester);
    await tester.tap(find.text('确定'));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'name2'), 'name3');
    await tester.tap(find.text('预览 DDL'));
    await settle(tester);
    expect(source.previews.last.indexes[1].originalName, 'name2');
    expect(source.previews.last.indexes[1].name, 'name3');
  });

  testWidgets('执行失败弹窗，确认后预览留着并可返回索引草稿', (tester) async {
    var altered = 0;
    final source = await openEditor(tester, onAltered: () => altered++);
    await tester.tap(find.text('索引 2').last);
    await settle(tester);
    source.applyError = Exception('第 2 条（共 2 条）执行失败：…；前 1 条已经生效，不会回滚');

    await tester.tap(find.text('预览 DDL'));
    await settle(tester);
    expect(find.text('执行'), findsOneWidget, reason: '没有危险操作时按钮不带警告');
    await tester.tap(find.text('执行'));
    await settle(tester);
    expect(find.text('执行失败'), findsOneWidget);
    expect(find.textContaining('前 1 条已经生效'), findsOneWidget);
    await tester.tap(find.text('确定'));
    await settle(tester);
    expect(find.text('确认要执行的 DDL'), findsOneWidget);
    expect(source.applied, isEmpty);
    expect(altered, 0, reason: '没执行成功不通知');
    await tester.tap(find.text('返回修改'));
    await settle(tester);
    expect(find.text('添加索引'), findsOneWidget);
  });

  testWidgets('前缀长度不是数字时直接报错，不当成没填', (tester) async {
    final source = await openEditor(tester);
    // 结构页自己也有一个「索引 2」标签，编辑器的在上层，是最后一个
    await tester.tap(find.text('索引 2').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.widgetWithText(TextField, '10'), 'abc');
    await settle(tester);

    await tester.tap(find.text('预览 DDL'));
    await settle(tester);
    expect(find.textContaining('前缀长度「abc」不是数字'), findsOneWidget);
    expect(source.previews, isEmpty);
  });

  testWidgets('锁住的列只能改名和删除', (tester) async {
    tester.view.physicalSize = const Size(2000, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final structure = postsStructure();
    final source = FakeSchemaSource.simple()..structures['posts'] = structure;
    final normal = source.draftOf(structure);
    source.draft = TableDraft(
      columns: [
        normal.columns[0],
        ColumnDraft(
          originalName: 'title',
          name: 'title',
          columnType: 'varchar(100)',
          nullable: false,
          default_: const DefaultValue.literal(''),
          autoIncrement: false,
          comment: '',
          locked: '列属性「VIRTUAL GENERATED」没法原样重建',
        ),
        normal.columns[2],
      ],
      indexes: normal.indexes,
      foreignKeys: normal.foreignKeys,
      checks: normal.checks,
      options: normal.options,
    );

    await tester.pumpWidget(MaterialApp(
    theme: appTheme(Brightness.light),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showTableStructure(context, source: source, database: 'shop', table: 'posts'),
            child: const Text('打开'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('column-locked-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('column-type-picker-1')), findsNothing, reason: '锁住的列不给类型选单');
    await doubleTapCell(tester, find.byKey(const ValueKey('column-type-display-1')));
    expect(find.byKey(const ValueKey('column-type-1')), findsNothing, reason: '锁住的列不进入类型编辑');
    await doubleTapCell(tester, find.byKey(const ValueKey('column-name-display-1')));
    final name = tester.widget<TextField>(find.byKey(const ValueKey('column-name-1')));
    expect(name.enabled, isTrue);
  });

  testWidgets('已有的 CHECK 只能删，表选项和新 CHECK 拼进草稿', (tester) async {
    final source = await openEditor(tester);

    await tester.tap(find.text('CHECK 1').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final existing = tester.widget<TextField>(find.byKey(const ValueKey('check-expression-0')));
    expect(existing.enabled, isFalse, reason: '读到的表达式没法原样重建，不许改');
    await tester.tap(find.byKey(const ValueKey('check-delete-0')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('add-check')));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('check-name-0')), 'chk_body');
    await tester.enterText(find.byKey(const ValueKey('check-expression-0')), "body <> ''");
    await settle(tester);

    await tester.tap(find.text('表选项'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('当前 42，留空不改'), findsOneWidget, reason: '自增值只当提示，不照抄进草稿');
    await tester.enterText(find.byKey(const ValueKey('option-comment')), '文章表');
    await tester.enterText(find.byKey(const ValueKey('option-collation')), 'utf8mb4_bin');
    await tester.tap(find.byKey(const ValueKey('option-convert')));
    await settle(tester);

    await tester.tap(find.text('预览 DDL'));
    await settle(tester);
    final draft = source.previews.single;
    expect(draft.checks.single.originalName, isNull);
    expect(draft.checks.single.name, 'chk_body');
    expect(draft.checks.single.expression, "body <> ''");
    expect(draft.options.comment, '文章表');
    expect(draft.options.engine, 'InnoDB');
    expect(draft.options.charset, 'utf8mb4');
    expect(draft.options.collation, 'utf8mb4_bin');
    expect(draft.options.convertCharset, isTrue);
    expect(draft.options.autoIncrement, isNull);
  });

  testWidgets('AUTO_INCREMENT 不是数字时直接报错', (tester) async {
    final source = await openEditor(tester);
    await tester.tap(find.text('表选项'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byKey(const ValueKey('option-auto-increment')), '1e3');
    await settle(tester);
    await tester.tap(find.text('预览 DDL'));
    await settle(tester);
    expect(find.textContaining('AUTO_INCREMENT「1e3」不是正整数'), findsOneWidget);
    expect(source.previews, isEmpty);
  });

  Future<(FakeSchemaSource, Future<String?>)> openCreator(WidgetTester tester) async {
    tester.view.physicalSize = const Size(2000, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final source = FakeSchemaSource.simple();
    late Future<String?> result;
    await tester.pumpWidget(MaterialApp(
    theme: appTheme(Brightness.light),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => result = showTableCreator(context, source: source, database: 'shop'),
            child: const Text('新建'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('新建'));
    await tester.pumpAndSettle();
    return (source, result);
  }

  testWidgets('新建表：起始草稿的主键指向 id，预览、执行后返回表名', (tester) async {
    final (source, result) = await openCreator(tester);
    expect(find.text('新建表：shop.'), findsOneWidget);
    expect(find.byKey(const ValueKey('option-convert')), findsNothing, reason: '新建表没有已有列可转换');

    await tester.enterText(find.byKey(const ValueKey('table-name')), 'tags');
    await tester.tap(find.byKey(const ValueKey('add-column')));
    await settle(tester);
    await editColumnText(tester, 'name', 1, 'label');
    await settle(tester);

    source.plan = const AlterPlan(
      statements: ['CREATE TABLE `shop`.`tags` (…)'],
      dangers: [],
      notes: ['CREATE TABLE 会隐式提交当前事务。'],
    );
    await tester.tap(find.text('预览 DDL'));
    await settle(tester);

    final (table, draft) = source.createPreviews.single;
    expect(table, 'tags');
    expect(source.previews, isEmpty, reason: '新建表不走改表的预览');
    expect([for (final c in draft.columns) c.name], ['id', 'label']);
    expect(draft.columns.every((c) => c.originalName == null), isTrue);
    expect(draft.indexes.single.parts.single.column, 'id', reason: '起始主键要认得出 id 列，不能变成表达式');
    expect(draft.options.engine, 'InnoDB');
    expect(draft.options.charset, isNull, reason: '不填就跟着库走');

    expect(find.textContaining('CREATE TABLE `shop`.`tags`'), findsOneWidget);
    await tester.tap(find.text('执行'));
    await settle(tester);
    expect(source.created.single, ('tags', source.plan.statements));
    expect(await result, 'tags');
  });

  testWidgets('新建表：表名已存在时显示 core 的原因；取消返回 null', (tester) async {
    final (source, result) = await openCreator(tester);
    source.previewError = Exception('shop 里已经有叫 users 的表，换个名字');
    await tester.enterText(find.byKey(const ValueKey('table-name')), 'users');
    await settle(tester);
    await tester.tap(find.text('预览 DDL'));
    await settle(tester);
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.textContaining('已经有叫 users 的表')), findsOneWidget);
    expect(find.text('确认要执行的 DDL'), findsNothing);

    await tester.tap(find.text('确定'));
    await settle(tester);
    await tester.tap(find.text('取消'));
    await settle(tester);
    expect(await result, isNull);
    expect(source.created, isEmpty);
  });
}

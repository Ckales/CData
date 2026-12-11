// 表结构对话框的 widget 测试。结构怎么从 information_schema 读由 cdata-core 的真库测试保证。

import 'package:cdata_flutter/src/rust/api/schema.dart';
import 'package:cdata_flutter/structure_view.dart';
import 'package:cdata_flutter/theme.dart';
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

TableStructure sampleStructure() {
  return TableStructure(
    columns: [
      columnDef('id', 'int unsigned', const DefaultValue.noDefault(), extra: 'auto_increment'),
      columnDef('title', 'varchar(100)', const DefaultValue.literal('')),
      columnDef('body', 'text', const DefaultValue.null_(), nullable: true),
      columnDef('created_at', 'datetime', const DefaultValue.expression('CURRENT_TIMESTAMP')),
    ],
    indexes: [
      const IndexDef(
        name: 'PRIMARY',
        unique: true,
        columns: ['id'],
        parts: [IndexPart(column: 'id', descending: false)],
        indexType: 'BTREE',
        comment: '',
      ),
      const IndexDef(
        name: 'idx_title',
        unique: false,
        columns: ['title(10)'],
        parts: [IndexPart(column: 'title', prefix: 10, descending: false)],
        indexType: 'BTREE',
        comment: '',
      ),
    ],
    foreignKeys: const [],
    createSql: 'CREATE TABLE `posts` (\n  `id` int unsigned NOT NULL AUTO_INCREMENT\n)',
    tableCollation: 'utf8mb4_0900_ai_ci',
    tableCharset: 'utf8mb4',
    engine: 'InnoDB',
    tableComment: '',
    checks: const [
      CheckDef(name: 'chk_title', expression: "(`title` <> _utf8mb4\\'x\\')", enforced: false),
    ],
  );
}

Future<void> pumpStructure(WidgetTester tester, FakeSchemaSource source, String table) async {
  tester.view.physicalSize = const Size(2000, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(MaterialApp(
    theme: appTheme(Brightness.light),
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => showTableStructure(context, source: source, database: 'shop', table: table),
          child: const Text('打开'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('字段行单击选中并用快捷键复制名称', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final source = FakeSchemaSource.simple()..structures['posts'] = sampleStructure();
    await pumpStructure(tester, source, 'posts');
    await tester.tap(find.text('title'));
    await tester.pumpAndSettle();
    for (final modifier in [LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.controlLeft]) {
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(modifier);
      await tester.pump();
      expect(copied, 'title');
      copied = null;
    }
    final selectedRow = find.ancestor(
      of: find.text('title'),
      matching: find.byWidgetPredicate((widget) => widget is Semantics && widget.properties.selected == true),
    );
    expect(selectedRow, findsOneWidget);
    await tester.tap(find.text('body'));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(copied, 'body');
    expect(source.applied, isEmpty);
  });

  testWidgets('取消撤销未执行的索引修改并留在当前编辑页', (tester) async {
    final source = FakeSchemaSource.simple()..structures['posts'] = sampleStructure();
    await pumpStructure(tester, source, 'posts');
    await tester.tap(find.text('索引 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加索引'));
    await tester.pumpAndSettle();
    expect(find.text('索引 3'), findsOneWidget);

    await tester.tap(find.text('DDL'));
    await tester.pumpAndSettle();
    expect(find.text(sampleStructure().createSql), findsOneWidget);
    await tester.tap(find.text('索引 3'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('编辑'), findsNothing);
    expect(find.text('添加索引'), findsOneWidget);
    expect(find.text('预览 DDL'), findsOneWidget);
    expect(find.text('索引 2'), findsOneWidget);
    expect(find.text('索引 3'), findsNothing);
    expect(source.applied, isEmpty);
  });

  testWidgets('结构表格超宽时显示可拖动的底部横向滚动条', (tester) async {
    final source = FakeSchemaSource.simple()..structures['posts'] = sampleStructure();
    await pumpStructure(tester, source, 'posts');

    final scrollbar = tester.widget<Scrollbar>(find.byWidgetPredicate(
      (widget) => widget is Scrollbar && widget.scrollbarOrientation == ScrollbarOrientation.bottom,
    ));
    expect(scrollbar.thumbVisibility, isTrue);
    expect(scrollbar.interactive, isTrue);
    expect(scrollbar.controller!.position.maxScrollExtent, greaterThan(0));
  });

  testWidgets('打开结构后直接可编辑，无需再点编辑', (tester) async {
    final source = FakeSchemaSource.simple()..structures['posts'] = sampleStructure();
    await pumpStructure(tester, source, 'posts');

    expect(find.byKey(const ValueKey('column-name-display-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('column-name-1')), findsNothing, reason: '未双击时只有表格文字');
    final point = tester.getCenter(find.byKey(const ValueKey('column-name-display-1')));
    await tester.tapAt(point);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(point);
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.widget<TextField>(find.byKey(const ValueKey('column-name-1'))).enabled, isTrue);
    expect(find.text('预览 DDL'), findsOneWidget);
    expect(find.byType(Dialog), findsOneWidget, reason: '编辑控件就在结构页里，不另开弹窗');
  });

  testWidgets('四种默认值显示得能区分开', (tester) async {
    final source = FakeSchemaSource.simple()..structures['posts'] = sampleStructure();
    await pumpStructure(tester, source, 'posts');

    expect(find.text('shop.posts'), findsOneWidget);
    expect(find.text('列 4'), findsOneWidget);
    expect(find.text('无默认值'), findsOneWidget, reason: '没有默认值');
    expect(find.text("''"), findsOneWidget, reason: '空串默认值要带引号，不能显示成空白');
    expect(find.text('NULL'), findsOneWidget);
    expect(find.text('CURRENT_TIMESTAMP'), findsOneWidget, reason: '表达式不带引号');
  });

  testWidgets('表选项右侧直接查看并复制数据库现有 DDL', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    final structure = sampleStructure();
    final source = FakeSchemaSource.simple()..structures['posts'] = structure;
    await pumpStructure(tester, source, 'posts');

    expect(find.text('查看'), findsNothing);
    final tabs = tester.widget<TabBar>(find.byType(TabBar)).tabs;
    expect(tabs.length, 6);
    expect(tabs[4], same(tester.widget(find.ancestor(of: find.text('表选项'), matching: find.byType(Tab)))));
    expect(tabs[5], same(tester.widget(find.ancestor(of: find.text('DDL'), matching: find.byType(Tab)))));
    await tester.tap(find.text('DDL'));
    await tester.pumpAndSettle();
    expect(find.text(structure.createSql), findsOneWidget);
    await tester.tap(find.text('复制'));
    await tester.pumpAndSettle();
    expect(copied, structure.createSql);
    expect(find.text('复制'), findsOneWidget);
    expect(find.text('已复制'), findsNothing);
    expect(find.text('已添加到剪贴板'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('复制'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('已添加到剪贴板'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('已添加到剪贴板'), findsNothing);
    expect(source.applied, isEmpty);
  });

  testWidgets('CHECK 一页显示约束；读不到时说明原因而不是显示「没有」', (tester) async {
    final source = FakeSchemaSource.simple()..structures['posts'] = sampleStructure();
    await pumpStructure(tester, source, 'posts');
    await tester.tap(find.text('CHECK 1'));
    await tester.pumpAndSettle();
    expect(find.text('chk_title'), findsOneWidget);
    expect(tester.widget<Checkbox>(find.byKey(const ValueKey('check-enforced-0'))).value, isFalse);

    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    final old = sampleStructure();
    source.structures['old'] = TableStructure(
      columns: old.columns,
      indexes: old.indexes,
      foreignKeys: old.foreignKeys,
      createSql: old.createSql,
      tableComment: '',
    );
    await pumpStructure(tester, source, 'old');
    await tester.tap(find.text('CHECK 0'));
    await tester.pumpAndSettle();
    expect(find.textContaining('读不到 CHECK 约束'), findsOneWidget);
  });

  testWidgets('读结构失败要显示原因', (tester) async {
    await pumpStructure(tester, FakeSchemaSource.simple(), 'missing');
    expect(find.textContaining('表 missing 不存在'), findsOneWidget);
  });

  testWidgets('面板嵌在页面里：切到视图时重读并停在 DDL 页', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final old = sampleStructure();
    final source = FakeSchemaSource.simple()
      ..structures['posts'] = sampleStructure()
      ..structures['post_titles'] = TableStructure(
        columns: [columnDef('title', 'varchar(100)', const DefaultValue.noDefault())],
        indexes: const [],
        foreignKeys: const [],
        createSql: 'CREATE VIEW `post_titles` AS SELECT `title` FROM `posts`',
        tableComment: '',
        checks: old.checks,
      );

    Widget page(String table) => MaterialApp(
          theme: appTheme(Brightness.light),
          home: Scaffold(body: StructurePanel(source: source, database: 'shop', table: table)),
        );

    await tester.pumpWidget(page('posts'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('column-name-display-1')), findsOneWidget, reason: '嵌入页默认显示可双击编辑的表格');
    expect(find.byTooltip('关闭'), findsNothing);
    expect(find.byType(Dialog), findsNothing);

    await tester.tap(find.text('DDL'));
    await tester.pumpAndSettle();
    expect(find.text(sampleStructure().createSql), findsOneWidget);

    await tester.pumpWidget(page('post_titles'));
    await tester.pumpAndSettle();
    expect(source.structureLoads, 2);
    expect(find.text('列 1'), findsOneWidget);
    expect(find.text('CREATE VIEW `post_titles` AS SELECT `title` FROM `posts`'), findsOneWidget);
    expect(find.text(sampleStructure().createSql), findsNothing);
  });
}

import 'package:flutter/material.dart';

import 'data_source.dart';
import 'src/rust/api/schema.dart';
import 'structure_editor.dart';

/// 表结构对话框：Dialog 里包一个 StructurePanel，外加标题和关闭按钮
Future<void> showTableStructure(
  BuildContext context, {
  required SchemaSource source,
  required String database,
  required String table,
  VoidCallback? onAltered,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => Dialog(
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 900,
        height: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Row(
                children: [
                  Text('$database.$table', style: Theme.of(context).textTheme.titleMedium),
                  const Spacer(),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Expanded(
              child: StructurePanel(source: source, database: database, table: table, onAltered: onAltered),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 表结构面板，包含结构编辑和数据库当前的 DDL。
/// 没有外框和关闭按钮，可以直接嵌进页面；database / table 变了会重读
class StructurePanel extends StatefulWidget {
  final SchemaSource source;
  final String database;
  final String table;

  /// 结构改动执行成功后立刻调（不等关窗），调用方据此刷新补全目录等
  final VoidCallback? onAltered;

  const StructurePanel({
    super.key,
    required this.source,
    required this.database,
    required this.table,
    this.onAltered,
  });

  @override
  State<StructurePanel> createState() => _StructurePanelState();
}

class _StructurePanelState extends State<StructurePanel> {
  TableStructure? _structure;
  String? _error;
  int _structureVersion = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(StructurePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source == widget.source &&
        oldWidget.database == widget.database &&
        oldWidget.table == widget.table) {
      return;
    }
    // 换了表先清空，不让上一张表的结构顶着新表名显示
    setState(() {
      _structure = null;
      _error = null;
    });
    _load();
  }

  Future<void> _load() async {
    final source = widget.source;
    final database = widget.database;
    final table = widget.table;
    // 回来时已经换了表，这份结果作废
    bool stale() => !mounted || source != widget.source || database != widget.database || table != widget.table;
    try {
      final structure = await source.structure(database, table);
      if (stale()) return;
      setState(() {
        _structure = structure;
        // 异步读取可能在下一帧前完成，不能依赖中间的 null 让旧草稿卸载。
        _structureVersion++;
      });
    } catch (e) {
      if (stale()) return;
      setState(() => _error = '$e');
    }
  }

  /// 改完重读，页面上显示的永远是库里现在的结构
  Future<void> _afterApplied() async {
    widget.onAltered?.call();
    if (!mounted) return;
    setState(() {
      _structure = null;
      _error = null;
    });
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final structure = _structure;
    // 控制器留在刷新边界之外，重读结构时只重建编辑草稿。
    return DefaultTabController(
      length: StructureEditorPanel.existingTableTabCount,
      child: structure == null
          ? _loadingOrError()
          : StructureEditorPanel(
              key: ValueKey(_structureVersion),
              inheritTabController: true,
              source: widget.source,
              database: widget.database,
              table: widget.table,
              structure: structure,
              onApplied: _afterApplied,
              onCancel: () => setState(() => _structureVersion++),
            ),
    );
  }

  Widget _loadingOrError() {
    final error = _error;
    if (error == null) return const Center(child: Text('加载中…'));
    return Center(
      child: SelectableText('读取结构失败：$error', style: TextStyle(color: Theme.of(context).colorScheme.error)),
    );
  }
}

import 'dart:async';

import 'package:flutter/gestures.dart' show kPrimaryButton, kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'context_menu.dart';
import 'data_source.dart';
import 'mac_widgets.dart';
import 'structure_selection.dart';
import 'src/rust/api/schema.dart';

/// 表结构编辑器。改动先攒在界面里，预览 core 生成的 DDL 确认后才执行。
/// 执行成功返回 true，调用方据此重读结构
Future<bool> showStructureEditor(
  BuildContext context, {
  required SchemaSource source,
  required String database,
  required String table,
  required TableStructure structure,
}) async {
  final applied = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (context) => StructureEditorPanel(source: source, database: database, table: table, structure: structure, dialog: true),
  );
  return applied != null;
}

/// 新建表：同一个编辑器，草稿从 core 的起始草稿开始，生成 CREATE TABLE。
/// 建成返回表名，取消返回 null
Future<String?> showTableCreator(
  BuildContext context, {
  required SchemaSource source,
  required String database,
}) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (context) => StructureEditorPanel(source: source, database: database, table: null, structure: null, dialog: true),
  );
}

enum _DefaultKind { none, null_, literal, expression }

const _defaultKindLabels = {
  _DefaultKind.none: '无默认值',
  _DefaultKind.null_: 'NULL',
  _DefaultKind.literal: '字面量',
  _DefaultKind.expression: '表达式',
};

const _indexKindLabels = {
  IndexKind.primary: 'PRIMARY',
  IndexKind.unique: 'UNIQUE',
  IndexKind.normal: 'INDEX',
  IndexKind.fulltext: 'FULLTEXT',
  IndexKind.spatial: 'SPATIAL',
};

const _foreignKeyActions = ['RESTRICT', 'CASCADE', 'SET NULL', 'NO ACTION', 'SET DEFAULT'];

// 下拉只提供常用类型模板；列里仍保存完整的 COLUMN_TYPE 文本，用户可双击直接编辑精度和修饰符。
const _columnTypeGroups = <String, Map<String, String>>{
  'Numeric': {
    'tinyint': 'tinyint',
    'smallint': 'smallint',
    'mediumint': 'mediumint',
    'int': 'int',
    'bigint': 'bigint',
    'float': 'float',
    'double': 'double',
    'decimal': 'decimal(10,2)',
  },
  'Date and Time': {
    'date': 'date',
    'datetime': 'datetime',
    'timestamp': 'timestamp',
    'time': 'time',
    'year': 'year',
  },
  'String': {
    'char': 'char(1)',
    'varchar': 'varchar(255)',
    'tinytext': 'tinytext',
    'text': 'text',
    'mediumtext': 'mediumtext',
    'longtext': 'longtext',
  },
  'Binary': {
    'binary': 'binary(1)',
    'varbinary': 'varbinary(255)',
    'tinyblob': 'tinyblob',
    'blob': 'blob',
    'mediumblob': 'mediumblob',
    'longblob': 'longblob',
  },
  'Other': {'json': 'json', 'geometry': 'geometry'},
};

/// 一列的编辑状态。索引和外键引用的是这个对象而不是列名，改名时自然跟着走
class _ColumnRow {
  final String? originalName;
  final String? locked;
  final TextEditingController name;
  final TextEditingController type;
  final TextEditingController defaultText;
  final TextEditingController onUpdate;
  final TextEditingController collation;
  final TextEditingController comment;
  bool nullable;
  bool autoIncrement;
  _DefaultKind defaultKind;

  _ColumnRow(ColumnDraft draft)
      : originalName = draft.originalName,
        locked = draft.locked,
        name = TextEditingController(text: draft.name),
        type = TextEditingController(text: draft.columnType),
        defaultText = TextEditingController(
          text: switch (draft.default_) {
            DefaultValue_Literal(:final field0) => field0,
            DefaultValue_Expression(:final field0) => field0,
            _ => '',
          },
        ),
        onUpdate = TextEditingController(text: draft.onUpdate ?? ''),
        collation = TextEditingController(text: draft.collation ?? ''),
        comment = TextEditingController(text: draft.comment),
        nullable = draft.nullable,
        autoIncrement = draft.autoIncrement,
        defaultKind = switch (draft.default_) {
          DefaultValue_NoDefault() => _DefaultKind.none,
          DefaultValue_Null() => _DefaultKind.null_,
          DefaultValue_Literal() => _DefaultKind.literal,
          DefaultValue_Expression() => _DefaultKind.expression,
        };

  DefaultValue get defaultValue => switch (defaultKind) {
        _DefaultKind.none => const DefaultValue.noDefault(),
        _DefaultKind.null_ => const DefaultValue.null_(),
        _DefaultKind.literal => DefaultValue.literal(defaultText.text),
        _DefaultKind.expression => DefaultValue.expression(defaultText.text),
      };

  void dispose() {
    for (final controller in [name, type, defaultText, onUpdate, collation, comment]) {
      controller.dispose();
    }
  }
}

/// 列单元格先显示文本，双击才放入输入框；失焦或回车后回到表格状态。
class _InlineTextCell extends StatefulWidget {
  final TextEditingController controller;
  final Key displayKey;
  final Key inputKey;
  final bool enabled;
  final String? hint;
  final String? emptyDisplay;
  final ValueChanged<String>? onChanged;

  const _InlineTextCell({
    super.key,
    required this.controller,
    required this.displayKey,
    required this.inputKey,
    required this.enabled,
    this.hint,
    this.emptyDisplay,
    this.onChanged,
  });

  @override
  State<_InlineTextCell> createState() => _InlineTextCellState();
}

class _InlineTextCellState extends State<_InlineTextCell> {
  final _inputFocus = FocusNode();
  bool _editing = false;

  @override
  void dispose() {
    _inputFocus.dispose();
    super.dispose();
  }

  void _startEditing() {
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isShiftPressed || keyboard.isMetaPressed || keyboard.isControlPressed) return;
    setState(() => _editing = true);
    _inputFocus.requestFocus();
  }

  void _stop() {
    if (_editing && mounted) setState(() => _editing = false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (_editing && widget.enabled) {
      return Focus(
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
            _stop();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: TextField(
          key: widget.inputKey,
          focusNode: _inputFocus,
          controller: widget.controller,
          enabled: widget.enabled,
          autofocus: true,
          style: const TextStyle(fontSize: 12, fontFamily: 'Menlo'),
          decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 5, vertical: 8)),
          onChanged: widget.onChanged,
          onSubmitted: (_) => _stop(),
          onTapOutside: (_) => _stop(),
        ),
      );
    }

    final value = widget.controller.text;
    final shown = value.isEmpty ? (widget.emptyDisplay ?? widget.hint ?? '') : value;
    final placeholder = value.isEmpty && widget.emptyDisplay == null;
    return GestureDetector(
      key: widget.displayKey,
      behavior: HitTestBehavior.opaque,
      onDoubleTap: widget.enabled ? _startEditing : null,
      child: SizedBox(
        height: 25,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            shown,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontFamily: 'Menlo',
              color: placeholder ? scheme.outline : scheme.onSurface,
              fontStyle: placeholder ? FontStyle.italic : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// 类型单元格保持完整原文；单击选常用类型，双击可输入完整类型定义。
class _ColumnTypeCell extends StatefulWidget {
  final TextEditingController controller;
  final int row;
  final bool enabled;
  final VoidCallback onChanged;

  const _ColumnTypeCell({super.key, required this.controller, required this.row, required this.enabled, required this.onChanged});

  @override
  State<_ColumnTypeCell> createState() => _ColumnTypeCellState();
}

class _ColumnTypeCellState extends State<_ColumnTypeCell> {
  final _portal = OverlayPortalController();
  final _link = LayerLink();
  final _filter = TextEditingController();
  final _filterFocus = FocusNode();
  final _inputFocus = FocusNode();
  final _tapGroup = Object();
  bool _editing = false;
  bool _above = false;

  @override
  void dispose() {
    _filter.dispose();
    _filterFocus.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _startEditing() {
    setState(() => _editing = true);
    _inputFocus.requestFocus();
  }

  void _open() {
    if (!widget.enabled) return;
    if (_portal.isShowing) {
      _close();
      return;
    }
    final box = context.findRenderObject() as RenderBox;
    final top = box.localToGlobal(Offset.zero).dy;
    _above = MediaQuery.sizeOf(context).height - top < 330 && top > 330;
    _filter.clear();
    _portal.show();
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _filterFocus.requestFocus();
    });
  }

  void _close() {
    if (_portal.isShowing) _portal.hide();
    if (mounted) setState(() {});
  }

  void _select(String type) {
    widget.controller.text = type;
    widget.onChanged();
    _close();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final menuTheme = Theme.of(context).popupMenuTheme;
    final keyword = _filter.text.trim().toLowerCase();
    bool matches(MapEntry<String, String> item) =>
        item.key.contains(keyword) || item.value.contains(keyword);

    return OverlayPortal(
      controller: _portal,
      // 先放松 overlay 的全屏约束，让 follower 的锚点使用菜单自身尺寸。
      overlayChildBuilder: (context) => Align(
        alignment: Alignment.topLeft,
        child: CompositedTransformFollower(
          link: _link,
          showWhenUnlinked: false,
          targetAnchor: _above ? Alignment.topLeft : Alignment.bottomLeft,
          followerAnchor: _above ? Alignment.bottomLeft : Alignment.topLeft,
          offset: Offset(0, _above ? -2 : 2),
          child: TapRegion(
            groupId: _tapGroup,
            onTapOutside: (_) => _close(),
            child: Material(
              color: menuTheme.color ?? scheme.surface,
              elevation: menuTheme.elevation ?? 8,
              shadowColor: menuTheme.shadowColor,
              shape: menuTheme.shape ?? RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
              clipBehavior: Clip.antiAlias,
              child: SizedBox(
                width: 240,
                height: 318,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(7),
                      child: TextField(
                        key: ValueKey('column-type-filter-${widget.row}'),
                        controller: _filter,
                        focusNode: _filterFocus,
                        style: const TextStyle(fontSize: 12),
                        decoration: const InputDecoration(
                          hintText: '筛选类型',
                          prefixIcon: Icon(Icons.search, size: 15),
                          prefixIconConstraints: BoxConstraints(minWidth: 27, minHeight: 25),
                          contentPadding: EdgeInsets.symmetric(vertical: 5),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    Divider(height: 1, color: scheme.outlineVariant),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        children: [
                          if (keyword.isEmpty)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(13, 5, 10, 8),
                              child: Text(
                                '当前：${widget.controller.text}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant),
                              ),
                            ),
                          for (final group in _columnTypeGroups.entries)
                            if (group.value.entries.any(matches)) ...[
                              Padding(
                                padding: const EdgeInsets.fromLTRB(13, 8, 10, 3),
                                child: Text(group.key, style: TextStyle(fontSize: 10, color: scheme.outline)),
                              ),
                              for (final type in group.value.entries)
                                if (matches(type))
                                  InkWell(
                                    onTap: () => _select(type.value),
                                    child: SizedBox(
                                      height: 27,
                                      child: Row(
                                        children: [
                                          SizedBox(
                                            width: 27,
                                            child: widget.controller.text.toLowerCase() == type.value
                                                ? Icon(Icons.check, size: 14, color: scheme.onSurface)
                                                : null,
                                          ),
                                          Text(type.key, style: TextStyle(fontSize: 12, color: scheme.onSurface)),
                                        ],
                                      ),
                                    ),
                                  ),
                            ],
                          if (!_columnTypeGroups.values.any((group) => group.entries.any(matches)))
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text('没有匹配的类型', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                            ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: scheme.outlineVariant),
                    InkWell(
                      onTap: () {
                        _close();
                        _startEditing();
                      },
                      child: const SizedBox(
                        height: 29,
                        child: Row(children: [SizedBox(width: 27), Text('自定义类型…', style: TextStyle(fontSize: 12))]),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
      child: CompositedTransformTarget(
        link: _link,
        child: TapRegion(
          groupId: _tapGroup,
          child: _editing && widget.enabled
              ? TextField(
                  key: ValueKey('column-type-${widget.row}'),
                  focusNode: _inputFocus,
                  controller: widget.controller,
                  enabled: widget.enabled,
                  autofocus: true,
                  style: const TextStyle(fontSize: 12, fontFamily: 'Menlo'),
                  decoration: InputDecoration(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 5, vertical: 8),
                    suffixIcon: IconButton(
                      key: ValueKey('column-type-picker-${widget.row}'),
                      onPressed: _open,
                      icon: const Icon(Icons.arrow_drop_down, size: 16),
                    ),
                    suffixIconConstraints: const BoxConstraints(minWidth: 25, minHeight: 25),
                  ),
                  onChanged: (_) => widget.onChanged(),
                  onSubmitted: (_) => setState(() => _editing = false),
                  onTapOutside: (_) => setState(() => _editing = false),
                )
              : SizedBox(
                  height: 25,
                  child: Row(
                    children: [
                      Expanded(
                        child: MouseRegion(
                          cursor: widget.enabled ? SystemMouseCursors.click : MouseCursor.defer,
                          child: GestureDetector(
                            key: ValueKey('column-type-display-${widget.row}'),
                            behavior: HitTestBehavior.opaque,
                            // 整格都可点开类型选单；双击仍用于输入完整类型定义
                            onTap: widget.enabled ? _open : null,
                            onDoubleTap: widget.enabled ? _startEditing : null,
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                widget.controller.text,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, fontFamily: 'Menlo', color: scheme.onSurface),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (widget.enabled)
                        IconButton(
                          key: ValueKey('column-type-picker-${widget.row}'),
                          onPressed: _open,
                          icon: Icon(Icons.arrow_drop_down, size: 15, color: scheme.onSurfaceVariant),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(width: 25, height: 25),
                        ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

class _PartRow {
  /// 函数索引的那一段没有列，是 null
  _ColumnRow? column;
  final TextEditingController prefix;
  bool descending;

  _PartRow(this.column, {int? prefix, this.descending = false})
      : prefix = TextEditingController(text: prefix?.toString() ?? '');
}

class _IndexRow {
  final String? originalName;
  final String? locked;
  final TextEditingController name;
  final TextEditingController comment;
  IndexKind kind;
  final List<_PartRow> parts;

  _IndexRow({
    required this.originalName,
    required this.locked,
    required String name,
    required String comment,
    required this.kind,
    required this.parts,
  })  : name = TextEditingController(text: name),
        comment = TextEditingController(text: comment);
}

class _ForeignKeyPair {
  _ColumnRow column;
  final TextEditingController referenced;

  _ForeignKeyPair(this.column, String referenced) : referenced = TextEditingController(text: referenced);
}

class _ForeignKeyRow {
  final String? originalName;
  final TextEditingController name;
  final TextEditingController referencedSchema;
  final TextEditingController referencedTable;
  final List<_ForeignKeyPair> pairs;
  String onUpdate;
  String onDelete;

  _ForeignKeyRow({
    required this.originalName,
    required String name,
    required String referencedSchema,
    required String referencedTable,
    required this.pairs,
    required this.onUpdate,
    required this.onDelete,
  })  : name = TextEditingController(text: name),
        referencedSchema = TextEditingController(text: referencedSchema),
        referencedTable = TextEditingController(text: referencedTable);
}

class _CheckRow {
  /// 原有的约束只能删，不能改
  final String? originalName;
  final TextEditingController name;
  final TextEditingController expression;
  bool enforced;

  _CheckRow(CheckDraft draft)
      : originalName = draft.originalName,
        name = TextEditingController(text: draft.name),
        expression = TextEditingController(text: draft.expression),
        enforced = draft.enforced;

  void dispose() {
    name.dispose();
    expression.dispose();
  }
}

class StructureEditorPanel extends StatefulWidget {
  static const existingTableTabCount = 6;

  final SchemaSource source;
  final String database;

  /// 新建表时 table 和 structure 都是 null
  final String? table;
  final TableStructure? structure;
  final bool dialog;
  /// 嵌入结构页时由父层持有页签控制器，刷新草稿不重置当前页签。
  final bool inheritTabController;
  final VoidCallback? onApplied;
  final VoidCallback? onCancel;

  const StructureEditorPanel({
    super.key,
    required this.source,
    required this.database,
    required this.table,
    required this.structure,
    this.dialog = false,
    this.inheritTabController = false,
    this.onApplied,
    this.onCancel,
  });

  @override
  State<StructureEditorPanel> createState() => _StructureEditorPanelState();
}

class _StructureEditorPanelState extends State<StructureEditorPanel> {
  final List<_ColumnRow> _columns = [];
  final List<_IndexRow> _indexes = [];
  final List<_ForeignKeyRow> _foreignKeys = [];
  final List<_ColumnRow> _removedColumns = [];
  final List<_CheckRow> _checks = [];
  final List<_CheckRow> _removedChecks = [];
  final _tableName = TextEditingController();
  final _engine = TextEditingController();
  final _charset = TextEditingController();
  final _collation = TextEditingController();
  final _tableComment = TextEditingController();
  final _autoIncrement = TextEditingController();
  final _rowFormat = TextEditingController();
  bool _convertCharset = false;
  bool _previewing = false;
  final _ddlCopyToast = OverlayPortalController();
  Timer? _ddlCopyToastTimer;

  bool get _creating => widget.structure == null;

  @override
  void initState() {
    super.initState();
    final structure = widget.structure;
    final draft = structure == null ? widget.source.newTableDraft() : widget.source.draftOf(structure);
    final options = draft.options;
    _engine.text = options.engine;
    _charset.text = options.charset ?? '';
    _collation.text = options.collation ?? '';
    _tableComment.text = options.comment;
    _autoIncrement.text = options.autoIncrement?.toString() ?? '';
    _rowFormat.text = options.rowFormat ?? '';
    for (final check in draft.checks) {
      _checks.add(_CheckRow(check));
    }
    for (final column in draft.columns) {
      _columns.add(_ColumnRow(column));
    }
    for (final index in draft.indexes) {
      _indexes.add(_IndexRow(
        originalName: index.originalName,
        locked: index.locked,
        name: index.name,
        comment: index.comment,
        kind: index.kind,
        parts: [
          for (final part in index.parts)
            _PartRow(_columnNamed(part.column), prefix: part.prefix, descending: part.descending),
        ],
      ));
    }
    for (final fk in draft.foreignKeys) {
      _foreignKeys.add(_ForeignKeyRow(
        originalName: fk.originalName,
        name: fk.name,
        referencedSchema: fk.referencedSchema,
        referencedTable: fk.referencedTable,
        pairs: [
          for (var i = 0; i < fk.columns.length; i++)
            _ForeignKeyPair(_columnNamed(fk.columns[i])!, fk.referencedColumns[i]),
        ],
        onUpdate: fk.onUpdate,
        onDelete: fk.onDelete,
      ));
    }
  }

  /// 草稿里索引、外键按列名引用列。改表时是原列名；新建表的起始草稿没有原列名，按名字找
  _ColumnRow? _columnNamed(String? name) {
    if (name == null) return null;
    for (final column in _columns) {
      if ((column.originalName ?? column.name.text) == name) return column;
    }
    return null;
  }

  @override
  void dispose() {
    _ddlCopyToastTimer?.cancel();
    for (final column in [..._columns, ..._removedColumns]) {
      column.dispose();
    }
    for (final check in [..._checks, ..._removedChecks]) {
      check.dispose();
    }
    for (final controller in [_tableName, _engine, _charset, _collation, _tableComment, _autoIncrement, _rowFormat]) {
      controller.dispose();
    }
    for (final index in _indexes) {
      index.name.dispose();
      index.comment.dispose();
      for (final part in index.parts) {
        part.prefix.dispose();
      }
    }
    for (final fk in _foreignKeys) {
      fk.name.dispose();
      fk.referencedSchema.dispose();
      fk.referencedTable.dispose();
      for (final pair in fk.pairs) {
        pair.referenced.dispose();
      }
    }
    super.dispose();
  }

  String? _optional(String text) => text.isEmpty ? null : text;

  /// 界面状态拼成草稿。前缀长度填的不是数字就直接报错，不当成没填
  TableDraft _buildDraft() {
    final indexes = <IndexDraft>[];
    for (final index in _indexes) {
      final parts = <IndexPart>[];
      for (final part in index.parts) {
        final prefixText = part.prefix.text.trim();
        final prefix = prefixText.isEmpty ? null : int.tryParse(prefixText);
        if (prefixText.isNotEmpty && (prefix == null || prefix < 0)) {
          throw FormatException('索引 ${index.name.text} 的前缀长度「$prefixText」不是数字');
        }
        parts.add(IndexPart(column: part.column?.name.text, prefix: prefix, descending: part.descending));
      }
      indexes.add(IndexDraft(
        originalName: index.originalName,
        name: index.kind == IndexKind.primary ? 'PRIMARY' : index.name.text,
        kind: index.kind,
        parts: parts,
        comment: index.comment.text,
        locked: index.locked,
      ));
    }

    final autoIncrementText = _autoIncrement.text.trim();
    final autoIncrement = autoIncrementText.isEmpty ? null : BigInt.tryParse(autoIncrementText);
    if (autoIncrementText.isNotEmpty && (autoIncrement == null || autoIncrement.isNegative)) {
      throw FormatException('AUTO_INCREMENT「$autoIncrementText」不是正整数');
    }

    return TableDraft(
      columns: [
        for (final column in _columns)
          ColumnDraft(
            originalName: column.originalName,
            name: column.name.text,
            columnType: column.type.text,
            nullable: column.nullable,
            default_: column.defaultValue,
            autoIncrement: column.autoIncrement,
            onUpdate: _optional(column.onUpdate.text),
            comment: column.comment.text,
            collation: _optional(column.collation.text),
            locked: column.locked,
          ),
      ],
      indexes: indexes,
      foreignKeys: [
        for (final fk in _foreignKeys)
          ForeignKeyDraft(
            originalName: fk.originalName,
            name: fk.name.text,
            columns: [for (final pair in fk.pairs) pair.column.name.text],
            referencedSchema: fk.referencedSchema.text,
            referencedTable: fk.referencedTable.text,
            referencedColumns: [for (final pair in fk.pairs) pair.referenced.text],
            onUpdate: fk.onUpdate,
            onDelete: fk.onDelete,
          ),
      ],
      checks: [
        for (final check in _checks)
          CheckDraft(
            originalName: check.originalName,
            name: check.name.text,
            expression: check.expression.text,
            enforced: check.enforced,
          ),
      ],
      options: TableOptionsDraft(
        engine: _engine.text.trim(),
        charset: _optional(_charset.text.trim()),
        collation: _optional(_collation.text.trim()),
        comment: _tableComment.text,
        autoIncrement: autoIncrement,
        rowFormat: _optional(_rowFormat.text.trim()),
        convertCharset: _convertCharset,
      ),
    );
  }

  Future<void> _preview() async {
    final TableDraft draft;
    try {
      draft = _buildDraft();
    } on FormatException catch (e) {
      await _showPreviewMessage('预览失败', e.message);
      return;
    }

    // 新建表的表名原样交给 core，不在界面上修剪：修剪过的名字和用户看到的不是同一个
    final table = widget.table ?? _tableName.text;
    final structure = widget.structure;
    setState(() {
      _previewing = true;
    });
    AlterPlan plan;
    try {
      plan = structure == null
          ? await widget.source.previewCreateTable(widget.database, table, draft)
          : await widget.source.previewAlter(widget.database, table, structure, draft);
    } catch (e) {
      if (mounted) {
        final message = '$e';
        setState(() => _previewing = false);
        await _showPreviewMessage(message == '没有任何改动' ? '提示' : '预览失败', message);
      }
      return;
    }
    if (!mounted) return;
    setState(() => _previewing = false);

    final applied = await showDdlPreview(
      context,
      plan: plan,
      notifyResult: structure != null,
      apply: () => structure == null
          ? widget.source.createTable(widget.database, table, draft, plan.statements)
          : widget.source.applyAlter(widget.database, table, structure, draft, plan.statements),
    );
    if (applied && mounted) {
      if (widget.dialog) {
        Navigator.of(context).pop(table);
      } else {
        widget.onApplied?.call();
      }
    }
  }

  Future<void> _showPreviewMessage(String title, String message) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      title: Row(
        children: [
          Icon(
            title == '提示' ? Icons.info_outline : Icons.error_outline,
            color: title == '提示' ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.error,
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(title)),
        ],
      ),
      content: SingleChildScrollView(child: SelectableText(message)),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('确定'))],
    ),
  );

  void _addColumn({int? after}) {
    setState(() {
      final column = _ColumnRow(const ColumnDraft(
        name: '',
        columnType: 'varchar(255)',
        nullable: true,
        default_: DefaultValue.null_(),
        autoIncrement: false,
        comment: '',
      ));
      if (after == null) {
        _columns.add(column);
      } else {
        _columns.insert(after + 1, column);
      }
    });
  }

  void _duplicateColumn(int index) {
    final source = _columns[index];
    final names = {for (final column in _columns) column.name.text};
    final base = source.name.text.isEmpty ? 'column' : source.name.text;
    var name = '${base}_copy';
    for (var suffix = 2; names.contains(name); suffix++) {
      name = '${base}_copy$suffix';
    }
    setState(() {
      _columns.insert(index + 1, _ColumnRow(ColumnDraft(
        name: name,
        columnType: source.type.text,
        nullable: source.nullable,
        default_: source.defaultValue,
        // 一张表不能自动产生第二个自增列；其余列属性仍从源列复制。
        autoIncrement: false,
        onUpdate: _optional(source.onUpdate.text),
        comment: source.comment.text,
        collation: _optional(source.collation.text),
      )));
    });
  }

  /// 删列时把索引、外键里引用它的地方一起拿掉；拿空了的索引留给 core 报错，不偷偷删索引
  void _removeColumns(Set<_ColumnRow> columns) {
    setState(() {
      _removedColumns.addAll(_columns.where(columns.contains));
      _columns.removeWhere(columns.contains);
      for (final index in _indexes) {
        index.parts.removeWhere((part) => columns.contains(part.column));
      }
      for (final fk in _foreignKeys) {
        fk.pairs.removeWhere((pair) => columns.contains(pair.column));
      }
    });
  }

  void _moveColumn(int from, int to) {
    if (to < 0 || to >= _columns.length) return;
    setState(() => _columns.insert(to, _columns.removeAt(from)));
  }

  Future<void> _showColumnMenu(int index, Offset position, Set<int> selectedRows) async {
    final column = _columns[index];
    final columnsToDelete = selectedRows.contains(index)
        ? {for (final row in selectedRows) _columns[row]}
        : {column};
    final choice = await showContextMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(position.dx, position.dy, position.dx, position.dy),
      constraints: const BoxConstraints(minWidth: 210, maxWidth: 260),
      items: [
        desktopMenuItem(value: 'add', label: '添加列', icon: Icons.add),
        desktopMenuItem(value: 'duplicate', label: '复制列', icon: Icons.copy_all_outlined, enabled: column.locked == null),
        const PopupMenuDivider(height: 8),
        desktopMenuItem(value: 'up', label: '上移', icon: Icons.arrow_upward, enabled: index > 0),
        desktopMenuItem(value: 'down', label: '下移', icon: Icons.arrow_downward, enabled: index < _columns.length - 1),
        const PopupMenuDivider(height: 8),
        desktopMenuItem(
          value: 'delete',
          label: columnsToDelete.length == 1 ? '删除列' : '删除 ${columnsToDelete.length} 列',
          icon: Icons.delete_outline,
          destructive: true,
        ),
      ],
    );
    if (!mounted || choice == null) return;
    final current = _columns.indexOf(column);
    if (current < 0) return;
    switch (choice) {
      case 'add': _addColumn(after: current);
      case 'duplicate': _duplicateColumn(current);
      case 'up': _moveColumn(current, current - 1);
      case 'down': _moveColumn(current, current + 1);
      case 'delete': _removeColumns(columnsToDelete);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final structure = widget.structure;
    final titleStyle = Theme.of(context).textTheme.titleMedium;
    final content = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.dialog) Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: _creating
                    ? Row(
                        children: [
                          Text('新建表：${widget.database}.', style: titleStyle),
                          SizedBox(width: 260, child: _field(_tableName, hint: '表名', key: const ValueKey('table-name'))),
                        ],
                      )
                    : Text('编辑结构：${widget.database}.${widget.table}', style: titleStyle),
              ),
              MacPanelBar(
                children: [
                  Expanded(
                    child: MacTabBar(
                      labels: [
                        '列 ${_columns.length}',
                        '索引 ${_indexes.length}',
                        '外键 ${_foreignKeys.length}',
                        'CHECK ${_checks.length}',
                        '表选项',
                        if (structure != null) 'DDL',
                      ],
                    ),
                  ),
                ],
              ),
              Expanded(
                child: ColoredBox(
                  color: scheme.surface,
                  child: TabBarView(
                    children: [
                      _columnsTab(),
                      _indexesTab(),
                      _foreignKeysTab(),
                      _checksTab(),
                      _optionsTab(),
                      if (structure != null) _ddlTab(structure.createSql),
                    ],
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: scheme.outlineVariant))),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Text('改动在预览确认之前不会写入数据库', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                        const Spacer(),
                        OutlinedButton(
                          onPressed: widget.dialog ? () => Navigator.of(context).pop() : widget.onCancel,
                          child: const Text('取消'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: _previewing ? null : _preview,
                          child: Text(_previewing ? '生成中…' : '预览 DDL'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
        );
    final editor = widget.inheritTabController
        ? content
        : DefaultTabController(length: _creating ? 5 : StructureEditorPanel.existingTableTabCount, child: content);
    if (!widget.dialog) return editor;
    return Dialog(
      clipBehavior: Clip.antiAlias,
      child: SizedBox(width: 1100, height: 640, child: editor),
    );
  }

  Widget _ddlTab(String createSql) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Container(
            color: scheme.surface,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: SelectableText(
                createSql,
                style: const TextStyle(fontSize: 12, fontFamily: 'Menlo', height: 1.5),
              ),
            ),
          ),
        ),
        Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: scheme.outlineVariant))),
          alignment: Alignment.centerRight,
          child: OverlayPortal(
            controller: _ddlCopyToast,
            overlayChildBuilder: (_) => IgnorePointer(
              child: Center(
                child: Semantics(
                  liveRegion: true,
                  child: const Material(
                    color: Color(0xFF484848),
                    borderRadius: BorderRadius.all(Radius.circular(8)),
                    child: SizedBox(
                      width: 132,
                      height: 120,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.check, size: 44, color: Color(0xFFDDDDDD)),
                          SizedBox(height: 16),
                          Text(
                            '已添加到剪贴板',
                            style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            child: OutlinedButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: createSql));
                if (!mounted) return;
                _ddlCopyToastTimer?.cancel();
                _ddlCopyToast.show();
                _ddlCopyToastTimer = Timer(const Duration(milliseconds: 1500), _ddlCopyToast.hide);
              },
              icon: const Icon(Icons.copy, size: 14),
              label: const Text('复制'),
            ),
          ),
        ),
      ],
    );
  }

  /// 表格下面一条：放「添加…」按钮
  Widget _addBar(Widget button) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: button,
    );
  }

  // ---- 列 ----

  static const _columnWidths = [175.0, 180.0, 40.0, 200.0, 40.0, 170.0, 190.0, 180.0];

  Widget _columnsTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: StructureColumnSelection(
            rows: _columns,
            names: [for (final column in _columns) column.name.text],
            builder: (selectedRows, selectRow) => _Table(
              selectedRows: selectedRows,
              onRowSelected: selectRow,
              widths: _columnWidths,
              headers: const ['列名', '类型', '可空', '默认值', '自增', 'ON UPDATE', '排序规则', '注释'],
              rows: [for (var i = 0; i < _columns.length; i++) _columnRow(i)],
              headerHeight: 29,
              rowHeight: 29,
              onRowSecondaryTap: (row, position) => _showColumnMenu(row, position, selectedRows),
            ),
          ),
        ),
        _addBar(TextButton.icon(
          key: const ValueKey('add-column'),
          onPressed: () => _addColumn(),
          icon: const Icon(Icons.add, size: 14),
          label: const Text('添加列'),
        )),
      ],
    );
  }

  List<Widget> _columnRow(int i) {
    final column = _columns[i];
    final editable = column.locked == null;
    return [
      Row(
        children: [
          Expanded(child: _columnTextCell(column.name, i, 'name', hint: '双击输入列名', rebuildOnChange: true)),
          if (!editable)
            Tooltip(
              message: column.locked!,
              child: Icon(
                Icons.lock_outline,
                key: ValueKey('column-locked-$i'),
                size: 13,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
      _ColumnTypeCell(key: ObjectKey(column.type), controller: column.type, row: i, enabled: editable, onChanged: () => setState(() {})),
      _checkbox(
        column.nullable,
        editable ? (value) => setState(() => column.nullable = value) : null,
        key: ValueKey('column-nullable-$i'),
      ),
      _defaultCell(column, i, editable),
      _checkbox(
        column.autoIncrement,
        editable ? (value) => setState(() => column.autoIncrement = value) : null,
      ),
      // 空着就是没有 ON UPDATE。提示写成例子的话，一排空框看起来像每列都设了 CURRENT_TIMESTAMP
      _columnTextCell(column.onUpdate, i, 'on-update', enabled: editable, hint: '无'),
      _columnTextCell(column.collation, i, 'collation', enabled: editable, hint: '表默认'),
      _columnTextCell(column.comment, i, 'comment', enabled: editable),
    ];
  }

  Widget _defaultCell(_ColumnRow column, int i, bool editable) {
    final hasText = column.defaultKind == _DefaultKind.literal || column.defaultKind == _DefaultKind.expression;
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: hasText
              ? _columnTextCell(
                  column.defaultText,
                  i,
                  'default',
                  enabled: editable,
                  // 空串是值，不能显示成空白，否则和「无默认值」分不清
                  emptyDisplay: column.defaultKind == _DefaultKind.literal ? "''" : null,
                )
              : Text(
                  _defaultKindLabels[column.defaultKind]!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                    fontStyle: column.defaultKind == _DefaultKind.null_ ? FontStyle.italic : null,
                  ),
                ),
        ),
        MacPopupButton<_DefaultKind>(
          key: ValueKey('column-default-kind-$i'),
          value: column.defaultKind,
          iconOnly: true,
          onChanged: editable ? (value) => setState(() => column.defaultKind = value) : null,
          items: {for (final kind in _DefaultKind.values) kind: _defaultKindLabels[kind]!},
        ),
      ],
    );
  }

  Widget _columnTextCell(
    TextEditingController controller,
    int index,
    String field, {
    bool enabled = true,
    String? hint,
    String? emptyDisplay,
    bool rebuildOnChange = false,
  }) => _InlineTextCell(
    key: ObjectKey(controller),
    controller: controller,
    displayKey: ValueKey('column-$field-display-$index'),
    inputKey: ValueKey('column-$field-$index'),
    enabled: enabled,
    hint: hint,
    emptyDisplay: emptyDisplay,
    onChanged: rebuildOnChange ? (_) => setState(() {}) : null,
  );

  // ---- 索引 ----

  Widget _indexesTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(8),
            children: [for (var i = 0; i < _indexes.length; i++) _indexBlock(i)],
          ),
        ),
        _addBar(TextButton.icon(
          onPressed: () => setState(() {
            _indexes.add(_IndexRow(
              originalName: null,
              locked: null,
              name: '',
              comment: '',
              kind: IndexKind.normal,
              parts: [_PartRow(_columns.isEmpty ? null : _columns.first)],
            ));
          }),
          icon: const Icon(Icons.add, size: 14),
          label: const Text('添加索引'),
        )),
      ],
    );
  }

  Widget _indexBlock(int i) {
    final index = _indexes[i];
    final editable = index.locked == null;
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
      decoration: _groupBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 110,
                child: MacPopupButton<IndexKind>(
                  value: index.kind,
                  expand: true,
                  onChanged: editable ? (value) => setState(() => index.kind = value) : null,
                  items: {for (final kind in IndexKind.values) kind: _indexKindLabels[kind]!},
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 200,
                child: _field(index.name, enabled: index.kind != IndexKind.primary, hint: '索引名', key: ValueKey('index-name-$i')),
              ),
              const SizedBox(width: 8),
              SizedBox(width: 240, child: _field(index.comment, enabled: editable, hint: '注释')),
              if (!editable) ...[
                const SizedBox(width: 8),
                Tooltip(message: index.locked!, child: Icon(Icons.lock_outline, size: 16, color: scheme.onSurfaceVariant)),
              ],
              const Spacer(),
              _iconButton(Icons.delete_outline, '删除索引', () => setState(() => _indexes.removeAt(i)), key: ValueKey('index-delete-$i')),
            ],
          ),
          for (var p = 0; p < index.parts.length; p++) _partRow(index, p, editable),
          if (editable)
            Padding(
              padding: const EdgeInsets.only(left: 12, top: 2),
              child: TextButton.icon(
                onPressed: _columns.isEmpty ? null : () => setState(() => index.parts.add(_PartRow(_columns.first))),
                icon: const Icon(Icons.add, size: 14),
                label: const Text('添加列', style: TextStyle(fontSize: 12)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _partRow(_IndexRow index, int p, bool editable) {
    final part = index.parts[p];
    final column = part.column;
    return Padding(
      padding: const EdgeInsets.only(left: 20, top: 4),
      child: Row(
        children: [
          SizedBox(
            width: 200,
            child: column == null
                ? _label('<表达式>')
                : _columnPicker(column, editable ? (picked) => setState(() => part.column = picked) : null),
          ),
          const SizedBox(width: 8),
          SizedBox(width: 90, child: _field(part.prefix, enabled: editable, hint: '前缀长度')),
          const SizedBox(width: 8),
          _checkbox(part.descending, editable ? (value) => setState(() => part.descending = value) : null),
          const SizedBox(width: 4),
          _label('降序'),
          const SizedBox(width: 8),
          if (editable) ...[
            _iconButton(Icons.arrow_upward, '上移', () {
              if (p == 0) return;
              setState(() => index.parts.insert(p - 1, index.parts.removeAt(p)));
            }),
            _iconButton(Icons.close, '移除这一列', () => setState(() => index.parts.removeAt(p))),
          ],
        ],
      ),
    );
  }

  // ---- 外键 ----

  Widget _foreignKeysTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(8),
            children: [for (var i = 0; i < _foreignKeys.length; i++) _foreignKeyBlock(i)],
          ),
        ),
        _addBar(TextButton.icon(
          onPressed: _columns.isEmpty
              ? null
              : () => setState(() {
                    _foreignKeys.add(_ForeignKeyRow(
                      originalName: null,
                      name: '',
                      referencedSchema: widget.database,
                      referencedTable: '',
                      pairs: [_ForeignKeyPair(_columns.first, '')],
                      onUpdate: 'RESTRICT',
                      onDelete: 'RESTRICT',
                    ));
                  }),
          icon: const Icon(Icons.add, size: 14),
          label: const Text('添加外键'),
        )),
      ],
    );
  }

  Widget _foreignKeyBlock(int i) {
    final fk = _foreignKeys[i];
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
      decoration: _groupBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(width: 180, child: _field(fk.name, hint: '外键名', key: ValueKey('fk-name-$i'))),
              const SizedBox(width: 8),
              _label('引用'),
              const SizedBox(width: 4),
              SizedBox(width: 130, child: _field(fk.referencedSchema, hint: '库')),
              _label(' . '),
              SizedBox(width: 160, child: _field(fk.referencedTable, hint: '表', key: ValueKey('fk-table-$i'))),
              const SizedBox(width: 12),
              _label('ON DELETE'),
              const SizedBox(width: 4),
              _actionPicker(fk.onDelete, (value) => setState(() => fk.onDelete = value)),
              const SizedBox(width: 12),
              _label('ON UPDATE'),
              const SizedBox(width: 4),
              _actionPicker(fk.onUpdate, (value) => setState(() => fk.onUpdate = value)),
              const Spacer(),
              _iconButton(Icons.delete_outline, '删除外键', () => setState(() => _foreignKeys.removeAt(i)), key: ValueKey('fk-delete-$i')),
            ],
          ),
          for (var p = 0; p < fk.pairs.length; p++)
            Padding(
              padding: const EdgeInsets.only(left: 20, top: 4),
              child: Row(
                children: [
                  SizedBox(width: 200, child: _columnPicker(fk.pairs[p].column, (picked) => setState(() => fk.pairs[p].column = picked))),
                  _label('  →  '),
                  SizedBox(width: 200, child: _field(fk.pairs[p].referenced, hint: '引用的列', key: ValueKey('fk-ref-$i-$p'))),
                  _iconButton(Icons.close, '移除这一列', () => setState(() => fk.pairs.removeAt(p))),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(left: 12, top: 2),
            child: TextButton.icon(
              onPressed: _columns.isEmpty ? null : () => setState(() => fk.pairs.add(_ForeignKeyPair(_columns.first, ''))),
              icon: const Icon(Icons.add, size: 14),
              label: const Text('添加列', style: TextStyle(fontSize: 12)),
            ),
          ),
        ],
      ),
    );
  }

  // ---- CHECK ----

  Widget _checksTab() {
    final scheme = Theme.of(context).colorScheme;
    // 改表时 checks 是 null：服务器读不了 CHECK，加了 core 也会拒绝，这里直接说明
    final unsupported = !_creating && widget.structure!.checks == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (unsupported)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
            child: Text(
              '这个服务器读不到 CHECK 约束（要 MySQL 8.0.16+）。更早的版本会解析 CHECK 但不执行，所以这里不能加。',
              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Text(
            '已有的 CHECK 约束只能删除，要改就删掉再新加一条。表达式里不能有括号外的逗号、分号、注释。',
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
          ),
        ),
        Expanded(
          child: _Table(
            widths: const [40, 200, 520, 80],
            headers: const ['', '约束名', '表达式', '强制执行'],
            rows: [for (var i = 0; i < _checks.length; i++) _checkRow(i)],
          ),
        ),
        _addBar(TextButton.icon(
          key: const ValueKey('add-check'),
          onPressed: unsupported
              ? null
              : () => setState(() {
                    _checks.add(_CheckRow(const CheckDraft(name: '', expression: '', enforced: true)));
                  }),
          icon: const Icon(Icons.add, size: 14),
          label: const Text('添加 CHECK'),
        )),
      ],
    );
  }

  List<Widget> _checkRow(int i) {
    final check = _checks[i];
    final editable = check.originalName == null;
    return [
      _iconButton(Icons.delete_outline, '删除 CHECK', () {
        setState(() {
          _checks.removeAt(i);
          _removedChecks.add(check);
        });
      }, key: ValueKey('check-delete-$i')),
      _field(check.name, enabled: editable, hint: '留空自动起名', key: ValueKey('check-name-$i')),
      _field(check.expression, enabled: editable, hint: 'price >= 0', key: ValueKey('check-expression-$i')),
      _checkbox(
        check.enforced,
        editable ? (value) => setState(() => check.enforced = value) : null,
        key: ValueKey('check-enforced-$i'),
      ),
    ];
  }

  // ---- 表选项 ----

  Widget _optionsTab() {
    final scheme = Theme.of(context).colorScheme;
    final current = widget.structure?.autoIncrement;
    final autoIncrementHint = _creating ? '留空从 1 开始' : (current == null ? '留空不改' : '当前 $current，留空不改');
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      children: [
        _optionRow('引擎', _field(_engine, key: const ValueKey('option-engine'))),
        _optionRow('默认字符集', _field(_charset, hint: _creating ? '跟库的默认' : null, key: const ValueKey('option-charset'))),
        _optionRow('排序规则', _field(_collation, hint: _creating ? '字符集的默认' : null, key: const ValueKey('option-collation'))),
        if (!_creating)
          Padding(
            padding: const EdgeInsets.only(left: _optionLabelWidth + 8, top: 2, bottom: 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: 480,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _checkbox(
                      _convertCharset,
                      (value) => setState(() => _convertCharset = value),
                      key: const ValueKey('option-convert'),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '转换已有列（CONVERT TO CHARACTER SET）。不勾只改表的默认值，已有的列不动、之后新加的列才用它；'
                        '勾上会把所有字符串列的数据转换过去，重写整张表。',
                        style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        _optionRow('表注释', _field(_tableComment, key: const ValueKey('option-comment'))),
        _optionRow('AUTO_INCREMENT', _field(_autoIncrement, hint: autoIncrementHint, key: const ValueKey('option-auto-increment'))),
        _optionRow('ROW_FORMAT', _field(_rowFormat, hint: '引擎默认', key: const ValueKey('option-row-format'))),
      ],
    );
  }

  static const double _optionLabelWidth = 140;

  Widget _optionRow(String label, Widget field) {
    return FormRow(
      label: label,
      labelWidth: _optionLabelWidth,
      child: Align(alignment: Alignment.centerLeft, child: SizedBox(width: 360, child: field)),
    );
  }

  /// 索引、外键一条一个框：内容区上的浅灰分组框，像 NSBox
  BoxDecoration _groupBox() {
    final scheme = Theme.of(context).colorScheme;
    return BoxDecoration(
      color: scheme.surfaceContainerLow,
      border: Border.all(color: scheme.outlineVariant),
      borderRadius: BorderRadius.circular(6),
    );
  }

  Widget _actionPicker(String value, ValueChanged<String> onChanged) {
    return MacPopupButton<String>(
      value: value,
      onChanged: onChanged,
      items: {for (final action in _foreignKeyActions) action: action},
    );
  }

  /// 列的下拉框。选项是当前的列（显示当前名字），值是列对象
  Widget _columnPicker(_ColumnRow value, ValueChanged<_ColumnRow>? onChanged) {
    return MacPopupButton<_ColumnRow?>(
      value: _columns.contains(value) ? value : null,
      expand: true,
      onChanged: onChanged == null
          ? null
          : (picked) {
              if (picked != null) onChanged(picked);
            },
      placeholder: '（选一列）',
      items: {for (final column in _columns) column: column.name.text.isEmpty ? '（未命名）' : column.name.text},
    );
  }

  /// 表格里的输入框：细边框、紧凑，一行 24px
  Widget _field(TextEditingController controller, {bool enabled = true, String? hint, Key? key}) {
    final scheme = Theme.of(context).colorScheme;
    return TextField(
      key: key,
      controller: controller,
      enabled: enabled,
      // 列名改了，索引和外键下拉框里的名字要跟着刷新
      onChanged: (_) => setState(() {}),
      style: const TextStyle(fontSize: 12, fontFamily: 'Menlo'),
      decoration: InputDecoration(
        hintText: hint,
        contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        enabledBorder: OutlineInputBorder(
          borderRadius: const BorderRadius.all(Radius.circular(4)),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: const BorderRadius.all(Radius.circular(4)),
          borderSide: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        // 不能改的格子不填白底，一眼看出哪些是锁住的
        fillColor: enabled ? null : Colors.transparent,
      ),
    );
  }

  Widget _checkbox(bool value, ValueChanged<bool>? onChanged, {Key? key}) {
    return Center(
      child: SizedBox(
        width: 20,
        height: 20,
        child: Checkbox(
          key: key,
          value: value,
          onChanged: onChanged == null ? null : (checked) => onChanged(checked ?? false),
        ),
      ),
    );
  }

  Widget _label(String text) => Text(text, style: const TextStyle(fontSize: 12));

  Widget _iconButton(IconData icon, String tooltip, VoidCallback onPressed, {Key? key}) {
    return IconButton(
      key: key,
      tooltip: tooltip,
      iconSize: 14,
      constraints: const BoxConstraints.tightFor(width: 24, height: 24),
      style: IconButton.styleFrom(minimumSize: const Size(24, 24), padding: EdgeInsets.zero),
      onPressed: onPressed,
      icon: Icon(icon),
    );
  }
}

/// 固定列宽的表格，横竖都能滚
class _Table extends StatefulWidget {
  final List<double> widths;
  final List<String> headers;
  final List<List<Widget>> rows;
  final double headerHeight;
  final double? rowHeight;
  final Future<void> Function(int row, Offset position)? onRowSecondaryTap;
  final Set<int> selectedRows;
  final void Function(int index, {required bool secondary})? onRowSelected;

  const _Table({
    required this.widths,
    required this.headers,
    required this.rows,
    this.headerHeight = 22,
    this.rowHeight,
    this.onRowSecondaryTap,
    this.selectedRows = const {},
    this.onRowSelected,
  });

  @override
  State<_Table> createState() => _TableState();
}

class _TableState extends State<_Table> {
  final _hScroll = ScrollController();

  @override
  void dispose() {
    _hScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var totalWidth = 0.0;
    for (final width in widget.widths) {
      totalWidth += width;
    }
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) => Scrollbar(
        controller: _hScroll,
        thumbVisibility: true,
        interactive: true,
        scrollbarOrientation: ScrollbarOrientation.bottom,
        child: SingleChildScrollView(
          controller: _hScroll,
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            // 比对话框窄时撑满，表头和隔行底色一直画到右边
            width: totalWidth > constraints.maxWidth ? totalWidth : constraints.maxWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  height: widget.headerHeight,
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
                  ),
                  child: _cells([
                    for (final header in widget.headers)
                      Text(
                        header,
                        maxLines: 1,
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: scheme.onSurfaceVariant),
                      ),
                  ], divider: scheme.outlineVariant),
                ),
                Expanded(
                  child: ListView(
                    children: [
                      for (var i = 0; i < widget.rows.length; i++)
                        Listener(
                          behavior: HitTestBehavior.opaque,
                          onPointerDown: widget.onRowSelected == null
                              ? null
                              : (event) {
                                  if (event.buttons == kPrimaryButton || event.buttons == kSecondaryButton) {
                                    widget.onRowSelected!(i, secondary: event.buttons == kSecondaryButton);
                                  }
                                },
                          child: Semantics(
                            selected: widget.onRowSelected == null ? null : widget.selectedRows.contains(i),
                            child: GestureDetector(
                              key: widget.onRowSecondaryTap == null ? null : ValueKey('column-row-$i'),
                              behavior: HitTestBehavior.opaque,
                              onSecondaryTapUp: widget.onRowSecondaryTap == null
                                  ? null
                                  : (details) => widget.onRowSecondaryTap!(i, details.globalPosition),
                              child: Container(
                                height: widget.rowHeight,
                                color: widget.selectedRows.contains(i)
                                    ? scheme.primaryContainer
                                    : i.isOdd ? scheme.surfaceContainerLow : scheme.surface,
                                padding: widget.rowHeight == null ? const EdgeInsets.symmetric(vertical: 2) : null,
                                child: _cells(widget.rows[i]),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _cells(List<Widget> cells, {Color? divider}) {
    return Row(
      children: [
        for (var i = 0; i < cells.length; i++)
          Container(
            width: widget.widths[i],
            padding: EdgeInsets.symmetric(horizontal: widget.widths[i] <= 40 ? 4 : 10),
            alignment: Alignment.centerLeft,
            decoration: divider == null ? null : BoxDecoration(border: Border(right: BorderSide(color: divider))),
            child: cells[i],
          ),
      ],
    );
  }
}

/// DDL 预览：危险操作醒目标出，执行须知写清楚，确认后才执行 apply。执行成功返回 true，
/// 取消返回 false；执行失败保留预览。notifyResult 用弹窗报告执行结果。
Future<bool> showDdlPreview(
  BuildContext context, {
  required AlterPlan plan,
  required Future<void> Function() apply,
  String cancelLabel = '返回修改',
  bool notifyResult = false,
}) async {
  final applied = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _PreviewDialog(plan: plan, apply: apply, cancelLabel: cancelLabel, notifyResult: notifyResult),
  );
  return applied == true;
}

class _PreviewDialog extends StatefulWidget {
  final AlterPlan plan;
  final Future<void> Function() apply;
  final String cancelLabel;
  final bool notifyResult;

  const _PreviewDialog({required this.plan, required this.apply, required this.cancelLabel, required this.notifyResult});

  @override
  State<_PreviewDialog> createState() => _PreviewDialogState();
}

class _PreviewDialogState extends State<_PreviewDialog> {
  bool _running = false;
  String? _error;

  Future<void> _apply() async {
    setState(() {
      _running = true;
      _error = null;
    });
    try {
      await widget.apply();
    } catch (e) {
      if (mounted) {
        setState(() {
          _running = false;
          _error = widget.notifyResult ? null : '$e';
        });
        if (widget.notifyResult) await _showResult('执行失败', '$e', succeeded: false);
      }
      return;
    }
    if (!mounted) return;
    if (widget.notifyResult) await _showResult('执行成功', '表结构修改已执行成功。', succeeded: true);
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _showResult(String title, String message, {required bool succeeded}) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      constraints: const BoxConstraints(maxWidth: 600),
      title: Row(
        children: [
          Icon(
            succeeded ? Icons.check_circle_outline : Icons.error_outline,
            color: succeeded ? Colors.green.shade700 : Theme.of(context).colorScheme.error,
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(title)),
        ],
      ),
      content: SingleChildScrollView(child: SelectableText(message)),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('确定'))],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final plan = widget.plan;
    final error = _error;
    final dangerous = plan.dangers.isNotEmpty;
    return Dialog(
      child: SizedBox(
        width: 860,
        height: 560,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('确认要执行的 DDL', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              Expanded(
                child: ListView(
                  children: [
                    if (dangerous)
                      Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(5)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '以下操作可能丢数据或丢约束',
                              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: scheme.onErrorContainer),
                            ),
                            for (final danger in plan.dangers)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(Icons.warning_amber, size: 16, color: scheme.onErrorContainer),
                                    const SizedBox(width: 6),
                                    Expanded(child: Text(danger, style: TextStyle(fontSize: 12, color: scheme.onErrorContainer))),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    for (final note in plan.notes)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text('· $note', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                      ),
                    for (var i = 0; i < plan.statements.length; i++)
                      Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: scheme.surface,
                          border: Border.all(color: scheme.outlineVariant),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (plan.statements.length > 1)
                              Text('第 ${i + 1} 条', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                            SelectableText(
                              plan.statements[i],
                              style: const TextStyle(fontSize: 12, fontFamily: 'Menlo', height: 1.5),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: SelectableText('执行失败：$error', style: TextStyle(color: scheme.error, fontSize: 12)),
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    onPressed: _running ? null : () => Navigator.of(context).pop(false),
                    child: Text(widget.cancelLabel),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: dangerous ? FilledButton.styleFrom(backgroundColor: scheme.error, foregroundColor: scheme.onError) : null,
                    onPressed: _running ? null : _apply,
                    child: Text(_running ? '执行中…' : (dangerous ? '我已了解风险，执行' : '执行')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

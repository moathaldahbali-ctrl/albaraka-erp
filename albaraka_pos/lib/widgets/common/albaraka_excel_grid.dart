// lib/widgets/common/albaraka_excel_grid.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class AlBarakaColumn {
  final String key;
  final String title;
  final double width;
  final bool editable;
  final bool numeric;
  final bool f9;
  final TextAlign align;
  final String? hint;
  final String? Function(AlBarakaRow row, String value)? validator;
  final void Function(AlBarakaRow row, String value)? onChanged;
  final String Function(AlBarakaRow row)? display;

  const AlBarakaColumn({
    required this.key,
    required this.title,
    required this.width,
    this.editable = false,
    this.numeric = false,
    this.f9 = false,
    this.align = TextAlign.right,
    this.hint,
    this.validator,
    this.onChanged,
    this.display,
  });
}

class AlBarakaRow {
  final String id;
  final Map<String, dynamic> data;

  AlBarakaRow({
    String? id,
    Map<String, dynamic>? data,
  })  : id = id ?? _nextId(),
        data = data ?? <String, dynamic>{};

  static int _counter = 0;

  static String _nextId() {
    _counter++;
    return 'row_${DateTime.now().microsecondsSinceEpoch}_$_counter';
  }

  String text(String key) => data[key]?.toString() ?? '';
}

class AlBarakaExcelGrid extends StatefulWidget {
  final List<AlBarakaColumn> columns;
  final List<AlBarakaRow> rows;
  final Color headerColor;
  final int visibleRows;
  final double rowHeight;
  final double headerHeight;
  final double? height;
  final bool showRowNumbers;
  final bool autofocusFirstCell;
  final String emptyText;
  final ValueChanged<AlBarakaRow>? onRowSelected;
  final VoidCallback? onAddRow;
  final void Function(AlBarakaRow row, AlBarakaColumn column)? onCellF9;
  final void Function(AlBarakaRow row, AlBarakaColumn column, String value)?
      onCellChanged;

  const AlBarakaExcelGrid({
    super.key,
    required this.columns,
    required this.rows,
    required this.headerColor,
    this.visibleRows = 15,
    this.rowHeight = 32,
    this.headerHeight = 34,
    this.height,
    this.showRowNumbers = true,
    this.autofocusFirstCell = false,
    this.emptyText = 'لا توجد بيانات',
    this.onRowSelected,
    this.onAddRow,
    this.onCellF9,
    this.onCellChanged,
  });

  @override
  State<AlBarakaExcelGrid> createState() => _AlBarakaExcelGridState();
}

class _AlBarakaExcelGridState extends State<AlBarakaExcelGrid> {
  final Map<String, TextEditingController> _controllers = {};
  final Map<String, FocusNode> _focusNodes = {};
  final Map<String, String> _errors = {};
  final ScrollController _verticalController = ScrollController();
  final ScrollController _horizontalController = ScrollController();

  int _activeRow = -1;
  int _activeCol = -1;
  int _selectedRow = -1;
  bool _pendingAutoRow = false;

  double get _rowNumberWidth => widget.showRowNumbers ? 44 : 0;

  double get _totalWidth {
    final columnsWidth =
        widget.columns.fold<double>(0, (sum, c) => sum + c.width);
    return _rowNumberWidth + columnsWidth;
  }

  @override
  void initState() {
    super.initState();
    _selectInitialCell();
    if (widget.autofocusFirstCell) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _focusActiveCell();
      });
    }
  }

  @override
  void didUpdateWidget(covariant AlBarakaExcelGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncControllers();

    if (widget.rows.length > oldWidget.rows.length && _pendingAutoRow) {
      _pendingAutoRow = false;
      final newRow = widget.rows.length - 1;
      final col = _firstEditableColumn();
      if (newRow >= 0 && col >= 0) {
        _activateCell(newRow, col);
      }
    }
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    for (final f in _focusNodes.values) {
      f.dispose();
    }
    _verticalController.dispose();
    _horizontalController.dispose();
    super.dispose();
  }

  void _selectInitialCell() {
    if (widget.rows.isEmpty) return;
    final col = _firstEditableColumn();
    _activeRow = 0;
    _activeCol = col >= 0 ? col : 0;
    _selectedRow = 0;
  }

  int _firstEditableColumn() {
    for (int i = 0; i < widget.columns.length; i++) {
      if (widget.columns[i].editable) return i;
    }
    return widget.columns.isEmpty ? -1 : 0;
  }

  String _cellKey(AlBarakaRow row, AlBarakaColumn col) => '${row.id}|${col.key}';

  TextEditingController _controllerFor(AlBarakaRow row, AlBarakaColumn col) {
    final key = _cellKey(row, col);
    return _controllers.putIfAbsent(
      key,
      () => TextEditingController(text: row.text(col.key)),
    );
  }

  FocusNode _focusFor(AlBarakaRow row, AlBarakaColumn col) {
    final key = _cellKey(row, col);
    return _focusNodes.putIfAbsent(
      key,
      () => FocusNode(
        debugLabel: key,
        onKeyEvent: (node, event) => _onCellKeyEvent(row, col, event),
      ),
    );
  }

  void _syncControllers() {
    final validKeys = <String>{};
    for (final row in widget.rows) {
      for (final col in widget.columns) {
        if (!col.editable) continue;
        final key = _cellKey(row, col);
        validKeys.add(key);
        final controller = _controllers.putIfAbsent(
          key,
          () => TextEditingController(text: row.text(col.key)),
        );
        final focus = _focusNodes[key];
        if (focus == null || !focus.hasFocus) {
          final next = row.text(col.key);
          if (controller.text != next) {
            controller.text = next;
          }
        }
      }
    }

    final removed = _controllers.keys.where((k) => !validKeys.contains(k)).toList();
    for (final key in removed) {
      _controllers.remove(key)?.dispose();
      _focusNodes.remove(key)?.dispose();
    }
  }

  KeyEventResult _onCellKeyEvent(
    AlBarakaRow row,
    AlBarakaColumn col,
    KeyEvent event,
  ) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    final key = event.logicalKey;
    final shift = HardwareKeyboard.instance.isShiftPressed;

    if (key == LogicalKeyboardKey.f9 && col.f9) {
      widget.onCellF9?.call(row, col);
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _moveDown(row, col, autoAdd: true);
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.tab) {
      if (shift) {
        _movePrevious(row, col);
      } else {
        _moveNext(row, col, autoAdd: true);
      }
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowDown) {
      _moveDown(row, col, autoAdd: true);
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowUp) {
      _moveUp(row, col);
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowRight) {
      _moveNext(row, col, autoAdd: false);
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowLeft) {
      _movePrevious(row, col);
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  int _rowIndexById(String id) {
    for (int i = 0; i < widget.rows.length; i++) {
      if (widget.rows[i].id == id) return i;
    }
    return -1;
  }

  int _colIndexByKey(String key) {
    for (int i = 0; i < widget.columns.length; i++) {
      if (widget.columns[i].key == key) return i;
    }
    return -1;
  }

  void _moveDown(AlBarakaRow row, AlBarakaColumn col, {required bool autoAdd}) {
    final r = _rowIndexById(row.id);
    final c = _colIndexByKey(col.key);
    if (r < 0 || c < 0) return;

    if (r + 1 < widget.rows.length) {
      _activateCell(r + 1, c);
      return;
    }

    if (autoAdd && widget.onAddRow != null) {
      _pendingAutoRow = true;
      widget.onAddRow!.call();
    }
  }

  void _moveUp(AlBarakaRow row, AlBarakaColumn col) {
    final r = _rowIndexById(row.id);
    final c = _colIndexByKey(col.key);
    if (r <= 0 || c < 0) return;
    _activateCell(r - 1, c);
  }

  void _moveNext(AlBarakaRow row, AlBarakaColumn col, {required bool autoAdd}) {
    final r = _rowIndexById(row.id);
    final c = _colIndexByKey(col.key);
    if (r < 0 || c < 0) return;

    for (int i = c + 1; i < widget.columns.length; i++) {
      if (widget.columns[i].editable) {
        _activateCell(r, i);
        return;
      }
    }

    if (r + 1 < widget.rows.length) {
      final first = _firstEditableColumn();
      if (first >= 0) _activateCell(r + 1, first);
      return;
    }

    if (autoAdd && widget.onAddRow != null) {
      _pendingAutoRow = true;
      widget.onAddRow!.call();
    }
  }

  void _movePrevious(AlBarakaRow row, AlBarakaColumn col) {
    final r = _rowIndexById(row.id);
    final c = _colIndexByKey(col.key);
    if (r < 0 || c < 0) return;

    for (int i = c - 1; i >= 0; i--) {
      if (widget.columns[i].editable) {
        _activateCell(r, i);
        return;
      }
    }

    if (r - 1 >= 0) {
      for (int i = widget.columns.length - 1; i >= 0; i--) {
        if (widget.columns[i].editable) {
          _activateCell(r - 1, i);
          return;
        }
      }
    }
  }

  void _activateCell(int rowIndex, int colIndex) {
    if (rowIndex < 0 || rowIndex >= widget.rows.length) return;
    if (colIndex < 0 || colIndex >= widget.columns.length) return;

    setState(() {
      _activeRow = rowIndex;
      _activeCol = colIndex;
      _selectedRow = rowIndex;
    });

    widget.onRowSelected?.call(widget.rows[rowIndex]);
    _focusActiveCell();
  }

  void _focusActiveCell() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_activeRow < 0 || _activeRow >= widget.rows.length) return;
      if (_activeCol < 0 || _activeCol >= widget.columns.length) return;

      final row = widget.rows[_activeRow];
      final col = widget.columns[_activeCol];
      if (!col.editable) return;

      final focus = _focusFor(row, col);
      if (focus.context != null) {
        focus.requestFocus();
      }
    });
  }

  void _onTextChanged(AlBarakaRow row, AlBarakaColumn col, String value) {
    row.data[col.key] = value;

    final error = col.validator?.call(row, value);
    final key = _cellKey(row, col);

    setState(() {
      if (error == null || error.isEmpty) {
        _errors.remove(key);
      } else {
        _errors[key] = error;
      }
    });

    col.onChanged?.call(row, value);
    widget.onCellChanged?.call(row, col, value);
  }

  Color _headerTextColor(Color background) {
    return ThemeData.estimateBrightnessForColor(background) == Brightness.dark
        ? Colors.white
        : Colors.black87;
  }

  Color _editableCellColor(BuildContext context) {
    final theme = Theme.of(context);
    if (theme.brightness == Brightness.dark) {
      return Color.alphaBlend(
        theme.colorScheme.primary.withAlpha(22),
        theme.colorScheme.surface,
      );
    }
    return Colors.white;
  }

  Color _readOnlyCellColor(BuildContext context) {
    final theme = Theme.of(context);
    if (theme.brightness == Brightness.dark) {
      return Color.alphaBlend(
        theme.colorScheme.tertiary.withAlpha(30),
        theme.colorScheme.surface,
      );
    }
    return const Color(0xFFFFFFCC);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final borderColor = theme.dividerColor;
    final headerTextColor = _headerTextColor(widget.headerColor);
    final height =
        widget.height ?? (widget.headerHeight + widget.rowHeight * widget.visibleRows);

    _syncControllers();

    return SizedBox(
      height: height,
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: borderColor, width: 0.8),
          color: theme.colorScheme.surface,
        ),
        child: Scrollbar(
          controller: _verticalController,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: _verticalController,
            child: SingleChildScrollView(
              controller: _horizontalController,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: _totalWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildHeader(context, headerTextColor, borderColor),
                    if (widget.rows.isEmpty)
                      SizedBox(
                        height: widget.rowHeight * widget.visibleRows,
                        child: Center(
                          child: Text(
                            widget.emptyText,
                            style: TextStyle(color: theme.hintColor),
                          ),
                        ),
                      )
                    else
                      ...List<Widget>.generate(
                        widget.rows.length,
                        (index) => _buildRow(context, index, borderColor),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    Color textColor,
    Color borderColor,
  ) {
    return Container(
      height: widget.headerHeight,
      color: widget.headerColor,
      child: Row(
        children: [
          if (widget.showRowNumbers)
            Container(
              width: _rowNumberWidth,
              height: widget.headerHeight,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(color: borderColor, width: 0.5),
                  bottom: BorderSide(color: borderColor, width: 0.5),
                ),
              ),
              child: Text(
                '#',
                style: TextStyle(
                  color: textColor,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ),
          ...widget.columns.map(
            (col) => Container(
              width: col.width,
              height: widget.headerHeight,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(color: borderColor, width: 0.5),
                  bottom: BorderSide(color: borderColor, width: 0.5),
                ),
              ),
              child: Text(
                col.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: textColor,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRow(BuildContext context, int rowIndex, Color borderColor) {
    final row = widget.rows[rowIndex];
    final selected = _selectedRow == rowIndex;
    final theme = Theme.of(context);

    return Container(
      height: widget.rowHeight,
      color: selected
          ? theme.colorScheme.primary.withAlpha(20)
          : Colors.transparent,
      child: Row(
        children: [
          if (widget.showRowNumbers)
            GestureDetector(
              onTap: () {
                setState(() => _selectedRow = rowIndex);
                widget.onRowSelected?.call(row);
              },
              child: Container(
                width: _rowNumberWidth,
                height: widget.rowHeight,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border(
                    left: BorderSide(color: borderColor, width: 0.5),
                    bottom: BorderSide(color: borderColor, width: 0.5),
                  ),
                  color: selected
                      ? theme.colorScheme.primary.withAlpha(35)
                      : null,
                ),
                child: Text(
                  '${rowIndex + 1}',
                  style: TextStyle(
                    fontSize: 11,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
            ),
          ...List<Widget>.generate(
            widget.columns.length,
            (colIndex) => _buildCell(context, row, rowIndex, colIndex, borderColor),
          ),
        ],
      ),
    );
  }

  Widget _buildCell(
    BuildContext context,
    AlBarakaRow row,
    int rowIndex,
    int colIndex,
    Color borderColor,
  ) {
    final col = widget.columns[colIndex];
    final theme = Theme.of(context);
    final isActive = _activeRow == rowIndex && _activeCol == colIndex;
    final key = _cellKey(row, col);
    final error = _errors[key];
    final editable = col.editable;

    final background =
        editable ? _editableCellColor(context) : _readOnlyCellColor(context);

    Widget content;

    if (editable) {
      final controller = _controllerFor(row, col);
      final focus = _focusFor(row, col);

      content = TextField(
        controller: controller,
        focusNode: focus,
        textAlign: col.align,
        keyboardType: col.numeric
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
        inputFormatters: col.numeric
            ? <TextInputFormatter>[
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
              ]
            : null,
        style: TextStyle(
          fontSize: 13,
          color: theme.colorScheme.onSurface,
        ),
        decoration: InputDecoration(
          border: InputBorder.none,
          isDense: true,
          hintText: col.hint,
          hintStyle: TextStyle(
            fontSize: 12,
            color: theme.hintColor,
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 6,
            vertical: 8,
          ),
        ),
        onTap: () => _activateCell(rowIndex, colIndex),
        onChanged: (value) => _onTextChanged(row, col, value),
      );

      content = GestureDetector(
        onDoubleTap: col.f9
            ? () => widget.onCellF9?.call(row, col)
            : null,
        child: content,
      );
    } else {
      final display = col.display?.call(row) ?? row.text(col.key);
      content = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _activateCell(rowIndex, colIndex),
        onDoubleTap: col.f9
            ? () => widget.onCellF9?.call(row, col)
            : null,
        child: Align(
          alignment: col.align == TextAlign.center
              ? Alignment.center
              : col.align == TextAlign.left
                  ? Alignment.centerLeft
                  : Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              display,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: col.align,
              style: TextStyle(
                fontSize: 13,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
        ),
      );
    }

    final cell = Container(
      width: col.width,
      height: widget.rowHeight,
      decoration: BoxDecoration(
        color: background,
        border: Border(
          left: BorderSide(color: borderColor, width: 0.5),
          bottom: BorderSide(color: borderColor, width: 0.5),
        ),
      ),
      foregroundDecoration: isActive
          ? BoxDecoration(
              border: Border.all(
                color: theme.colorScheme.primary,
                width: 2,
              ),
            )
          : error != null
              ? BoxDecoration(
                  border: Border.all(
                    color: theme.colorScheme.error,
                    width: 1.5,
                  ),
                )
              : null,
      child: content,
    );

    if (error == null) return cell;

    return Tooltip(
      message: error,
      child: cell,
    );
  }
}
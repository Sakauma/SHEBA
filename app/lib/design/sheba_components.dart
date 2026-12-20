// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'sheba_formatters.dart';
import 'sheba_theme.dart';

/// Standard bordered desktop surface panel backed by [Material] so ink ripples
/// and focus visuals render reliably.
final class ShebaSurfacePanel extends StatelessWidget {
  const ShebaSurfacePanel({
    super.key,
    required this.child,
    this.padding,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(ShebaSpacing.panelRadius),
        boxShadow: colors.panelShadow.a > 0
            ? [
                BoxShadow(
                  color: colors.panelShadow,
                  blurRadius: 3,
                  offset: const Offset(0, 1),
                ),
              ]
            : const [],
      ),
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ShebaSpacing.panelRadius),
          side: BorderSide(color: colors.edge),
        ),
        clipBehavior: Clip.antiAlias,
        child: padding == null ? child : Padding(padding: padding!, child: child),
      ),
    );
  }
}

/// Standardized solver/workspace status vocabulary (`04-UI-SPEC.md §3.3`).
enum ShebaStatusTone {
  computing,
  currentBest,
  provenOptimal,
  conflict,
  waitingData,
}

final class ShebaStatusBadge extends StatelessWidget {
  const ShebaStatusBadge({
    super.key,
    required this.tone,
  });

  final ShebaStatusTone tone;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final (label, icon, fg, bg) = switch (tone) {
      ShebaStatusTone.computing => (
          '计算中',
          Icons.sync,
          colors.accentText,
          colors.softAccent,
        ),
      ShebaStatusTone.currentBest => (
          '当前最佳',
          Icons.check_circle_outline,
          colors.accentText,
          colors.softAccent,
        ),
      ShebaStatusTone.provenOptimal => (
          '已证明最优',
          Icons.verified_outlined,
          colors.success,
          colors.softAccent,
        ),
      ShebaStatusTone.conflict => (
          '条件冲突',
          Icons.warning_amber_rounded,
          colors.warning,
          colors.field,
        ),
      ShebaStatusTone.waitingData => (
          '等待数据',
          Icons.hourglass_empty_rounded,
          colors.dim,
          colors.field,
        ),
    };

    return Semantics(
      label: '状态：$label',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: fg.withValues(alpha: 0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: fg),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Diamond swatch paired with resource label and optional tabular value.
final class ShebaResourceSwatch extends StatelessWidget {
  const ShebaResourceSwatch({
    super.key,
    required this.color,
    this.size = 9,
  });

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: math.pi / 4,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

/// Concise, actionable banner for conflicts, missing data, save errors, or
/// undo prompts — with optional on-demand desensitized diagnostic expansion.
final class ShebaActionBanner extends StatefulWidget {
  const ShebaActionBanner({
    super.key,
    required this.summary,
    this.detail,
    this.icon = Icons.info_outline,
    this.accentColor,
    this.primaryLabel,
    this.onPrimaryPressed,
    this.secondaryLabel,
    this.onSecondaryPressed,
    this.diagnosticDetail,
  });

  final String summary;
  final String? detail;
  final IconData icon;
  final Color? accentColor;
  final String? primaryLabel;
  final VoidCallback? onPrimaryPressed;
  final String? secondaryLabel;
  final VoidCallback? onSecondaryPressed;
  final String? diagnosticDetail;

  @override
  State<ShebaActionBanner> createState() => _ShebaActionBannerState();
}

final class _ShebaActionBannerState extends State<ShebaActionBanner> {
  bool _showDiagnostic = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final tone = widget.accentColor ?? colors.accentText;

    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: tone.withValues(alpha: 0.45)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(widget.icon, size: 18, color: tone),
                Text(
                  widget.summary,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: colors.ink,
                  ),
                ),
                if (widget.primaryLabel != null &&
                    widget.onPrimaryPressed != null)
                  FilledButton(
                    onPressed: widget.onPrimaryPressed,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(64, 32),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                    ),
                    child: Text(widget.primaryLabel!),
                  ),
                if (widget.secondaryLabel != null &&
                    widget.onSecondaryPressed != null)
                  OutlinedButton(
                    onPressed: widget.onSecondaryPressed,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(64, 32),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                    ),
                    child: Text(widget.secondaryLabel!),
                  ),
                if (widget.diagnosticDetail != null &&
                    widget.diagnosticDetail!.trim().isNotEmpty)
                  TextButton(
                    onPressed: () =>
                        setState(() => _showDiagnostic = !_showDiagnostic),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: Text(_showDiagnostic ? '收起诊断' : '诊断详情'),
                  ),
              ],
            ),
            if (widget.detail != null && widget.detail!.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                widget.detail!,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (_showDiagnostic && widget.diagnosticDetail != null) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: colors.field,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        widget.diagnosticDetail!,
                        style: TextStyle(fontSize: 12, color: colors.dim),
                      ),
                    ),
                    IconButton(
                      tooltip: '复制脱敏诊断',
                      onPressed: () {
                        Clipboard.setData(
                          ClipboardData(text: widget.diagnosticDetail!),
                        );
                      },
                      icon: const Icon(Icons.copy_outlined, size: 16),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Desktop segmented switcher (e.g. chart metric selector).
final class ShebaSegmentedControl<T> extends StatelessWidget {
  const ShebaSegmentedControl({
    super.key,
    required this.segments,
    required this.selected,
    required this.onSelected,
    this.semanticsLabel,
  });

  final List<(T value, String label)> segments;
  final T selected;
  final ValueChanged<T> onSelected;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return Semantics(
      container: true,
      label: semanticsLabel,
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: colors.field,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Wrap(
          spacing: 2,
          runSpacing: 2,
          children: [
            for (final (value, label) in segments)
              _SegmentButton(
                label: label,
                selected: value == selected,
                onPressed: () => onSelected(value),
              ),
          ],
        ),
      ),
    );
  }
}

final class _SegmentButton extends StatelessWidget {
  const _SegmentButton({
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: TextButton(
        onPressed: onPressed,
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(48, 30)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          ),
          backgroundColor: WidgetStatePropertyAll(
            selected ? colors.surface : Colors.transparent,
          ),
          foregroundColor: WidgetStatePropertyAll(
            selected ? colors.ink : colors.dim,
          ),
          shape: WidgetStateProperty.resolveWith((states) {
            final focused = states.contains(WidgetState.focused);
            return RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(7),
              side: focused
                  ? BorderSide(color: colors.focusRing, width: 2)
                  : BorderSide.none,
            );
          }),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

/// Numeric stepper that permits temporary empty input while typing and
/// validates on submission (`04-UI-SPEC.md §3.2`).
final class ShebaNumericStepper extends StatefulWidget {
  const ShebaNumericStepper({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.step,
    required this.unitLabel,
    required this.onChanged,
    this.semanticsLabel,
  });

  final int value;
  final int min;
  final int max;
  final int step;
  final String unitLabel;
  final ValueChanged<int> onChanged;
  final String? semanticsLabel;

  @override
  State<ShebaNumericStepper> createState() => _ShebaNumericStepperState();
}

final class _ShebaNumericStepperState extends State<ShebaNumericStepper> {
  late final TextEditingController _textController;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController(text: widget.value.toString());
    _focusNode = FocusNode()..addListener(_handleFocusChange);
  }

  @override
  void didUpdateWidget(ShebaNumericStepper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && !_focusNode.hasFocus) {
      _textController.text = widget.value.toString();
    }
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_handleFocusChange)
      ..dispose();
    _textController.dispose();
    super.dispose();
  }

  void _handleFocusChange() {
    if (_focusNode.hasFocus) {
      _textController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _textController.text.length,
      );
    } else {
      _commitText();
    }
  }

  void _commitText() {
    final parsed = int.tryParse(_textController.text.trim());
    if (parsed == null) {
      _textController.text = widget.value.toString();
      return;
    }
    final clamped = parsed.clamp(widget.min, widget.max);
    _textController.text = clamped.toString();
    if (clamped != widget.value) {
      widget.onChanged(clamped);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final canDecrement = widget.value > widget.min;
    final canIncrement = widget.value < widget.max;

    return Row(
      children: [
        Expanded(
          child: Row(
            children: [
              SizedBox(
                width: 84,
                child: TextField(
                  key: const Key('budget_numeric_field'),
                  controller: _textController,
                  focusNode: _focusNode,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.right,
                  style: ShebaTypography.numeric(colors, fontSize: 18),
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(6),
                  ],
                  decoration: InputDecoration(
                    labelText: widget.semanticsLabel,
                    floatingLabelBehavior: FloatingLabelBehavior.never,
                  ),
                  onSubmitted: (_) => _commitText(),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                widget.unitLabel,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton(
          key: const Key('budget_decrement_button'),
          onPressed: canDecrement
              ? () => widget.onChanged(
                    (widget.value - widget.step).clamp(widget.min, widget.max),
                  )
              : null,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(34, 34),
            padding: EdgeInsets.zero,
          ),
          child: Tooltip(
            message: '减 ${widget.step} ${widget.unitLabel}',
            child: const Icon(Icons.remove, size: 16),
          ),
        ),
        const SizedBox(width: 4),
        OutlinedButton(
          key: const Key('budget_increment_button'),
          onPressed: canIncrement
              ? () => widget.onChanged(
                    (widget.value + widget.step).clamp(widget.min, widget.max),
                  )
              : null,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(34, 34),
            padding: EdgeInsets.zero,
          ),
          child: Tooltip(
            message: '加 ${widget.step} ${widget.unitLabel}',
            child: const Icon(Icons.add, size: 16),
          ),
        ),
      ],
    );
  }
}

/// Column definition for [ShebaDataTable].
final class ShebaTableColumn {
  const ShebaTableColumn({
    required this.label,
    required this.width,
    this.numeric = false,
  });

  final String label;
  final double width;
  final bool numeric;
}

/// Horizontally scrollable desktop data sheet with pinned first column,
/// frozen header row, and right-aligned tabular numeric alignment.
final class ShebaDataTable extends StatelessWidget {
  const ShebaDataTable({
    super.key,
    required this.columns,
    required this.rows,
    this.emptyState,
    this.semanticsLabel,
  }) : assert(columns.length >= 1);

  final List<ShebaTableColumn> columns;
  final List<List<Widget>> rows;
  final Widget? emptyState;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    if (rows.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        child: Center(
          child: emptyState ??
              Text(
                '暂无数据',
                style: Theme.of(context).textTheme.bodySmall,
              ),
        ),
      );
    }

    final firstCol = columns.first;
    final restCols = columns.sublist(1);
    final restWidth = restCols.fold<double>(0, (sum, c) => sum + c.width);

    return Semantics(
      container: true,
      label: semanticsLabel,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final available = constraints.maxWidth;
          final pinnedWidth = math.min(firstCol.width, available * 0.45);
          final needHorizontalScroll =
              pinnedWidth + restWidth > available + 0.5;

          if (!needHorizontalScroll) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildFullHeader(context, colors),
                for (var r = 0; r < rows.length; r++)
                  _buildFullRow(context, colors, rows[r], r == rows.length - 1),
              ],
            );
          }

          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: pinnedWidth,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _HeaderCell(
                      label: firstCol.label,
                      numeric: firstCol.numeric,
                      colors: colors,
                      leftPadding: 18,
                      rightDivider: true,
                    ),
                    for (var r = 0; r < rows.length; r++)
                      _BodyCell(
                        numeric: firstCol.numeric,
                        colors: colors,
                        leftPadding: 18,
                        isLastRow: r == rows.length - 1,
                        rightDivider: true,
                        child: rows[r][0],
                      ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: restWidth,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            for (var c = 0; c < restCols.length; c++)
                              SizedBox(
                                width: restCols[c].width,
                                child: _HeaderCell(
                                  label: restCols[c].label,
                                  numeric: restCols[c].numeric,
                                  colors: colors,
                                  rightPadding:
                                      c == restCols.length - 1 ? 18 : 12,
                                ),
                              ),
                          ],
                        ),
                        for (var r = 0; r < rows.length; r++)
                          Row(
                            children: [
                              for (var c = 0; c < restCols.length; c++)
                                SizedBox(
                                  width: restCols[c].width,
                                  child: _BodyCell(
                                    numeric: restCols[c].numeric,
                                    colors: colors,
                                    rightPadding:
                                        c == restCols.length - 1 ? 18 : 12,
                                    isLastRow: r == rows.length - 1,
                                    child: rows[r][c + 1],
                                  ),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildFullHeader(BuildContext context, ShebaColors colors) {
    return Container(
      decoration: BoxDecoration(
        color: colors.canvas,
        border: Border(
          top: BorderSide(color: colors.edge),
          bottom: BorderSide(color: colors.edge),
        ),
      ),
      child: Row(
        children: [
          for (var c = 0; c < columns.length; c++)
            Expanded(
              flex: columns[c].width.round(),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  c == 0 ? 20 : 12,
                  9,
                  c == columns.length - 1 ? 20 : 12,
                  9,
                ),
                child: Text(
                  columns[c].label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign:
                      columns[c].numeric ? TextAlign.right : TextAlign.left,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: colors.dim,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFullRow(
    BuildContext context,
    ShebaColors colors,
    List<Widget> cells,
    bool isLastRow,
  ) {
    return Container(
      decoration: BoxDecoration(
        border: isLastRow
            ? null
            : Border(bottom: BorderSide(color: colors.edge)),
      ),
      child: Row(
        children: [
          for (var c = 0; c < columns.length; c++)
            Expanded(
              flex: columns[c].width.round(),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  c == 0 ? 20 : 12,
                  12,
                  c == columns.length - 1 ? 20 : 12,
                  12,
                ),
                child: Align(
                  alignment: columns[c].numeric
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: cells[c],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

final class _HeaderCell extends StatelessWidget {
  const _HeaderCell({
    required this.label,
    required this.numeric,
    required this.colors,
    this.leftPadding = 12,
    this.rightPadding = 12,
    this.rightDivider = false,
  });

  final String label;
  final bool numeric;
  final ShebaColors colors;
  final double leftPadding;
  final double rightPadding;
  final bool rightDivider;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 38,
      alignment: numeric ? Alignment.centerRight : Alignment.centerLeft,
      padding: EdgeInsets.only(left: leftPadding, right: rightPadding),
      decoration: BoxDecoration(
        color: colors.canvas,
        border: Border(
          top: BorderSide(color: colors.edge),
          bottom: BorderSide(color: colors.edge),
          right: rightDivider
              ? BorderSide(color: colors.edge)
              : BorderSide.none,
        ),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: colors.dim,
        ),
      ),
    );
  }
}

final class _BodyCell extends StatelessWidget {
  const _BodyCell({
    required this.numeric,
    required this.colors,
    required this.child,
    required this.isLastRow,
    this.leftPadding = 12,
    this.rightPadding = 12,
    this.rightDivider = false,
  });

  final bool numeric;
  final ShebaColors colors;
  final Widget child;
  final bool isLastRow;
  final double leftPadding;
  final double rightPadding;
  final bool rightDivider;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 48,
      alignment: numeric ? Alignment.centerRight : Alignment.centerLeft,
      padding: EdgeInsets.only(left: leftPadding, right: rightPadding),
      decoration: BoxDecoration(
        border: Border(
          bottom: isLastRow ? BorderSide.none : BorderSide(color: colors.edge),
          right: rightDivider
              ? BorderSide(color: colors.edge)
              : BorderSide.none,
        ),
      ),
      child: child,
    );
  }
}

/// Data point passed to [ShebaMarginalChart] — strictly solved discrete points.
final class ShebaChartDatum {
  const ShebaChartDatum({
    required this.budgetUnits,
    required this.yValue,
  });

  final int budgetUnits;
  final double yValue;
}

/// Single-axis marginal-return chart (`CustomPainter` + `Semantics`).
///
/// Snaps pointer drag and Left/Right arrow keys strictly to solved discrete
/// points; renders an honest empty state when no solved points exist.
final class ShebaMarginalChart extends StatelessWidget {
  const ShebaMarginalChart({
    super.key,
    required this.points,
    required this.selectedBudgetUnits,
    required this.yMax,
    required this.formatYAxis,
    required this.semanticsSummary,
    required this.xAxisCaption,
    required this.deltaCaption,
    required this.onSelectBudget,
    this.emptyLabel = '当前没有可绘制的已求解预算点',
  });

  final List<ShebaChartDatum> points;
  final int selectedBudgetUnits;
  final double yMax;
  final String Function(double y) formatYAxis;
  final String semanticsSummary;
  final String xAxisCaption;
  final String deltaCaption;
  final ValueChanged<int> onSelectBudget;
  final String emptyLabel;

  int _nearestIndex(int budget) {
    var best = 0;
    var bestDist = (points[0].budgetUnits - budget).abs();
    for (var i = 1; i < points.length; i++) {
      final dist = (points[i].budgetUnits - budget).abs();
      if (dist < bestDist) {
        best = i;
        bestDist = dist;
      }
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    if (points.isEmpty) {
      return Container(
        height: 180,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: colors.canvas,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colors.edge),
        ),
        child: Text(emptyLabel, style: Theme.of(context).textTheme.bodySmall),
      );
    }

    final selectedIndex = _nearestIndex(selectedBudgetUnits);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          label: semanticsSummary,
          slider: true,
          child: Focus(
            onKeyEvent: (_, event) {
              if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                return KeyEventResult.ignored;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowLeft &&
                  selectedIndex > 0) {
                onSelectBudget(points[selectedIndex - 1].budgetUnits);
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowRight &&
                  selectedIndex < points.length - 1) {
                onSelectBudget(points[selectedIndex + 1].budgetUnits);
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = math.max(220.0, constraints.maxWidth);
                const height = 210.0;
                const leftPad = 48.0;
                const rightPad = 14.0;
                final plotW = math.max(1.0, width - leftPad - rightPad);

                void pickAtLocalX(double localX) {
                  final ratio = ((localX - leftPad) / plotW).clamp(0.0, 1.0);
                  final idx =
                      (ratio * (points.length - 1)).round().clamp(
                            0,
                            points.length - 1,
                          );
                  onSelectBudget(points[idx].budgetUnits);
                }

                return MouseRegion(
                  cursor: SystemMouseCursors.precise,
                  child: GestureDetector(
                    key: const Key('marginal_chart_canvas'),
                    onTapDown: (d) => pickAtLocalX(d.localPosition.dx),
                    onHorizontalDragUpdate: (d) =>
                        pickAtLocalX(d.localPosition.dx),
                    child: SizedBox(
                      width: width,
                      height: height,
                      child: CustomPaint(
                        painter: _MarginalChartPainter(
                          points: points,
                          selectedIndex: selectedIndex,
                          yMax: yMax <= 0 ? 1.0 : yMax,
                          formatYAxis: formatYAxis,
                          colors: colors,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          runSpacing: 4,
          children: [
            Text(xAxisCaption, style: Theme.of(context).textTheme.bodySmall),
            Text(deltaCaption, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ],
    );
  }
}

final class _MarginalChartPainter extends CustomPainter {
  const _MarginalChartPainter({
    required this.points,
    required this.selectedIndex,
    required this.yMax,
    required this.formatYAxis,
    required this.colors,
  });

  final List<ShebaChartDatum> points;
  final int selectedIndex;
  final double yMax;
  final String Function(double y) formatYAxis;
  final ShebaColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 48.0;
    const right = 14.0;
    const top = 14.0;
    const bottom = 30.0;
    final plotW = math.max(1.0, size.width - left - right);
    final plotH = math.max(1.0, size.height - top - bottom);

    double xAt(int i) => points.length <= 1
        ? left
        : left + (i / (points.length - 1)) * plotW;
    double yAt(double v) => top + plotH - ((v / yMax).clamp(0.0, 1.0) * plotH);

    final gridPaint = Paint()
      ..color = colors.edge
      ..strokeWidth = 1;

    // Horizontal grid lines + Y ticks.
    for (var step = 0; step <= 4; step++) {
      final value = yMax * step / 4;
      final y = yAt(value);
      if (step == 0) {
        canvas.drawLine(Offset(left, y), Offset(left + plotW, y), gridPaint);
      } else {
        _drawDashedLine(
          canvas,
          Offset(left, y),
          Offset(left + plotW, y),
          gridPaint,
        );
      }
      _paintLabel(
        canvas,
        formatYAxis(value),
        Offset(left - 8, y),
        TextAlign.right,
        colors.dim,
        alignRight: true,
      );
    }

    // X ticks.
    final tickStride = math.max(1, (points.length / (plotW < 360 ? 3 : 6)).ceil());
    for (var i = 0; i < points.length; i += tickStride) {
      _paintLabel(
        canvas,
        ShebaFormatters.formatInt(points[i].budgetUnits),
        Offset(xAt(i), size.height - 14),
        TextAlign.center,
        colors.dim,
      );
    }

    final linePath = Path();
    final areaPath = Path();
    for (var i = 0; i < points.length; i++) {
      final p = Offset(xAt(i), yAt(points[i].yValue));
      if (i == 0) {
        linePath.moveTo(p.dx, p.dy);
        areaPath.moveTo(p.dx, top + plotH);
        areaPath.lineTo(p.dx, p.dy);
      } else {
        linePath.lineTo(p.dx, p.dy);
        areaPath.lineTo(p.dx, p.dy);
      }
    }
    areaPath
      ..lineTo(xAt(points.length - 1), top + plotH)
      ..close();

    final areaPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          colors.chartLine.withValues(alpha: 0.20),
          colors.chartLine.withValues(alpha: 0.012),
        ],
      ).createShader(Rect.fromLTWH(left, top, plotW, plotH));
    canvas.drawPath(areaPath, areaPaint);

    final linePaint = Paint()
      ..color = colors.chartLine
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(linePath, linePaint);

    // Selected point guide & marker.
    final active = Offset(
      xAt(selectedIndex),
      yAt(points[selectedIndex].yValue),
    );
    _drawDashedLine(
      canvas,
      Offset(active.dx, top),
      Offset(active.dx, top + plotH),
      Paint()
        ..color = colors.chartLine
        ..strokeWidth = 1.1,
    );
    canvas.drawCircle(
      active,
      9.5,
      Paint()..color = colors.chartLine.withValues(alpha: 0.18),
    );
    canvas.drawCircle(active, 5.2, Paint()..color = colors.chartLine);
    canvas.drawCircle(
      active,
      5.2,
      Paint()
        ..color = colors.surface
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2,
    );
  }

  void _drawDashedLine(Canvas canvas, Offset a, Offset b, Paint paint) {
    final total = (b - a).distance;
    if (total <= 0) {
      return;
    }
    const dash = 4.0;
    const gap = 4.0;
    final dir = (b - a) / total;
    var dist = 0.0;
    while (dist < total) {
      final end = math.min(dist + dash, total);
      canvas.drawLine(a + dir * dist, a + dir * end, paint);
      dist += dash + gap;
    }
  }

  void _paintLabel(
    Canvas canvas,
    String text,
    Offset anchor,
    TextAlign align,
    Color color, {
    bool alignRight = false,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: 11,
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textAlign: align,
      textDirection: TextDirection.ltr,
    )..layout();
    final dx = alignRight
        ? anchor.dx - painter.width
        : anchor.dx - painter.width / 2;
    final dy = anchor.dy - painter.height / 2;
    painter.paint(canvas, Offset(dx, dy));
  }

  @override
  bool shouldRepaint(_MarginalChartPainter oldDelegate) {
    return oldDelegate.points != points ||
        oldDelegate.selectedIndex != selectedIndex ||
        oldDelegate.yMax != yMax ||
        oldDelegate.colors != colors;
  }
}

/// Shows a desktop confirmation dialog and restores the prior [FocusNode] when
/// closed (`04-UI-SPEC.md §3.1`).
Future<bool> showShebaConfirmDialog({
  required BuildContext context,
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = '取消',
}) async {
  final previousFocus = FocusManager.instance.primaryFocus;
  try {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(title),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Text(message),
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(cancelLabel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(confirmLabel),
            ),
          ],
        );
      },
    );
    return result ?? false;
  } finally {
    if (previousFocus != null && previousFocus.canRequestFocus) {
      previousFocus.requestFocus();
    }
  }
}

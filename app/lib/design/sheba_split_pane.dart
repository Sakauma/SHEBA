// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'sheba_theme.dart';

/// Desktop horizontal split layout with a mouse- and keyboard-resizable right
/// inspector pane.
final class ShebaSplitPane extends StatefulWidget {
  const ShebaSplitPane({
    super.key,
    required this.primary,
    required this.inspector,
    required this.inspectorWidth,
    required this.minInspectorWidth,
    required this.maxInspectorWidth,
    required this.onInspectorWidthChanged,
    this.minPrimaryWidth = 360,
    this.gutter = ShebaSpacing.columnGutter,
  });

  final Widget primary;
  final Widget inspector;
  final double inspectorWidth;
  final double minInspectorWidth;
  final double maxInspectorWidth;
  final double minPrimaryWidth;
  final double gutter;
  final ValueChanged<double> onInspectorWidthChanged;

  @override
  State<ShebaSplitPane> createState() => _ShebaSplitPaneState();
}

final class _ShebaSplitPaneState extends State<ShebaSplitPane> {
  bool _hovered = false;
  bool _dragging = false;
  bool _focused = false;

  double _clampForWidth(double desired, double totalWidth) {
    final handleWidth = widget.gutter;
    final maxAllowedByContainer =
        (totalWidth - handleWidth - widget.minPrimaryWidth)
            .clamp(widget.minInspectorWidth, widget.maxInspectorWidth);
    final upper = maxAllowedByContainer < widget.minInspectorWidth
        ? widget.minInspectorWidth
        : maxAllowedByContainer;
    return desired.clamp(widget.minInspectorWidth, upper);
  }

  void _nudge(double delta, double totalWidth) {
    final next = _clampForWidth(widget.inspectorWidth + delta, totalWidth);
    if (next != widget.inspectorWidth) {
      widget.onInspectorWidthChanged(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;

    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth;
        final clampedInspector = _clampForWidth(
          widget.inspectorWidth,
          totalWidth,
        );
        final active = _hovered || _dragging || _focused;

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: widget.primary),
            Semantics(
              slider: true,
              label: '调整右侧检查面板宽度',
              value: '${clampedInspector.round()} 像素',
              child: Focus(
                onFocusChange: (hasFocus) =>
                    setState(() => _focused = hasFocus),
                onKeyEvent: (_, event) {
                  if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                    return KeyEventResult.ignored;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                    _nudge(16, totalWidth);
                    return KeyEventResult.handled;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                    _nudge(-16, totalWidth);
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: MouseRegion(
                  cursor: SystemMouseCursors.resizeColumn,
                  onEnter: (_) => setState(() => _hovered = true),
                  onExit: (_) => setState(() => _hovered = false),
                  child: GestureDetector(
                    key: const Key('split_pane_handle'),
                    behavior: HitTestBehavior.translucent,
                    onHorizontalDragStart: (_) =>
                        setState(() => _dragging = true),
                    onHorizontalDragEnd: (_) =>
                        setState(() => _dragging = false),
                    onHorizontalDragCancel: () =>
                        setState(() => _dragging = false),
                    onHorizontalDragUpdate: (details) {
                      _nudge(-details.delta.dx, totalWidth);
                    },
                    child: SizedBox(
                      width: widget.gutter,
                      height: constraints.hasBoundedHeight
                          ? constraints.maxHeight
                          : 260,
                      child: Center(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 120),
                          width: active ? 3 : 1,
                          height: active ? 96 : 56,
                          decoration: BoxDecoration(
                            color: active ? colors.focusRing : colors.edge,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(
              width: clampedInspector,
              child: widget.inspector,
            ),
          ],
        );
      },
    );
  }
}

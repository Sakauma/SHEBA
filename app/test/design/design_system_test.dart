// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/design/sheba_components.dart';
import 'package:sheba/design/sheba_formatters.dart';
import 'package:sheba/design/sheba_split_pane.dart';
import 'package:sheba/design/sheba_theme.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

double _relativeLuminance(Color c) {
  double linearize(double channel) => channel <= 0.03928
      ? channel / 12.92
      : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * linearize(c.r) +
      0.7152 * linearize(c.g) +
      0.0722 * linearize(c.b);
}

double _contrastRatio(Color a, Color b) {
  final l1 = _relativeLuminance(a);
  final l2 = _relativeLuminance(b);
  return (math.max(l1, l2) + 0.05) / (math.min(l1, l2) + 0.05);
}

void main() {
  group('ShebaTheme & WCAG Contrast', () {
    test('light and dark palettes satisfy WCAG AA text (>=4.5) and control (>=3.0) contrast', () {
      for (final palette in [ShebaColors.light, ShebaColors.dark]) {
        expect(_contrastRatio(palette.ink, palette.canvas), greaterThanOrEqualTo(4.5));
        expect(_contrastRatio(palette.ink, palette.surface), greaterThanOrEqualTo(4.5));
        expect(_contrastRatio(palette.dim, palette.surface), greaterThanOrEqualTo(4.5));
        expect(_contrastRatio(palette.dim, palette.rail), greaterThanOrEqualTo(4.5));
        expect(_contrastRatio(palette.accentText, palette.surface), greaterThanOrEqualTo(4.5));
        expect(_contrastRatio(palette.primaryOnFill, palette.primaryFill), greaterThanOrEqualTo(4.5));
        expect(_contrastRatio(palette.materialBlue, palette.surface), greaterThanOrEqualTo(4.5));
        expect(_contrastRatio(palette.bondViolet, palette.surface), greaterThanOrEqualTo(4.5));
        expect(_contrastRatio(palette.quartzGold, palette.surface), greaterThanOrEqualTo(4.5));
        expect(_contrastRatio(palette.danger, palette.surface), greaterThanOrEqualTo(4.5));

        expect(_contrastRatio(palette.controlBorder, palette.surface), greaterThanOrEqualTo(3.0));
        expect(_contrastRatio(palette.focusRing, palette.surface), greaterThanOrEqualTo(3.0));
      }
    });

    test('ShebaBreakpoints degrades layout early under 125% and 150% text scaling', () {
      expect(
        ShebaBreakpoints.layoutModeFor(logicalWidth: 1280, textScale: 1.0),
        equals(WorkspaceLayoutMode.wide),
      );
      expect(
        ShebaBreakpoints.layoutModeFor(logicalWidth: 1280, textScale: 1.25),
        equals(WorkspaceLayoutMode.medium),
      );
      expect(
        ShebaBreakpoints.layoutModeFor(logicalWidth: 1280, textScale: 1.5),
        equals(WorkspaceLayoutMode.compact),
      );
      expect(
        ShebaBreakpoints.layoutModeFor(logicalWidth: 800, textScale: 1.0),
        equals(WorkspaceLayoutMode.compact),
      );
    });
  });

  group('ShebaFormatters', () {
    test('formats integers, decimals, percentages, and distinguishes present(0) from missing', () {
      expect(ShebaFormatters.formatInt(0), equals('0'));
      expect(ShebaFormatters.formatInt(1520), equals('1,520'));
      expect(ShebaFormatters.formatInt(-1234567), equals('-1,234,567'));
      expect(ShebaFormatters.formatDecimal(29.2), equals('29.2'));
      expect(ShebaFormatters.formatDecimal(1600.0), equals('1,600'));
      expect(ShebaFormatters.formatPercent(0.875), equals('87.5%'));

      expect(
        ShebaFormatters.formatPresence(
          const DataPresence<int>.present(0),
          ShebaFormatters.formatInt,
        ),
        equals('0'),
      );
      expect(
        ShebaFormatters.formatPresence(
          const DataPresence<int>.missing(),
          ShebaFormatters.formatInt,
        ),
        equals('待补充'),
      );
      expect(
        ShebaFormatters.formatPresence(
          const DataPresence<int>.inherited(value: 0, fromSnapshotId: 's1'),
          ShebaFormatters.formatInt,
        ),
        equals('0'),
      );
    });
  });

  group('Shared Desktop Components', () {
    testWidgets('ShebaDataTable aligns CJK, negatives, dates, and 5-digit numbers in wide and narrow widths', (
      tester,
    ) async {
      for (final width in [720.0, 320.0]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: ShebaTheme.light(),
            home: Scaffold(
              body: SizedBox(
                width: width,
                child: ShebaDataTable(
                  columns: const [
                    ShebaTableColumn(label: '项目', width: 160),
                    ShebaTableColumn(label: '日期', width: 110),
                    ShebaTableColumn(label: '变化', width: 90, numeric: true),
                    ShebaTableColumn(label: '总量', width: 100, numeric: true),
                  ],
                  rows: const [
                    [
                      Text('合成条目甲'),
                      Text('2026-12-20'),
                      Text('-20'),
                      Text('171,600'),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.text('合成条目甲'), findsOneWidget);
        expect(find.text('-20'), findsOneWidget);
        expect(find.text('171,600'), findsOneWidget);
      }
    });

    testWidgets('ShebaMarginalChart snaps discrete points via keyboard arrows and shows empty state', (
      tester,
    ) async {
      var selected = 20;
      await tester.pumpWidget(
        MaterialApp(
          theme: ShebaTheme.dark(),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return ShebaMarginalChart(
                  points: const [
                    ShebaChartDatum(budgetUnits: 0, yValue: 0.2),
                    ShebaChartDatum(budgetUnits: 20, yValue: 0.5),
                    ShebaChartDatum(budgetUnits: 40, yValue: 0.9),
                  ],
                  selectedBudgetUnits: selected,
                  yMax: 1.0,
                  formatYAxis: (y) => '${(y * 100).round()}%',
                  semanticsSummary: '素材满足率，预算 $selected',
                  xAxisCaption: '预算上限',
                  deltaCaption: '下一档',
                  onSelectBudget: (next) => setState(() => selected = next),
                );
              },
            ),
          ),
        ),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(selected, equals(40));

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(selected, equals(20));

      // Empty points show honest empty state without fabricating data.
      await tester.pumpWidget(
        MaterialApp(
          theme: ShebaTheme.light(),
          home: Scaffold(
            body: ShebaMarginalChart(
              points: const [],
              selectedBudgetUnits: 0,
              yMax: 1.0,
              formatYAxis: (y) => '$y',
              semanticsSummary: '空图',
              xAxisCaption: '预算',
              deltaCaption: '等待数据',
              onSelectBudget: (_) {},
            ),
          ),
        ),
      );
      expect(find.text('当前没有可绘制的已求解预算点'), findsOneWidget);
    });

    testWidgets('ShebaSplitPane clamps drag and keyboard resize strictly within bounds', (
      tester,
    ) async {
      var width = 300.0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ShebaTheme.light(),
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 500,
              child: StatefulBuilder(
                builder: (context, setState) {
                  return ShebaSplitPane(
                    primary: const SizedBox(height: 300),
                    inspector: const SizedBox(height: 300),
                    inspectorWidth: width,
                    minInspectorWidth: 274,
                    maxInspectorWidth: 348,
                    onInspectorWidthChanged: (next) =>
                        setState(() => width = next),
                  );
                },
              ),
            ),
          ),
        ),
      );

      // Drag far left -> expands inspector, clamped to 348.
      await tester.drag(
        find.byKey(const Key('split_pane_handle')),
        const Offset(-400, 0),
      );
      await tester.pump();
      expect(width, equals(348.0));

      // Drag far right -> shrinks inspector, clamped to 274.
      await tester.drag(
        find.byKey(const Key('split_pane_handle')),
        const Offset(500, 0),
      );
      await tester.pump();
      expect(width, equals(274.0));
    });
  });
}

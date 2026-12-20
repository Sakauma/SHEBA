// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sheba/app.dart';
import 'package:sheba/bootstrap.dart';
import 'package:sheba/features/battle/battle_editor_state.dart';
import 'package:sheba/shell/workspace_models.dart';
import 'package:sheba_adapter_chaldea_laplace/sheba_adapter_chaldea_laplace.dart';
import 'package:sheba_battle/sheba_battle.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

final class _ThrowingHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    throw StateError('Network access is strictly forbidden during P5.03 UI test');
  }
}

Map<String, Object?> _cloneJsonMap(Map<Object?, Object?> src) =>
    <String, Object?>{
      for (final MapEntry<Object?, Object?> e in src.entries)
        '${e.key}': _cloneJsonVal(e.value),
    };

Object? _cloneJsonVal(Object? v) {
  if (v is Map<Object?, Object?>) return _cloneJsonMap(v);
  if (v is List<Object?>) {
    return <Object?>[for (final Object? x in v) _cloneJsonVal(x)];
  }
  return v;
}

String _locateRepoRoot() {
  Directory dir = Directory.current;
  for (int i = 0; i < 6; i++) {
    if (File(
      '${dir.path}${Platform.pathSeparator}tests${Platform.pathSeparator}fixtures${Platform.pathSeparator}laplace${Platform.pathSeparator}synthetic_3wave_scenario.json',
    ).existsSync()) {
      return dir.path;
    }
    dir = dir.parent;
  }
  throw StateError('Unable to locate repository root from ${Directory.current.path}');
}

BattleScenario _buildScenarioFromFixture(
  Map<String, Object?> rawPayload, {
  required String scenarioId,
  required Region region,
}) {
  final List<Map<String, Object?>> actions = <Map<String, Object?>>[
    for (final Object? a in rawPayload['actions']! as List<Object?>)
      Map<String, Object?>.from(a! as Map<Object?, Object?>),
  ];
  final List<String> actionIds = <String>[
    for (final Object? id in rawPayload['actionIds']! as List<Object?>)
      id! as String,
  ];
  final Map<String, Object?> delegateData = Map<String, Object?>.from(
    rawPayload['delegate']! as Map<Object?, Object?>,
  );
  final Map<String, Object?> formation = Map<String, Object?>.from(
    rawPayload['formation']! as Map<Object?, Object?>,
  );
  final List<Object?> onField =
      (formation['onFieldSvts'] as List<Object?>?) ?? const <Object?>[];
  final List<Object?> backup =
      (formation['backupSvts'] as List<Object?>?) ?? const <Object?>[];

  final List<BattleFormationSlot> slots = <BattleFormationSlot>[];
  for (int i = 0; i < onField.length && i < 3; i++) {
    final Object? entry = onField[i];
    if (entry is! Map<Object?, Object?>) continue;
    final Map<String, Object?> s = Map<String, Object?>.from(entry);
    final Object? svtId = s['svtId'];
    slots.add(
      BattleFormationSlot(
        slotIndex: i,
        servantId: svtId is num ? DecimalId('${svtId.toInt()}') : null,
      ),
    );
  }
  for (int i = 0; i < backup.length && i < 3; i++) {
    final Object? entry = backup[i];
    if (entry is! Map<Object?, Object?>) continue;
    final Map<String, Object?> s = Map<String, Object?>.from(entry);
    final Object? svtId = s['svtId'];
    slots.add(
      BattleFormationSlot(
        slotIndex: 3 + i,
        servantId: svtId is num ? DecimalId('${svtId.toInt()}') : null,
      ),
    );
  }

  return BattleScenario(
    scenarioId: scenarioId,
    region: region,
    questId: DecimalId('${(rawPayload['questId']! as num).toInt()}'),
    phase: (rawPayload['phase']! as num).toInt(),
    enemyHash: 'h_$scenarioId',
    dataVersion: rawPayload['dataVersion']! as String,
    templateRevision: 1,
    formation: slots,
    actions: actions,
    actionIds: actionIds,
    delegateData: delegateData,
    rawEnginePayload: rawPayload,
  );
}

void main() {
  testWidgets(
    'P5.03 desktop battle editor: 2 real offline Laplace cases, edit+undo/redo, dual-tab isolation, staleness banner, CN/JP isolation, 800x600 zero overflow',
    (WidgetTester tester) async {
      await HttpOverrides.runZoned<Future<void>>(
        () async {
          final String root = _locateRepoRoot();
          final Map<String, Object?> baseJson = Map<String, Object?>.from(
            jsonDecode(
              File('$root/tests/fixtures/laplace/synthetic_3wave_scenario.json')
                  .readAsStringSync(),
            ) as Map<Object?, Object?>,
          );

          // Case 1: standard 3-wave min-roll clear.
          final BattleScenario clearScenario = _buildScenarioFromFixture(
            _cloneJsonMap(baseJson),
            scenarioId: 'case_3wave_clear',
            region: Region.cn,
          );

          // Case 2: Wave 3 Boss HP boosted to 9,000,000 so min-roll honestly fails.
          final Map<String, Object?> bossFailJson = _cloneJsonMap(baseJson);
          final Map<String, Object?> gd =
              bossFailJson['gameData']! as Map<String, Object?>;
          final Map<String, Object?> qPhases =
              gd['questPhases']! as Map<String, Object?>;
          final Map<String, Object?> phaseObj =
              qPhases.values.first! as Map<String, Object?>;
          final List<Object?> stages = phaseObj['stages']! as List<Object?>;
          final Map<String, Object?> wave3 = stages[2]! as Map<String, Object?>;
          final List<Object?> enemies = wave3['enemies']! as List<Object?>;
          (enemies[0]! as Map<String, Object?>)['hp'] = 9000000;
          final BattleScenario bossFailScenario = _buildScenarioFromFixture(
            bossFailJson,
            scenarioId: 'case_3wave_boss_fail',
            region: Region.cn,
          );

          final AppDependencies deps = AppDependencies.forTest(
            battleEngine: LaplaceBattleEngineAdapter(),
          );
          addTearDown(deps.dispose);

          final cn = deps.workspaceController.registerAccount(
            region: Region.cn,
            channel: AccountChannel.bilibiliAndroid,
            rawGameUserId: '10001',
            alias: '国服主号',
          )!;
          final jp = deps.workspaceController.registerAccount(
            region: Region.jp,
            channel: AccountChannel.jpOfficial,
            rawGameUserId: '20002',
            alias: '日服小号',
          )!;
          deps.workspaceController.selectAccount(cn.accountKey);

          const Map<int, String> names = <int, String>{
            0: '打手A',
            1: '拐B',
            2: '副手C',
            3: '后排拐D',
          };
          deps.workspaceController.registerBattleCasesForAccount(
            cn.accountKey,
            <BattleWorkspaceCase>[
              BattleWorkspaceCase(
                caseId: 'case_clear',
                title: '三面周回最低乱数',
                subtitle: '12 步含 3 面换人',
                scenario: clearScenario,
                initialTimeline: BattleTimeline.fromScenario(
                  clearScenario,
                  servantNamesBySlot: names,
                ),
                servantNamesBySlot: names,
              ),
              BattleWorkspaceCase(
                caseId: 'case_boss_fail',
                title: '三面高压Boss边界',
                subtitle: '验证 0.9x 未击杀拦截',
                scenario: bossFailScenario,
                initialTimeline: BattleTimeline.fromScenario(
                  bossFailScenario,
                  servantNamesBySlot: names,
                ),
                servantNamesBySlot: names,
              ),
            ],
          );

          // Render at 1280x800 first.
          await tester.binding.setSurfaceSize(const Size(1280, 800));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          await tester.pumpWidget(ShebaApp(dependencies: deps));
          await tester.pumpAndSettle();

          // Navigate to 战斗 (`nav_battle`).
          await tester.tap(find.byKey(const Key('nav_battle')));
          await tester.pumpAndSettle();
          expect(deps.workspaceController.route, equals(ShellRoute.battle));
          expect(find.byKey(const Key('battle_verification_panel')), findsOneWidget);

          // Verify Case 1 (real offline Laplace minimum-roll -> verifiedWin).
          await tester.tap(find.byKey(const Key('battle_verify_btn')));
          await tester.pumpAndSettle();
          expect(find.text('最低乱数验证通过'), findsOneWidget);
          expect(find.text('已验证路径'), findsOneWidget);

          // Switch to Case 2 and verify (real offline Laplace -> verifiedNotCleared).
          await tester.tap(find.byKey(const Key('battle_case_case_boss_fail')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('battle_verify_btn')));
          await tester.pumpAndSettle();
          expect(find.text('最低乱数未击杀/未通关'), findsOneWidget);

          // Switch back to Case 1, fork into dual tab, and verify independent revisions.
          await tester.tap(find.byKey(const Key('battle_case_case_clear')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('battle_fork_draft_btn')));
          await tester.pumpAndSettle();

          // Edit forked draft (add action -> revision bumps to r2).
          await tester.tap(find.byKey(const Key('battle_add_action_w0_t0')));
          await tester.pumpAndSettle();
          expect(find.text('修订 r2'), findsOneWidget);

          // Undo restores revision r1; Redo restores r2.
          await tester.tap(find.byKey(const Key('battle_undo_btn')));
          await tester.pumpAndSettle();
          expect(find.text('修订 r1'), findsOneWidget);
          await tester.tap(find.byKey(const Key('battle_redo_btn')));
          await tester.pumpAndSettle();
          expect(find.text('修订 r2'), findsOneWidget);

          // Original draft tab 0 remains untouched at r1.
          await tester.tap(find.byKey(const Key('battle_draft_tab_0')));
          await tester.pumpAndSettle();
          expect(find.text('修订 r1'), findsOneWidget);

          // Trigger template staleness banner and adopt new template revision.
          deps.workspaceController.notifyBattleTemplateUpdated(
            caseId: 'case_clear',
            newTemplateRevision: 2,
            newFrontlineFingerprint: 'updated_frontline_ce_v2',
          );
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('battle_staleness_banner')), findsOneWidget);
          await tester.tap(find.byKey(const Key('battle_adopt_template_btn')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('battle_staleness_banner')), findsNothing);

          // Verify 800x600 compact viewport zero overflow!
          await tester.binding.setSurfaceSize(const Size(800, 600));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          // Switch to JP account -> strictly isolated (zero CN battle cases leaked).
          deps.workspaceController.selectAccount(jp.accountKey);
          await tester.pumpAndSettle();
          expect(find.text('三面周回最低乱数'), findsNothing);
          expect(find.text('当前账号尚未绑定离线可回放战斗案例'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
        createHttpClient: (SecurityContext? context) =>
            _ThrowingHttpOverrides().createHttpClient(context),
      );
    },
  );
}

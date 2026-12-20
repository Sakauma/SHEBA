// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_battle/sheba_battle.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:test/test.dart';

final class _DeterministicStubEngine implements BattleEnginePort {
  int runCount = 0;

  @override
  Future<BattleSessionResult> executeSession(
    BattleSessionRequest request,
  ) async {
    runCount++;
    final List<BattleTraceStep> steps = <BattleTraceStep>[];
    for (int i = 0; i < request.scenario.actions.length; i++) {
      final Map<String, Object?> act = request.scenario.actions[i];
      final bool isAtk = act['type'] == 'attack';
      steps.add(
        BattleTraceStep(
          actionIndex: i,
          actionId: i < request.scenario.actionIds.length
              ? request.scenario.actionIds[i]
              : 'a_$i',
          wave: i < 2 ? 0 : 1,
          turn: i < 2 ? 0 : 1,
          onFieldAllies: const <String?>['100101', '100201', '100301'],
          allyNp: const <int>[10000, 0, 0],
          damageByTarget: isAtk ? const <int>[55000] : const <int>[0],
          npDelta: const <int>[2000, 0, 0],
          enemyHp: isAtk ? const <int>[0] : const <int>[50000],
          criticalStarsX100: 1500,
          waveChanged: isAtk && i < request.scenario.actions.length - 1,
          isBattleWin: isAtk && i == request.scenario.actions.length - 1,
        ),
      );
    }
    return BattleSessionResult(
      sessionId: request.sessionId,
      scenarioId: request.scenario.scenarioId,
      region: request.scenario.region,
      dataVersion: request.scenario.dataVersion,
      templateRevision: request.scenario.templateRevision,
      trace: steps,
      isVictory: steps.isNotEmpty && steps.last.isBattleWin,
      isVerifiedMinimumRoll: request.enforceMinimumRandomRoll,
    );
  }

  @override
  Future<void> verifySkillAvailable(DecimalId skillId) async {}
}

BattleScenario _buildSampleScenario({List<Map<String, Object?>>? actions}) {
  return BattleScenario(
    scenarioId: 'syn_oc_case',
    region: Region.cn,
    questId: DecimalId('91001'),
    phase: 1,
    enemyHash: 'h_syn',
    dataVersion: 'v1',
    templateRevision: 3,
    formation: <BattleFormationSlot>[
      BattleFormationSlot(slotIndex: 0, servantId: DecimalId('100101')),
      BattleFormationSlot(slotIndex: 1, servantId: DecimalId('100201')),
      BattleFormationSlot(slotIndex: 2, servantId: DecimalId('100301')),
      BattleFormationSlot(slotIndex: 3, servantId: DecimalId('100401')),
      BattleFormationSlot(slotIndex: 4, servantId: DecimalId('100501')),
    ],
    actions: actions ?? const <Map<String, Object?>>[],
    actionIds: actions == null
        ? const <String>[]
        : List<String>.generate(actions.length, (int i) => 'act_$i'),
  );
}

void main() {
  test('Turn-1 Order Change re-targets Turn-2 live slot and undo/redo restores',
      () {
    final BattleScenario base = _buildSampleScenario();
    final BattleTimeline initial = BattleTimeline.fromScenario(
      base,
      servantNamesBySlot: const <int, String>{
        0: '打手A',
        1: '拐B',
        2: '副手C',
        3: '后排拐D',
        4: '后排拐E',
      },
    ).copyWith(
      waves: <TimelineWave>[
        TimelineWave(
          phase: 0,
          turns: <TimelineTurn>[
            TimelineTurn(
              turnId: 'w0_t0',
              orderedActions: <TimelineAction>[
                TimelineAction(
                  actionId: 't1_oc',
                  source: BattleActionSource.orderChange,
                  skillIndex: 2,
                  orderChangeFrontIndex: 1,
                  orderChangeBackIndex: 0, // Backline slot 0 -> 后排拐D (100401)
                ),
              ],
              orderedAttacks: <TimelineAttackCard>[
                TimelineAttackCard(
                  actorSlot: 0,
                  isNp: true,
                  cardType: BattleCardType.arts,
                ),
              ],
            ),
          ],
        ),
        TimelineWave(
          phase: 1,
          turns: <TimelineTurn>[
            TimelineTurn(
              turnId: 'w1_t0',
              orderedActions: <TimelineAction>[
                TimelineAction(
                  actionId: 't2_s1',
                  source: BattleActionSource.servantSkill,
                  actorSlot: 1, // Live front slot 1 after Turn-1 Order Change!
                  skillIndex: 0,
                  allyTargetSlot: 0,
                  unknownExtensions: const <String, Object?>{
                    'customTag': 'preserve-me',
                  },
                ),
              ],
              orderedAttacks: <TimelineAttackCard>[
                TimelineAttackCard(
                  actorSlot: 1,
                  isNp: true,
                  cardType: BattleCardType.buster,
                ),
              ],
            ),
          ],
        ),
      ],
      capability: BattleTimelineCapability.hasActions,
    );

    final BattleTimelineEditor editor = BattleTimelineEditor(initial: initial);

    // Initially Turn-1 swaps front[1] (100201) with back[0] (100401).
    // So Turn-2 actorSlot 1 MUST resolve to 100401!
    expect(
      editor.current.waves[1].turns[0].orderedActions[0].actorInstanceId,
      equals('slot_3_100401'),
    );
    expect(
      editor.current.waves[1].turns[0].orderedAttacks[0].actorInstanceId,
      equals('slot_3_100401'),
    );

    // Check reverse-lookup BB export boundary fields (1-based round, 0-based turn).
    final TimelineActionBinding t2Binding = editor.bindings
        .firstWhere((TimelineActionBinding b) => b.actionId == 't2_s1');
    expect(t2Binding.bbExportField, equals('round2_turn0_skill[0]'));
    expect(t2Binding.resolvedActorInstanceId, equals('slot_3_100401'));
    expect(t2Binding.resolvedAllyTargetInstanceId, equals('slot_0_100101'));

    // Now edit Turn-1 Order Change to swap front[1] with back[1] (100501).
    editor.updateAction(
      waveIndex: 0,
      turnIndex: 0,
      actionId: 't1_oc',
      updated: editor.current.waves[0].turns[0].orderedActions[0]
          .copyWith(orderChangeBackIndex: 1),
    );
    expect(editor.current.revision, equals(2));
    // Turn-2 skill and attack card immediately re-target to 100501!
    expect(
      editor.current.waves[1].turns[0].orderedActions[0].actorInstanceId,
      equals('slot_4_100501'),
    );
    expect(
      editor.current.waves[1].turns[0].orderedAttacks[0].actorInstanceId,
      equals('slot_4_100501'),
    );
    // Unknown extensions preserved verbatim across edits.
    expect(
      editor.current.waves[1].turns[0].orderedActions[0]
          .unknownExtensions['customTag'],
      equals('preserve-me'),
    );

    // Undo restores exact Turn-1 OC, Turn-2 target (100401), and revision 1.
    expect(editor.canUndo, isTrue);
    expect(editor.undo(), isTrue);
    expect(editor.current.revision, equals(1));
    expect(
      editor.current.waves[1].turns[0].orderedActions[0].actorInstanceId,
      equals('slot_3_100401'),
    );

    // Redo re-applies revision 2 and target 100501.
    expect(editor.canRedo, isTrue);
    expect(editor.redo(), isTrue);
    expect(editor.current.revision, equals(2));
    expect(
      editor.current.waves[1].turns[0].orderedActions[0].actorInstanceId,
      equals('slot_4_100501'),
    );
  });

  test('capability transitions, verification cache, staleness, and dual-tab fork',
      () async {
    final BattleScenario base = _buildSampleScenario();
    final BattleTimeline formationOnly = BattleTimeline.fromScenario(base);
    expect(formationOnly.capability, equals(BattleTimelineCapability.formationOnly));

    final BattleTimelineEditor tabA = BattleTimelineEditor(initial: formationOnly);
    final BattleTimelineEditor tabB = tabA.fork(newTimelineId: 'tl_tab_b');

    // Tab A adds a skill + attack -> transitions to hasActions.
    tabA.insertAction(
      waveIndex: 0,
      turnIndex: 0,
      action: TimelineAction(
        actionId: 'a_s1',
        source: BattleActionSource.servantSkill,
        actorSlot: 0,
        skillIndex: 0,
      ),
    );
    tabA.setTurnAttacks(
      waveIndex: 0,
      turnIndex: 0,
      attacks: <TimelineAttackCard>[
        TimelineAttackCard(
          actorSlot: 0,
          isNp: true,
          cardType: BattleCardType.arts,
        ),
      ],
    );
    expect(tabA.capability, equals(BattleTimelineCapability.hasActions));
    expect(tabA.current.revision, equals(3));

    // Tab B remains completely independent (formationOnly, revision 1).
    expect(tabB.capability, equals(BattleTimelineCapability.formationOnly));
    expect(tabB.current.revision, equals(1));
    tabB.insertAction(
      waveIndex: 0,
      turnIndex: 0,
      action: TimelineAction(
        actionId: 'b_s1',
        source: BattleActionSource.masterSkill,
        skillIndex: 0,
      ),
    );
    expect(tabB.current.revision, equals(2));
    expect(tabA.current.revision, equals(3));

    // Verify Tab A -> transitions to verifiedPath and hits cache on repeat.
    final _DeterministicStubEngine engine = _DeterministicStubEngine();
    final BattleTurnVerifier verifier = BattleTurnVerifier(
      coordinator: BattleSessionCoordinator(engine: engine),
    );
    final RequestContext ctx = RequestContext(
      accountKey: AccountKey('cn:10001'),
      requestId: 1,
    );
    final BattleVerificationReport r1 = await tabA.verifyCurrent(
      verifier: verifier,
      baseScenario: base,
      sessionId: 's_v1',
      context: ctx,
    );
    expect(r1.status, equals(BattleVerificationStatus.verifiedWin));
    expect(tabA.capability, equals(BattleTimelineCapability.verifiedPath));
    expect(engine.runCount, equals(1));

    // Identical replay hits cache (runCount stays 1).
    await tabA.verifyCurrent(
      verifier: verifier,
      baseScenario: base,
      sessionId: 's_v2',
      context: ctx.nextRequest(requestId: 2),
    );
    expect(engine.runCount, equals(1));

    // Template staleness: backline-only edit is NOT stale; frontline edit IS stale.
    final TimelineStalenessNotice backlineNotice = tabA.checkTemplateStaleness(
      currentTemplateRevision: 4,
      currentFrontlineFingerprint: tabA.current.formationFingerprint,
      baselineBacklineFingerprint: 'back_v1',
      currentBacklineFingerprint: 'back_v2',
    );
    expect(backlineNotice.isStale, isFalse);
    expect(backlineNotice.backlineOnlyChanged, isTrue);

    final TimelineStalenessNotice frontlineNotice = tabA.checkTemplateStaleness(
      currentTemplateRevision: 5,
      currentFrontlineFingerprint: 'frontline_changed_ce',
    );
    expect(frontlineNotice.isStale, isTrue);
    expect(frontlineNotice.frontlineChanged, isTrue);
    // Old timeline remains intact until user adopts new revision.
    expect(tabA.current.templateRevision, equals(3));

    // JSON roundtrip preserves structure and unknown extensions.
    final BattleTimeline restored =
        BattleTimeline.fromJson(tabA.current.toJson());
    expect(restored.timelineId, equals(tabA.current.timelineId));
    expect(restored.revision, equals(tabA.current.revision));
    expect(restored.capability, equals(BattleTimelineCapability.verifiedPath));
  });
}

// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:sheba/features/planner/planner_models.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

SolverChoice _choice({
  required String id,
  required String quest,
}) {
  return SolverChoice(
    id: id,
    event: 'ev503',
    window: 'w503',
    quest: quest,
    team: 'tpl503',
    setup: 'setup',
    approved: true,
    ap: 40,
    source: 'chaldea',
    samples: 100,
  );
}

PlannerChoiceFormation _formation({
  required String servantId,
  required String servantName,
  required String ceId,
  required String ceName,
  required bool mlb,
  String templateName = '同名模板',
}) {
  return PlannerChoiceFormation(
    templateId: 'tpl503',
    templateRevision: 1,
    templateName: templateName,
    slots: <PlannerFormationSlotState>[
      PlannerFormationSlotState(
        slotIndex: 3,
        roleCode: 'adjustable_bond',
        roleLabel: '可调羁绊位',
        servantId: servantId,
        servantName: servantName,
        ceId: ceId,
        ceName: ceName,
        ceIsMlb: mlb,
      ),
    ],
  );
}

void main() {
  test(
    'P4.503 visible labels distinguish same-name servants, CE/MLB, stage/version and never dump internal choice ids',
    () {
      final c1 = _choice(id: 'internal-one|p:1|v:default', quest: 'q503');
      final c2 = _choice(id: 'internal-two|p:1|v:default', quest: 'q503');
      final c3 = _choice(id: 'internal-three|p:1|v:default', quest: 'q503');
      final c4 = _choice(id: 'internal-four|p:2|v:v2', quest: 'q503');
      final request = SolverRequest(
        selectedEvents: const <String>['ev503'],
        targets: const <SolverTarget>[],
        people: const <SolverPerson>[],
        apples: const <SolverApple>[],
        windows: <SolverWindow>[
          SolverWindow(id: 'w503', ap: 40, maxRuns: 4),
        ],
        choices: <SolverChoice>[c1, c2, c3, c4],
      );
      final context = PlannerProblemContext(
        request: request,
        choicePhaseById: <String, int>{
          c1.id: 1,
          c2.id: 1,
          c3.id: 1,
          c4.id: 2,
        },
        choiceEnemyVersionById: <String, String>{
          c1.id: 'default',
          c2.id: 'default',
          c3.id: 'default',
          c4.id: 'v2',
        },
        choiceQuestNameById: <String, String>{
          c1.id: '阶段关卡',
          c2.id: '阶段关卡',
          c3.id: '阶段关卡',
          c4.id: '阶段关卡',
        },
        choiceFormationById: <String, PlannerChoiceFormation>{
          c1.id: _formation(
            servantId: '1001',
            servantName: '同名从者',
            ceId: '5001',
            ceName: '午茶时光',
            mlb: false,
          ),
          c2.id: _formation(
            servantId: '1001',
            servantName: '同名从者',
            ceId: '5002',
            ceName: '贝拉丽莎',
            mlb: true,
          ),
          c3.id: _formation(
            servantId: '1002',
            servantName: '同名从者',
            ceId: '5001',
            ceName: '午茶时光',
            mlb: false,
          ),
          c4.id: _formation(
            servantId: '1001',
            servantName: '同名从者',
            ceId: '5001',
            ceName: '午茶时光',
            mlb: false,
          ),
        },
      );

      final options = plannerLegalChoiceOptions(context);
      expect(options, hasLength(4));
      final byId = <String, PlannerLegalChoiceOption>{
        for (final option in options) option.choiceId: option,
      };
      final o1 = byId[c1.id]!;
      final o2 = byId[c2.id]!;
      final o3 = byId[c3.id]!;
      final o4 = byId[c4.id]!;
      expect(o1.label, contains('可调羁绊位'));
      expect(o1.label, contains('同名从者（#1001）'));
      expect(o1.label, contains('午茶时光（#5001）'));
      expect(o2.label, contains('贝拉丽莎（#5002'));
      expect(o2.label, contains('满破'));
      expect(o1.label, isNot(o2.label));
      expect(o1.label, isNot(o3.label));
      expect(o3.label, contains('同名从者（#1002）'));
      expect(o1.label, isNot(contains('|p:')));
      expect(o1.label, isNot(contains('internal-one')));
      expect(o1.progressLabel, isNot(contains('internal-one')));
      expect(o1.groupLabel, isNot(contains('阶段2')));
      expect(o4.groupLabel, contains('阶段2 / v2'));
      expect(o4.groupLabel, isNot(o1.groupLabel));
      expect(o1.searchText, contains('同名从者'));
      expect(o1.searchText, contains('午茶时光'));
    },
  );
}

// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';
import 'package:test/test.dart';

void main() {
  test('progress ledger aggregates by revision/step/choice and charges overlapping locks full coverage without splitting', () {
    final ledger = ExecutionProgressLedger();
    final account = AccountKey('cn:p4103-ledger');
    final t = DateTime.utc(2026, 12, 20);
    expect(
      ledger.record(
        ExecutionProgressEvent(
          accountKey: account,
          planId: 'plan-1',
          stepId: 'step_0',
          eventId: 'ev-a',
          runsDelta: 2,
          recordedAtUtc: t,
          planRevision: 1,
          actualChoiceId: 'cA',
          applicableLockIds: const <String>['lockA', 'lockOverlap'],
        ),
      ),
      isTrue,
    );
    // Same event replay is idempotent.
    expect(
      ledger.record(
        ExecutionProgressEvent(
          accountKey: account,
          planId: 'plan-1',
          stepId: 'step_0',
          eventId: 'ev-a',
          runsDelta: 2,
          recordedAtUtc: t,
          planRevision: 1,
          actualChoiceId: 'cA',
          applicableLockIds: const <String>['lockA', 'lockOverlap'],
        ),
      ),
      isFalse,
    );
    expect(
      ledger.netCompletedRunsByLockId(
        accountKey: account,
        planId: 'plan-1',
        lockIds: const <String>['lockA', 'lockB', 'lockOverlap'],
      ),
      <String, int>{'lockA': 2, 'lockB': 0, 'lockOverlap': 2},
    );

    expect(
      ledger.record(
        ExecutionProgressEvent(
          accountKey: account,
          planId: 'plan-1',
          stepId: 'step_1',
          eventId: 'ev-b',
          runsDelta: 3,
          recordedAtUtc: t.add(const Duration(minutes: 1)),
          planRevision: 2,
          actualChoiceId: 'cO',
          applicableLockIds: const <String>['lockB', 'lockOverlap'],
        ),
      ),
      isTrue,
    );
    expect(
      ledger.netCompletedRunsForChoice(
        accountKey: account,
        planId: 'plan-1',
        choiceId: 'cA',
      ),
      2,
    );
    expect(
      ledger.netCompletedRunsForLock(
        accountKey: account,
        planId: 'plan-1',
        lockId: 'lockB',
      ),
      3,
    );
    expect(
      ledger.netCompletedRunsForLock(
        accountKey: account,
        planId: 'plan-1',
        lockId: 'lockOverlap',
      ),
      5,
    );
    expect(
      ledger.netCompletedRunsByPlanRevision(
        accountKey: account,
        planId: 'plan-1',
      ),
      <int, int>{1: 2, 2: 3},
    );
    final aggregates = ledger.aggregateByRevisionStepChoiceAndLocks(
      accountKey: account,
      planId: 'plan-1',
    );
    expect(aggregates, hasLength(2));
    expect(aggregates.first.planRevision, 1);
    expect(aggregates.first.actualChoiceId, 'cA');
    expect(aggregates.first.applicableLockIds, <String>[
      'lockA',
      'lockOverlap',
    ]);
    expect(aggregates.first.netRuns, 2);

    expect(
      ledger.revert(
        accountKey: account,
        planId: 'plan-1',
        stepId: 'step_0',
        originalEventId: 'ev-a',
        revertEventId: 'revert-a',
        recordedAtUtc: t.add(const Duration(minutes: 2)),
      ),
      isTrue,
    );
    expect(
      ledger.netCompletedRunsForLock(
        accountKey: account,
        planId: 'plan-1',
        lockId: 'lockA',
      ),
      0,
    );
    expect(
      ledger.netCompletedRunsForLock(
        accountKey: account,
        planId: 'plan-1',
        lockId: 'lockOverlap',
      ),
      3,
    );
  });

  test('progress ledger refuses cross-step double revert and negative-source chains', () {
    final ledger = ExecutionProgressLedger();
    final account = AccountKey('cn:p4513-ledger');
    final recordedAt = DateTime.utc(2026, 12, 8, 2);
    expect(
      ledger.record(
        ExecutionProgressEvent(
          accountKey: account,
          planId: 'plan-4513',
          stepId: 'step_0',
          eventId: 'x',
          runsDelta: 1,
          recordedAtUtc: recordedAt,
          actualChoiceId: 'cA',
        ),
      ),
      isTrue,
    );
    expect(
      ledger.revert(
        accountKey: account,
        planId: 'plan-4513',
        stepId: 'step_0',
        originalEventId: 'x',
        revertEventId: 'u1',
        recordedAtUtc: recordedAt.add(const Duration(minutes: 1)),
      ),
      isTrue,
    );
    expect(
      ledger.revert(
        accountKey: account,
        planId: 'plan-4513',
        stepId: 'step_1',
        originalEventId: 'x',
        revertEventId: 'u2',
        recordedAtUtc: recordedAt.add(const Duration(minutes: 2)),
      ),
      isFalse,
      reason: 'a different step id must not evade double-revert protection',
    );
    expect(
      ledger.revert(
        accountKey: account,
        planId: 'plan-4513',
        stepId: 'step_0',
        originalEventId: 'u1',
        revertEventId: 'u3',
        recordedAtUtc: recordedAt.add(const Duration(minutes: 3)),
      ),
      isFalse,
      reason: 'a negative compensating row is never a positive source',
    );
    expect(
      ledger.netCompletedRuns(
        accountKey: account,
        planId: 'plan-4513',
      ),
      0,
    );
  });
}

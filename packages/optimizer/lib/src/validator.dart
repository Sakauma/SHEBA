// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import 'models.dart';

/// Strict schema-v1 pre-validator for `packages/optimizer/src/sheba.js` inputs
/// (`docs/handoff/02-OPTIMIZER.md` § 输入 v1).
///
/// Rejects unknown schema fields, unsafe JS integers (`> 2^53 - 1`), duplicate
/// IDs, negative budgets/reserves, unapproved teams, invalid window/tea order,
/// stone thresholds beyond verified bond caps, and overlapping/gapped
/// `minBond`/`beforeBond` intervals BEFORE anything is dispatched to JS.
abstract final class SolverSchemaValidator {
  static const Set<String> _topKeys = <String>{
    'version',
    'selectedEvents',
    'targets',
    'people',
    'apples',
    'windows',
    'choices',
    'locks',
    'tracks',
    'rewards',
  };

  static const Set<String> _targetKeys = <String>{
    'id',
    'need',
    'priority',
    'hard',
  };

  static const Set<String> _personKeys = <String>{
    'id',
    'remaining',
    'weight',
    'stones',
  };

  static const Set<String> _stoneKeys = <String>{
    'at',
    'amount',
    'rewardId',
  };

  static const Set<String> _appleKeys = <String>{
    'id',
    'ap',
    'stock',
    'reserve',
    'limit',
  };

  static const Set<String> _windowKeys = <String>{
    'id',
    'ap',
    'maxRuns',
    'carryCap',
    'tea',
    'teaUntil',
    'appleMin',
    'appleMax',
  };

  static const Set<String> _trackKeys = <String>{'id'};

  static const Set<String> _rewardKeys = <String>{
    'id',
    'track',
    'first',
    'every',
    'limit',
    'items',
    'apples',
  };

  static const Set<String> _choiceKeys = <String>{
    'id',
    'event',
    'window',
    'quest',
    'team',
    'setup',
    'source',
    'samples',
    'approved',
    'ap',
    'items',
    'tracks',
    'bond',
    'tea',
    'requireRoom',
    'minBond',
    'beforeBond',
  };

  static const Set<String> _lockKeys = <String>{
    'id',
    'choices',
    'min',
    'max',
  };

  static const Set<String> _forbiddenSqAppleIds = <String>{
    'sq',
    'quartz',
    'stone',
    'saint_quartz',
    '2',
  };

  /// Validates a typed [SolverRequest] (including canonical JSON structure).
  static void validateRequest(SolverRequest request) {
    validateRawJsonMap(request.toJson());
  }

  /// Validates a raw decoded JSON object strictly against schema v1, rejecting
  /// any unknown field instead of silently ignoring unimplemented rules.
  static void validateRawJsonMap(Map<String, Object?> raw) {
    _checkAllowedKeys(raw, _topKeys, 'root');

    final Object? version = raw['version'];
    if (version is! int || version != kSolverSchemaVersion) {
      throw ShebaError(
        kind: ShebaFailureKind.versionMismatch,
        summary: '求解器输入协议版本不受支持（当前：$version，期望：$kSolverSchemaVersion）。',
        nextAction: '请升级适配器后再提交求解请求。',
        causeCode: 'optimizer.unsupported_version',
      );
    }

    final List<Object?> selectedEvents = _requireList(
      raw['selectedEvents'],
      'selectedEvents',
    );
    for (final Object? ev in selectedEvents) {
      _requireNonEmptyId(ev, 'selectedEvents[]');
    }

    // 1. targets
    final List<Object?> rawTargets = _requireList(raw['targets'], 'targets');
    final Set<String> targetIds = <String>{};
    for (final Object? item in rawTargets) {
      final Map<String, Object?> m = _requireMap(item, 'targets[]');
      _checkAllowedKeys(m, _targetKeys, 'targets[]');
      final String id = _requireUniqueId(m['id'], targetIds, 'targets');
      _requireSafeInt(m['need'], 'targets[$id].need', min: 1);
      if (m.containsKey('priority')) {
        _requireSafeInt(m['priority'], 'targets[$id].priority', min: 0);
      }
      if (m.containsKey('hard') && m['hard'] is! bool) {
        throw _invalid('targets[$id].hard 必须为布尔值。', 'optimizer.invalid_bool');
      }
    }

    // 2. people
    final List<Object?> rawPeople = _requireList(raw['people'], 'people');
    final Set<String> personIds = <String>{};
    for (final Object? item in rawPeople) {
      final Map<String, Object?> m = _requireMap(item, 'people[]');
      _checkAllowedKeys(m, _personKeys, 'people[]');
      final String id = _requireUniqueId(m['id'], personIds, 'people');
      final int remaining = _requireSafeInt(
        m['remaining'],
        'people[$id].remaining',
        min: 0,
      );
      if (m.containsKey('weight')) {
        _requireSafeInt(m['weight'], 'people[$id].weight', min: 1);
      }
      if (m.containsKey('stones')) {
        final List<Object?> stones = _requireList(
          m['stones'],
          'people[$id].stones',
        );
        int prevAt = 0;
        for (final Object? s in stones) {
              final Map<String, Object?> sm = _requireMap(s, 'people[$id].stones[]');
              _checkAllowedKeys(sm, _stoneKeys, 'people[$id].stones[]');
              if (sm.containsKey('rewardId')) {
                _requireNonEmptyId(
                  sm['rewardId'],
                  'people[$id].stones[].rewardId',
                );
              }
          final int at = _requireSafeInt(
            sm['at'],
            'people[$id].stones[].at',
            min: 1,
          );
          if (at <= prevAt || at > remaining) {
            throw _invalid(
              '羁绊石门槛必须严格递增且不超过已核验剩余上限（$id: at=$at, prev=$prevAt, remaining=$remaining）。',
              'optimizer.invalid_stone_milestone',
            );
          }
          _requireSafeInt(
            sm['amount'],
            'people[$id].stones[].amount',
            min: 1,
          );
          prevAt = at;
        }
      }
    }

    // 3. apples
    final List<Object?> rawApples = _requireList(raw['apples'], 'apples');
    final Set<String> appleIds = <String>{};
    for (final Object? item in rawApples) {
      final Map<String, Object?> m = _requireMap(item, 'apples[]');
      _checkAllowedKeys(m, _appleKeys, 'apples[]');
      final String id = _requireUniqueId(m['id'], appleIds, 'apples');
      if (_forbiddenSqAppleIds.contains(id.toLowerCase())) {
        throw _invalid(
          '禁止将圣晶石作为回体苹果传入求解器（$id）。',
          'optimizer.sq_refill_forbidden',
        );
      }
      _requireSafeInt(m['ap'], 'apples[$id].ap', min: 1);
      final int stock = _requireSafeInt(m['stock'], 'apples[$id].stock', min: 0);
      final int reserve = m.containsKey('reserve')
          ? _requireSafeInt(m['reserve'], 'apples[$id].reserve', min: 0)
          : 0;
      if (reserve > stock) {
        throw _invalid(
          '苹果保留数量不能大于当前库存（$id: reserve=$reserve > stock=$stock）。',
          'optimizer.reserve_exceeds_stock',
        );
      }
      if (m.containsKey('limit')) {
        _requireSafeInt(m['limit'], 'apples[$id].limit', min: 0);
      }
    }

    // 4. windows
    final List<Object?> rawWindows = _requireList(raw['windows'], 'windows');
    if (rawWindows.isEmpty) {
      throw _invalid('至少需要 1 个有效时间窗。', 'optimizer.empty_windows');
    }
    final Map<String, int> windowIndexById = <String, int>{};
    final List<Map<String, Object?>> windowMaps = <Map<String, Object?>>[];
    int totalHorizonRuns = 0;
    for (int i = 0; i < rawWindows.length; i++) {
      final Map<String, Object?> m = _requireMap(rawWindows[i], 'windows[$i]');
      _checkAllowedKeys(m, _windowKeys, 'windows[$i]');
      final String id = _requireNonEmptyId(m['id'], 'windows[$i].id');
      if (windowIndexById.containsKey(id)) {
        throw _invalid('重复的时间窗 ID：$id。', 'optimizer.duplicate_id');
      }
      windowIndexById[id] = i;
      _requireSafeInt(m['ap'], 'windows[$id].ap', min: 0);
      final int maxRuns = _requireSafeInt(
        m['maxRuns'],
        'windows[$id].maxRuns',
        min: 0,
      );
      totalHorizonRuns = _safeAdd(totalHorizonRuns, maxRuns, 'horizon');
      if (m.containsKey('carryCap')) {
        _requireSafeInt(m['carryCap'], 'windows[$id].carryCap', min: 0);
      }
      if (m.containsKey('tea')) {
        _requireSafeInt(m['tea'], 'windows[$id].tea', min: 0);
      }
      final Map<String, int> winAppleMin = m.containsKey('appleMin')
          ? _validateIntMap(
              m['appleMin'],
              appleIds,
              'windows[$id].appleMin',
              min: 0,
            )
          : const <String, int>{};
      final Map<String, int> winAppleMax = m.containsKey('appleMax')
          ? _validateIntMap(
              m['appleMax'],
              appleIds,
              'windows[$id].appleMax',
              min: 0,
            )
          : const <String, int>{};
      for (final MapEntry<String, int> minEntry in winAppleMin.entries) {
        final int? maxVal = winAppleMax[minEntry.key];
        if (maxVal != null && minEntry.value > maxVal) {
          throw _invalid(
            '时间窗 $id 苹果 ${minEntry.key} 的下限（${minEntry.value}）大于上限（$maxVal）。',
            'optimizer.empty_window_apple_range',
          );
        }
      }
      windowMaps.add(m);
    }
    for (int i = 0; i < windowMaps.length; i++) {
      final Map<String, Object?> m = windowMaps[i];
      if (m.containsKey('teaUntil')) {
        final String untilId = _requireNonEmptyId(
          m['teaUntil'],
          'windows[$i].teaUntil',
        );
        final int? targetIdx = windowIndexById[untilId];
        if (targetIdx == null || targetIdx < i) {
          throw _invalid(
            '茶壶到期窗 teaUntil 无效或早于当前窗（$untilId）。',
            'optimizer.invalid_tea_expiry',
          );
        }
      }
    }

    // 5. tracks
    final Set<String> trackIds = <String>{};
    if (raw.containsKey('tracks')) {
      final List<Object?> rawTracks = _requireList(raw['tracks'], 'tracks');
      for (final Object? item in rawTracks) {
        final Map<String, Object?> m = _requireMap(item, 'tracks[]');
        _checkAllowedKeys(m, _trackKeys, 'tracks[]');
        _requireUniqueId(m['id'], trackIds, 'tracks');
      }
    }

    // 6. rewards
    final Set<String> rewardIds = <String>{};
    if (raw.containsKey('rewards')) {
      final List<Object?> rawRewards = _requireList(raw['rewards'], 'rewards');
      for (final Object? item in rawRewards) {
        final Map<String, Object?> m = _requireMap(item, 'rewards[]');
        _checkAllowedKeys(m, _rewardKeys, 'rewards[]');
        final String id = _requireUniqueId(m['id'], rewardIds, 'rewards');
        final String track = _requireNonEmptyId(m['track'], 'rewards[$id].track');
        if (!trackIds.contains(track)) {
          throw _invalid(
            '奖励 $id 引用了未声明的轨道 $track。',
            'optimizer.unknown_track_ref',
          );
        }
        _requireSafeInt(m['first'], 'rewards[$id].first', min: 1);
        if (m.containsKey('every')) {
          _requireSafeInt(m['every'], 'rewards[$id].every', min: 1);
        }
        if (m.containsKey('limit')) {
          _requireSafeInt(m['limit'], 'rewards[$id].limit', min: 1);
        }
        if (m.containsKey('items')) {
          _validateIntMap(
            m['items'],
            targetIds,
            'rewards[$id].items',
            min: 0,
          );
        }
        if (m.containsKey('apples')) {
          _validateIntMap(
            m['apples'],
            appleIds,
            'rewards[$id].apples',
            min: 0,
          );
        }
      }
    }

    // 7. choices
    final List<Object?> rawChoices = _requireList(raw['choices'], 'choices');
    final Set<String> choiceIds = <String>{};
    final Map<String, List<_BondInterval>> bondIntervalsByGroup =
        <String, List<_BondInterval>>{};

    for (final Object? item in rawChoices) {
      final Map<String, Object?> m = _requireMap(item, 'choices[]');
      _checkAllowedKeys(m, _choiceKeys, 'choices[]');
      final String id = _requireUniqueId(m['id'], choiceIds, 'choices');
      _requireNonEmptyId(m['event'], 'choices[$id].event');
      final String windowId = _requireNonEmptyId(
        m['window'],
        'choices[$id].window',
      );
      if (!windowIndexById.containsKey(windowId)) {
        throw _invalid(
          '候选项 $id 引用了不存在的时间窗 $windowId。',
          'optimizer.unknown_window_ref',
        );
      }
      final String questId = _requireNonEmptyId(m['quest'], 'choices[$id].quest');
      _requireNonEmptyId(m['team'], 'choices[$id].team');
      final String setup = _requireNonEmptyId(m['setup'], 'choices[$id].setup');
      _requireNonEmptyId(m['source'], 'choices[$id].source');
      _requireSafeInt(m['samples'], 'choices[$id].samples', min: 0);

      if (m['approved'] != true) {
        throw _invalid(
          '候选项 $id 未经用户认可（approved 必须为 true），拒绝编造队伍。',
          'optimizer.unapproved_team',
        );
      }
      _requireSafeInt(m['ap'], 'choices[$id].ap', min: 1);

      if (m.containsKey('tea') && m['tea'] is! bool) {
        throw _invalid('choices[$id].tea 必须为布尔值。', 'optimizer.invalid_bool');
      }
      final bool tea = m['tea'] == true;

      if (m.containsKey('items')) {
        final Map<String, int> itemMap = _validateIntMap(
          m['items'],
          targetIds,
          'choices[$id].items',
          min: 0,
        );
        for (final MapEntry<String, int> e in itemMap.entries) {
          if (BigInt.from(e.value) * BigInt.from(totalHorizonRuns) >
              BigInt.from(kJsMaxSafeInteger)) {
            throw _invalid(
              '候选项 $id 道具 ${e.key} 累计期望值可能超出 JS 安全整数上限。',
              'optimizer.unsafe_integer_overflow',
            );
          }
        }
      }
      if (m.containsKey('tracks')) {
        _validateIntMap(m['tracks'], trackIds, 'choices[$id].tracks', min: 0);
      }
      if (m.containsKey('bond')) {
        _validateIntMap(m['bond'], personIds, 'choices[$id].bond', min: 0);
      }
      if (m.containsKey('requireRoom')) {
        final List<Object?> rooms = _requireList(
          m['requireRoom'],
          'choices[$id].requireRoom',
        );
        for (final Object? r in rooms) {
          final String pid = _requireNonEmptyId(r, 'choices[$id].requireRoom[]');
          if (!personIds.contains(pid)) {
            throw _invalid(
              '候选项 $id requireRoom 引用了未知羁绊组 $pid。',
              'optimizer.unknown_person_ref',
            );
          }
        }
      }

      final Map<String, int> minBond = m.containsKey('minBond')
          ? _validateIntMap(
              m['minBond'],
              personIds,
              'choices[$id].minBond',
              min: 0,
            )
          : const <String, int>{};
      final Map<String, int> beforeBond = m.containsKey('beforeBond')
          ? _validateIntMap(
              m['beforeBond'],
              personIds,
              'choices[$id].beforeBond',
              min: 1,
            )
          : const <String, int>{};

      final Set<String> gatedPeople = <String>{
        ...minBond.keys,
        ...beforeBond.keys,
      };
      for (final String pid in gatedPeople) {
        final int lo = minBond[pid] ?? 0;
        final int? hi = beforeBond[pid];
        if (hi != null && hi <= lo) {
          throw _invalid(
            '候选项 $id 的羁绊区间无效（$pid: minBond=$lo >= beforeBond=$hi）。',
            'optimizer.invalid_bond_interval',
          );
        }
        final String groupKey = '$windowId|$questId|$setup|${tea ? 1 : 0}|$pid';
        bondIntervalsByGroup
            .putIfAbsent(groupKey, () => <_BondInterval>[])
            .add(_BondInterval(choiceId: id, min: lo, before: hi));
      }
    }

    // Verify minBond/beforeBond intervals for each gated group have no gaps or
    // overlaps.
    for (final MapEntry<String, List<_BondInterval>> entry
        in bondIntervalsByGroup.entries) {
      final List<_BondInterval> intervals = entry.value;
      if (intervals.length < 2) {
        continue;
      }
      intervals.sort((a, b) => a.min.compareTo(b.min));
      for (int i = 1; i < intervals.length; i++) {
        final _BondInterval prev = intervals[i - 1];
        final _BondInterval curr = intervals[i];
        if (prev.before == null || curr.min < prev.before!) {
          throw _invalid(
            '羁绊阈值区间存在重叠（${prev.choiceId} 与 ${curr.choiceId}）。',
            'optimizer.overlapping_bond_interval',
          );
        }
        if (curr.min > prev.before!) {
          throw _invalid(
            '羁绊阈值区间存在空隙（${prev.choiceId} 止于 ${prev.before}，${curr.choiceId} 始于 ${curr.min}）。',
            'optimizer.gapped_bond_interval',
          );
        }
      }
    }

    // 8. locks
    final Set<String> lockIds = <String>{};
    if (raw.containsKey('locks')) {
      final List<Object?> rawLocks = _requireList(raw['locks'], 'locks');
      for (final Object? item in rawLocks) {
        final Map<String, Object?> m = _requireMap(item, 'locks[]');
        _checkAllowedKeys(m, _lockKeys, 'locks[]');
        final String id = _requireUniqueId(m['id'], lockIds, 'locks');
        final List<Object?> lockChoices = _requireList(
          m['choices'],
          'locks[$id].choices',
        );
        if (lockChoices.isEmpty) {
          throw _invalid(
            '锁 $id 的 choices 不能为空。',
            'optimizer.empty_lock_choices',
          );
        }
        for (final Object? cidRaw in lockChoices) {
          final String cid = _requireNonEmptyId(cidRaw, 'locks[$id].choices[]');
          if (!choiceIds.contains(cid)) {
            throw _invalid(
              '锁 $id 引用了未知候选项 $cid。',
              'optimizer.unknown_lock_choice',
            );
          }
        }
        final int minVal = m.containsKey('min')
            ? _requireSafeInt(m['min'], 'locks[$id].min', min: 0)
            : 0;
        if (m.containsKey('max')) {
          final int maxVal = _requireSafeInt(m['max'], 'locks[$id].max', min: 0);
          if (minVal > maxVal) {
            throw _invalid(
              '锁 $id 的范围无效（min=$minVal > max=$maxVal）。',
              'optimizer.empty_lock_range',
            );
          }
        }
      }
    }
  }

  static void _checkAllowedKeys(
    Map<String, Object?> map,
    Set<String> allowed,
    String path,
  ) {
    for (final String key in map.keys) {
      if (!allowed.contains(key)) {
        throw _invalid(
          '求解器输入包含未实现的字段：$path.$key。',
          'optimizer.unknown_schema_field',
        );
      }
    }
  }

  static List<Object?> _requireList(Object? value, String path) {
    if (value is! List<Object?>) {
      throw _invalid('$path 必须为数组。', 'optimizer.invalid_type');
    }
    return value;
  }

  static Map<String, Object?> _requireMap(Object? value, String path) {
    if (value is! Map<Object?, Object?>) {
      throw _invalid('$path 必须为对象。', 'optimizer.invalid_type');
    }
    return <String, Object?>{
      for (final MapEntry<Object?, Object?> e in value.entries)
        e.key.toString(): e.value,
    };
  }

  static String _requireNonEmptyId(Object? value, String path) {
    if (value is! String || value.trim().isEmpty) {
      throw _invalid('$path 必须为非空字符串 ID。', 'optimizer.empty_id');
    }
    return value;
  }

  static String _requireUniqueId(
    Object? value,
    Set<String> seen,
    String bucket,
  ) {
    final String id = _requireNonEmptyId(value, '$bucket[].id');
    if (!seen.add(id)) {
      throw _invalid('$bucket 存在重复 ID：$id。', 'optimizer.duplicate_id');
    }
    return id;
  }

  static int _requireSafeInt(Object? value, String path, {required int min}) {
    if (value is! int || value < min || value > kJsMaxSafeInteger) {
      throw _invalid(
        '$path 必须为 [$min, $kJsMaxSafeInteger] 内的安全整数（当前：$value）。',
        'optimizer.unsafe_or_invalid_int',
      );
    }
    return value;
  }

  static int _safeAdd(int a, int b, String label) {
    final BigInt sum = BigInt.from(a) + BigInt.from(b);
    if (sum > BigInt.from(kJsMaxSafeInteger)) {
      throw _invalid(
        '$label 求和超出 JS 安全整数上限。',
        'optimizer.unsafe_integer_overflow',
      );
    }
    return sum.toInt();
  }

  static Map<String, int> _validateIntMap(
    Object? raw,
    Set<String> validKeys,
    String path, {
    required int min,
  }) {
    final Map<String, Object?> map = _requireMap(raw, path);
    final Map<String, int> out = <String, int>{};
    for (final MapEntry<String, Object?> e in map.entries) {
      if (!validKeys.contains(e.key)) {
        throw _invalid(
          '$path 包含未声明的键：${e.key}。',
          'optimizer.unknown_map_key',
        );
      }
      out[e.key] = _requireSafeInt(e.value, '$path.${e.key}', min: min);
    }
    return out;
  }

  static ShebaError _invalid(String summary, String causeCode) => ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: summary,
        causeCode: causeCode,
      );
}

final class _BondInterval {
  const _BondInterval({
    required this.choiceId,
    required this.min,
    required this.before,
  });

  final String choiceId;
  final int min;
  final int? before;
}

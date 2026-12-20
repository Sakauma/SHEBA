// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:math' as math;

import 'package:sheba_contracts/sheba_contracts.dart';

import '../snapshot.dart';
import 'models.dart';

/// Pure whitelist normalizer (`normalize(sourceDocument, context) -> SnapshotDraft`).
///
/// Key invariants:
/// - Whitelist-only field extraction: all unrecognized/sensitive fields (`usk`,
///   `appname`, `birthDay`, `message`, etc.) are discarded in memory.
/// - Never coerces omitted fields to `0`; distinguishes `DataPresent(0)` from
///   `DataMissing(reason)`.
/// - Enforces single-account `userId` consistency across all tables.
/// - Cross-checks `stone` vs `freeStone + chargeStone` without ever summing
///   total stone with its components.
/// - Avoids double-counting currencies already authoritative in `userGame`.
final class CaptureNormalizer {
  const CaptureNormalizer._();

  static const String _mashSvtId = '800100';
  static const int _withdrawalStatusBit = 4;
  static const int _lockStatusBit = 1;

  static const List<String> _supportedEventTables = <String>[
    'userEvent',
    'userBoxGacha',
    'userShop',
    'userEventPoint',
    'userEventMission',
  ];

  static SnapshotDraft normalize(
    SourceDocument doc, {
    ImportParseContext context = const ImportParseContext(),
  }) {
    final body = doc.body;
    final issues = <ImportIssue>[];
    final importedAtUtc = (context.importedAtUtc ?? DateTime.now().toUtc()).toUtc();

    // 1. Validate & extract canonical `userGame` identity and header stats.
    final userGameList = _readOptionalTable(body, 'userGame', issues);
    if (userGameList == null || userGameList.isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '快照缺少 userGame 账号身份信息，无法建立归属。',
        nextAction: '请选择包含完整 userGame 表的登录导出文件。',
        causeCode: 'import.missing_identity',
      );
    }

    final primaryUserGame = userGameList.first;
    final gameUserId = _requireDecimalId(
      primaryUserGame['userId'],
      fieldPath: 'userGame[0].userId',
      missingCauseCode: 'import.missing_identity',
      missingSummary: 'userGame 缺少有效的数字账号 ID（userId）。',
    );

    // Ensure no multiple accounts appear inside `userGame` or any other table.
    for (var i = 1; i < userGameList.length; i++) {
      _assertConsistentUserId(
        userGameList[i]['userId'],
        expected: gameUserId,
        fieldPath: 'userGame[$i].userId',
      );
    }

    final appUid = _readOptionalDecimalId(
      primaryUserGame['appuid'],
      fieldPath: 'userGame[0].appuid',
    );
    final rawName = primaryUserGame['name'];
    final masterName = rawName is String && rawName.trim().isNotEmpty
        ? rawName.trim()
        : null;

    final masterLv = _readOptionalNonNegativeInt(
      primaryUserGame,
      'lv',
      fieldPath: 'userGame[0].lv',
    );
    final qp = _readOptionalNonNegativeInt(
      primaryUserGame,
      'qp',
      fieldPath: 'userGame[0].qp',
    );
    final freeStone = _readOptionalNonNegativeInt(
      primaryUserGame,
      'freeStone',
      fieldPath: 'userGame[0].freeStone',
    );
    final chargeStone = _readOptionalNonNegativeInt(
      primaryUserGame,
      'chargeStone',
      fieldPath: 'userGame[0].chargeStone',
    );
    final totalStone = _readOptionalNonNegativeInt(
      primaryUserGame,
      'stone',
      fieldPath: 'userGame[0].stone',
    );
    final manaPrism = _readOptionalNonNegativeInt(
      primaryUserGame,
      'mana',
      fieldPath: 'userGame[0].mana',
    );
    final rarePrism = _readOptionalNonNegativeInt(
      primaryUserGame,
      'rarePri',
      fieldPath: 'userGame[0].rarePri',
    );
    final actMax = _readOptionalNonNegativeInt(
      primaryUserGame,
      'actMax',
      fieldPath: 'userGame[0].actMax',
    );

    // Cross-check total stone vs free + charge without ever summing all three.
    int? stoneConflictDelta;
    if (totalStone.isPresent && freeStone.isPresent && chargeStone.isPresent) {
      final expectedSum = freeStone.valueOrNull! + chargeStone.valueOrNull!;
      final actualTotal = totalStone.valueOrNull!;
      if (actualTotal != expectedSum) {
        stoneConflictDelta = actualTotal - expectedSum;
        issues.add(
          ImportIssue(
            code: 'import.stone_sum_mismatch',
            severity: ImportIssueSeverity.warning,
            summary:
                '总圣晶石（$actualTotal）与免费石（${freeStone.valueOrNull}）+ 付费石（${chargeStone.valueOrNull}）之和不一致，已保留原值待核对。',
            fieldPath: 'userGame[0].stone',
            detail: 'delta=$stoneConflictDelta',
          ),
        );
      }
    }

    // 2. `userLogin` (preserve raw counts & timestamp).
    final userLoginList = _readOptionalTable(body, 'userLogin', issues);
    var totalLoginCount = const DataPresence<int>.missing(
      reason: 'table_omitted:userLogin',
    );
    var seqLoginCount = const DataPresence<int>.missing(
      reason: 'table_omitted:userLogin',
    );
    DateTime? lastLoginAtUtc;
    if (userLoginList != null && userLoginList.isNotEmpty) {
      final login = userLoginList.first;
      _assertConsistentUserId(
        login['userId'],
        expected: gameUserId,
        fieldPath: 'userLogin[0].userId',
      );
      totalLoginCount = _readOptionalNonNegativeInt(
        login,
        'totalLoginCount',
        fieldPath: 'userLogin[0].totalLoginCount',
      );
      seqLoginCount = _readOptionalNonNegativeInt(
        login,
        'seqLoginCount',
        fieldPath: 'userLogin[0].seqLoginCount',
      );
      lastLoginAtUtc = _readOptionalUnixSeconds(login['lastLoginAt']);
    }

    // 3. Authoritative currency map from `userGame` to prevent double counting.
    final authoritativeCurrencies = <String, DataPresence<int>>{
      'qp': qp,
      'stone': totalStone,
      'manaPrism': manaPrism,
      'rarePrism': rarePrism,
    };

    // 4. Inventory (`userItem` + `userSvtCoin` + `userEquip`).
    final inventoryByKey = <String, SnapshotInventoryEntry>{};
    final userItemList = _readOptionalTable(body, 'userItem', issues);
    if (userItemList != null) {
      for (var i = 0; i < userItemList.length; i++) {
        final row = userItemList[i];
        _assertConsistentUserId(
          row['userId'],
          expected: gameUserId,
          fieldPath: 'userItem[$i].userId',
        );
        final itemId = _requireDecimalId(
          row['itemId'],
          fieldPath: 'userItem[$i].itemId',
        );
        final qty = _readOptionalNonNegativeInt(
          row,
          'num',
          fieldPath: 'userItem[$i].num',
        );
        final authCurrencyKey =
            context.catalogClassifier.authoritativeUserGameCurrencyForItem(
          itemId,
        );
        if (authCurrencyKey != null &&
            authoritativeCurrencies[authCurrencyKey]!.isPresent) {
          final authVal = authoritativeCurrencies[authCurrencyKey]!.valueOrNull;
          if (qty.isPresent && qty.valueOrNull != authVal) {
            issues.add(
              ImportIssue(
                code: 'import.currency_duplicate_conflict',
                severity: ImportIssueSeverity.warning,
                summary:
                    '货币项 $authCurrencyKey 在 userItem 中的数值（${qty.valueOrNull}）与 userGame 权威值（$authVal）不同，已采用 userGame 权威值。',
                fieldPath: 'userItem[$i]',
              ),
            );
          }
          continue;
        }
        inventoryByKey[itemId.value] = SnapshotInventoryEntry(
          itemId: itemId,
          quantity: qty,
          itemKind: context.catalogClassifier.classifyItem(itemId),
          sourceTable: 'userItem',
        );
      }
    }

    final userSvtCoinList = _readOptionalTable(body, 'userSvtCoin', issues);
    if (userSvtCoinList != null) {
      for (var i = 0; i < userSvtCoinList.length; i++) {
        final row = userSvtCoinList[i];
        _assertConsistentUserId(
          row['userId'],
          expected: gameUserId,
          fieldPath: 'userSvtCoin[$i].userId',
        );
        final svtId = _requireDecimalId(
          row['svtId'],
          fieldPath: 'userSvtCoin[$i].svtId',
        );
        final qty = _readOptionalNonNegativeInt(
          row,
          'num',
          fieldPath: 'userSvtCoin[$i].num',
        );
        // Collision-free 16-digit decimal namespace strictly above FGO itemIds.
        final coinItemKey = DecimalId('990001${svtId.value.padLeft(10, '0')}');
        inventoryByKey[coinItemKey.value] = SnapshotInventoryEntry(
          itemId: coinItemKey,
          quantity: qty,
          itemKind: InventoryItemKind.svtCoin,
          sourceTable: 'userSvtCoin:${svtId.value}',
        );
      }
    }

    final userEquipList = _readOptionalTable(body, 'userEquip', issues);
    if (userEquipList != null) {
      for (var i = 0; i < userEquipList.length; i++) {
        final row = userEquipList[i];
        _assertConsistentUserId(
          row['userId'],
          expected: gameUserId,
          fieldPath: 'userEquip[$i].userId',
        );
        final equipId = _requireDecimalId(
          row['equipId'],
          fieldPath: 'userEquip[$i].equipId',
        );
        final lv = _readOptionalNonNegativeInt(
          row,
          'lv',
          fieldPath: 'userEquip[$i].lv',
        );
        final equipKey = DecimalId('990002${equipId.value.padLeft(10, '0')}');
        inventoryByKey[equipKey.value] = SnapshotInventoryEntry(
          itemId: equipKey,
          quantity: lv,
          itemKind: InventoryItemKind.mysticCode,
          sourceTable: 'userEquip:${equipId.value}',
        );
      }
    }

    // 5. Aux tables for `userSvt` / `userSvtStorage`.
    final grandUserSvtIds = <String>{};
    final grandSvtIds = <String>{};
    final userSvtGrandList = _readOptionalTable(body, 'userSvtGrand', issues);
    if (userSvtGrandList != null) {
      for (var i = 0; i < userSvtGrandList.length; i++) {
        final row = userSvtGrandList[i];
        _assertConsistentUserId(
          row['userId'],
          expected: gameUserId,
          fieldPath: 'userSvtGrand[$i].userId',
        );
        final uSvtId = _readOptionalDecimalId(
          row['userSvtId'],
          fieldPath: 'userSvtGrand[$i].userSvtId',
        );
        final svtId = _readOptionalDecimalId(
          row['svtId'],
          fieldPath: 'userSvtGrand[$i].svtId',
        );
        if (uSvtId != null) {
          grandUserSvtIds.add(uSvtId.value);
        } else if (svtId != null) {
          grandSvtIds.add(svtId.value);
        }
      }
    }

    final appendUnlockBySvtId = <String, int>{};
    final appendUnlockList =
        _readOptionalTable(body, 'userSvtAppendPassiveSkill', issues);
    if (appendUnlockList != null) {
      for (var i = 0; i < appendUnlockList.length; i++) {
        final row = appendUnlockList[i];
        _assertConsistentUserId(
          row['userId'],
          expected: gameUserId,
          fieldPath: 'userSvtAppendPassiveSkill[$i].userId',
        );
        final svtId = _requireDecimalId(
          row['svtId'],
          fieldPath: 'userSvtAppendPassiveSkill[$i].svtId',
        );
        final nums = _readIntList(row['unlockNums']);
        var mask = 0;
        for (final n in nums) {
          if (n >= 1 && n <= 30) {
            mask |= 1 << (n - 1);
          }
        }
        appendUnlockBySvtId[svtId.value] = mask;
      }
    }

    final appendLvsByInstanceId = <String, List<int>>{};
    final appendLvList =
        _readOptionalTable(body, 'userSvtAppendPassiveSkillLv', issues);
    if (appendLvList != null) {
      for (var i = 0; i < appendLvList.length; i++) {
        final row = appendLvList[i];
        final instanceId = _requireDecimalId(
          row['userSvtId'],
          fieldPath: 'userSvtAppendPassiveSkillLv[$i].userSvtId',
        );
        final nums = _readIntList(row['appendPassiveSkillNums']);
        final lvs = _readIntList(row['appendPassiveSkillLvs']);
        final maxSlot = nums.isEmpty
            ? 5
            : math.max(5, nums.reduce(math.max));
        final slots = List<int>.filled(maxSlot, 0);
        final pairCount = math.min(nums.length, lvs.length);
        for (var j = 0; j < pairCount; j++) {
          final slotNum = nums[j];
          if (slotNum >= 1 && slotNum <= slots.length) {
            slots[slotNum - 1] = lvs[j];
          }
        }
        appendLvsByInstanceId[instanceId.value] = slots;
      }
    }

    final ccIdByUserCcId = <String, int>{};
    final userCcList = _readOptionalTable(body, 'userCommandCode', issues);
    if (userCcList != null) {
      for (var i = 0; i < userCcList.length; i++) {
        final row = userCcList[i];
        final id = _readOptionalDecimalId(
          row['id'],
          fieldPath: 'userCommandCode[$i].id',
        );
        final ccId = _asInt(row['commandCodeId']);
        if (id != null && ccId != null) {
          ccIdByUserCcId[id.value] = ccId;
        }
      }
    }

    final cmdCodesBySvtId = <String, List<int?>>{};
    final userSvtCcList = _readOptionalTable(body, 'userSvtCommandCode', issues);
    if (userSvtCcList != null) {
      for (var i = 0; i < userSvtCcList.length; i++) {
        final row = userSvtCcList[i];
        _assertConsistentUserId(
          row['userId'],
          expected: gameUserId,
          fieldPath: 'userSvtCommandCode[$i].userId',
        );
        final svtId = _requireDecimalId(
          row['svtId'],
          fieldPath: 'userSvtCommandCode[$i].svtId',
        );
        final rawIds = row['userCommandCodeIds'];
        if (rawIds is List<Object?>) {
          cmdCodesBySvtId[svtId.value] = <int?>[
            for (final rawId in rawIds)
              rawId == null || rawId.toString() == '0'
                  ? null
                  : ccIdByUserCcId[rawId.toString()],
          ];
        }
      }
    }

    final cmdCardStrengthenBySvtId = <String, List<int>>{};
    final userSvtCmdCardList =
        _readOptionalTable(body, 'userSvtCommandCard', issues);
    if (userSvtCmdCardList != null) {
      for (var i = 0; i < userSvtCmdCardList.length; i++) {
        final row = userSvtCmdCardList[i];
        _assertConsistentUserId(
          row['userId'],
          expected: gameUserId,
          fieldPath: 'userSvtCommandCard[$i].userId',
        );
        final svtId = _requireDecimalId(
          row['svtId'],
          fieldPath: 'userSvtCommandCard[$i].svtId',
        );
        final params = _readIntList(row['commandCardParam']);
        cmdCardStrengthenBySvtId[svtId.value] = List<int>.generate(
          5,
          (idx) => idx < params.length ? params[idx] ~/ 20 : 0,
          growable: false,
        );
      }
    }

    // 6. `userSvt` and `userSvtStorage` (multi-instance preservation).
    final ownedCards = <SnapshotOwnedCardEntry>[];
    final seenInstances = <String>{};

    void ingestCardTable(
      List<Map<String, Object?>>? table, {
      required String tableName,
      required bool inStorage,
    }) {
      if (table == null) {
        return;
      }
      for (var i = 0; i < table.length; i++) {
        final row = table[i];
        _assertConsistentUserId(
          row['userId'],
          expected: gameUserId,
          fieldPath: '$tableName[$i].userId',
        );
        final statusFlags = _asInt(row['status']) ?? 0;
        // Exclude withdrawn cards (`UserSvtStatusFlag.withdrawal == 4`).
        if ((statusFlags & _withdrawalStatusBit) != 0) {
          continue;
        }
        final instanceId = _requireDecimalId(
          row['id'],
          fieldPath: '$tableName[$i].id',
        );
        final svtId = _requireDecimalId(
          row['svtId'],
          fieldPath: '$tableName[$i].svtId',
        );
        if (!seenInstances.add(instanceId.value)) {
          continue;
        }

        final isLockRaw = _asInt(row['isLock']);
        final isLocked = isLockRaw != null
            ? isLockRaw == 1
            : (statusFlags & _lockStatusBit) != 0;

        final transformVal = _asInt(row['transformVal']) ?? 0;
        final dispLimit1 = _asInt(row['dispLimitCount']) ?? 0;
        final dispLimit2 = _asInt(row['dispLimitCount2']) ?? 0;
        final effectiveDispLimit =
            transformVal == 1 && row['dispLimitCount2'] != null
                ? dispLimit2
                : dispLimit1;

        final isGrand = grandUserSvtIds.contains(instanceId.value) ||
            (!inStorage && grandSvtIds.contains(svtId.value));

        ownedCards.add(
          SnapshotOwnedCardEntry(
            instanceId: instanceId,
            svtId: svtId,
            cardKind: context.catalogClassifier.classifyCard(svtId),
            inStorage: inStorage,
            statusFlags: statusFlags,
            isLocked: isLocked,
            isGrand: isGrand,
            lv: _requireNonNegativeOrDefault(
              row['lv'],
              fallback: 1,
              fieldPath: '$tableName[$i].lv',
            ),
            limitCount: _requireNonNegativeOrDefault(
              row['limitCount'],
              fallback: 0,
              fieldPath: '$tableName[$i].limitCount',
            ),
            dispLimitCount: effectiveDispLimit,
            transformVal: transformVal,
            dispLimitCount2: dispLimit2,
            skillLv1: _requireNonNegativeOrDefault(
              row['skillLv1'],
              fallback: 1,
              fieldPath: '$tableName[$i].skillLv1',
            ),
            skillLv2: _requireNonNegativeOrDefault(
              row['skillLv2'],
              fallback: 0,
              fieldPath: '$tableName[$i].skillLv2',
            ),
            skillLv3: _requireNonNegativeOrDefault(
              row['skillLv3'],
              fallback: 0,
              fieldPath: '$tableName[$i].skillLv3',
            ),
            npLv: _requireNonNegativeOrDefault(
              row['treasureDeviceLv1'],
              fallback: 1,
              fieldPath: '$tableName[$i].treasureDeviceLv1',
            ),
            grailExceedCount: _requireNonNegativeOrDefault(
              row['exceedCount'],
              fallback: 0,
              fieldPath: '$tableName[$i].exceedCount',
            ),
            adjustHp: _requireNonNegativeOrDefault(
              row['adjustHp'],
              fallback: 0,
              fieldPath: '$tableName[$i].adjustHp',
            ),
            adjustAtk: _requireNonNegativeOrDefault(
              row['adjustAtk'],
              fallback: 0,
              fieldPath: '$tableName[$i].adjustAtk',
            ),
            appendUnlockMask: appendUnlockBySvtId[svtId.value] ?? 0,
            appendLvs: appendLvsByInstanceId[instanceId.value] ?? const <int>[],
            cmdCodes: cmdCodesBySvtId[svtId.value] ?? const <int?>[],
            cmdCardStrengthen:
                cmdCardStrengthenBySvtId[svtId.value] ?? const <int>[],
            createdAtUtc: _readOptionalUnixSeconds(row['createdAt']),
          ),
        );
      }
    }

    final userSvtList = _readOptionalTable(body, 'userSvt', issues);
    final userSvtStorageList =
        _readOptionalTable(body, 'userSvtStorage', issues);
    ingestCardTable(userSvtList, tableName: 'userSvt', inStorage: false);
    ingestCardTable(
      userSvtStorageList,
      tableName: 'userSvtStorage',
      inStorage: true,
    );

    // 7. `userSvtCollection` (shared bond per `svtId`; NEVER coerce missing -> 0!).
    final bondsByGroup = <String, SnapshotBondEntry>{};
    final collectionList =
        _readOptionalTable(body, 'userSvtCollection', issues);
    if (collectionList != null) {
      for (var i = 0; i < collectionList.length; i++) {
        final row = collectionList[i];
        _assertConsistentUserId(
          row['userId'],
          expected: gameUserId,
          fieldPath: 'userSvtCollection[$i].userId',
        );
        final svtId = _requireDecimalId(
          row['svtId'],
          fieldPath: 'userSvtCollection[$i].svtId',
        );
        final status = _asInt(row['status']) ?? 0;
        if (status != 2) {
          continue;
        }
        if (context.catalogClassifier.classifyCard(svtId) ==
            OwnedCardKind.craftEssence) {
          continue;
        }
        final points = _readOptionalNonNegativeInt(
          row,
          'friendship',
          fieldPath: 'userSvtCollection[$i].friendship',
        );
        final rank = _readOptionalNonNegativeInt(
          row,
          'friendshipRank',
          fieldPath: 'userSvtCollection[$i].friendshipRank',
        );
        final exceedCount = _readOptionalNonNegativeInt(
          row,
          'friendshipExceedCount',
          fieldPath: 'userSvtCollection[$i].friendshipExceedCount',
        );

        final DataPresence<int> unlockedMaxRank;
        final String? unlockedRankSource;
        if (rank.isPresent && exceedCount.isPresent) {
          final baseCap = svtId.value == _mashSvtId ? 5 : 10;
          unlockedMaxRank = DataPresence<int>.present(
            math.max(rank.valueOrNull!, baseCap + exceedCount.valueOrNull!),
          );
          unlockedRankSource = svtId.value == _mashSvtId
              ? 'mash5+exceed'
              : 'default10+exceed';
        } else {
          unlockedMaxRank = const DataPresence<int>.missing(
            reason: 'missing_rank_or_exceed_count',
          );
          unlockedRankSource = null;
        }

        if (!points.isPresent ||
            !rank.isPresent ||
            !exceedCount.isPresent) {
          issues.add(
            ImportIssue(
              code: 'import.bond_fields_missing',
              severity: ImportIssueSeverity.warning,
              summary:
                  '从者 ${svtId.value} 缺少精确羁绊点数或上限字段，已标记为缺失并退出精确羁绊计算。',
              fieldPath: 'userSvtCollection[$i]',
            ),
          );
        }

        final costumeIds = List<int>.of(_readIntList(row['costumeIds']))
          ..sort((a, b) => a.abs().compareTo(b.abs()));

        bondsByGroup[svtId.value] = SnapshotBondEntry(
          bondGroupId: svtId,
          svtId: svtId,
          status: status,
          points: points,
          rank: rank,
          exceedCount: exceedCount,
          unlockedMaxRank: unlockedMaxRank,
          unlockedRankSource: unlockedRankSource,
          costumeIds: costumeIds,
        );
      }
    }

    // 8. `userGacha` (explicit raw counters only; deduplicated by `gachaId`).
    final gachaById = <String, SnapshotGachaEntry>{};
    final userGachaList = _readOptionalTable(body, 'userGacha', issues);
    if (userGachaList != null) {
      for (var i = 0; i < userGachaList.length; i++) {
        final row = userGachaList[i];
        _assertConsistentUserId(
          row['userId'],
          expected: gameUserId,
          fieldPath: 'userGacha[$i].userId',
        );
        final gachaId = _requireDecimalId(
          row['gachaId'],
          fieldPath: 'userGacha[$i].gachaId',
        );
        final numPresence = _readOptionalNonNegativeInt(
          row,
          'num',
          fieldPath: 'userGacha[$i].num',
        );
        gachaById[gachaId.value] = SnapshotGachaEntry(
          gachaId: gachaId,
          num: numPresence.valueOrNull ?? 0,
          freeDrawAtUtc: _readOptionalUnixSeconds(row['freeDrawAt']),
          status: _asInt(row['status']) ?? 0,
          createdAtUtc: _readOptionalUnixSeconds(row['createdAt']),
          updatedAtUtc: _readOptionalUnixSeconds(row['updatedAt']),
        );
      }
    }
    final gachaRecords = gachaById.values.toList(growable: false);

    // 9. Whitelisted event progress counters.
    final eventProgress = <SnapshotEventProgressEntry>[];
    final seenEventKeys = <String>{};
    for (final tableName in _supportedEventTables) {
      final table = _readOptionalTable(body, tableName, issues);
      if (table == null) {
        continue;
      }
      for (var i = 0; i < table.length; i++) {
        final row = table[i];
        _assertConsistentUserId(
          row['userId'],
          expected: gameUserId,
          fieldPath: '$tableName[$i].userId',
        );
        var recordKey = _extractEventRecordKey(tableName, row, i);
        if (!seenEventKeys.add('$tableName::$recordKey')) {
          recordKey = '$recordKey#$i';
          seenEventKeys.add('$tableName::$recordKey');
        }
        final whitelisted = <String, Object?>{};
        for (final key in const <String>[
          'eventId',
          'boxGachaId',
          'shopId',
          'missionId',
          'groupId',
          'value',
          'num',
          'boxIndex',
          'flag',
          'updatedAt',
        ]) {
          if (row.containsKey(key) && row[key] != null) {
            whitelisted[key] = row[key];
          }
        }
        eventProgress.add(
          SnapshotEventProgressEntry(
            tableName: tableName,
            recordKey: recordKey,
            payloadJson: jsonEncode(whitelisted),
          ),
        );
      }
    }

    // 10. Determine completeness.
    final isComplete = userItemList != null &&
        userSvtList != null &&
        collectionList != null;
    if (!isComplete) {
      final missing = <String>[
        if (userItemList == null) 'userItem',
        if (userSvtList == null) 'userSvt',
        if (collectionList == null) 'userSvtCollection',
      ];
      issues.add(
        ImportIssue(
          code: 'import.partial_tables',
          severity: ImportIssueSeverity.warning,
          summary: '快照缺少部分数据表（${missing.join('、')}），缺失表未归零。',
        ),
      );
    }

    final resolvedRegion = context.confirmedRegion ?? doc.inferredRegion;
    final resolvedChannel = context.confirmedChannel ?? doc.inferredChannel;

    return SnapshotDraft(
      gameUserId: gameUserId,
      appUid: appUid,
      inferredRegion: doc.inferredRegion,
      inferredChannel: doc.inferredChannel,
      resolvedRegion: resolvedRegion,
      resolvedChannel: resolvedChannel,
      unsupportedRegionCode: doc.unsupportedRegionCode,
      serverAtUtc: doc.serverAtUtc,
      importedAtUtc: importedAtUtc,
      sourceKind: context.sourceKind,
      sourceVersion: context.sourceVersion,
      dataVersion: context.dataVersion,
      completeness: isComplete
          ? SnapshotCompleteness.complete
          : SnapshotCompleteness.partial,
      wireFormat: doc.wireFormat,
      envelopeKind: doc.envelopeKind,
      masterName: masterName,
      masterLv: masterLv,
      qp: qp,
      freeStone: freeStone,
      chargeStone: chargeStone,
      totalStone: totalStone,
      stoneConflictDelta: stoneConflictDelta,
      manaPrism: manaPrism,
      rarePrism: rarePrism,
      actMax: actMax,
      totalLoginCount: totalLoginCount,
      seqLoginCount: seqLoginCount,
      lastLoginAtUtc: lastLoginAtUtc,
      inventory: inventoryByKey.values.toList(growable: false),
      ownedCards: ownedCards,
      bonds: bondsByGroup.values.toList(growable: false),
      gachaRecords: gachaRecords,
      eventProgress: eventProgress,
      normalizationIssues: issues,
    );
  }

  static List<Map<String, Object?>>? _readOptionalTable(
    Map<String, Object?> body,
    String key,
    List<ImportIssue> issues,
  ) {
    if (!body.containsKey(key) || body[key] == null) {
      return null;
    }
    final raw = body[key];
    if (raw is! List<Object?>) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '数据表「$key」格式异常，期望为列表。',
        causeCode: 'import.invalid_table_type',
      );
    }
    final rows = <Map<String, Object?>>[];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map<Object?, Object?>) {
        issues.add(
          ImportIssue(
            code: 'import.malformed_row_skipped',
            severity: ImportIssueSeverity.warning,
            summary: '跳过格式异常的数据行 $key[$i]。',
            fieldPath: '$key[$i]',
          ),
        );
        continue;
      }
      rows.add(<String, Object?>{
        for (final entry in item.entries) '${entry.key}': entry.value,
      });
    }
    return rows;
  }

  static DecimalId _requireDecimalId(
    Object? raw, {
    required String fieldPath,
    String missingCauseCode = 'import.invalid_identifier',
    String? missingSummary,
  }) {
    if (raw == null) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: missingSummary ?? '字段 $fieldPath 缺失。',
        causeCode: missingCauseCode,
      );
    }
    final text = raw.toString().trim();
    try {
      return DecimalId(text);
    } on FormatException {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: missingSummary ?? '字段 $fieldPath 必须为纯十进制数字字符串。',
        diagnosticDetail: 'field=$fieldPath',
        causeCode: missingCauseCode,
      );
    }
  }

  static DecimalId? _readOptionalDecimalId(
    Object? raw, {
    required String fieldPath,
  }) {
    if (raw == null) {
      return null;
    }
    final text = raw.toString().trim();
    if (text.isEmpty) {
      return null;
    }
    try {
      return DecimalId(text);
    } on FormatException {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '字段 $fieldPath 必须为纯十进制数字字符串。',
        causeCode: 'import.invalid_identifier',
      );
    }
  }

  static void _assertConsistentUserId(
    Object? rawUserId, {
    required DecimalId expected,
    required String fieldPath,
  }) {
    if (rawUserId == null) {
      return;
    }
    final text = rawUserId.toString().trim();
    if (text.isEmpty || text == '0') {
      return;
    }
    if (text != expected.value) {
      throw ShebaError(
        kind: ShebaFailureKind.inputConflict,
        summary: '导出文件中混入了多个不同账号的数据，已拒绝导入。',
        nextAction: '请确保每个导出文件仅对应单个游戏账号。',
        diagnosticDetail: 'field=$fieldPath',
        causeCode: 'import.mixed_accounts_rejected',
      );
    }
  }

  static DataPresence<int> _readOptionalNonNegativeInt(
    Map<String, Object?> map,
    String key, {
    required String fieldPath,
  }) {
    if (!map.containsKey(key) || map[key] == null) {
      return DataPresence<int>.missing(reason: 'field_omitted:$key');
    }
    final parsed = _asInt(map[key]);
    if (parsed == null) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '字段 $fieldPath 数值格式无效。',
        causeCode: 'import.invalid_number',
      );
    }
    if (parsed < 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '字段 $fieldPath 不允许为负数（$parsed）。',
        causeCode: 'import.negative_quantity',
      );
    }
    return DataPresence<int>.present(parsed);
  }

  static int _requireNonNegativeOrDefault(
    Object? raw, {
    required int fallback,
    required String fieldPath,
  }) {
    if (raw == null) {
      return fallback;
    }
    final parsed = _asInt(raw);
    if (parsed == null) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '字段 $fieldPath 数值格式无效。',
        causeCode: 'import.invalid_number',
      );
    }
    if (parsed < 0) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: '字段 $fieldPath 不允许为负数（$parsed）。',
        causeCode: 'import.negative_quantity',
      );
    }
    return parsed;
  }

  static int? _asInt(Object? raw) {
    if (raw is int) {
      return raw;
    }
    if (raw is num && raw.truncateToDouble() == raw.toDouble()) {
      return raw.toInt();
    }
    if (raw is String) {
      return int.tryParse(raw.trim());
    }
    return null;
  }

  static DateTime? _readOptionalUnixSeconds(Object? raw) {
    final seconds = _asInt(raw);
    if (seconds == null || seconds <= 0) {
      return null;
    }
    return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
  }

  static List<int> _readIntList(Object? raw) {
    if (raw is! List<Object?>) {
      return const <int>[];
    }
    final out = <int>[];
    for (final item in raw) {
      final parsed = _asInt(item);
      if (parsed != null) {
        out.add(parsed);
      }
    }
    return out;
  }

  static String _extractEventRecordKey(
    String tableName,
    Map<String, Object?> row,
    int index,
  ) {
    final parts = <String>[
      if (row['eventId'] != null) 'ev:${row['eventId']}',
      if (row['boxGachaId'] != null) 'box:${row['boxGachaId']}',
      if (row['shopId'] != null) 'shop:${row['shopId']}',
      if (row['missionId'] != null) 'mission:${row['missionId']}',
      if (row['groupId'] != null) 'grp:${row['groupId']}',
    ];
    return parts.isEmpty ? '$tableName#$index' : parts.join('|');
  }
}

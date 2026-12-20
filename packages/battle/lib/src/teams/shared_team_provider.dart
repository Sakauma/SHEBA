// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import 'share_parser.dart';

/// Multi-axis filter for searching local/imported shared teams
/// (`03-MODULES.md` § P6.01 #3).
final class SharedTeamFilter {
  const SharedTeamFilter({
    this.query,
    this.region,
    this.questId,
    this.servantId,
    this.hasSupport,
    this.mysticCodeId,
    this.hasOrderChange,
    this.maxTurns,
    this.requireActions = false,
  });

  final String? query;
  final Region? region;
  final DecimalId? questId;
  final DecimalId? servantId;
  final bool? hasSupport;
  final DecimalId? mysticCodeId;
  final bool? hasOrderChange;
  final int? maxTurns;
  final bool requireActions;
}

/// Paginated search output explicitly distinguishing local offline catalog
/// results from unconfigured online/short-code providers.
final class SharedTeamSearchPage {
  SharedTeamSearchPage({
    required List<SharedTeamRecord> items,
    required this.totalCount,
    required this.page,
    required this.pageSize,
    required this.isOfflineLocalOnly,
    required this.onlineStatusNote,
  }) : items = List<SharedTeamRecord>.unmodifiable(items);

  final List<SharedTeamRecord> items;
  final int totalCount;
  final int page;
  final int pageSize;
  final bool isOfflineLocalOnly;
  final String onlineStatusNote;

  bool get hasMore => (page + 1) * pageSize < totalCount;
}

/// Read-only shared-team search & resolution port (`03-MODULES.md` § P6.01 #2).
///
/// Account snapshots are NEVER transmitted to any provider.
abstract interface class SharedTeamProvider {
  Future<SharedTeamSearchPage> search(
    SharedTeamFilter filter, {
    int page = 0,
    int pageSize = 20,
  });

  Future<SharedTeamRecord?> detail(String recordId);

  Future<SharedTeamRecord> resolve(String rawInput);
}

/// Offline-first local shared-team provider backed by imported/local records.
///
/// Explicitly reports online search & short-code resolution as unconfigured
/// (`online_team_provider_unconfigured`) instead of pretending local search is
/// an online service.
final class LocalSharedTeamProvider implements SharedTeamProvider {
  LocalSharedTeamProvider({
    this.parser = const BattleShareParser(),
    List<SharedTeamRecord> initialRecords = const <SharedTeamRecord>[],
  }) {
    for (final SharedTeamRecord r in initialRecords) {
      addOrUpdate(r);
    }
  }

  final BattleShareParser parser;
  final Map<String, SharedTeamRecord> _byId = <String, SharedTeamRecord>{};
  final Map<String, String> _idByFingerprint = <String, String>{};

  static const String kOnlineUnconfiguredNote =
      '当前仅检索本地已导入配队目录；在线配队检索与短码解析未接入（不会上传账号快照）。';

  List<SharedTeamRecord> get allRecords =>
      List<SharedTeamRecord>.unmodifiable(_byId.values);

  /// Adds a record deduplicated by [SharedTeamRecord.contentFingerprint].
  SharedTeamRecord addOrUpdate(SharedTeamRecord record) {
    final String? existingId = _idByFingerprint[record.contentFingerprint];
    if (existingId != null && _byId.containsKey(existingId)) {
      return _byId[existingId]!;
    }
    _byId[record.recordId] = record;
    _idByFingerprint[record.contentFingerprint] = record.recordId;
    return record;
  }

  @override
  Future<SharedTeamSearchPage> search(
    SharedTeamFilter filter, {
    int page = 0,
    int pageSize = 20,
  }) async {
    final int safePage = page < 0 ? 0 : page;
    final int safeSize = pageSize <= 0 ? 20 : pageSize;
    final String? q = filter.query?.trim().toLowerCase();

    final List<SharedTeamRecord> matched = <SharedTeamRecord>[
      for (final SharedTeamRecord r in _byId.values)
        if (_matches(r, filter, q)) r,
    ];

    final int start = safePage * safeSize;
    final List<SharedTeamRecord> slice = start >= matched.length
        ? const <SharedTeamRecord>[]
        : matched.sublist(
            start,
            (start + safeSize) > matched.length
                ? matched.length
                : (start + safeSize),
          );

    return SharedTeamSearchPage(
      items: slice,
      totalCount: matched.length,
      page: safePage,
      pageSize: safeSize,
      isOfflineLocalOnly: true,
      onlineStatusNote: kOnlineUnconfiguredNote,
    );
  }

  @override
  Future<SharedTeamRecord?> detail(String recordId) async => _byId[recordId];

  @override
  Future<SharedTeamRecord> resolve(String rawInput) async {
    final String trimmed = rawInput.trim();
    // Explicitly classify short codes (e.g. 6-12 alphanumeric tokens without
    // JSON/URL/G/H4s markers) as requiring an unconfigured online resolver.
    if (RegExp(r'^[A-Za-z0-9_-]{4,16}$').hasMatch(trimmed) &&
        !trimmed.startsWith('G') &&
        !trimmed.startsWith('H4s')) {
      throw const ShebaError(
        kind: ShebaFailureKind.missingData,
        summary: '短码在线解析未接入',
        nextAction: '请改用本地 JSON、完整长链接、G 前缀或旧版 H4s 分享文本导入',
        causeCode: 'online_short_code_unconfigured',
      );
    }
    final SharedTeamRecord parsed = parser.parse(trimmed);
    return addOrUpdate(parsed);
  }

  bool _matches(
    SharedTeamRecord r,
    SharedTeamFilter f,
    String? lowerQuery,
  ) {
    if (f.region != null && r.region != null && r.region != f.region) {
      return false;
    }
    if (f.questId != null && r.questId != f.questId) return false;
    if (f.mysticCodeId != null && r.mysticCodeId != f.mysticCodeId) {
      return false;
    }
    if (f.hasSupport != null && r.hasSupport != f.hasSupport) return false;
    if (f.hasOrderChange != null && r.hasOrderChange != f.hasOrderChange) {
      return false;
    }
    if (f.maxTurns != null && r.turnCount > f.maxTurns!) return false;
    if (f.requireActions && !r.hasActions) return false;
    if (f.servantId != null &&
        !r.formation.any((s) => s.servantId == f.servantId)) {
      return false;
    }
    if (lowerQuery != null && lowerQuery.isNotEmpty) {
      final bool hitName = r.name.toLowerCase().contains(lowerQuery);
      final bool hitTag =
          r.tags.any((String t) => t.toLowerCase().contains(lowerQuery));
      final bool hitQuest =
          r.questId?.value.toLowerCase().contains(lowerQuery) ?? false;
      if (!hitName && !hitTag && !hitQuest) return false;
    }
    return true;
  }
}

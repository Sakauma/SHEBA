// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

import '../snapshot.dart';

/// Wire format detected strictly from payload content (never filename extension).
enum ImportWireFormat {
  plainJson('plain_json'),
  base64Json('base64_json');

  const ImportWireFormat(this.code);

  final String code;
}

/// Severity of a non-fatal or blocking diagnostic attached to an import draft.
enum ImportIssueSeverity {
  info('info'),
  warning('warning'),
  error('error');

  const ImportIssueSeverity(this.code);

  final String code;
}

/// Structured, actionable issue emitted by normalization or validation.
final class ImportIssue {
  const ImportIssue({
    required this.code,
    required this.severity,
    required this.summary,
    this.fieldPath,
    this.detail,
  });

  final String code;
  final ImportIssueSeverity severity;
  final String summary;
  final String? fieldPath;
  final String? detail;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ImportIssue &&
          other.code == code &&
          other.severity == severity &&
          other.summary == summary &&
          other.fieldPath == fieldPath &&
          other.detail == detail;

  @override
  int get hashCode => Object.hash(code, severity, summary, fieldPath, detail);
}

/// Pre-parse resource guardrails preventing OOM, zip bombs, and deep recursion.
final class ImportLimits {
  const ImportLimits({
    this.maxRawBytes = 32 * 1024 * 1024,
    this.maxDecodedBytes = 48 * 1024 * 1024,
    this.maxJsonDepth = 32,
    this.maxRecordsPerTable = 50000,
  });

  final int maxRawBytes;
  final int maxDecodedBytes;
  final int maxJsonDepth;
  final int maxRecordsPerTable;
}

/// Read-only catalog classification port used during normalization so
/// `packages/account` stays decoupled from `packages/game_data`.
abstract interface class ImportCatalogClassifier {
  OwnedCardKind classifyCard(DecimalId svtId);
  InventoryItemKind classifyItem(DecimalId itemId);

  /// Returns the canonical currency key (`qp`, `stone`, `manaPrism`, `rarePrism`)
  /// if [itemId] mirrors a currency whose authoritative value lives in `userGame`.
  String? authoritativeUserGameCurrencyForItem(DecimalId itemId);
}

/// Default classifier mapping standard FGO currency item IDs (`1`, `2`, `3`,
/// `18`) and explicit caller-supplied servant/CE/item ID sets.
///
/// Unrecognized IDs always resolve to `unknown` rather than being dropped.
final class CatalogIdSetClassifier implements ImportCatalogClassifier {
  const CatalogIdSetClassifier({
    this.servantIds = const <String>{},
    this.craftEssenceIds = const <String>{},
    this.knownItemIds = const <String>{},
  });

  static const String qpItemId = '1';
  static const String stoneItemId = '2';
  static const String manaPrismItemId = '3';
  static const String rarePrismItemId = '18';

  final Set<String> servantIds;
  final Set<String> craftEssenceIds;
  final Set<String> knownItemIds;

  @override
  OwnedCardKind classifyCard(DecimalId svtId) {
    if (servantIds.contains(svtId.value)) {
      return OwnedCardKind.servant;
    }
    if (craftEssenceIds.contains(svtId.value)) {
      return OwnedCardKind.craftEssence;
    }
    return OwnedCardKind.unknown;
  }

  @override
  InventoryItemKind classifyItem(DecimalId itemId) {
    if (knownItemIds.contains(itemId.value)) {
      return InventoryItemKind.item;
    }
    return InventoryItemKind.unknown;
  }

  @override
  String? authoritativeUserGameCurrencyForItem(DecimalId itemId) {
    return switch (itemId.value) {
      qpItemId => 'qp',
      stoneItemId => 'stone',
      manaPrismItemId => 'manaPrism',
      rarePrismItemId => 'rarePrism',
      _ => null,
    };
  }
}

/// Caller context passed to [CaptureNormalizer.normalize].
final class ImportParseContext {
  const ImportParseContext({
    this.confirmedRegion,
    this.confirmedChannel,
    this.dataVersion = 'unlinked',
    this.sourceKind = SnapshotSourceKind.manualFile,
    this.sourceVersion = 'p1.02',
    this.catalogClassifier = const CatalogIdSetClassifier(),
    this.catalogClassifiersByRegion,
    this.limits = const ImportLimits(),
    this.importedAtUtc,
    this.sourceFileName,
  });

  final Region? confirmedRegion;
  final AccountChannel? confirmedChannel;
  final String dataVersion;
  final SnapshotSourceKind sourceKind;
  final String sourceVersion;
  final ImportCatalogClassifier catalogClassifier;
  final Map<Region, ImportCatalogClassifier>? catalogClassifiersByRegion;
  final ImportLimits limits;
  final DateTime? importedAtUtc;

  /// Optional basename checked only against forbidden credential filenames
  /// (`auth.json`, `auth_full.json`); never used to guess region or wire format.
  final String? sourceFileName;

  ImportParseContext withCatalogClassifier(
    ImportCatalogClassifier classifier,
  ) {
    return ImportParseContext(
      confirmedRegion: confirmedRegion,
      confirmedChannel: confirmedChannel,
      dataVersion: dataVersion,
      sourceKind: sourceKind,
      sourceVersion: sourceVersion,
      catalogClassifier: classifier,
      catalogClassifiersByRegion: catalogClassifiersByRegion,
      limits: limits,
      importedAtUtc: importedAtUtc,
      sourceFileName: sourceFileName,
    );
  }
}

/// Decoded, unwrapped, limit-checked source payload produced by [CaptureDecoder].
final class SourceDocument {
  SourceDocument({
    required this.wireFormat,
    required this.hadBom,
    required this.wasCompressed,
    required this.envelopeKind,
    required this.rawByteLength,
    required this.decodedByteLength,
    required Map<String, Object?> body,
    this.serverAtUtc,
    this.inferredRegion,
    this.inferredChannel,
    this.unsupportedRegionCode,
  }) : body = Map<String, Object?>.unmodifiable(body);

  final ImportWireFormat wireFormat;
  final bool hadBom;
  final bool wasCompressed;
  final String envelopeKind;
  final int rawByteLength;
  final int decodedByteLength;
  final DateTime? serverAtUtc;
  final Map<String, Object?> body;
  final Region? inferredRegion;
  final AccountChannel? inferredChannel;
  final String? unsupportedRegionCode;
}

/// Whitelist-normalized account snapshot draft awaiting validation and commit.
final class SnapshotDraft {
  SnapshotDraft({
    required this.gameUserId,
    required this.importedAtUtc,
    required this.sourceKind,
    required this.sourceVersion,
    required this.dataVersion,
    required this.completeness,
    required this.wireFormat,
    required this.envelopeKind,
    this.appUid,
    this.inferredRegion,
    this.inferredChannel,
    this.resolvedRegion,
    this.resolvedChannel,
    this.unsupportedRegionCode,
    this.serverAtUtc,
    this.masterName,
    this.masterLv = const DataPresence<int>.missing(),
    this.qp = const DataPresence<int>.missing(),
    this.freeStone = const DataPresence<int>.missing(),
    this.chargeStone = const DataPresence<int>.missing(),
    this.totalStone = const DataPresence<int>.missing(),
    this.stoneConflictDelta,
    this.manaPrism = const DataPresence<int>.missing(),
    this.rarePrism = const DataPresence<int>.missing(),
    this.actMax = const DataPresence<int>.missing(),
    this.totalLoginCount = const DataPresence<int>.missing(),
    this.seqLoginCount = const DataPresence<int>.missing(),
    this.lastLoginAtUtc,
    List<SnapshotInventoryEntry> inventory = const <SnapshotInventoryEntry>[],
    List<SnapshotOwnedCardEntry> ownedCards = const <SnapshotOwnedCardEntry>[],
    List<SnapshotBondEntry> bonds = const <SnapshotBondEntry>[],
    List<SnapshotGachaEntry> gachaRecords = const <SnapshotGachaEntry>[],
    List<SnapshotEventProgressEntry> eventProgress =
        const <SnapshotEventProgressEntry>[],
    List<ImportIssue> normalizationIssues = const <ImportIssue>[],
  })  : inventory = List<SnapshotInventoryEntry>.unmodifiable(inventory),
        ownedCards = List<SnapshotOwnedCardEntry>.unmodifiable(ownedCards),
        bonds = List<SnapshotBondEntry>.unmodifiable(bonds),
        gachaRecords = List<SnapshotGachaEntry>.unmodifiable(gachaRecords),
        eventProgress = List<SnapshotEventProgressEntry>.unmodifiable(
          eventProgress,
        ),
        normalizationIssues =
            List<ImportIssue>.unmodifiable(normalizationIssues);

  final DecimalId gameUserId;
  final DecimalId? appUid;
  final Region? inferredRegion;
  final AccountChannel? inferredChannel;
  final Region? resolvedRegion;
  final AccountChannel? resolvedChannel;
  final String? unsupportedRegionCode;
  final DateTime? serverAtUtc;
  final DateTime importedAtUtc;
  final SnapshotSourceKind sourceKind;
  final String sourceVersion;
  final String dataVersion;
  final SnapshotCompleteness completeness;
  final ImportWireFormat wireFormat;
  final String envelopeKind;
  final String? masterName;
  final DataPresence<int> masterLv;
  final DataPresence<int> qp;
  final DataPresence<int> freeStone;
  final DataPresence<int> chargeStone;
  final DataPresence<int> totalStone;
  final int? stoneConflictDelta;
  final DataPresence<int> manaPrism;
  final DataPresence<int> rarePrism;
  final DataPresence<int> actMax;
  final DataPresence<int> totalLoginCount;
  final DataPresence<int> seqLoginCount;
  final DateTime? lastLoginAtUtc;
  final List<SnapshotInventoryEntry> inventory;
  final List<SnapshotOwnedCardEntry> ownedCards;
  final List<SnapshotBondEntry> bonds;
  final List<SnapshotGachaEntry> gachaRecords;
  final List<SnapshotEventProgressEntry> eventProgress;
  final List<ImportIssue> normalizationIssues;

  /// Deterministic SHA-256 fingerprint over canonical normalized business data,
  /// invariant across plaintext JSON, Base64, URL-encoded Base64, BOM, and
  /// gzip encodings of the same capture.
  String computeBusinessFingerprint() {
    final sortedInventory = List<SnapshotInventoryEntry>.of(inventory)
      ..sort((a, b) => a.itemId.compareTo(b.itemId));
    final sortedCards = List<SnapshotOwnedCardEntry>.of(ownedCards)
      ..sort((a, b) => a.instanceId.compareTo(b.instanceId));
    final sortedBonds = List<SnapshotBondEntry>.of(bonds)
      ..sort((a, b) => a.bondGroupId.compareTo(b.bondGroupId));
    final sortedGacha = List<SnapshotGachaEntry>.of(gachaRecords)
      ..sort((a, b) => a.gachaId.compareTo(b.gachaId));
    final sortedEvents = List<SnapshotEventProgressEntry>.of(eventProgress)
      ..sort((a, b) {
        final byTable = a.tableName.compareTo(b.tableName);
        return byTable != 0 ? byTable : a.recordKey.compareTo(b.recordKey);
      });

    final payload = <String, Object?>{
      'gameUserId': gameUserId.value,
      'appUid': appUid?.value,
      'completeness': completeness.code,
      'serverAtUtc': serverAtUtc?.toUtc().toIso8601String(),
      'masterLv': DataPresenceCodec.toCanonicalMap(masterLv),
      'masterName': masterName,
      'qp': DataPresenceCodec.toCanonicalMap(qp),
      'freeStone': DataPresenceCodec.toCanonicalMap(freeStone),
      'chargeStone': DataPresenceCodec.toCanonicalMap(chargeStone),
      'totalStone': DataPresenceCodec.toCanonicalMap(totalStone),
      'stoneConflictDelta': stoneConflictDelta,
      'manaPrism': DataPresenceCodec.toCanonicalMap(manaPrism),
      'rarePrism': DataPresenceCodec.toCanonicalMap(rarePrism),
      'actMax': DataPresenceCodec.toCanonicalMap(actMax),
      'totalLoginCount': DataPresenceCodec.toCanonicalMap(totalLoginCount),
      'seqLoginCount': DataPresenceCodec.toCanonicalMap(seqLoginCount),
      'lastLoginAtUtc': lastLoginAtUtc?.toUtc().toIso8601String(),
      'inventory': [for (final e in sortedInventory) e.toCanonicalMap()],
      'ownedCards': [for (final e in sortedCards) e.toCanonicalMap()],
      'bonds': [for (final e in sortedBonds) e.toCanonicalMap()],
      'gachaRecords': [for (final e in sortedGacha) e.toCanonicalMap()],
      'eventProgress': [for (final e in sortedEvents) e.toCanonicalMap()],
    };
    return sha256.convert(utf8.encode(jsonEncode(payload))).toString();
  }

  /// Materializes an immutable Layer-2 [AccountSnapshotRecord] bound to
  /// [accountKey] once identity and validation have been confirmed.
  AccountSnapshotRecord toSnapshotRecord({
    required AccountKey accountKey,
    required String snapshotId,
    List<ImportIssue> extraIssues = const <ImportIssue>[],
  }) {
    final allIssues = <String>[
      for (final i in normalizationIssues) '${i.code}: ${i.summary}',
      for (final i in extraIssues) '${i.code}: ${i.summary}',
    ];
    return AccountSnapshotRecord(
      snapshotId: snapshotId,
      accountKey: accountKey,
      serverAtUtc: serverAtUtc,
      importedAtUtc: importedAtUtc,
      sourceKind: sourceKind,
      sourceVersion: sourceVersion,
      dataVersion: dataVersion,
      completeness: completeness,
      masterLv: masterLv,
      masterName: masterName,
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
      issues: allIssues,
      inventory: inventory,
      ownedCards: ownedCards,
      bonds: bonds,
      gachaRecords: gachaRecords,
      eventProgress: eventProgress,
    );
  }
}

/// Validation result returned by [CaptureValidator.validate].
final class ImportValidationReport {
  ImportValidationReport({
    required this.draft,
    required List<ImportIssue> issues,
  }) : issues = List<ImportIssue>.unmodifiable(issues);

  final SnapshotDraft draft;
  final List<ImportIssue> issues;

  List<ImportIssue> get errors => issues
      .where((i) => i.severity == ImportIssueSeverity.error)
      .toList(growable: false);

  List<ImportIssue> get warnings => issues
      .where((i) => i.severity == ImportIssueSeverity.warning)
      .toList(growable: false);

  List<ImportIssue> get infos => issues
      .where((i) => i.severity == ImportIssueSeverity.info)
      .toList(growable: false);

  bool get isValid => errors.isEmpty;

  bool get requiresIdentityConfirmation =>
      draft.resolvedRegion == null ||
      draft.resolvedChannel == null ||
      draft.resolvedChannel == AccountChannel.unknown;
}

/// Result for a single item when batch-parsing multiple user-selected files.
final class BatchImportItemResult {
  const BatchImportItemResult({
    required this.label,
    this.report,
    this.error,
  });

  final String label;
  final ImportValidationReport? report;
  final ShebaError? error;

  bool get isSuccess => report != null && error == null && report!.isValid;
}

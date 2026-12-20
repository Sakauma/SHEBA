// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

import 'package:sheba_material/sheba_material.dart';

/// Per-account Layer-3 development targets and unified material demand lines.
///
/// Persisted via `account_plan_revisions` (`plan_id = 'material_development'`)
/// so Layer-2 snapshot ingestion NEVER overwrites user targets or manual
/// demand edits.
final class MaterialDevelopmentState {
  MaterialDevelopmentState({
    List<ServantDevelopmentTarget> servantTargets = const [],
    List<ClassBoardTarget> classBoardTargets = const [],
    List<DemandLine> demandLines = const [],
    this.revision = 0,
  })  : servantTargets = List<ServantDevelopmentTarget>.unmodifiable(
          servantTargets,
        ),
        classBoardTargets = List<ClassBoardTarget>.unmodifiable(
          classBoardTargets,
        ),
        demandLines = List<DemandLine>.unmodifiable(demandLines);

  static const String planId = 'material_development';
  static const String ruleVersion = 'p2.02-v1';

  final List<ServantDevelopmentTarget> servantTargets;
  final List<ClassBoardTarget> classBoardTargets;
  final List<DemandLine> demandLines;
  final int revision;

  bool get isEmpty =>
      servantTargets.isEmpty && classBoardTargets.isEmpty && demandLines.isEmpty;

  MaterialDevelopmentState copyWith({
    List<ServantDevelopmentTarget>? servantTargets,
    List<ClassBoardTarget>? classBoardTargets,
    List<DemandLine>? demandLines,
    int? revision,
  }) {
    return MaterialDevelopmentState(
      servantTargets: servantTargets ?? this.servantTargets,
      classBoardTargets: classBoardTargets ?? this.classBoardTargets,
      demandLines: demandLines ?? this.demandLines,
      revision: revision ?? this.revision,
    );
  }

  String toInputsJson() => jsonEncode({
        'servantTargets': [for (final t in servantTargets) t.toJson()],
        'classBoardTargets': [for (final b in classBoardTargets) b.toJson()],
        'demandLines': [for (final d in demandLines) d.toJson()],
      });

  factory MaterialDevelopmentState.fromInputsJson(
    String rawJson, {
    required int revision,
  }) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<Object?, Object?>) {
      return MaterialDevelopmentState(revision: revision);
    }
    final map = Map<String, Object?>.from(decoded);
    final rawServants = (map['servantTargets'] as List<Object?>?) ?? const [];
    final rawBoards = (map['classBoardTargets'] as List<Object?>?) ?? const [];
    final rawDemands = (map['demandLines'] as List<Object?>?) ?? const [];
    return MaterialDevelopmentState(
      servantTargets: [
        for (final item in rawServants)
          ServantDevelopmentTarget.fromJson(
            Map<String, Object?>.from(item! as Map<Object?, Object?>),
          ),
      ],
      classBoardTargets: [
        for (final item in rawBoards)
          ClassBoardTarget.fromJson(
            Map<String, Object?>.from(item! as Map<Object?, Object?>),
          ),
      ],
      demandLines: [
        for (final item in rawDemands)
          DemandLine.fromJson(
            Map<String, Object?>.from(item! as Map<Object?, Object?>),
          ),
      ],
      revision: revision,
    );
  }
}

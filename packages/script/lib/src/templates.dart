// SPDX-License-Identifier: AGPL-3.0-only

import 'document.dart';
import 'strategies.dart';

/// Granularity scope of a versioned BB script template (`03-MODULES.md` P6.03).
enum BbScriptTemplateScope {
  script('script', '整套脚本模板'),
  wave('wave', '单面模板'),
  turn('turn', '单回合策略模板'),
  card('card', '指令卡规则模板');

  const BbScriptTemplateScope(this.code, this.label);

  final String code;
  final String label;
}

/// Versioned reusable BB script template applying patch-only field entries.
final class BbScriptTemplate {
  BbScriptTemplate({
    required this.templateId,
    required this.version,
    required this.name,
    required this.scope,
    required Map<String, Object?> patchEntries,
  }) : patchEntries = Map<String, Object?>.unmodifiable(patchEntries);

  final String templateId;
  final int version;
  final String name;
  final BbScriptTemplateScope scope;

  /// Relative dot-separated paths (e.g. `colorFirst`, `breakpoint`, `card1`)
  /// mapped to their template values.
  final Map<String, Object?> patchEntries;
}

/// Explicit diff preview row produced before re-binding a template onto a
/// target [BbScriptDocument].
final class BbTemplateDiffItem {
  const BbTemplateDiffItem({
    required this.targetPath,
    required this.before,
    required this.after,
    required this.willOverwriteExisting,
  });

  final String targetPath;
  final Object? before;
  final Object? after;
  final bool willOverwriteExisting;
}

/// Versioned template preview & patch-only re-binding engine.
abstract final class BbTemplateEngine {
  static List<String> _resolvePath(
    BbScriptTemplate template,
    String relativeKey, {
    required int targetRound,
    required int targetTurn,
  }) {
    final List<String> segs = relativeKey.split('.');
    switch (template.scope) {
      case BbScriptTemplateScope.script:
        return segs;
      case BbScriptTemplateScope.wave:
        return <String>['round$targetRound', ...segs];
      case BbScriptTemplateScope.turn:
      case BbScriptTemplateScope.card:
        return <String>[
          BbStrategyPatcher.strategyKey(targetRound, targetTurn),
          ...segs,
        ];
    }
  }

  /// Computes an explicit path-by-path diff preview before applying [template].
  static List<BbTemplateDiffItem> previewRebind({
    required BbScriptDocument doc,
    required BbScriptTemplate template,
    int targetRound = 1,
    int targetTurn = 0,
  }) {
    final List<BbTemplateDiffItem> items = <BbTemplateDiffItem>[];
    for (final MapEntry<String, Object?> e in template.patchEntries.entries) {
      final List<String> path = _resolvePath(
        template,
        e.key,
        targetRound: targetRound,
        targetTurn: targetTurn,
      );
      final bool existed = doc.hasPath(path);
      items.add(
        BbTemplateDiffItem(
          targetPath: path.join('.'),
          before: existed ? doc.readPath(path) : null,
          after: e.value,
          willOverwriteExisting: existed,
        ),
      );
    }
    return List<BbTemplateDiffItem>.unmodifiable(items);
  }

  /// Applies [template] via patch-only path updates, preserving all untouched
  /// sibling fields and unknown extensions.
  static BbScriptDocument applyTemplate({
    required BbScriptDocument doc,
    required BbScriptTemplate template,
    int targetRound = 1,
    int targetTurn = 0,
  }) {
    BbScriptDocument next = doc;
    for (final MapEntry<String, Object?> e in template.patchEntries.entries) {
      final List<String> path = _resolvePath(
        template,
        e.key,
        targetRound: targetRound,
        targetTurn: targetTurn,
      );
      next = next.patchPath(path, e.value);
    }
    return next;
  }
}

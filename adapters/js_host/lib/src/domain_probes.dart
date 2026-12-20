// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter/services.dart' show AssetBundle;
import 'package:sheba_adapter_bond_js/sheba_adapter_bond_js.dart';
import 'package:sheba_adapter_converter_js/sheba_adapter_converter_js.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

import 'bundle_digests.dart';
import 'quickjs_host.dart';

/// Embedded JS optimizer probe wrapper (`packages/optimizer/src/sheba.js`).
final class JsOptimizerClient {
  JsOptimizerClient({JsHostPort? host}) : _host = host ?? QuickJsHost();

  final JsHostPort _host;
  bool _initialized = false;

  Future<void> initialize({
    AssetBundle? bundle,
    Future<String> Function(String assetKey)? assetLoader,
  }) async {
    if (_initialized) return;
    await _host.loadFixedAsset(
      TrustedJsAssets.optimizer,
      bundle: bundle,
      assetLoader: assetLoader,
    );
    _initialized = true;
  }

  Future<Map<String, Object?>> solve({
    required Map<String, Object?> input,
    Map<String, Object?> options = const <String, Object?>{},
    Duration? timeout,
  }) async {
    return _host.callJSON(
      'solve',
      <String, Object?>{
        'input': input,
        'options': options,
      },
      timeout: timeout,
    );
  }

  Future<void> dispose() => _host.dispose();
}

/// Embedded JS bond engine probe wrapper (`Gulzar2000/fgo-bond-planner`).
final class JsBondClient {
  JsBondClient({JsHostPort? host}) : _host = host ?? QuickJsHost();

  final JsHostPort _host;
  bool _initialized = false;

  Future<void> initialize({
    AssetBundle? bundle,
    Future<String> Function(String assetKey)? assetLoader,
  }) async {
    if (_initialized) return;
    await _host.loadFixedAsset(
      TrustedJsAssets.bond,
      bundle: bundle,
      assetLoader: assetLoader,
    );
    _initialized = true;
  }

  /// Runs bond planning with formal-mode validation (forbidding unconfirmed
  /// dreamfire unlocks when [enforceFormalNoDreamfire] is true).
  ///
  /// Note: In upstream `engine.js`, `result['lanterns']` counts servants who
  /// ALREADY hold a verified unlocked cap `maxRank > 10` (`exceedCount >= 1`,
  /// `points < unlocked`) in the real snapshot, whereas `result['feeds']`
  /// contains newly fed speculative dreamfires. Therefore formal mode permits
  /// already-unlocked Lv11+ servants (`lanterns >= 0`) and rejects ONLY
  /// non-empty `feeds`.
  Future<Map<String, Object?>> planRaw({
    required Map<String, Object?> catalog,
    required Map<String, Object?> account,
    required Map<String, Object?> config,
    bool enforceFormalNoDreamfire = true,
    Duration? timeout,
  }) async {
    if (enforceFormalNoDreamfire) {
      BondFormalConfigSanitizer.assertFormalConfig(config);
    }

    final Map<String, Object?> result = await _host.callJSON(
      'plan',
      <String, Object?>{
        'catalog': catalog,
        'account': account,
        'config': config,
      },
      timeout: timeout,
    );

    if (enforceFormalNoDreamfire) {
      BondFormalConfigSanitizer.assertFormalResultNoFeeds(result);
    }
    return result;
  }

  /// Maps raw JS plan output into the typed [BondPlanResult] contract.
  static BondPlanResult toBondPlanResult(Map<String, Object?> raw) {
    final List<Object?> feeds =
        (raw['feeds'] as List<Object?>?) ?? const <Object?>[];
    final List<Object?> unsupported =
        (raw['unsupported'] as List<Object?>?) ?? const <Object?>[];
    final List<Object?> missingThresholds =
        (raw['missingThresholds'] as List<Object?>?) ?? const <Object?>[];
    return BondPlanResult(
      runs: (raw['runs'] as num?)?.toInt() ?? 0,
      totalBond: (raw['total'] as num?)?.toInt() ?? 0,
      quartz: (raw['quartz'] as num?)?.toInt() ?? 0,
      switches: (raw['switches'] as num?)?.toInt() ?? 0,
      ap: (raw['ap'] as num?)?.toInt() ?? 0,
      proven: (raw['proven'] as bool?) ?? false,
      feedsCount: feeds.length,
      unsupported: unsupported.map((Object? e) => '$e').toList(growable: false),
      missingThresholds: missingThresholds
          .map((Object? e) => '$e')
          .toList(growable: false),
    );
  }

  Future<void> dispose() => _host.dispose();
}

/// Embedded JS converter probe wrapper (`NOBU1999/chaldea2bb`).
final class JsConverterClient {
  JsConverterClient({JsHostPort? host}) : _host = host ?? QuickJsHost();

  final JsHostPort _host;
  bool _initialized = false;

  Future<void> initialize({
    AssetBundle? bundle,
    Future<String> Function(String assetKey)? assetLoader,
  }) async {
    if (_initialized) return;
    await _host.loadFixedAsset(
      TrustedJsAssets.converter,
      bundle: bundle,
      assetLoader: assetLoader,
    );
    _initialized = true;
  }

  Future<Map<String, Object?>> convertTeamRaw({
    required Map<String, Object?> mappingData,
    required Map<String, Object?> team,
    required ScriptServerCode server,
    List<int>? waveTurns,
    List<List<int>>? waveSlots,
    bool emitStrategy = true,
    Duration? timeout,
  }) async {
    final List<Object?> actions =
        (team['actions'] as List<Object?>?) ?? const <Object?>[];
    if (actions.isEmpty) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: 'Cannot convert a timeline with zero actions.',
        nextAction: 'Record or supply actions before exporting a script.',
        causeCode: 'converter.empty_actions',
      );
    }

    return _host.callJSON(
      'convertTeam',
      <String, Object?>{
        'mappingData': mappingData,
        'team': team,
        'options': <String, Object?>{
          'server': server.code,
          'waveTurns': ?waveTurns,
          '__waveSlots': ?waveSlots,
          'emitStrategy': emitStrategy,
        },
      },
      timeout: timeout,
    );
  }

  Future<void> dispose() => _host.dispose();
}

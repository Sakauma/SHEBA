// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:sheba_adapter_js_host/sheba_adapter_js_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('app QuickJS asset & native library packaging', () {
    test(
      'loads all three SHA-256-verified JS bundles from Flutter rootBundle and executes winter probe',
      () async {
        // Verify all 3 built-in scripts resolve via package asset keys in app/.
        for (final TrustedJsAsset asset in TrustedJsAssets.byId.values) {
          final QuickJsHost host = QuickJsHost();
          try {
            await host.loadFixedAsset(asset, bundle: rootBundle);
            expect(host.isLoaded, isTrue);
            expect(host.loadedAssetId, asset.id);
          } finally {
            await host.dispose();
          }
        }

        // Execute end-to-end winter fixture inside app/'s packaged QuickJS host.
        final Map<String, Object?> winter = jsonDecode(
          File('../packages/optimizer/fixtures/winter.json').readAsStringSync(),
        ) as Map<String, Object?>;
        final JsOptimizerClient client = JsOptimizerClient();
        addTearDown(client.dispose);
        await client.initialize(bundle: rootBundle);
        final Map<String, Object?> result = await client.solve(
          input: winter,
          options: const <String, Object?>{'mode': 'balanced'},
        );
        expect(result['status'], 'optimal');
        final Map<String, Object?> plan = Map<String, Object?>.from(
          result['plan']! as Map<Object?, Object?>,
        );
        expect(plan['runs'], 5);
        expect(plan['stones'], 3);
        expect(plan['switches'], 1);
        expect(plan['returned'], <String, Object?>{'gold': 0, 'blue': 1});
        expect(plan['materials'], <String, Object?>{'X': 4000, 'Y': 2000});
        expect(plan['bond'], <String, Object?>{'A': 400, 'B': 200});
      },
    );
  });
}

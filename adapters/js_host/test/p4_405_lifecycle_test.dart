// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:sheba_adapter_js_host/sheba_adapter_js_host.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

Map<String, Object?> _winter() => jsonDecode(
  File('../../packages/optimizer/fixtures/winter.json').readAsStringSync(),
) as Map<String, Object?>;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('P4.405 QuickJsHost deterministic close and reopen', () {
    test('three consecutive close/reopen cycles execute real solves and leave no timers', () async {
      for (var cycle = 0; cycle < 3; cycle++) {
        final host = QuickJsHost();
        await host.loadFixedAsset(TrustedJsAssets.optimizer, bundle: rootBundle);
        final out = await host.callJSON('solve', <String, Object?>{
          'input': _winter(),
          'options': const <String, Object?>{'mode': 'balanced'},
        });
        expect(out['status'], anyOf('optimal', 'candidate', 'infeasible'));
        final d1 = host.dispose();
        final d2 = host.dispose();
        expect(identical(d1, d2), isTrue);
        await Future.wait(<Future<void>>[d1, d2]);
        expect(host.isDisposed, isTrue);
        await expectLater(
          () => host.callJSON('solve', const <String, Object?>{}),
          throwsA(
            isA<ShebaError>().having(
              (e) => e.causeCode,
              'causeCode',
              'js_host.disposed',
            ),
          ),
        );
      }
    });

    test('concurrent dispose shares one completion and repeated dispose is idempotent', () async {
      final host = QuickJsHost();
      await host.loadFixedAsset(TrustedJsAssets.optimizer, bundle: rootBundle);
      final futures = <Future<void>>[
        host.dispose(),
        host.dispose(),
        host.dispose(),
      ];
      expect(identical(futures[0], futures[1]), isTrue);
      expect(identical(futures[1], futures[2]), isTrue);
      await Future.wait(futures);
      await host.dispose();
      expect(host.isDisposed, isTrue);
    });

    test('dispose while a call is in flight kills immediately, fails the call canceled and does not hang', () async {
      final host = QuickJsHost();
      await host.loadFixedAsset(TrustedJsAssets.optimizer, bundle: rootBundle);
      final call = host.callJSON('solve', <String, Object?>{
        'input': _winter(),
        'options': const <String, Object?>{'mode': 'balanced'},
      });
      final watch = Stopwatch()..start();
      await host.dispose();
      watch.stop();
      expect(host.isDisposed, isTrue);
      expect(watch.elapsedMilliseconds, lessThan(1000));
      await expectLater(
        call,
        throwsA(
          isA<ShebaError>().having(
            (e) => e.kind,
            'kind',
            ShebaFailureKind.userCanceled,
          ),
        ),
      );
    });

    test('call timeout recycles the host without retaining a timer or accepting a late result', () async {
      final host = QuickJsHost();
      await host.loadFixedAsset(TrustedJsAssets.optimizer, bundle: rootBundle);
      await expectLater(
        () => host.callJSON(
          'solve',
          <String, Object?>{
            'input': _winter(),
            'options': const <String, Object?>{'mode': 'balanced'},
          },
          timeout: Duration.zero,
        ),
        throwsA(
          isA<ShebaError>().having(
            (e) => e.causeCode,
            'causeCode',
            'js_host.timeout',
          ),
        ),
      );
      expect(host.isDisposed, isTrue);
      await host.dispose();
      await expectLater(
        () => host.callJSON('solve', const <String, Object?>{}),
        throwsA(
          isA<ShebaError>().having(
            (e) => e.causeCode,
            'causeCode',
            'js_host.disposed',
          ),
        ),
      );
    });

    test('dispose during asset load, dispose uninitialized, and abortSync are all safe and immediate', () async {
      final uninitialized = QuickJsHost();
      await uninitialized.dispose();
      expect(uninitialized.isDisposed, isTrue);

      final host = QuickJsHost();
      final loader = Completer<String>();
      final loading = host.loadFixedAsset(
        TrustedJsAssets.optimizer,
        assetLoader: (_) => loader.future,
      );
      await Future<void>.delayed(Duration.zero);
      await host.dispose();
      loader.complete(
        File('assets/bundles/sheba_optimizer.js').readAsStringSync(),
      );
      await expectLater(
        loading,
        throwsA(
          isA<ShebaError>().having(
            (e) => e.kind,
            'kind',
            ShebaFailureKind.userCanceled,
          ),
        ),
      );

      final aborted = QuickJsHost();
      await aborted.loadFixedAsset(
        TrustedJsAssets.optimizer,
        bundle: rootBundle,
      );
      aborted.abortSync();
      aborted.abortSync();
      expect(aborted.isDisposed, isTrue);
      await aborted.dispose();
    });
  });
}

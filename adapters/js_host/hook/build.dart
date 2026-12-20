// SPDX-License-Identifier: AGPL-3.0-only
// Native Assets build hook providing SHA-256-verified Windows x64
// `quickjs_c_bridge.dll` from pinned ElvynForge/flutter_js@94bb036 (MIT).
// Zero Flutter plugin symlinks required (works without Windows Developer Mode).

import 'dart:io';
import 'dart:typed_data';

import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';
import 'package:hooks/hooks.dart';
import 'package:path/path.dart' as p;

const String _packageName = 'sheba_adapter_js_host';
const String _assetName = 'src/quickjs_bindings.dart';
const String _pinnedCommit = '94bb036a50ad79aa95b0a7fb67c1ddd560774f40';
const String _dllFileName = 'quickjs_c_bridge.dll';
const int _expectedBytes = 677376;
const String _expectedSha256 =
    'e2051274a1d7599d131d45b96c7cc53519a9009bf43a802b922f73031d3d3b4b';
const String _pinnedRawUrl =
    'https://raw.githubusercontent.com/ElvynForge/flutter_js/'
    '$_pinnedCommit/windows/shared/$_dllFileName';

Future<void> main(List<String> args) async {
  await build(args, (BuildInput input, BuildOutputBuilder output) async {
    if (!input.config.buildCodeAssets) {
      return;
    }
    final CodeConfig code = input.config.code;
    if (code.targetOS != OS.windows || code.targetArchitecture != Architecture.x64) {
      throw UnsupportedError(
        'sheba_adapter_js_host currently supports Windows x64 only '
        '(requested ${code.targetOS.name}/${code.targetArchitecture.name}).',
      );
    }

    final File resolved = await _resolveVerifiedDll(input);
    final File outputDll = File.fromUri(
      input.outputDirectory.resolve(_dllFileName),
    );
    await outputDll.parent.create(recursive: true);
    await resolved.copy(outputDll.path);
    _assertVerifiedFile(outputDll);

    output.assets.code.add(
      CodeAsset(
        package: _packageName,
        name: _assetName,
        linkMode: DynamicLoadingBundled(),
        file: outputDll.uri,
      ),
    );
  });
}

Future<File> _resolveVerifiedDll(BuildInput input) async {
  final List<File> candidates = <File>[];

  final String? envOverride = Platform.environment['SHEBA_QUICKJS_DLL_PATH'];
  if (envOverride != null && envOverride.trim().isNotEmpty) {
    candidates.add(File(envOverride.trim()));
  }

  final String packageRootPath = input.packageRoot.toFilePath();
  final String repoRoot = p.normalize(p.join(packageRootPath, '..', '..'));
  final File repoCacheDll = File(
    p.join(repoRoot, 'tools', 'cache', 'quickjs', _pinnedCommit, _dllFileName),
  );
  candidates.add(repoCacheDll);

  final String? pubCache = Platform.environment['PUB_CACHE'];
  if (pubCache != null && pubCache.trim().isNotEmpty) {
    candidates.add(
      File(
        p.join(
          p.dirname(pubCache.trim()),
          'quickjs',
          _pinnedCommit,
          _dllFileName,
        ),
      ),
    );
  }

  final File sharedOutDll = File.fromUri(
    input.outputDirectoryShared.resolve('$_pinnedCommit/$_dllFileName'),
  );
  candidates.add(sharedOutDll);

  for (final File candidate in candidates) {
    if (candidate.existsSync()) {
      _assertVerifiedFile(candidate);
      return candidate;
    }
  }

  // Fallback for clean machines: download pinned binary and enforce SHA-256.
  await sharedOutDll.parent.create(recursive: true);
  final List<int> bytes = await _downloadWithRetry(Uri.parse(_pinnedRawUrl));
  _assertVerifiedBytes(bytes, source: _pinnedRawUrl);
  await sharedOutDll.writeAsBytes(bytes, flush: true);
  return sharedOutDll;
}

void _assertVerifiedFile(File file) {
  final List<int> bytes = file.readAsBytesSync();
  _assertVerifiedBytes(bytes, source: file.path);
}

void _assertVerifiedBytes(List<int> bytes, {required String source}) {
  if (bytes.length != _expectedBytes) {
    throw StateError(
      'quickjs_c_bridge.dll byte-length mismatch from $source: '
      'expected $_expectedBytes, got ${bytes.length}.',
    );
  }
  final String actualSha256 = sha256.convert(bytes).toString();
  if (actualSha256 != _expectedSha256) {
    throw StateError(
      'quickjs_c_bridge.dll SHA-256 mismatch from $source: '
      'expected $_expectedSha256, got $actualSha256.',
    );
  }
}

Future<List<int>> _downloadWithRetry(Uri uri) async {
  Object? lastError;
  for (int attempt = 1; attempt <= 3; attempt++) {
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final HttpClientRequest request = await client.getUrl(uri);
      final HttpClientResponse response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'HTTP ${response.statusCode} downloading $uri',
          uri: uri,
        );
      }
      final BytesBuilder builder = BytesBuilder(copy: false);
      await for (final List<int> chunk in response) {
        builder.add(chunk);
      }
      return builder.takeBytes();
    } catch (e) {
      lastError = e;
      if (attempt < 3) {
        await Future<void>.delayed(Duration(seconds: attempt * 2));
      }
    } finally {
      client.close(force: true);
    }
  }
  throw StateError(
    'Failed to fetch pinned quickjs_c_bridge.dll from $uri: $lastError',
  );
}

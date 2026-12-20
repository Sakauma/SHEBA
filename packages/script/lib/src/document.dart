// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:typed_data';

import 'package:sheba_contracts/sheba_contracts.dart';

/// Lossless BB script JSON document (`03-MODULES.md` § P6.03 #1).
///
/// - Preserves raw original UTF-8 bytes so an unmodified save emits byte-for-byte
///   identical output.
/// - Preserves ordered object keys, array order, unknown extension fields, and
///   exact key presence (`null` vs `false` vs `0` vs omitted).
/// - Rejects duplicate ambiguous JSON keys (`script.duplicate_json_key`).
/// - Never evaluates or instantiates code from JSON.
final class BbScriptDocument {
  BbScriptDocument._({
    required this.rawBytes,
    required Map<String, Object?> root,
    required this.isModified,
    required List<String> changedPaths,
    required this.compatProfileVersion,
    required Map<String, Map<String, Object?>> nodeExtensionsById,
  })  : _root = _deepCloneMutableMap(root),
        changedPaths = List<String>.unmodifiable(changedPaths),
        nodeExtensionsById = Map<String, Map<String, Object?>>.unmodifiable(
          <String, Map<String, Object?>>{
            for (final MapEntry<String, Map<String, Object?>> e
                in nodeExtensionsById.entries)
              e.key: Map<String, Object?>.unmodifiable(e.value),
          },
        );

  /// Observed baseline BB format profile (`03-MODULES.md` § P6.03).
  static const String kDefaultCompatProfileVersion = 'bb-3.87-baseline';

  static final Set<String> _knownRootKeyPatterns = <String>{
    'master_equip',
    'assistIdx',
    'server',
    'name',
    'title',
    'version',
    'round1_turns',
    'round2_turns',
    'round3_turns',
  };

  final Uint8List rawBytes;
  final Map<String, Object?> _root;
  final bool isModified;
  final List<String> changedPaths;
  final String compatProfileVersion;
  final Map<String, Map<String, Object?>> nodeExtensionsById;

  /// Parses raw UTF-8 JSON bytes into a lossless [BbScriptDocument], rejecting
  /// duplicate keys at any nesting depth.
  factory BbScriptDocument.parseBytes(
    Uint8List bytes, {
    String compatProfileVersion = kDefaultCompatProfileVersion,
  }) {
    final String text;
    try {
      text = utf8.decode(bytes, allowMalformed: false);
    } on FormatException catch (e) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: 'BB 脚本文件不是合法 UTF-8 编码',
        nextAction: '请确认文件编码为 UTF-8 后重试',
        diagnosticDetail: e.message,
        causeCode: 'script.invalid_utf8',
      );
    }
    final Object? parsed = _StrictJsonParser(text).parseRoot();
    if (parsed is! Map<String, Object?>) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: 'BB 脚本根节点必须为 JSON 对象',
        nextAction: '请确认导入的是有效的 BB JSON 脚本',
        causeCode: 'script.root_not_object',
      );
    }
    return BbScriptDocument._(
      rawBytes: Uint8List.fromList(bytes),
      root: parsed,
      isModified: false,
      changedPaths: const <String>[],
      compatProfileVersion: compatProfileVersion,
      nodeExtensionsById: const <String, Map<String, Object?>>{},
    );
  }

  factory BbScriptDocument.parseString(
    String jsonText, {
    String compatProfileVersion = kDefaultCompatProfileVersion,
  }) =>
      BbScriptDocument.parseBytes(
        Uint8List.fromList(utf8.encode(jsonText)),
        compatProfileVersion: compatProfileVersion,
      );

  /// Read-only deep-cloned view of the current root JSON tree.
  Map<String, Object?> get rootView => _freezeMap(_root);

  /// Top-level keys not part of the standard known BB schema (preserved verbatim).
  List<String> get unknownRootKeys {
    final List<String> out = <String>[];
    final RegExp roundKeyRe =
        RegExp(r'^round[1-3]_turn\d+_(skill|np|strategy|condition)$');
    for (final String k in _root.keys) {
      if (!_knownRootKeyPatterns.contains(k) && !roundKeyRe.hasMatch(k)) {
        out.add(k);
      }
    }
    return List<String>.unmodifiable(out);
  }

  /// Returns `true` if the exact key path exists (even when its value is
  /// explicit `null`, `false`, or `0`).
  bool hasPath(List<String> path) {
    if (path.isEmpty) return true;
    Object? cursor = _root;
    for (int i = 0; i < path.length; i++) {
      if (cursor is! Map<Object?, Object?>) return false;
      if (!cursor.containsKey(path[i])) return false;
      cursor = cursor[path[i]];
    }
    return true;
  }

  /// Reads the value at [path], or `null` if omitted or explicitly `null`.
  /// Use [hasPath] to distinguish explicit `null` from an omitted key.
  Object? readPath(List<String> path) {
    Object? cursor = _root;
    for (final String seg in path) {
      if (cursor is! Map<Object?, Object?> || !cursor.containsKey(seg)) {
        return null;
      }
      cursor = cursor[seg];
    }
    return _freezeVal(cursor);
  }

  /// Patch-updates a single target path, preserving all sibling keys, key
  /// order, and unknown extension fields.
  BbScriptDocument patchPath(List<String> path, Object? value) {
    if (path.isEmpty) {
      throw const FormatException('patchPath requires a non-empty path');
    }
    final Map<String, Object?> nextRoot = _deepCloneMutableMap(_root);
    Map<String, Object?> cursor = nextRoot;
    for (int i = 0; i < path.length - 1; i++) {
      final String seg = path[i];
      final Object? existing = cursor[seg];
      if (existing is Map<String, Object?>) {
        cursor = existing;
      } else {
        final Map<String, Object?> created = <String, Object?>{};
        cursor[seg] = created;
        cursor = created;
      }
    }
    cursor[path.last] = _deepCloneMutableVal(value);
    final String joined = path.join('.');
    return BbScriptDocument._(
      rawBytes: rawBytes,
      root: nextRoot,
      isModified: true,
      changedPaths: <String>[...changedPaths, joined],
      compatProfileVersion: compatProfileVersion,
      nodeExtensionsById: nodeExtensionsById,
    );
  }

  /// Removes a specific key path without disturbing any sibling keys.
  BbScriptDocument removePath(List<String> path) {
    if (path.isEmpty || !hasPath(path)) return this;
    final Map<String, Object?> nextRoot = _deepCloneMutableMap(_root);
    Map<String, Object?> cursor = nextRoot;
    for (int i = 0; i < path.length - 1; i++) {
      final Object? next = cursor[path[i]];
      if (next is! Map<String, Object?>) return this;
      cursor = next;
    }
    cursor.remove(path.last);
    return BbScriptDocument._(
      rawBytes: rawBytes,
      root: nextRoot,
      isModified: true,
      changedPaths: <String>[...changedPaths, '-${path.join('.')}'],
      compatProfileVersion: compatProfileVersion,
      nodeExtensionsById: nodeExtensionsById,
    );
  }

  /// Attaches unknown extension metadata to a stable node ID so array reorders
  /// never mis-attach extensions by stale positional index.
  BbScriptDocument attachNodeExtension(
    String nodeId,
    Map<String, Object?> ext,
  ) {
    final Map<String, Map<String, Object?>> nextExt =
        <String, Map<String, Object?>>{
      ...nodeExtensionsById,
      nodeId: _freezeMap(ext),
    };
    return BbScriptDocument._(
      rawBytes: rawBytes,
      root: _root,
      isModified: isModified,
      changedPaths: changedPaths,
      compatProfileVersion: compatProfileVersion,
      nodeExtensionsById: nextExt,
    );
  }

  /// Emits exact byte-for-byte original [rawBytes] when unmodified, or
  /// canonical UTF-8 JSON when patched.
  Uint8List toBytes({bool pretty = false}) {
    if (!isModified) {
      return Uint8List.fromList(rawBytes);
    }
    final String encoded = pretty
        ? const JsonEncoder.withIndent('  ').convert(_root)
        : jsonEncode(_root);
    return Uint8List.fromList(utf8.encode(encoded));
  }

  String toJsonString({bool pretty = false}) =>
      utf8.decode(toBytes(pretty: pretty));
}

/// Strict recursive-descent JSON parser rejecting duplicate object keys at any
/// depth while preserving exact key order and value types (`null`/`false`/`0`).
final class _StrictJsonParser {
  _StrictJsonParser(this._src);

  final String _src;
  int _pos = 0;

  Object? parseRoot() {
    _skipWs();
    final Object? val = _parseValue();
    _skipWs();
    if (_pos != _src.length) {
      throw ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: 'JSON 末尾存在多余非法字符',
        nextAction: '请检查 BB 脚本 JSON 语法是否完整',
        diagnosticDetail: 'trailing_chars_at_$_pos',
        causeCode: 'script.invalid_json',
      );
    }
    return val;
  }

  Object? _parseValue() {
    _skipWs();
    if (_pos >= _src.length) {
      throw const ShebaError(
        kind: ShebaFailureKind.invalidInput,
        summary: 'JSON 内容意外截断',
        nextAction: '请检查 BB 脚本是否完整',
        causeCode: 'script.invalid_json',
      );
    }
    final int ch = _src.codeUnitAt(_pos);
    switch (ch) {
      case 0x7B: // {
        return _parseObject();
      case 0x5B: // [
        return _parseArray();
      case 0x22: // "
        return _parseString();
      case 0x74: // t
        _expectLiteral('true');
        return true;
      case 0x66: // f
        _expectLiteral('false');
        return false;
      case 0x6E: // n
        _expectLiteral('null');
        return null;
      default:
        return _parseNumber();
    }
  }

  Map<String, Object?> _parseObject() {
    _pos++; // skip '{'
    final Map<String, Object?> map = <String, Object?>{};
    _skipWs();
    if (_pos < _src.length && _src.codeUnitAt(_pos) == 0x7D) {
      _pos++;
      return map;
    }
    while (true) {
      _skipWs();
      if (_pos >= _src.length || _src.codeUnitAt(_pos) != 0x22) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: 'JSON 对象键必须为字符串',
          nextAction: '请检查 BB 脚本 JSON 语法',
          diagnosticDetail: 'expected_key_at_$_pos',
          causeCode: 'script.invalid_json',
        );
      }
      final String key = _parseString();
      if (map.containsKey(key)) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: '检测到歧义重复 JSON 键 "$key"，已拒绝无损编辑',
          nextAction: '请先清理源文件中的重复键后再导入编辑',
          diagnosticDetail: 'duplicate_key:$key',
          causeCode: 'script.duplicate_json_key',
        );
      }
      _skipWs();
      if (_pos >= _src.length || _src.codeUnitAt(_pos) != 0x3A) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: 'JSON 对象键值之间缺少冒号',
          nextAction: '请检查 BB 脚本 JSON 语法',
          diagnosticDetail: 'expected_colon_at_$_pos',
          causeCode: 'script.invalid_json',
        );
      }
      _pos++; // skip ':'
      map[key] = _parseValue();
      _skipWs();
      if (_pos >= _src.length) {
        throw const ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: 'JSON 对象未闭合',
          nextAction: '请检查 BB 脚本 JSON 语法',
          causeCode: 'script.invalid_json',
        );
      }
      final int sep = _src.codeUnitAt(_pos);
      if (sep == 0x7D) {
        _pos++;
        return map;
      }
      if (sep != 0x2C) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: 'JSON 对象成员之间缺少逗号',
          nextAction: '请检查 BB 脚本 JSON 语法',
          diagnosticDetail: 'expected_comma_at_$_pos',
          causeCode: 'script.invalid_json',
        );
      }
      _pos++; // skip ','
    }
  }

  List<Object?> _parseArray() {
    _pos++; // skip '['
    final List<Object?> list = <Object?>[];
    _skipWs();
    if (_pos < _src.length && _src.codeUnitAt(_pos) == 0x5D) {
      _pos++;
      return list;
    }
    while (true) {
      list.add(_parseValue());
      _skipWs();
      if (_pos >= _src.length) {
        throw const ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: 'JSON 数组未闭合',
          nextAction: '请检查 BB 脚本 JSON 语法',
          causeCode: 'script.invalid_json',
        );
      }
      final int sep = _src.codeUnitAt(_pos);
      if (sep == 0x5D) {
        _pos++;
        return list;
      }
      if (sep != 0x2C) {
        throw ShebaError(
          kind: ShebaFailureKind.invalidInput,
          summary: 'JSON 数组元素之间缺少逗号',
          nextAction: '请检查 BB 脚本 JSON 语法',
          diagnosticDetail: 'expected_array_comma_at_$_pos',
          causeCode: 'script.invalid_json',
        );
      }
      _pos++; // skip ','
    }
  }

  String _parseString() {
    final int start = _pos;
    _pos++; // skip opening '"'
    while (_pos < _src.length) {
      final int ch = _src.codeUnitAt(_pos);
      if (ch == 0x5C) {
        _pos += 2;
        continue;
      }
      if (ch == 0x22) {
        _pos++;
        final String rawSlice = _src.substring(start, _pos);
        try {
          return jsonDecode(rawSlice) as String;
        } on FormatException catch (e) {
          throw ShebaError(
            kind: ShebaFailureKind.invalidInput,
            summary: 'JSON 字符串转义非法',
            nextAction: '请检查 BB 脚本 JSON 字符串格式',
            diagnosticDetail: e.message,
            causeCode: 'script.invalid_json',
          );
        }
      }
      _pos++;
    }
    throw const ShebaError(
      kind: ShebaFailureKind.invalidInput,
      summary: 'JSON 字符串未闭合',
      nextAction: '请检查 BB 脚本 JSON 语法',
      causeCode: 'script.invalid_json',
    );
  }

  num _parseNumber() {
    final int start = _pos;
    while (_pos < _src.length) {
      final int ch = _src.codeUnitAt(_pos);
      final bool isNumChar = (ch >= 0x30 && ch <= 0x39) ||
          ch == 0x2D ||
          ch == 0x2B ||
          ch == 0x2E ||
          ch == 0x65 ||
          ch == 0x45;
      if (!isNumChar) break;
      _pos++;
    }
    final String slice = _src.substring(start, _pos);
    final int? intVal = int.tryParse(slice);
    if (intVal != null) return intVal;
    final double? dblVal = double.tryParse(slice);
    if (dblVal != null) return dblVal;
    throw ShebaError(
      kind: ShebaFailureKind.invalidInput,
      summary: 'JSON 数值格式非法 "$slice"',
      nextAction: '请检查 BB 脚本 JSON 语法',
      diagnosticDetail: 'invalid_number:$slice',
      causeCode: 'script.invalid_json',
    );
  }

  void _expectLiteral(String lit) {
    if (_src.startsWith(lit, _pos)) {
      _pos += lit.length;
      return;
    }
    throw ShebaError(
      kind: ShebaFailureKind.invalidInput,
      summary: 'JSON 关键字非法（期望 $lit）',
      nextAction: '请检查 BB 脚本 JSON 语法',
      diagnosticDetail: 'expected_${lit}_at_$_pos',
      causeCode: 'script.invalid_json',
    );
  }

  void _skipWs() {
    while (_pos < _src.length) {
      final int ch = _src.codeUnitAt(_pos);
      if (ch == 0x20 || ch == 0x09 || ch == 0x0A || ch == 0x0D) {
        _pos++;
      } else {
        break;
      }
    }
  }
}

Map<String, Object?> _deepCloneMutableMap(Map<Object?, Object?> src) =>
    <String, Object?>{
      for (final MapEntry<Object?, Object?> e in src.entries)
        '${e.key}': _deepCloneMutableVal(e.value),
    };

Object? _deepCloneMutableVal(Object? v) {
  if (v is Map<Object?, Object?>) return _deepCloneMutableMap(v);
  if (v is List<Object?>) {
    return <Object?>[for (final Object? x in v) _deepCloneMutableVal(x)];
  }
  return v;
}

Map<String, Object?> _freezeMap(Map<Object?, Object?> src) =>
    Map<String, Object?>.unmodifiable(<String, Object?>{
      for (final MapEntry<Object?, Object?> e in src.entries)
        '${e.key}': _freezeVal(e.value),
    });

Object? _freezeVal(Object? v) {
  if (v is Map<Object?, Object?>) return _freezeMap(v);
  if (v is List<Object?>) {
    return List<Object?>.unmodifiable(
      <Object?>[for (final Object? x in v) _freezeVal(x)],
    );
  }
  return v;
}

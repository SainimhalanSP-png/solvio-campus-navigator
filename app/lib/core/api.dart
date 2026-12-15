import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Error the UI can show as-is: the backend always answers `{"error": "..."}`.
class ApiException implements Exception {
  final int status;
  final String message;
  const ApiException(this.status, this.message);

  bool get unauthorized => status == 401;
  bool get offline => status == 0;

  @override
  String toString() => message;
}

typedef Json = Map<String, dynamic>;

/// Thin client for the Solvio backend. Every request carries the session's bearer token; nothing else
/// (no third-party services) is ever contacted.
class ApiClient {
  ApiClient({required this.baseUrl, this.token, http.Client? client}) : _http = client ?? http.Client();

  final String baseUrl;
  final String? token;
  final http.Client _http;

  /// Called when the server rejects the token (expired, signed out elsewhere, password changed).
  static void Function()? onUnauthorized;

  /// Told after every request whether the server answered at all (true) or couldn't be reached
  /// (false). Drives the "live / saved on this phone" status shown across the app.
  static void Function(bool reachable)? onReachability;

  static const _timeout = Duration(seconds: 20);

  Uri uri(String path, [Map<String, Object?>? query]) {
    final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    final q = <String, String>{};
    query?.forEach((k, v) {
      if (v != null) q[k] = '$v';
    });
    return Uri.parse('$base/api/v1$path').replace(queryParameters: q.isEmpty ? null : q);
  }

  Uri get socketUri {
    final u = Uri.parse(baseUrl);
    return u.replace(scheme: u.scheme == 'https' ? 'wss' : 'ws', path: '/ws', queryParameters: {'token': token ?? ''});
  }

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      };

  Future<dynamic> get(String path, [Map<String, Object?>? query]) => _send(() => _http.get(uri(path, query), headers: _headers));

  Future<dynamic> post(String path, [Object? body]) =>
      _send(() => _http.post(uri(path), headers: _headers, body: body == null ? null : jsonEncode(body)));

  Future<dynamic> put(String path, [Object? body]) =>
      _send(() => _http.put(uri(path), headers: _headers, body: body == null ? null : jsonEncode(body)));

  Future<dynamic> delete(String path) => _send(() => _http.delete(uri(path), headers: _headers));

  Future<Uint8List> bytes(String path) async {
    final res = await _raw(() => _http.get(uri(path), headers: _headers));
    return res.bodyBytes;
  }

  /// Multipart upload (file locker).
  Future<dynamic> upload(String path, {required String fileName, required Uint8List bytes, Map<String, String>? fields}) async {
    final req = http.MultipartRequest('POST', uri(path))
      ..headers.addAll({if (token != null) 'Authorization': 'Bearer $token'})
      ..fields.addAll(fields ?? const {})
      ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: fileName));
    return _send(() async => http.Response.fromStream(await _http.send(req)));
  }

  Future<dynamic> _send(Future<http.Response> Function() call) async {
    final res = await _raw(call);
    if (res.bodyBytes.isEmpty) return null;
    try {
      return jsonDecode(utf8.decode(res.bodyBytes));
    } on FormatException {
      // A web page instead of data: usually Wi-Fi sign-in pages or a wrong server address.
      throw const ApiException(502, "The server sent back something that isn't Solvio data. Check the server address, or sign in to the Wi-Fi.");
    }
  }

  Future<http.Response> _raw(Future<http.Response> Function() call) async {
    http.Response res;
    try {
      res = await call().timeout(_timeout);
    } on TimeoutException {
      onReachability?.call(false);
      throw const ApiException(0, 'The server took too long to answer. Check your connection.');
    } catch (e) {
      debugPrint('Network error: $e');
      onReachability?.call(false);
      throw const ApiException(0, "Can't reach the server. Check your connection or the server address.");
    }
    onReachability?.call(true);
    if (res.statusCode >= 200 && res.statusCode < 300) return res;
    String message = 'Something went wrong (${res.statusCode}).';
    try {
      final body = jsonDecode(utf8.decode(res.bodyBytes));
      if (body is Map && (body['error'] ?? body['message']) is String) message = (body['error'] ?? body['message']) as String;
    } catch (_) {}
    if (res.statusCode == 401) {
      if (token != null) onUnauthorized?.call();
      if (message.startsWith('Something')) message = 'Please sign in again.';
    }
    if (res.statusCode == 403 && message.startsWith('Something')) message = "You don't have access to this.";
    throw ApiException(res.statusCode, message);
  }
}

// ---- JSON helpers -----------------------------------------------------------------------------

// These never throw on data of an unexpected type (a number where text was expected, a list where a
// map was): they convert when it makes sense and fall back otherwise, so one odd value can't break
// a whole screen.
extension JsonX on Json {
  String s(String k, [String fallback = '']) => so(k) ?? fallback;
  String? so(String k) {
    final v = this[k];
    return v == null ? null : (v is String ? v : (v is num || v is bool ? '$v' : null));
  }

  int i(String k, [int fallback = 0]) => _num(this[k])?.toInt() ?? fallback;
  double d(String k, [double fallback = 0]) => _num(this[k])?.toDouble() ?? fallback;
  double? dn(String k) => _num(this[k])?.toDouble();
  bool b(String k, [bool fallback = false]) {
    final v = this[k];
    return v is bool ? v : (v == 'true' ? true : (v == 'false' ? false : fallback));
  }

  Json m(String k) => mo(k) ?? const <String, dynamic>{};
  Json? mo(String k) {
    final v = this[k];
    return v is Map ? v.cast<String, dynamic>() : null;
  }

  List<Json> l(String k) => asJsonList(this[k]);
  DateTime? t(String k) {
    final v = this[k];
    return v is String ? DateTime.tryParse(v)?.toLocal() : null;
  }
}

num? _num(Object? v) => v is num ? v : (v is String ? num.tryParse(v.trim()) : null);

/// A list of JSON objects; anything that isn't one (null, a bare value) is skipped.
List<Json> asJsonList(Object? v) => v is List ? [for (final e in v) if (e is Map) e.cast<String, dynamic>()] : <Json>[];

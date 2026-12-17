import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

class ApiException implements Exception {
  const ApiException(this.message, this.statusCode);

  final String message;
  final int statusCode;

  @override
  String toString() => message;
}

class MediNovaApi {
  MediNovaApi({http.Client? client, FlutterSecureStorage? storage})
    : _client = client ?? http.Client(),
      _storage = storage ?? const FlutterSecureStorage();

  static const String baseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://18.212.97.50/medinova-api/api',
  );
  static const String _cookieKey = 'medinova_session_cookie';
  static const String _origin = 'https://medinova-blond.vercel.app';

  final http.Client _client;
  final FlutterSecureStorage _storage;

  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, String>? queryParameters,
  }) async {
    final uri = Uri.parse(
      '$baseUrl/$path',
    ).replace(queryParameters: queryParameters);
    return _send(http.Request('GET', uri));
  }

  Future<Map<String, dynamic>> post(
    String path,
    Map<String, dynamic> body,
  ) async {
    final request = http.Request('POST', Uri.parse('$baseUrl/$path'))
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode(body);
    return _send(request);
  }

  Future<Map<String, dynamic>> _send(http.Request request) async {
    request.headers['Accept'] = 'application/json';
    request.headers['Origin'] = _origin;
    final cookie = await _storage.read(key: _cookieKey);
    if (cookie != null && cookie.isNotEmpty) {
      request.headers['Cookie'] = cookie;
    }

    final streamed = await _client
        .send(request)
        .timeout(const Duration(seconds: 45));
    final response = await http.Response.fromStream(streamed);
    final setCookie = response.headers['set-cookie'];
    if (setCookie != null && setCookie.startsWith('medinova_session=')) {
      final token = setCookie.split(';').first;
      if (setCookie.contains('Max-Age=0')) {
        await _storage.delete(key: _cookieKey);
      } else {
        await _storage.write(key: _cookieKey, value: token);
      }
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw ApiException(
        'The MediNova server returned an invalid response (HTTP ${response.statusCode}).',
        response.statusCode,
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw ApiException(
        'The MediNova server returned an unexpected response.',
        response.statusCode,
      );
    }
    if (response.statusCode == 401) {
      await _storage.delete(key: _cookieKey);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = decoded['error'] ?? decoded['statusDetail'];
      throw ApiException(
        message is String
            ? message
            : 'Request failed (HTTP ${response.statusCode}).',
        response.statusCode,
      );
    }
    return decoded;
  }

  Future<void> clearSession() => _storage.delete(key: _cookieKey);

  void close() => _client.close();
}

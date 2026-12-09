import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

class ApiException implements Exception {
  const ApiException({
    required this.statusCode,
    required this.code,
    required this.message,
  });

  final int statusCode;
  final String code;
  final String message;

  bool get isSubscriptionReadOnly =>
      statusCode == 402 || code == 'SUBSCRIPTION_EXPIRED_READONLY';

  @override
  String toString() => 'ApiException($statusCode, $code): $message';
}

/// Encrypted HTTPS REST client for LaundryExpress POS Cloud Backend.
/// Note: WhatsApp & SMS API keys live strictly on the backend and are NEVER stored or hardcoded here.
class ApiClientService {
  ApiClientService({
    String? baseUrl,
    http.Client? httpClient,
    FlutterSecureStorage? secureStorage,
  })  : _baseUrl = baseUrl ??
            const String.fromEnvironment(
              'JB_API_BASE_URL',
              defaultValue: 'https://api.jblaundry.com/api/v1',
            ),
        _http = httpClient ?? http.Client(),
        _storage = secureStorage ?? const FlutterSecureStorage();

  String _baseUrl;
  final http.Client _http;
  final FlutterSecureStorage _storage;
  String? _cachedToken;

  String get baseUrl => _baseUrl;

  void updateBaseUrl(String url) {
    _baseUrl = url.endsWith('/') ? url.substring(0, url.length - 1) : url;
  }

  Future<void> saveAuthToken(String token) async {
    _cachedToken = token;
    await _storage.write(key: 'jb_sanctum_token', value: token);
  }

  Future<String?> getAuthToken() async {
    _cachedToken ??= await _storage.read(key: 'jb_sanctum_token');
    return _cachedToken;
  }

  Future<void> clearAuthToken() async {
    _cachedToken = null;
    await _storage.delete(key: 'jb_sanctum_token');
  }

  Future<Map<String, dynamic>> getJson(String path) async {
    final uri = Uri.parse('$_baseUrl$path');
    final response = await _http
        .get(uri, headers: await _headers())
        .timeout(const Duration(seconds: 12));
    return _decodeResponse(response);
  }

  Future<Map<String, dynamic>> postJson(
    String path,
    Map<String, dynamic> body,
  ) async {
    final uri = Uri.parse('$_baseUrl$path');
    final response = await _http
        .post(uri, headers: await _headers(), body: jsonEncode(body))
        .timeout(const Duration(seconds: 15));
    return _decodeResponse(response);
  }

  Future<Map<String, dynamic>> patchJson(
    String path,
    Map<String, dynamic> body,
  ) async {
    final uri = Uri.parse('$_baseUrl$path');
    final response = await _http
        .patch(uri, headers: await _headers(), body: jsonEncode(body))
        .timeout(const Duration(seconds: 15));
    return _decodeResponse(response);
  }

  Future<Map<String, String>> _headers() async {
    final token = await getAuthToken();
    return <String, String>{
      'Accept': 'application/json',
      'Content-Type': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  Map<String, dynamic> _decodeResponse(http.Response response) {
    final decoded = response.body.isEmpty
        ? <String, dynamic>{}
        : (jsonDecode(response.body) as Map<String, dynamic>);

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return decoded;
    }

    throw ApiException(
      statusCode: response.statusCode,
      code: (decoded['code'] as String?) ?? 'HTTP_${response.statusCode}',
      message: (decoded['message'] as String?) ??
          'Request failed (${response.statusCode})',
    );
  }
}

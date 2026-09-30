import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import 'api_config.dart';
import 'app_exception.dart';
import 'token_storage.dart';

/// The single HTTP client for the app.
///
/// Authenticated calls go through [_getValidToken], which decodes the access
/// token locally and silently rotates it via /auth/refresh before it expires —
/// so screens never deal with a 401 caused merely by the clock.
class ApiService {
  static final ApiService _instance = ApiService._();
  ApiService._();
  factory ApiService() => _instance;

  final _client = http.Client();
  static const _timeout = Duration(seconds: 15);

  /// Called when the refresh token itself is dead and the user must sign in
  /// again. AppState installs a handler that clears session state.
  void Function()? onSessionExpired;

  Map<String, String> _headers({String? token}) => {
        'Content-Type': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      };

  // ── Public (no auth) ────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> post(String url, Map<String, dynamic> body) =>
      _guard(() async {
        final res = await _client
            .post(Uri.parse(url), headers: _headers(), body: jsonEncode(body))
            .timeout(_timeout);
        return _parse(res);
      });

  // ── Authenticated ───────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> authGet(String url) => _guard(() async {
        final token = await _getValidToken();
        final res = await _client
            .get(Uri.parse(url), headers: _headers(token: token))
            .timeout(_timeout);
        return _parse(res);
      });

  Future<Map<String, dynamic>> authPost(String url, Map<String, dynamic> body) =>
      _guard(() async {
        final token = await _getValidToken();
        final res = await _client
            .post(Uri.parse(url), headers: _headers(token: token), body: jsonEncode(body))
            .timeout(_timeout);
        return _parse(res);
      });

  Future<Map<String, dynamic>> authPatch(String url, Map<String, dynamic> body) =>
      _guard(() async {
        final token = await _getValidToken();
        final res = await _client
            .patch(Uri.parse(url), headers: _headers(token: token), body: jsonEncode(body))
            .timeout(_timeout);
        return _parse(res);
      });

  Future<Map<String, dynamic>> authPut(String url, Map<String, dynamic> body) =>
      _guard(() async {
        final token = await _getValidToken();
        final res = await _client
            .put(Uri.parse(url), headers: _headers(token: token), body: jsonEncode(body))
            .timeout(_timeout);
        return _parse(res);
      });

  Future<Map<String, dynamic>> authDelete(String url, [Map<String, dynamic> body = const {}]) =>
      _guard(() async {
        final token = await _getValidToken();
        final req = http.Request('DELETE', Uri.parse(url))
          ..headers.addAll(_headers(token: token))
          ..body = jsonEncode(body);
        final streamed = await _client.send(req).timeout(_timeout);
        return _parse(await http.Response.fromStream(streamed));
      });

  /// Multipart upload. The backend's file filter rejects
  /// application/octet-stream, so the MIME type is always declared explicitly.
  ///
  /// [fieldName] and [fields] exist because the two upload endpoints disagree:
  /// `/scan/predict` takes the image as `image` with no other fields, while
  /// `/attachments` takes it as `file` alongside a `kind` and optional GPS. The
  /// defaults keep the older caller working unchanged.
  Future<Map<String, dynamic>> authPostFile(
    String url,
    String filePath, {
    String fieldName = 'image',
    Map<String, String> fields = const {},
  }) =>
      _guard(() async {
        final token = await _getValidToken();
        final request = http.MultipartRequest('POST', Uri.parse(url))
          ..headers['Authorization'] = 'Bearer $token'
          ..fields.addAll(fields);

        final ext = filePath.split('.').last.toLowerCase();
        final mime = switch (ext) {
          'png' => MediaType('image', 'png'),
          'webp' => MediaType('image', 'webp'),
          'gif' => MediaType('image', 'gif'),
          _ => MediaType('image', 'jpeg'), // jpg / heic / unknown -> jpeg
        };

        request.files.add(
          await http.MultipartFile.fromPath(fieldName, filePath, contentType: mime),
        );

        final streamed = await _client.send(request).timeout(const Duration(seconds: 60));
        return _parse(await http.Response.fromStream(streamed));
      }, timeoutMessage: 'Upload timed out. Please try again.');

  // ── Transport-level failures ────────────────────────────────────────────────

  /// Funnels every failure into an [AppException].
  ///
  /// This must be total: callers catch AppException and nothing else, so any
  /// escaping exception type would surface to the user as a button that simply
  /// does nothing. `package:http` in particular reports connection failures as
  /// [http.ClientException], not [SocketException].
  Future<Map<String, dynamic>> _guard(
    Future<Map<String, dynamic>> Function() run, {
    String timeoutMessage = 'Request timed out. Please try again.',
  }) async {
    try {
      return await run();
    } on AppException {
      rethrow;
    } on SocketException catch (e) {
      throw AppException(_unreachable(e.message), statusCode: 0);
    } on http.ClientException catch (e) {
      throw AppException(_unreachable(e.message), statusCode: 0);
    } on HandshakeException {
      throw const AppException('Secure connection failed.', statusCode: 0);
    } on TimeoutException {
      throw AppException(timeoutMessage, statusCode: 0);
    } on FormatException {
      throw const AppException(
        'Unexpected response from the server. Please try again.',
        statusCode: 0,
      );
    } catch (e) {
      // Last resort. Better a blunt message than a dead button.
      throw AppException('Something went wrong: $e', statusCode: 0);
    }
  }

  /// Connection failures are almost always configuration on a dev machine, so
  /// name the address that was actually tried.
  String _unreachable(String detail) =>
      'Cannot reach the server at ${ApiConfig.base}. '
      'Check the backend is running and the host is right'
      '${detail.isEmpty ? '' : ' ($detail)'}.';

  // ── Token refresh ───────────────────────────────────────────────────────────

  Future<String> _getValidToken() async {
    final access = await TokenStorage.getAccessToken();
    if (access != null && !_isExpired(access)) return access;

    final refresh = await TokenStorage.getRefreshToken();
    if (refresh == null || refresh.isEmpty) {
      onSessionExpired?.call();
      throw const AppException('Session expired. Please sign in again.', statusCode: 401);
    }

    try {
      final res = await _client
          .post(
            Uri.parse(ApiConfig.refresh),
            headers: _headers(),
            body: jsonEncode({'refreshToken': refresh}),
          )
          .timeout(_timeout);
      final tokens = _parse(res)['data'] as Map<String, dynamic>;
      await TokenStorage.saveTokens(
        accessToken: tokens['accessToken'] as String,
        refreshToken: tokens['refreshToken'] as String,
      );
      return tokens['accessToken'] as String;
    } on AppException catch (e) {
      // A rejected refresh token is terminal — anything else (offline, 500) is
      // transient and must not sign the user out.
      if (e.statusCode == 401) {
        await TokenStorage.clear();
        onSessionExpired?.call();
        throw const AppException('Session expired. Please sign in again.', statusCode: 401);
      }
      rethrow;
    }
  }

  /// Treats a token as expired 30s early so it cannot lapse mid-flight.
  bool _isExpired(String jwt) {
    try {
      final parts = jwt.split('.');
      if (parts.length != 3) return true;
      final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      ) as Map<String, dynamic>;
      final exp = payload['exp'] as int?;
      if (exp == null) return true;
      return DateTime.fromMillisecondsSinceEpoch(exp * 1000)
          .isBefore(DateTime.now().add(const Duration(seconds: 30)));
    } catch (_) {
      return true;
    }
  }

  /// Claims carried in the access token: `sub`, `role`, `email`.
  static Map<String, dynamic>? decodeClaims(String jwt) {
    try {
      final parts = jwt.split('.');
      if (parts.length != 3) return null;
      return jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      ) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  // ── Response parser ─────────────────────────────────────────────────────────

  Map<String, dynamic> _parse(http.Response res) {
    Map<String, dynamic> body;
    try {
      body = jsonDecode(res.body) as Map<String, dynamic>;
    } catch (_) {
      // An HTML error page or empty body — never surface raw markup to the user.
      throw AppException(
        res.statusCode >= 500
            ? 'Server error (${res.statusCode}). Please try again later.'
            : 'Unexpected response from the server. Please try again.',
        statusCode: res.statusCode,
      );
    }

    if (res.statusCode >= 200 && res.statusCode < 300) return body;

    final fieldErrors = (body['errors'] as List?)
        ?.map((e) => (e as Map).map((k, v) => MapEntry('$k', '$v')))
        .toList();

    // Everything the backend added beside the envelope is error context.
    const envelope = {'success', 'message', 'errors'};
    final details = <String, dynamic>{
      for (final entry in body.entries)
        if (!envelope.contains(entry.key)) entry.key: entry.value,
    };

    throw AppException(
      body['message'] as String? ?? 'Something went wrong',
      statusCode: res.statusCode,
      fieldErrors: fieldErrors,
      code: body['code'] as String?,
      details: details,
    );
  }
}

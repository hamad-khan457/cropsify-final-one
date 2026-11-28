import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../offline/offline_cache.dart';
import 'api_config.dart';
import 'app_exception.dart';
import 'sse.dart';
import 'token_storage.dart';

export 'sse.dart' show SseEvent;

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

  /// Told every time a request does or does not reach the server, so the app
  /// knows it is offline from the requests themselves — no extra package.
  void Function(bool reachable)? onReachability;

  /// Told when a GET was answered from the offline copy, with that copy's age.
  void Function(DateTime savedAt)? onServedFromCache;

  /// The language server messages should come back in: `ur` while a worker
  /// uses the app in Urdu, else `en`. AppState keeps it in step with the
  /// language switch. The server translates its own text; the app never
  /// guesses a translation of it.
  String language = 'en';

  Map<String, String> _headers({String? token, String? idempotencyKey}) => {
        'Content-Type': 'application/json',
        'Accept-Language': language,
        if (token != null) 'Authorization': 'Bearer $token',
        if (idempotencyKey != null) 'Idempotency-Key': idempotencyKey,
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

  /// A GET, remembered: every good answer is saved on the phone, and when the
  /// server cannot be reached the saved copy is returned instead — so the app
  /// shows the farm as it was at the last sync rather than sample data. Only a
  /// network failure falls back; a real error from the server (404, 403…) is
  /// still an error.
  Future<Map<String, dynamic>> authGet(String url) async {
    try {
      final body = await _guard(() async {
        final token = await _getValidToken();
        final res = await _client
            .get(Uri.parse(url), headers: _headers(token: token))
            .timeout(_timeout);
        return _parse(res);
      });
      unawaited(OfflineCache.instance.save(url, body));
      return body;
    } on AppException catch (e) {
      if (!e.isNetwork) rethrow;
      final cached = await OfflineCache.instance.read(url);
      if (cached == null) rethrow;
      onServedFromCache?.call(cached.savedAt);
      return cached.body;
    }
  }

  /// [idempotencyKey]: set by the offline queue, so a retry of a request that
  /// already reached the server is answered from the server's stored reply.
  Future<Map<String, dynamic>> authPost(String url, Map<String, dynamic> body,
          {String? idempotencyKey}) =>
      _guard(() async {
        final token = await _getValidToken();
        final res = await _client
            .post(Uri.parse(url),
                headers: _headers(token: token, idempotencyKey: idempotencyKey),
                body: jsonEncode(body))
            .timeout(_timeout);
        return _parse(res);
      });

  Future<Map<String, dynamic>> authPatch(String url, Map<String, dynamic> body,
          {String? idempotencyKey}) =>
      _guard(() async {
        final token = await _getValidToken();
        final res = await _client
            .patch(Uri.parse(url),
                headers: _headers(token: token, idempotencyKey: idempotencyKey),
                body: jsonEncode(body))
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

  /// A POST whose answer streams back as Server-Sent Events (the assistant).
  ///
  /// A refusal before the stream opens (404, 429, 503...) throws the usual
  /// [AppException] with the server's message and code. A server that answers
  /// with the plain envelope instead of a stream is read as a single `done`
  /// event. A connection lost mid-answer, or [idle] with nothing sent, throws a
  /// network [AppException] - never a raw socket error.
  Stream<SseEvent> authPostEvents(String url, Map<String, dynamic> body,
      {Duration idle = const Duration(seconds: 60)}) async* {
    http.StreamedResponse? res;
    final plain = await _guard(() async {
      final token = await _getValidToken();
      final req = http.Request('POST', Uri.parse(url))
        ..headers.addAll(_headers(token: token))
        ..headers['Accept'] = 'text/event-stream'
        ..body = jsonEncode(body);
      final r = await _client.send(req).timeout(idle);
      if (r.statusCode == 200 && (r.headers['content-type'] ?? '').contains('text/event-stream')) {
        res = r;
        return const <String, dynamic>{};
      }
      return _parse(await http.Response.fromStream(r));
    }, timeoutMessage: 'The answer is taking too long. Please try again.');
    if (res == null) {
      yield SseEvent('done', plain);
      return;
    }
    try {
      yield* parseSse(res!.stream.timeout(idle));
    } on TimeoutException {
      throw const AppException('The answer is taking too long. Please try again.', statusCode: 0);
    } on http.ClientException catch (e) {
      throw AppException(_unreachable(e.message), statusCode: 0);
    } on SocketException catch (e) {
      throw AppException(_unreachable(e.message), statusCode: 0);
    }
  }

  /// Multipart upload. The backend's file filter rejects
  /// application/octet-stream, so the MIME type is always declared explicitly.
  ///
  /// [fieldName] and [fields] exist because upload endpoints disagree about
  /// both: `/attachments` takes the file as `file` alongside a `kind` and
  /// optional GPS, while the older convention was a bare `image`. The defaults
  /// keep that older caller working unchanged.
  ///
  /// Disease scans do not come through here — inference runs on the device and
  /// `/scan/predict` takes JSON, so no leaf photo crosses the network.
  Future<Map<String, dynamic>> authPostFile(
    String url,
    String filePath, {
    String fieldName = 'image',
    Map<String, String> fields = const {},
    String? idempotencyKey,
  }) =>
      _guard(() async {
        final token = await _getValidToken();
        final request = http.MultipartRequest('POST', Uri.parse(url))
          ..headers['Authorization'] = 'Bearer $token'
          ..headers['Accept-Language'] = language
          ..fields.addAll(fields);
        if (idempotencyKey != null) request.headers['Idempotency-Key'] = idempotencyKey;

        final ext = filePath.split('.').last.toLowerCase();
        final mime = switch (ext) {
          'png' => MediaType('image', 'png'),
          'webp' => MediaType('image', 'webp'),
          'gif' => MediaType('image', 'gif'),
          'pdf' => MediaType('application', 'pdf'),
          'm4a' => MediaType('audio', 'mp4'), // voice messages
          _ => MediaType('image', 'jpeg'), // jpg / heic / unknown -> jpeg
        };

        request.files.add(
          await http.MultipartFile.fromPath(fieldName, filePath, contentType: mime),
        );

        final streamed = await _client.send(request).timeout(const Duration(seconds: 60));
        return _parse(await http.Response.fromStream(streamed));
      }, timeoutMessage: 'Upload timed out. Please try again.');

  /// The raw bytes of a file the API serves (a voice message's audio). Errors
  /// still come back as the JSON envelope, so they are parsed the usual way.
  Future<List<int>> authGetBytes(String url) async {
    late List<int> bytes;
    await _guard(() async {
      final token = await _getValidToken();
      final res = await _client
          .get(Uri.parse(url), headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 60));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        bytes = res.bodyBytes;
        return const <String, dynamic>{};
      }
      return _parse(res); // throws the server's error
    }, timeoutMessage: 'Download timed out. Please try again.');
    return bytes;
  }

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
      final result = await run();
      onReachability?.call(true);
      return result;
    } on AppException catch (e) {
      // A reply from the server — even an error — means it is reachable.
      onReachability?.call(!e.isNetwork);
      rethrow;
    } on SocketException catch (e) {
      onReachability?.call(false);
      throw AppException(_unreachable(e.message), statusCode: 0);
    } on http.ClientException catch (e) {
      onReachability?.call(false);
      throw AppException(_unreachable(e.message), statusCode: 0);
    } on HandshakeException {
      onReachability?.call(false);
      throw const AppException('Secure connection failed.', statusCode: 0);
    } on TimeoutException {
      onReachability?.call(false);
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

  /// A current access token, refreshed first if it is about to lapse. For the
  /// live socket ([RealtimeService]), which authenticates outside this client.
  Future<String> validToken() => _getValidToken();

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

    // This phone was logged out from another one (Security & devices): its
    // tokens are dead. Drop them and send the user to the login screen, the
    // same way an expired refresh token does.
    if (res.statusCode == 401 && body['code'] == 'SESSION_ENDED') {
      Future.microtask(() async {
        await TokenStorage.clear();
        onSessionExpired?.call();
      });
    }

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

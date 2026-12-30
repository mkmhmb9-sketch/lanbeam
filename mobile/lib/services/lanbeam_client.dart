import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/lanbeam_models.dart';

class LanBeamApiException implements Exception {
  LanBeamApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// Pure dart:io HTTP + streaming transfer + SSE client for LanBeam servers.
class LanBeamClient {
  LanBeamClient({
    required String baseUrl,
    this.pin,
    Duration timeout = const Duration(seconds: 10),
  }) : baseUrl = baseUrl.endsWith('/')
            ? baseUrl.substring(0, baseUrl.length - 1)
            : baseUrl {
    _http = HttpClient()..connectionTimeout = timeout;
  }

  final String baseUrl;
  String? pin;
  String? _sessionCookie;
  late final HttpClient _http;

  Map<String, String> get authHeaders => {
        if (_sessionCookie != null && _sessionCookie!.isNotEmpty)
          'Cookie': _sessionCookie!,
        if (pin != null && pin!.isNotEmpty) 'X-LanBeam-Pin': pin!,
      };

  String previewUrl(String fileId) =>
      '$baseUrl/api/files/${Uri.encodeComponent(fileId)}/preview';

  void _applyAuthHeaders(HttpClientRequest req) {
    req.headers.set('User-Agent', 'LanBeamMobile/1.0 (${Platform.operatingSystem})');
    if (_sessionCookie != null && _sessionCookie!.isNotEmpty) {
      req.headers.set('Cookie', _sessionCookie!);
    }
    if (pin != null && pin!.isNotEmpty) {
      req.headers.set('X-LanBeam-Pin', pin!);
    }
  }

  void _captureCookies(HttpClientResponse resp) {
    for (final cookie in resp.cookies) {
      if (cookie.name == 'lanbeam_session' && cookie.value.isNotEmpty) {
        _sessionCookie = '${cookie.name}=${cookie.value}';
      }
    }
  }

  Future<Map<String, dynamic>> _jsonRequest(
    String method,
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final uri = Uri.parse('$baseUrl$path');
    final req = await _http.openUrl(method, uri);
    _applyAuthHeaders(req);
    if (body != null) {
      final encoded = utf8.encode(jsonEncode(body));
      req.headers.contentType = ContentType.json;
      req.headers.contentLength = encoded.length;
      req.add(encoded);
    }
    final resp = await req.close();
    _captureCookies(resp);
    final text = await utf8.decoder.bind(resp).join();
    Map<String, dynamic> decoded = {};
    if (text.isNotEmpty) {
      final raw = jsonDecode(text);
      if (raw is Map<String, dynamic>) {
        decoded = raw;
      }
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw LanBeamApiException(
        (decoded['error'] ?? 'HTTP ${resp.statusCode}').toString(),
        statusCode: resp.statusCode,
      );
    }
    return decoded;
  }

  Future<ServerInfo> fetchInfo() async {
    final data = await _jsonRequest('GET', '/api/info');
    return ServerInfo.fromJson(data);
  }

  Future<void> authenticate(String candidatePin) async {
    pin = candidatePin.trim();
    await _jsonRequest('POST', '/api/auth', body: {'pin': pin});
  }

  Future<List<SharedFileItem>> listFiles() async {
    final data = await _jsonRequest('GET', '/api/files');
    final list = (data['files'] as List<dynamic>? ?? const []);
    return list
        .whereType<Map<String, dynamic>>()
        .map(SharedFileItem.fromJson)
        .toList();
  }

  Future<void> deleteFile(String fileId) async {
    await _jsonRequest('DELETE', '/api/files/${Uri.encodeComponent(fileId)}');
  }

  /// Stream a file directly from phone storage to the PC with live byte progress.
  Future<SharedFileItem> uploadFile(
    File file, {
    String? customName,
    void Function(int sentBytes, int totalBytes)? onProgress,
  }) async {
    final totalBytes = await file.length();
    final filename = customName ?? file.uri.pathSegments.last;
    final uri = Uri.parse('$baseUrl/api/upload');

    final req = await _http.postUrl(uri);
    _applyAuthHeaders(req);
    req.headers.set('Content-Type', 'application/octet-stream');
    req.headers.set('X-Filename', Uri.encodeComponent(filename));
    req.headers.contentLength = totalBytes;

    int sent = 0;
    await for (final chunk in file.openRead()) {
      req.add(chunk);
      sent += chunk.length;
      onProgress?.call(sent, totalBytes);
    }

    final resp = await req.close();
    _captureCookies(resp);
    final raw = await utf8.decoder.bind(resp).join();
    final decoded = raw.isNotEmpty
        ? jsonDecode(raw) as Map<String, dynamic>
        : <String, dynamic>{};

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw LanBeamApiException(
        (decoded['error'] ?? 'Upload failed (${resp.statusCode})').toString(),
        statusCode: resp.statusCode,
      );
    }
    return SharedFileItem.fromJson(decoded['file'] as Map<String, dynamic>);
  }

  /// Stream a shared file from the PC directly to `targetDirectory` on the phone.
  Future<File> downloadFile(
    SharedFileItem item,
    Directory targetDirectory, {
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    if (!await targetDirectory.exists()) {
      await targetDirectory.create(recursive: true);
    }
    final uri = Uri.parse(
      '$baseUrl/api/files/${Uri.encodeComponent(item.id)}/download',
    );
    final req = await _http.getUrl(uri);
    _applyAuthHeaders(req);

    final resp = await req.close();
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw LanBeamApiException(
        'Download failed (${resp.statusCode})',
        statusCode: resp.statusCode,
      );
    }

    final safeName = item.name.replaceAll(RegExp(r'[/\\:*?"<>|]'), '_');
    File outFile = File('${targetDirectory.path}${Platform.pathSeparator}$safeName');
    int suffix = 1;
    while (await outFile.exists()) {
      final dot = safeName.lastIndexOf('.');
      final numbered = dot > 0
          ? '${safeName.substring(0, dot)} ($suffix)${safeName.substring(dot)}'
          : '$safeName ($suffix)';
      outFile = File('${targetDirectory.path}${Platform.pathSeparator}$numbered');
      suffix++;
    }

    final sink = outFile.openWrite();
    int received = 0;
    final total = resp.contentLength > 0 ? resp.contentLength : item.size;
    try {
      await for (final chunk in resp) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
    } finally {
      await sink.flush();
      await sink.close();
    }
    return outFile;
  }

  Future<List<TextSnippetItem>> listTexts() async {
    final data = await _jsonRequest('GET', '/api/texts');
    final list = (data['texts'] as List<dynamic>? ?? const []);
    return list
        .whereType<Map<String, dynamic>>()
        .map(TextSnippetItem.fromJson)
        .toList();
  }

  Future<TextSnippetItem> sendText(String content) async {
    final data = await _jsonRequest('POST', '/api/texts', body: {'content': content});
    return TextSnippetItem.fromJson(data['text'] as Map<String, dynamic>);
  }

  Future<void> deleteText(String textId) async {
    await _jsonRequest('DELETE', '/api/texts/${Uri.encodeComponent(textId)}');
  }

  Future<void> clearTexts() async {
    await _jsonRequest('DELETE', '/api/texts');
  }

  /// Subscribe to Server-Sent Events (`/api/events`) for instant real-time updates.
  Stream<SseEvent> connectEvents() {
    final controller = StreamController<SseEvent>();
    HttpClient? sseHttp;
    bool cancelled = false;

    () async {
      try {
        sseHttp = HttpClient()..connectionTimeout = const Duration(seconds: 10);
        final req = await sseHttp!.getUrl(Uri.parse('$baseUrl/api/events'));
        _applyAuthHeaders(req);
        req.headers.set('Accept', 'text/event-stream');
        final resp = await req.close();
        if (resp.statusCode != 200) {
          throw LanBeamApiException('SSE error (${resp.statusCode})', statusCode: resp.statusCode);
        }

        String currentEvent = 'message';
        final dataLines = <String>[];

        await for (final line
            in resp.transform(utf8.decoder).transform(const LineSplitter())) {
          if (cancelled) break;
          if (line.isEmpty) {
            if (dataLines.isNotEmpty) {
              try {
                final decoded = jsonDecode(dataLines.join('\n'));
                if (decoded is Map<String, dynamic>) {
                  controller.add(SseEvent(event: currentEvent, data: decoded));
                }
              } catch (_) {}
              dataLines.clear();
              currentEvent = 'message';
            }
          } else if (line.startsWith('event:')) {
            currentEvent = line.substring(6).trim();
          } else if (line.startsWith('data:')) {
            dataLines.add(line.substring(5).trim());
          }
        }
      } catch (err, st) {
        if (!cancelled && !controller.isClosed) {
          controller.addError(err, st);
        }
      } finally {
        sseHttp?.close(force: true);
        if (!controller.isClosed) {
          await controller.close();
        }
      }
    }();

    controller.onCancel = () {
      cancelled = true;
      sseHttp?.close(force: true);
    };

    return controller.stream;
  }

  void close() {
    _http.close(force: true);
  }
}

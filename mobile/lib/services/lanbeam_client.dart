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

class TransferCancelledException implements Exception {
  const TransferCancelledException();

  @override
  String toString() => 'Transfer cancelled';
}

/// Cooperative cancellation handle for active uploads and downloads.
class TransferCancelToken {
  bool _cancelled = false;
  final List<void Function()> _listeners = [];

  bool get isCancelled => _cancelled;

  void onCancel(void Function() cb) {
    if (_cancelled) {
      cb();
    } else {
      _listeners.add(cb);
    }
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final cb in List<void Function()>.from(_listeners)) {
      try {
        cb();
      } catch (_) {}
    }
    _listeners.clear();
  }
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
    _http = HttpClient()
      ..connectionTimeout = timeout
      ..idleTimeout = const Duration(seconds: 30)
      ..maxConnectionsPerHost = 6;
  }

  static const int _flushIntervalBytes = 1024 * 1024;
  static const int _diskFlushIntervalBytes = 2 * 1024 * 1024;
  static const int _progressThrottleMs = 100;

  final String baseUrl;
  String? pin;
  String? _sessionCookie;
  late final HttpClient _http;

  Map<String, String> get authHeaders {
    if (_sessionCookie != null && _sessionCookie!.isNotEmpty) {
      return {'Cookie': _sessionCookie!};
    }
    if (pin != null && pin!.isNotEmpty) {
      return {'X-LanBeam-Pin': pin!};
    }
    return const {};
  }

  String previewUrl(String fileId) =>
      '$baseUrl/api/files/${Uri.encodeComponent(fileId)}/preview';

  void _applyAuthHeaders(HttpClientRequest req, {bool includePinFallback = true}) {
    req.headers.set('User-Agent', 'LanBeamMobile/1.6 (${Platform.operatingSystem})');
    if (_sessionCookie != null && _sessionCookie!.isNotEmpty) {
      req.headers.set('Cookie', _sessionCookie!);
    } else if (includePinFallback && pin != null && pin!.isNotEmpty) {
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
    bool includePinFallback = true,
  }) async {
    final uri = Uri.parse('$baseUrl$path');
    final req = await _http.openUrl(method, uri);
    _applyAuthHeaders(req, includePinFallback: includePinFallback);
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
    final data = await _jsonRequest('GET', '/api/info', includePinFallback: false);
    return ServerInfo.fromJson(data);
  }

  Future<void> authenticate(String candidatePin) async {
    final trimmed = candidatePin.trim();
    await _jsonRequest(
      'POST',
      '/api/auth',
      body: {'pin': trimmed},
      includePinFallback: false,
    );
    pin = trimmed;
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

  /// Stream a file directly from phone storage to PC with true network backpressure & cancel support.
  Future<SharedFileItem> uploadFile(
    File file, {
    String? customName,
    TransferCancelToken? cancelToken,
    void Function(int sentBytes, int totalBytes)? onProgress,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw const TransferCancelledException();
    }
    final totalBytes = await file.length();
    final filename = customName ?? file.uri.pathSegments.last;
    final uri = Uri.parse('$baseUrl/api/upload');

    final req = await _http.postUrl(uri);
    req.bufferOutput = false;
    _applyAuthHeaders(req);
    req.headers.set('Content-Type', 'application/octet-stream');
    req.headers.set('X-Filename', Uri.encodeComponent(filename));
    req.headers.contentLength = totalBytes;

    cancelToken?.onCancel(() {
      try {
        req.abort(const TransferCancelledException());
      } catch (_) {}
    });

    final watch = Stopwatch()..start();
    int lastReportMs = -_progressThrottleMs;
    int sent = 0;
    int unflushed = 0;
    try {
      await for (final chunk in file.openRead()) {
        if (cancelToken?.isCancelled == true) {
          req.abort(const TransferCancelledException());
          throw const TransferCancelledException();
        }
        req.add(chunk);
        sent += chunk.length;
        unflushed += chunk.length;
        if (unflushed >= _flushIntervalBytes) {
          await req.flush();
          unflushed = 0;
        }
        if (onProgress != null) {
          final nowMs = watch.elapsedMilliseconds;
          if (nowMs - lastReportMs >= _progressThrottleMs) {
            lastReportMs = nowMs;
            onProgress(sent, totalBytes);
          }
        }
      }
      if (unflushed > 0) {
        await req.flush();
      }
      onProgress?.call(sent, totalBytes);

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
    } catch (err) {
      if (cancelToken?.isCancelled == true || err is TransferCancelledException) {
        throw const TransferCancelledException();
      }
      rethrow;
    }
  }

  /// Stream a shared file from the PC directly to `targetDirectory` on the phone with cancel support.
  Future<File> downloadFile(
    SharedFileItem item,
    Directory targetDirectory, {
    TransferCancelToken? cancelToken,
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw const TransferCancelledException();
    }
    if (!await targetDirectory.exists()) {
      await targetDirectory.create(recursive: true);
    }
    final uri = Uri.parse(
      '$baseUrl/api/files/${Uri.encodeComponent(item.id)}/download',
    );
    final req = await _http.getUrl(uri);
    _applyAuthHeaders(req);
    req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    cancelToken?.onCancel(() {
      try {
        req.abort(const TransferCancelledException());
      } catch (_) {}
    });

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
    final watch = Stopwatch()..start();
    int lastReportMs = -_progressThrottleMs;
    int received = 0;
    int unflushed = 0;
    final total = resp.contentLength > 0 ? resp.contentLength : item.size;
    bool completed = false;
    try {
      await for (final chunk in resp) {
        if (cancelToken?.isCancelled == true) {
          throw const TransferCancelledException();
        }
        sink.add(chunk);
        received += chunk.length;
        unflushed += chunk.length;
        if (unflushed >= _diskFlushIntervalBytes) {
          await sink.flush();
          unflushed = 0;
        }
        if (onProgress != null) {
          final nowMs = watch.elapsedMilliseconds;
          if (nowMs - lastReportMs >= _progressThrottleMs) {
            lastReportMs = nowMs;
            onProgress(received, total);
          }
        }
      }
      await sink.flush();
      onProgress?.call(received, total);
      completed = true;
    } catch (err) {
      if (cancelToken?.isCancelled == true || err is TransferCancelledException) {
        throw const TransferCancelledException();
      }
      rethrow;
    } finally {
      await sink.close();
      if (!completed) {
        try {
          if (await outFile.exists()) await outFile.delete();
        } catch (_) {}
      }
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

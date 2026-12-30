import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

class IncomingShareFile {
  const IncomingShareFile({required this.path, required this.name});

  final String path;
  final String name;
}

class IncomingSharePayload {
  const IncomingSharePayload({
    this.files = const [],
    this.text,
  });

  final List<IncomingShareFile> files;
  final String? text;

  bool get isEmpty => files.isEmpty && (text == null || text!.isEmpty);
}

class SavedPublicFile {
  const SavedPublicFile({required this.uriOrPath, required this.displayPath});

  final String uriOrPath;
  final String displayPath;
}

/// Bridge to Android native MediaStore downloads, FileProvider open, and Share Sheet intake.
class NativeBridge {
  NativeBridge._();

  static const _channel = MethodChannel('com.lanbeam.lanbeam_mobile/native');
  static final _shareController = StreamController<IncomingSharePayload>.broadcast();
  static bool _initialized = false;

  static Stream<IncomingSharePayload> get onShareReceived {
    _ensureInitialized();
    return _shareController.stream;
  }

  static void _ensureInitialized() {
    if (_initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onShareReceived' && call.arguments is Map) {
        final parsed = _parseShareMap(call.arguments as Map);
        if (!parsed.isEmpty) {
          _shareController.add(parsed);
        }
      }
    });
  }

  static IncomingSharePayload _parseShareMap(Map<dynamic, dynamic> raw) {
    final files = <IncomingShareFile>[];
    final rawFiles = raw['files'];
    if (rawFiles is List) {
      for (final item in rawFiles) {
        if (item is Map) {
          final path = item['path']?.toString() ?? '';
          final name = item['name']?.toString() ?? 'file';
          if (path.isNotEmpty) {
            files.add(IncomingShareFile(path: path, name: name));
          }
        }
      }
    }
    final text = raw['text']?.toString().trim();
    return IncomingSharePayload(
      files: files,
      text: (text != null && text.isNotEmpty) ? text : null,
    );
  }

  static Future<IncomingSharePayload?> consumePendingShare() async {
    _ensureInitialized();
    if (!Platform.isAndroid) return null;
    try {
      final raw = await _channel.invokeMethod<dynamic>('consumePendingShare');
      if (raw is Map) {
        final parsed = _parseShareMap(raw);
        return parsed.isEmpty ? null : parsed;
      }
    } catch (_) {}
    return null;
  }

  /// Copy a downloaded temp file into Android public Pictures/Movies/Downloads/LanBeam.
  static Future<SavedPublicFile?> saveToPublicDownloads({
    required File sourceFile,
    required String fileName,
    required String mimeType,
  }) async {
    if (!Platform.isAndroid) return null;
    try {
      final res = await _channel.invokeMethod<dynamic>('saveToPublicDownloads', {
        'sourcePath': sourceFile.path,
        'fileName': fileName,
        'mimeType': mimeType,
      });
      if (res is Map) {
        final uri = res['uri']?.toString() ?? '';
        final display = res['displayPath']?.toString() ?? fileName;
        if (uri.isNotEmpty) {
          return SavedPublicFile(uriOrPath: uri, displayPath: display);
        }
      }
    } catch (_) {}
    return null;
  }

  static Future<bool> openFile({
    required String uriOrPath,
    required String mimeType,
  }) async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('openFile', {
        'uriOrPath': uriOrPath,
        'mimeType': mimeType,
      });
      return ok == true;
    } catch (_) {
      return false;
    }
  }
}

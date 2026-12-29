/// Data models and URL parsing utilities for LanBeam Mobile.
library;

class ParsedConnectionTarget {
  const ParsedConnectionTarget({
    required this.baseUrl,
    this.pin,
  });

  final String baseUrl;
  final String? pin;
}

class LanBeamUrlParser {
  /// Parse a raw QR scan result or manual user input into a normalized base URL and optional PIN.
  static ParsedConnectionTarget? parse(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return null;

    final withScheme =
        trimmed.startsWith('http://') || trimmed.startsWith('https://')
            ? trimmed
            : 'http://$trimmed';

    final uri = Uri.tryParse(withScheme);
    if (uri == null || uri.host.isEmpty) return null;

    final portPart = uri.hasPort ? ':${uri.port}' : '';
    final baseUrl = '${uri.scheme}://${uri.host}$portPart';
    final pin = uri.queryParameters['pin']?.trim();

    return ParsedConnectionTarget(
      baseUrl: baseUrl,
      pin: (pin != null && pin.isNotEmpty) ? pin : null,
    );
  }
}

class ServerInfo {
  const ServerInfo({
    required this.app,
    required this.version,
    required this.hostName,
    required this.port,
    required this.primaryUrl,
    required this.pinRequired,
    required this.authenticated,
    required this.readOnly,
  });

  final String app;
  final String version;
  final String hostName;
  final int port;
  final String primaryUrl;
  final bool pinRequired;
  final bool authenticated;
  final bool readOnly;

  factory ServerInfo.fromJson(Map<String, dynamic> json) {
    return ServerInfo(
      app: (json['app'] ?? 'LanBeam').toString(),
      version: (json['version'] ?? '1.0.0').toString(),
      hostName: (json['host_name'] ?? 'Computer').toString(),
      port: (json['port'] as num?)?.toInt() ?? 8765,
      primaryUrl: (json['primary_url'] ?? '').toString(),
      pinRequired: json['pin_required'] == true,
      authenticated: json['authenticated'] == true,
      readOnly: json['read_only'] == true,
    );
  }
}

class SharedFileItem {
  const SharedFileItem({
    required this.id,
    required this.name,
    required this.size,
    required this.mimeType,
    required this.category,
    required this.sha256Short,
    required this.sender,
    required this.createdAt,
  });

  final String id;
  final String name;
  final int size;
  final String mimeType;
  final String category;
  final String sha256Short;
  final String sender;
  final double createdAt;

  factory SharedFileItem.fromJson(Map<String, dynamic> json) {
    return SharedFileItem(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? 'file').toString(),
      size: (json['size'] as num?)?.toInt() ?? 0,
      mimeType: (json['mime_type'] ?? 'application/octet-stream').toString(),
      category: (json['category'] ?? 'file').toString(),
      sha256Short: (json['sha256_short'] ?? '').toString(),
      sender: (json['sender'] ?? '').toString(),
      createdAt: (json['created_at'] as num?)?.toDouble() ?? 0,
    );
  }
}

class TextSnippetItem {
  const TextSnippetItem({
    required this.id,
    required this.content,
    required this.sender,
    required this.createdAt,
  });

  final String id;
  final String content;
  final String sender;
  final double createdAt;

  factory TextSnippetItem.fromJson(Map<String, dynamic> json) {
    return TextSnippetItem(
      id: (json['id'] ?? '').toString(),
      content: (json['content'] ?? '').toString(),
      sender: (json['sender'] ?? '').toString(),
      createdAt: (json['created_at'] as num?)?.toDouble() ?? 0,
    );
  }
}

class SseEvent {
  const SseEvent({required this.event, required this.data});

  final String event;
  final Map<String, dynamic> data;
}

String formatFileBytes(int bytes) {
  if (bytes < 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  double value = bytes.toDouble();
  int idx = 0;
  while (value >= 1024 && idx < units.length - 1) {
    value /= 1024;
    idx++;
  }
  return idx == 0 ? '${value.round()} B' : '${value.toStringAsFixed(1)} ${units[idx]}';
}

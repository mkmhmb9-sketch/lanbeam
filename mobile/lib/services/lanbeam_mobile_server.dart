import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../models/lanbeam_models.dart';
import 'lan_discovery.dart';
import 'mobile_web_ui.dart';

class PhoneNetworkAddress {
  const PhoneNetworkAddress({
    required this.ip,
    required this.interfaceName,
    required this.isHotspot,
  });

  final String ip;
  final String interfaceName;
  final bool isHotspot;

  Map<String, dynamic> toJson() => {
        'ip': ip,
        'interface': interfaceName,
        'is_primary': false,
      };
}

class HostedFileRecord {
  HostedFileRecord({
    required this.id,
    required this.name,
    required this.file,
    required this.size,
    required this.mimeType,
    required this.category,
    required this.sender,
    required this.createdAt,
    required this.managed,
    this.savedPublicPath,
    this.savedPublicUri,
  });

  final String id;
  final String name;
  final File file;
  final int size;
  final String mimeType;
  final String category;
  final String sender;
  final double createdAt;
  final bool managed;
  String? savedPublicPath;
  String? savedPublicUri;

  SharedFileItem toSharedFileItem() => SharedFileItem(
        id: id,
        name: name,
        size: size,
        mimeType: mimeType,
        category: category,
        sha256Short: '',
        sender: sender,
        createdAt: createdAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'size': size,
        'mime_type': mimeType,
        'category': category,
        'previewable': category == 'image' ||
            category == 'video' ||
            category == 'audio' ||
            category == 'pdf' ||
            (category == 'text' && size <= 512 * 1024),
        'sha256': '',
        'sha256_short': '',
        'sender': sender,
        'created_at': createdAt,
        'managed': managed,
      };
}

class IncomingTransferProgress {
  const IncomingTransferProgress({
    required this.fileName,
    required this.receivedBytes,
    required this.totalBytes,
    required this.bytesPerSecond,
  });

  final String fileName;
  final int receivedBytes;
  final int totalBytes;
  final int bytesPerSecond;

  double? get fraction =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : null;
}

class _SsePeer {
  _SsePeer({required this.id, required this.response});

  final String id;
  final HttpResponse response;
  Timer? keepalive;
  bool closed = false;

  void send(String event, Map<String, dynamic> data) {
    if (closed) return;
    try {
      response.write('event: $event\ndata: ${jsonEncode(data)}\n\n');
    } catch (_) {
      close();
    }
  }

  void sendKeepalive() {
    if (closed) return;
    try {
      response.write(': keepalive\n\n');
    } catch (_) {
      close();
    }
  }

  void close() {
    if (closed) return;
    closed = true;
    keepalive?.cancel();
    try {
      response.close();
    } catch (_) {}
  }
}

/// Full pure-Dart LanBeam HTTP + SSE + UDP Discovery Server running natively on a phone,
/// enabling direct Phone-to-Phone (and Phone-to-Browser / Hotspot) file & text transfers.
class LanBeamMobileServer {
  LanBeamMobileServer({
    required this.stagingDir,
    this.hostName,
    this.preferredPort = 8765,
    String? pin,
    this.readOnly = false,
    this.enableDiscovery = true,
    this.onStateChanged,
    this.onFileReceived,
    this.onIncomingProgress,
  }) : _pin = (pin != null && pin.trim().isNotEmpty) ? pin.trim() : null;

  static const String cookieName = 'lanbeam_session';
  static const int maxPinFailures = 5;
  static const Duration lockoutDuration = Duration(seconds: 60);
  static const Duration sessionTtl = Duration(hours: 12);
  static const int _uploadDiskFlushBytes = 2 * 1024 * 1024;
  static final List<int> _cachedWebUiBytes = utf8.encode(mobileHostWebUiHtml);
  static final RegExp _fileServeRe =
      RegExp(r'^/api/files/([a-zA-Z0-9_-]+)/(download|preview)$');
  static final RegExp _fileDeleteRe = RegExp(r'^/api/files/([a-zA-Z0-9_-]+)$');
  static final RegExp _textDeleteRe = RegExp(r'^/api/texts/([a-zA-Z0-9_-]+)$');
  static final RegExp _rangeRe = RegExp(r'^bytes=(\d*)-(\d*)$');

  static const Set<String> _textPlainPreviewExts = {
    '.html',
    '.htm',
    '.xhtml',
    '.xml',
    '.js',
    '.mjs',
    '.cjs',
  };

  final Directory stagingDir;
  final String? hostName;
  final int preferredPort;
  final bool enableDiscovery;
  final void Function()? onStateChanged;
  final Future<void> Function(HostedFileRecord record)? onFileReceived;
  final void Function(IncomingTransferProgress? progress)? onIncomingProgress;

  String? _pin;
  bool readOnly;

  HttpServer? _httpServer;
  RawDatagramSocket? _udpSocket;
  List<PhoneNetworkAddress> _addresses = [];
  final List<HostedFileRecord> _files = [];
  final List<TextSnippetItem> _texts = [];
  final Map<String, _SsePeer> _peers = {};
  final Map<String, DateTime> _sessions = {};
  final Map<String, List<DateTime>> _pinFailures = {};
  final Map<String, DateTime> _lockedUntil = {};
  final Random _rng = Random.secure();

  bool get isRunning => _httpServer != null;
  int get port => _httpServer?.port ?? preferredPort;
  String? get pin => _pin;
  bool get pinEnabled => _pin != null && _pin!.isNotEmpty;
  String get displayName =>
      (hostName != null && hostName!.trim().isNotEmpty)
          ? hostName!.trim()
          : (Platform.isIOS ? 'iPhone' : 'Android Phone');
  List<PhoneNetworkAddress> get addresses => List.unmodifiable(_addresses);
  List<HostedFileRecord> get files => List.unmodifiable(_files);
  List<TextSnippetItem> get texts => List.unmodifiable(_texts);
  int get connectedPeersCount => _peers.length;

  static Future<List<PhoneNetworkAddress>> discoverPhoneAddresses() async {
    final found = <PhoneNetworkAddress>[];
    final seen = <String>{};
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        final name = iface.name;
        final lower = name.toLowerCase();
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (ip.startsWith('127.') || ip.startsWith('169.254.')) continue;
          if (!seen.add(ip)) continue;
          final isHotspot = lower.contains('ap') ||
              lower.contains('swlan') ||
              lower.contains('bridge') ||
              ip.startsWith('192.168.43.') ||
              ip.startsWith('172.20.10.');
          found.add(
            PhoneNetworkAddress(
              ip: ip,
              interfaceName: name,
              isHotspot: isHotspot,
            ),
          );
        }
      }
    } catch (_) {}

    int score(PhoneNetworkAddress a) {
      final lower = a.interfaceName.toLowerCase();
      final isCellOrVpn = lower.contains('rmnet') ||
          lower.contains('ccmni') ||
          lower.contains('pdp') ||
          lower.contains('tun') ||
          lower.contains('wg') ||
          lower.contains('tailscale') ||
          lower.contains('docker');
      if (isCellOrVpn) return 3;
      if (lower.startsWith('wlan') || lower == 'en0' || a.isHotspot) return 0;
      if (a.ip.startsWith('192.168.') || a.ip.startsWith('10.')) return 1;
      return 2;
    }

    found.sort((a, b) {
      final diff = score(a).compareTo(score(b));
      return diff != 0 ? diff : a.ip.compareTo(b.ip);
    });
    return found;
  }

  Future<List<PhoneNetworkAddress>> refreshAddresses() async {
    _addresses = await discoverPhoneAddresses();
    onStateChanged?.call();
    return _addresses;
  }

  String buildShareUrl({String? ip, bool includePin = false}) {
    final chosen = (ip != null && ip.isNotEmpty)
        ? ip
        : (_addresses.isNotEmpty ? _addresses.first.ip : '127.0.0.1');
    var url = 'http://$chosen:$port';
    if (includePin && pinEnabled) {
      url += '/?pin=${Uri.encodeQueryComponent(_pin!)}';
    }
    return url;
  }

  Future<void> start({InternetAddress? bindAddress}) async {
    if (_httpServer != null) return;
    if (!await stagingDir.exists()) {
      await stagingDir.create(recursive: true);
    }
    _addresses = await discoverPhoneAddresses();

    final host = bindAddress ?? InternetAddress.anyIPv4;
    HttpServer? bound;
    final candidates = <int>[
      preferredPort,
      for (int p = preferredPort + 1; p <= preferredPort + 20; p++) p,
      0,
    ];
    for (final candidate in candidates) {
      try {
        bound = await HttpServer.bind(host, candidate, shared: false);
        break;
      } catch (_) {
        continue;
      }
    }
    if (bound == null) {
      throw const SocketException('Could not bind local HTTP port on phone');
    }

    _httpServer = bound;
    _httpServer!.idleTimeout = const Duration(seconds: 60);
    _httpServer!.listen(_handleRequest, onError: (_) {});

    if (enableDiscovery) {
      await _startUdpDiscovery();
    }
    onStateChanged?.call();
  }

  Future<void> _startUdpDiscovery() async {
    try {
      final sock = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        LanDiscoveryService.discoveryUdpPort,
        reuseAddress: true,
      );
      sock.broadcastEnabled = true;
      _udpSocket = sock;
      sock.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = sock.receive();
        if (dg == null) return;
        final text = utf8.decode(dg.data, allowMalformed: true).trim();
        if (text.startsWith(LanDiscoveryService.discoveryMagic)) {
          final reply = utf8.encode(jsonEncode({
            'ok': true,
            'app': 'LanBeam',
            'version': '1.6.0',
            'host_name': displayName,
            'port': port,
            'scheme': 'http',
            'device_type': 'mobile',
            'pin_required': pinEnabled,
          }));
          try {
            sock.send(reply, dg.address, dg.port);
          } catch (_) {}
        }
      }, onError: (_) {});
    } catch (_) {
      // UDP port busy or restricted — HTTP /api/ping fallback & QR still work
    }
  }

  Future<void> stop({bool cleanupStaging = true}) async {
    for (final peer in List<_SsePeer>.from(_peers.values)) {
      peer.close();
    }
    _peers.clear();
    _udpSocket?.close();
    _udpSocket = null;

    final srv = _httpServer;
    _httpServer = null;
    if (srv != null) {
      await srv.close(force: true);
    }

    if (cleanupStaging) {
      try {
        if (await stagingDir.exists()) {
          await stagingDir.delete(recursive: true);
        }
      } catch (_) {}
    }
    onStateChanged?.call();
  }

  // --- Live Settings & Host Controls ---------------------------------------

  void updateSettings({
    String? pin,
    bool updatePin = false,
    bool? readOnly,
  }) {
    bool pinChanged = false;
    bool roChanged = false;

    if (updatePin) {
      final cleaned = (pin != null && pin.trim().isNotEmpty) ? pin.trim() : null;
      if (cleaned != _pin) {
        _pin = cleaned;
        _sessions.clear();
        _pinFailures.clear();
        _lockedUntil.clear();
        pinChanged = true;
        for (final peer in List<_SsePeer>.from(_peers.values)) {
          peer.send('auth_changed', {'reason': 'pin_updated'});
          peer.close();
        }
        _peers.clear();
      }
    }

    if (readOnly != null && readOnly != this.readOnly) {
      this.readOnly = readOnly;
      roChanged = true;
    }

    if (roChanged && !pinChanged) {
      _broadcast('settings_updated', {
        'read_only': this.readOnly,
        'pin_required': pinEnabled,
      });
    }
    onStateChanged?.call();
  }

  Future<HostedFileRecord?> addLocalFile(File file, {String? customName}) async {
    if (!await file.exists()) return null;
    final stat = await file.stat();
    final name = _sanitizeFilename(customName ?? file.uri.pathSegments.last);
    final mime = _guessMimeType(name);
    final record = HostedFileRecord(
      id: _randomHex(6),
      name: name,
      file: file,
      size: stat.size,
      mimeType: mime,
      category: _guessCategory(mime, name),
      sender: displayName,
      createdAt: DateTime.now().millisecondsSinceEpoch / 1000.0,
      managed: false,
    );
    _files.insert(0, record);
    _broadcast('file_added', record.toJson());
    onStateChanged?.call();
    return record;
  }

  bool deleteFile(String fileId) {
    final idx = _files.indexWhere((f) => f.id == fileId);
    if (idx < 0) return false;
    final removed = _files.removeAt(idx);
    if (removed.managed) {
      try {
        if (removed.file.existsSync()) removed.file.deleteSync();
      } catch (_) {}
    }
    _broadcast('file_deleted', {'id': fileId});
    onStateChanged?.call();
    return true;
  }

  TextSnippetItem addText(String content, {String? sender}) {
    final cleaned = content.trim();
    if (cleaned.isEmpty) {
      throw const FormatException('Text content cannot be empty');
    }
    if (cleaned.length > 50000) {
      throw const FormatException('Text exceeds maximum length');
    }
    final item = TextSnippetItem(
      id: _randomHex(6),
      content: cleaned,
      sender: sender ?? displayName,
      createdAt: DateTime.now().millisecondsSinceEpoch / 1000.0,
    );
    _texts.insert(0, item);
    if (_texts.length > 200) {
      _texts.removeRange(200, _texts.length);
    }
    _broadcast('text_added', {
      'id': item.id,
      'content': item.content,
      'sender': item.sender,
      'created_at': item.createdAt,
    });
    onStateChanged?.call();
    return item;
  }

  bool deleteText(String textId) {
    final before = _texts.length;
    _texts.removeWhere((x) => x.id == textId);
    if (_texts.length < before) {
      _broadcast('text_deleted', {'id': textId});
      onStateChanged?.call();
      return true;
    }
    return false;
  }

  int clearTexts() {
    final count = _texts.length;
    if (count == 0) return 0;
    _texts.clear();
    _broadcast('texts_cleared', {'count': count});
    onStateChanged?.call();
    return count;
  }

  // --- Auth & Rate Limiting ------------------------------------------------

  String _randomHex(int byteCount) {
    final bytes = List<int>.generate(byteCount, (_) => _rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  String generatePin([int digits = 4]) {
    return List.generate(digits, (_) => _rng.nextInt(10).toString()).join();
  }

  int _lockoutRemainingSeconds(String ip) {
    final until = _lockedUntil[ip];
    if (until == null) return 0;
    final diff = until.difference(DateTime.now());
    if (diff.inMilliseconds <= 0) {
      _lockedUntil.remove(ip);
      return 0;
    }
    return (diff.inMilliseconds / 1000).ceil().clamp(1, 3600);
  }

  int _recordPinFailure(String ip) {
    final now = DateTime.now();
    final cutoff = now.subtract(lockoutDuration);
    final list = (_pinFailures[ip] ?? <DateTime>[])
        .where((ts) => ts.isAfter(cutoff))
        .toList()
      ..add(now);
    if (list.length >= maxPinFailures) {
      _pinFailures.remove(ip);
      _lockedUntil[ip] = now.add(lockoutDuration);
      return lockoutDuration.inSeconds;
    }
    _pinFailures[ip] = list;
    return 0;
  }

  void _clearPinFailures(String ip) {
    _pinFailures.remove(ip);
    _lockedUntil.remove(ip);
  }

  bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    int diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  bool _verifyPin(String? candidate) {
    if (!pinEnabled) return true;
    if (candidate == null || candidate.isEmpty) return false;
    return _constantTimeEquals(candidate.trim(), _pin!);
  }

  String _issueSessionToken() {
    final token = _randomHex(24);
    _sessions[token] = DateTime.now().add(sessionTtl);
    return token;
  }

  bool _verifySessionCookie(HttpRequest req) {
    for (final c in req.cookies) {
      if (c.name == cookieName) {
        final exp = _sessions[c.value];
        if (exp != null && exp.isAfter(DateTime.now())) {
          return true;
        }
      }
    }
    return false;
  }

  String _clientIp(HttpRequest req) =>
      req.connectionInfo?.remoteAddress.address ?? 'unknown';

  String _deviceLabel(HttpRequest req) {
    final ua = (req.headers.value(HttpHeaders.userAgentHeader) ?? '').toLowerCase();
    final ip = _clientIp(req);
    String kind = 'Device';
    if (ua.contains('iphone')) {
      kind = 'iPhone';
    } else if (ua.contains('ipad')) {
      kind = 'iPad';
    } else if (ua.contains('android')) {
      kind = 'Android';
    } else if (ua.contains('macintosh') || ua.contains('mac os')) {
      kind = 'Mac';
    } else if (ua.contains('windows')) {
      kind = 'Windows PC';
    } else if (ua.contains('linux')) {
      kind = 'Linux PC';
    }
    return '$kind ($ip)';
  }

  bool _isAuthenticated(HttpRequest req) {
    if (!pinEnabled) return true;
    if (_verifySessionCookie(req)) return true;
    final headerPin = req.headers.value('X-LanBeam-Pin');
    if (headerPin != null) {
      final ip = _clientIp(req);
      if (_lockoutRemainingSeconds(ip) > 0) return false;
      if (_verifyPin(headerPin)) {
        _clearPinFailures(ip);
        return true;
      }
      _recordPinFailure(ip);
    }
    return false;
  }

  Future<bool> _requireAuth(HttpRequest req) async {
    if (_isAuthenticated(req)) return true;
    final ip = _clientIp(req);
    final retryAfter = _lockoutRemainingSeconds(ip);
    if (retryAfter > 0) {
      await _sendJson(
        req.response,
        {'error': 'Too many wrong PIN attempts. Wait ${retryAfter}s.', 'code': 'RATE_LIMITED'},
        status: HttpStatus.tooManyRequests,
        extraHeaders: {'Retry-After': '$retryAfter'},
      );
      return false;
    }
    await _sendJson(
      req.response,
      {'error': 'PIN authentication required', 'code': 'AUTH_REQUIRED'},
      status: HttpStatus.unauthorized,
    );
    return false;
  }

  Future<bool> _requireWritable(HttpRequest req) async {
    if (!readOnly) return true;
    await _sendJson(
      req.response,
      {'error': 'Server is running in read-only mode', 'code': 'READ_ONLY'},
      status: HttpStatus.forbidden,
    );
    return false;
  }

  // --- HTTP Router & Handlers ----------------------------------------------

  Future<void> _handleRequest(HttpRequest req) async {
    final path = req.uri.path;
    final method = req.method.toUpperCase();
    try {
      if (method == 'GET') {
        if (path == '/') {
          await _handleIndex(req);
          return;
        }
        if (path == '/api/ping') {
          await _sendJson(req.response, {
            'ok': true,
            'app': 'LanBeam',
            'version': '1.6.0',
            'host_name': displayName,
            'port': port,
            'scheme': 'http',
            'device_type': 'mobile',
            'pin_required': pinEnabled,
          });
          return;
        }
        if (path == '/api/info') {
          final authed = _isAuthenticated(req);
          final primaryIp = _addresses.isNotEmpty ? _addresses.first.ip : '127.0.0.1';
          await _sendJson(req.response, {
            'app': 'LanBeam',
            'version': '1.6.0',
            'host_name': displayName,
            'scheme': 'http',
            'device_type': 'mobile',
            'port': port,
            'primary_ip': primaryIp,
            'primary_url': buildShareUrl(ip: primaryIp, includePin: false),
            'addresses': _addresses.map((a) => a.toJson()).toList(),
            'pin_required': pinEnabled,
            'authenticated': authed,
            'read_only': readOnly,
            'client_device': _deviceLabel(req),
          });
          return;
        }
        if (path == '/api/files') {
          if (await _requireAuth(req)) {
            await _sendJson(req.response, {
              'files': _files.map((f) => f.toJson()).toList(),
            });
          }
          return;
        }
        if (path == '/api/texts') {
          if (await _requireAuth(req)) {
            await _sendJson(req.response, {
              'texts': _texts
                  .map((t) => {
                        'id': t.id,
                        'content': t.content,
                        'sender': t.sender,
                        'created_at': t.createdAt,
                      })
                  .toList(),
            });
          }
          return;
        }
        if (path == '/api/events') {
          if (await _requireAuth(req)) {
            await _handleSse(req);
          }
          return;
        }
        final fileMatch = _fileServeRe.firstMatch(path);
        if (fileMatch != null) {
          if (await _requireAuth(req)) {
            await _handleFileServe(
              req,
              fileMatch.group(1)!,
              inline: fileMatch.group(2) == 'preview',
            );
          }
          return;
        }
      } else if (method == 'POST') {
        if (path == '/api/auth') {
          await _handleAuth(req);
          return;
        }
        if (path == '/api/upload') {
          if (await _requireAuth(req) && await _requireWritable(req)) {
            await _handleUpload(req);
          }
          return;
        }
        if (path == '/api/texts') {
          if (await _requireAuth(req) && await _requireWritable(req)) {
            await _handleAddText(req);
          }
          return;
        }
      } else if (method == 'DELETE') {
        if (path == '/api/texts') {
          if (await _requireAuth(req) && await _requireWritable(req)) {
            final cleared = clearTexts();
            await _sendJson(req.response, {'ok': true, 'cleared': cleared});
          }
          return;
        }
        final fileDel = _fileDeleteRe.firstMatch(path);
        if (fileDel != null) {
          if (await _requireAuth(req) && await _requireWritable(req)) {
            final ok = deleteFile(fileDel.group(1)!);
            if (!ok) {
              await _sendJson(req.response, {'error': 'File not found'},
                  status: HttpStatus.notFound);
            } else {
              await _sendJson(req.response, {'ok': true});
            }
          }
          return;
        }
        final textDel = _textDeleteRe.firstMatch(path);
        if (textDel != null) {
          if (await _requireAuth(req) && await _requireWritable(req)) {
            final ok = deleteText(textDel.group(1)!);
            if (!ok) {
              await _sendJson(req.response, {'error': 'Text snippet not found'},
                  status: HttpStatus.notFound);
            } else {
              await _sendJson(req.response, {'ok': true});
            }
          }
          return;
        }
      }

      await _sendJson(req.response, {'error': 'Not found'}, status: HttpStatus.notFound);
    } catch (_) {
      try {
        req.response.statusCode = HttpStatus.internalServerError;
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<void> _handleIndex(HttpRequest req) async {
    final pinParam = req.uri.queryParameters['pin'];
    if (pinParam != null && pinEnabled) {
      final ip = _clientIp(req);
      final retry = _lockoutRemainingSeconds(ip);
      if (retry > 0) {
        await _sendJson(
          req.response,
          {'error': 'Too many wrong PIN attempts. Wait ${retry}s.', 'code': 'RATE_LIMITED'},
          status: HttpStatus.tooManyRequests,
          extraHeaders: {'Retry-After': '$retry'},
        );
        return;
      }
      if (_verifyPin(pinParam)) {
        _clearPinFailures(ip);
        final token = _issueSessionToken();
        req.response.statusCode = HttpStatus.found;
        req.response.headers.set(HttpHeaders.locationHeader, '/');
        req.response.headers.set(
          HttpHeaders.setCookieHeader,
          '$cookieName=$token; Path=/; HttpOnly; SameSite=Lax; Max-Age=${sessionTtl.inSeconds}',
        );
        req.response.headers.set('Referrer-Policy', 'no-referrer');
        await req.response.close();
        return;
      }
      final locked = _recordPinFailure(ip);
      if (locked > 0) {
        await _sendJson(
          req.response,
          {'error': 'Too many wrong PIN attempts. Wait ${locked}s.', 'code': 'RATE_LIMITED'},
          status: HttpStatus.tooManyRequests,
          extraHeaders: {'Retry-After': '$locked'},
        );
        return;
      }
    }

    final bytes = _cachedWebUiBytes;
    req.response.statusCode = HttpStatus.ok;
    req.response.headers.contentType = ContentType.html;
    req.response.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
    req.response.headers.set('Referrer-Policy', 'no-referrer');
    req.response.headers.contentLength = bytes.length;
    req.response.add(bytes);
    await req.response.close();
  }

  Future<void> _handleAuth(HttpRequest req) async {
    final ip = _clientIp(req);
    final retry = _lockoutRemainingSeconds(ip);
    if (retry > 0) {
      await _sendJson(
        req.response,
        {'error': 'Too many wrong PIN attempts. Wait ${retry}s.', 'code': 'RATE_LIMITED'},
        status: HttpStatus.tooManyRequests,
        extraHeaders: {'Retry-After': '$retry'},
      );
      return;
    }

    Map<String, dynamic> body;
    try {
      final raw = await utf8.decoder.bind(req).join();
      final decoded = raw.isEmpty ? <String, dynamic>{} : jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) throw const FormatException('Invalid JSON');
      body = decoded;
    } catch (_) {
      await _sendJson(req.response, {'error': 'Invalid JSON'}, status: HttpStatus.badRequest);
      return;
    }

    final candidate = (body['pin'] ?? '').toString();
    if (!_verifyPin(candidate)) {
      final locked = _recordPinFailure(ip);
      if (locked > 0) {
        await _sendJson(
          req.response,
          {'error': 'Too many wrong PIN attempts. Wait ${locked}s.', 'code': 'RATE_LIMITED'},
          status: HttpStatus.tooManyRequests,
          extraHeaders: {'Retry-After': '$locked'},
        );
      } else {
        await _sendJson(
          req.response,
          {'error': 'Incorrect PIN', 'code': 'INVALID_PIN'},
          status: HttpStatus.unauthorized,
        );
      }
      return;
    }

    _clearPinFailures(ip);
    final token = _issueSessionToken();
    await _sendJson(
      req.response,
      {'ok': true},
      extraHeaders: {
        HttpHeaders.setCookieHeader:
            '$cookieName=$token; Path=/; HttpOnly; SameSite=Lax; Max-Age=${sessionTtl.inSeconds}',
      },
    );
  }

  Future<void> _handleUpload(HttpRequest req) async {
    final encodedName = req.headers.value('X-Filename') ?? '';
    final rawName = encodedName.isNotEmpty
        ? Uri.decodeComponent(encodedName)
        : 'received_${DateTime.now().millisecondsSinceEpoch}.bin';
    final safeName = _sanitizeFilename(rawName);
    final expectedLen = req.headers.contentLength;

    if (!await stagingDir.exists()) {
      await stagingDir.create(recursive: true);
    }

    final tmpFile = File('${stagingDir.path}${Platform.pathSeparator}.tmp_${_randomHex(8)}');
    final sink = tmpFile.openWrite();
    final watch = Stopwatch()..start();
    int lastReportMs = 0;
    int received = 0;
    int unflushed = 0;
    bool completed = false;

    try {
      await for (final chunk in req) {
        sink.add(chunk);
        received += chunk.length;
        unflushed += chunk.length;
        if (unflushed >= _uploadDiskFlushBytes) {
          await sink.flush();
          unflushed = 0;
        }
        final elapsedMs = watch.elapsedMilliseconds;
        if (elapsedMs - lastReportMs >= 120) {
          lastReportMs = elapsedMs;
          final bps = (received / (elapsedMs / 1000.0).clamp(0.05, 999999)).round();
          onIncomingProgress?.call(IncomingTransferProgress(
            fileName: safeName,
            receivedBytes: received,
            totalBytes: expectedLen > 0 ? expectedLen : received,
            bytesPerSecond: bps,
          ));
        }
      }
      await sink.flush();
      await sink.close();
      completed = true;
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      try {
        if (await tmpFile.exists()) await tmpFile.delete();
      } catch (_) {}
      onIncomingProgress?.call(null);
      await _sendJson(req.response, {'error': 'Upload interrupted'},
          status: HttpStatus.badRequest);
      return;
    }

    onIncomingProgress?.call(null);
    if (!completed || (expectedLen >= 0 && received < expectedLen)) {
      try {
        if (await tmpFile.exists()) await tmpFile.delete();
      } catch (_) {}
      await _sendJson(req.response, {'error': 'Incomplete upload'},
          status: HttpStatus.badRequest);
      return;
    }

    final destFile = await _uniqueDestFile(stagingDir, safeName);
    await tmpFile.rename(destFile.path);

    final mime = _guessMimeType(destFile.uri.pathSegments.last);
    final record = HostedFileRecord(
      id: _randomHex(6),
      name: destFile.uri.pathSegments.last,
      file: destFile,
      size: received,
      mimeType: mime,
      category: _guessCategory(mime, destFile.uri.pathSegments.last),
      sender: _deviceLabel(req),
      createdAt: DateTime.now().millisecondsSinceEpoch / 1000.0,
      managed: true,
    );

    _files.insert(0, record);
    _broadcast('file_added', record.toJson());
    onStateChanged?.call();

    // Notify host UI so Android can export directly into public Gallery / Downloads
    if (onFileReceived != null) {
      unawaited(onFileReceived!(record));
    }

    await _sendJson(
      req.response,
      {'file': record.toJson()},
      status: HttpStatus.created,
    );
  }

  Future<void> _handleFileServe(
    HttpRequest req,
    String fileId, {
    required bool inline,
  }) async {
    final idx = _files.indexWhere((f) => f.id == fileId);
    if (idx < 0 || !await _files[idx].file.exists()) {
      await _sendJson(req.response, {'error': 'File not found'}, status: HttpStatus.notFound);
      return;
    }
    final rec = _files[idx];
    final fileSize = await rec.file.length();
    int start = 0;
    int end = fileSize > 0 ? fileSize - 1 : 0;
    int status = HttpStatus.ok;

    final rangeHdr = req.headers.value(HttpHeaders.rangeHeader);
    String? previewEtag;
    if (inline && rangeHdr == null) {
      previewEtag = '"${rec.id}-$fileSize"';
      if (req.headers.value(HttpHeaders.ifNoneMatchHeader) == previewEtag) {
        req.response.statusCode = HttpStatus.notModified;
        req.response.headers.set(HttpHeaders.etagHeader, previewEtag);
        req.response.headers.set(HttpHeaders.cacheControlHeader, 'private, max-age=3600');
        await req.response.close();
        return;
      }
    }

    if (rangeHdr != null && fileSize > 0) {
      final m = _rangeRe.firstMatch(rangeHdr.trim());
      if (m == null || (m.group(1)!.isEmpty && m.group(2)!.isEmpty)) {
        req.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$fileSize');
        await req.response.close();
        return;
      }
      if (m.group(1)!.isEmpty) {
        final suffix = int.parse(m.group(2)!);
        start = (fileSize - suffix).clamp(0, fileSize - 1);
        end = fileSize - 1;
      } else {
        start = int.parse(m.group(1)!);
        end = m.group(2)!.isNotEmpty ? int.parse(m.group(2)!) : fileSize - 1;
      }
      if (start >= fileSize || end < start) {
        req.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$fileSize');
        await req.response.close();
        return;
      }
      end = end.clamp(start, fileSize - 1);
      status = HttpStatus.partialContent;
    }

    final contentLen = fileSize == 0 ? 0 : (end - start + 1);
    final disposition = inline ? 'inline' : 'attachment';
    final asciiName = rec.name.replaceAll(RegExp(r'[^\x20-\x7E]'), '_').replaceAll('"', '_');
    final utf8Name = Uri.encodeComponent(rec.name);

    String serveMime = rec.mimeType;
    String? csp;
    if (inline) {
      final dot = rec.name.lastIndexOf('.');
      final ext = dot >= 0 ? rec.name.substring(dot).toLowerCase() : '';
      if (_textPlainPreviewExts.contains(ext) ||
          serveMime == 'text/html' ||
          serveMime == 'application/xhtml+xml' ||
          serveMime == 'application/javascript' ||
          serveMime == 'text/javascript') {
        serveMime = 'text/plain; charset=utf-8';
        csp = 'sandbox';
      } else if (serveMime == 'image/svg+xml' || ext == '.svg') {
        csp = "sandbox; default-src 'none'; style-src 'unsafe-inline'";
      } else if (serveMime != 'application/pdf') {
        csp = "default-src 'none'; media-src 'self'; img-src 'self'; style-src 'unsafe-inline'";
      }
    }

    req.response.statusCode = status;
    req.response.headers.set(HttpHeaders.contentTypeHeader, serveMime);
    req.response.headers.contentLength = contentLen;
    req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    req.response.headers.set(
      'Content-Disposition',
      '$disposition; filename="$asciiName"; filename*=UTF-8\'\'$utf8Name',
    );
    req.response.headers.set('X-Content-Type-Options', 'nosniff');
    req.response.headers.set('Referrer-Policy', 'no-referrer');
    if (previewEtag != null) {
      req.response.headers.set(HttpHeaders.etagHeader, previewEtag);
      req.response.headers.set(HttpHeaders.cacheControlHeader, 'private, max-age=3600');
    }
    if (csp != null) {
      req.response.headers.set('Content-Security-Policy', csp);
    }
    if (status == HttpStatus.partialContent) {
      req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$fileSize');
    }

    if (contentLen > 0) {
      await req.response.addStream(rec.file.openRead(start, end + 1));
    }
    await req.response.close();
  }

  Future<void> _handleAddText(HttpRequest req) async {
    try {
      final raw = await utf8.decoder.bind(req).join();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) throw const FormatException('Invalid JSON');
      final content = (decoded['content'] ?? '').toString();
      final item = addText(content, sender: _deviceLabel(req));
      await _sendJson(
        req.response,
        {
          'text': {
            'id': item.id,
            'content': item.content,
            'sender': item.sender,
            'created_at': item.createdAt,
          },
          'copied_to_host': false,
        },
        status: HttpStatus.created,
      );
    } catch (err) {
      await _sendJson(req.response, {'error': err.toString()}, status: HttpStatus.badRequest);
    }
  }

  Future<void> _handleSse(HttpRequest req) async {
    final res = req.response;
    res.statusCode = HttpStatus.ok;
    res.bufferOutput = false;
    res.headers.set(HttpHeaders.contentTypeHeader, 'text/event-stream; charset=utf-8');
    res.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
    res.headers.set(HttpHeaders.connectionHeader, 'keep-alive');
    res.headers.set('X-Accel-Buffering', 'no');

    final peerId = _randomHex(5);
    final peer = _SsePeer(id: peerId, response: res);
    _peers[peerId] = peer;

    peer.send('connected', {'client_id': peerId, 'peers': _peers.length});
    _broadcast('peers_updated', {'count': _peers.length});
    onStateChanged?.call();

    peer.keepalive = Timer.periodic(const Duration(seconds: 5), (_) {
      peer.sendKeepalive();
    });

    res.done.whenComplete(() {
      peer.close();
      if (_peers.remove(peerId) != null) {
        _broadcast('peers_updated', {'count': _peers.length});
        onStateChanged?.call();
      }
    });
  }

  void _broadcast(String event, Map<String, dynamic> data) {
    for (final peer in List<_SsePeer>.from(_peers.values)) {
      peer.send(event, data);
    }
  }

  Future<void> _sendJson(
    HttpResponse res,
    Map<String, dynamic> payload, {
    int status = HttpStatus.ok,
    Map<String, String>? extraHeaders,
  }) async {
    final bytes = utf8.encode(jsonEncode(payload));
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    res.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    res.headers.set('Referrer-Policy', 'no-referrer');
    extraHeaders?.forEach((k, v) => res.headers.set(k, v));
    res.headers.contentLength = bytes.length;
    res.add(bytes);
    await res.close();
  }

  // --- Filename & MIME Helpers ---------------------------------------------

  static String _sanitizeFilename(String raw) {
    var name = raw.replaceAll('\\', '/').split('/').last;
    name = name.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '').trim();
    name = name.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_');
    name = name.replaceFirst(RegExp(r'^\.+'), '').trim();
    if (name.isEmpty || name == '.' || name == '..') return 'file';
    if (name.length > 200) {
      final dot = name.lastIndexOf('.');
      if (dot > 0 && name.length - dot <= 16) {
        final ext = name.substring(dot);
        name = '${name.substring(0, 200 - ext.length)}$ext';
      } else {
        name = name.substring(0, 200);
      }
    }
    return name;
  }

  static Future<File> _uniqueDestFile(Directory dir, String safeName) async {
    var candidate = File('${dir.path}${Platform.pathSeparator}$safeName');
    if (!await candidate.exists()) return candidate;
    final dot = safeName.lastIndexOf('.');
    int idx = 1;
    while (true) {
      final numbered = dot > 0
          ? '${safeName.substring(0, dot)} ($idx)${safeName.substring(dot)}'
          : '$safeName ($idx)';
      candidate = File('${dir.path}${Platform.pathSeparator}$numbered');
      if (!await candidate.exists()) return candidate;
      idx++;
    }
  }

  static String _guessMimeType(String filename) {
    final dot = filename.lastIndexOf('.');
    final ext = dot >= 0 ? filename.substring(dot).toLowerCase() : '';
    switch (ext) {
      case '.jpg':
      case '.jpeg':
        return 'image/jpeg';
      case '.png':
        return 'image/png';
      case '.webp':
        return 'image/webp';
      case '.gif':
        return 'image/gif';
      case '.heic':
      case '.heif':
        return 'image/heic';
      case '.svg':
        return 'image/svg+xml';
      case '.mp4':
      case '.m4v':
        return 'video/mp4';
      case '.mov':
        return 'video/quicktime';
      case '.mkv':
        return 'video/x-matroska';
      case '.webm':
        return 'video/webm';
      case '.mp3':
        return 'audio/mpeg';
      case '.m4a':
        return 'audio/mp4';
      case '.wav':
        return 'audio/wav';
      case '.flac':
        return 'audio/flac';
      case '.pdf':
        return 'application/pdf';
      case '.zip':
        return 'application/zip';
      case '.apk':
        return 'application/vnd.android.package-archive';
      case '.txt':
      case '.log':
      case '.md':
      case '.csv':
        return 'text/plain; charset=utf-8';
      case '.json':
        return 'application/json';
      case '.html':
      case '.htm':
        return 'text/html';
      default:
        return 'application/octet-stream';
    }
  }

  static String _guessCategory(String mime, String filename) {
    final dot = filename.lastIndexOf('.');
    final ext = dot >= 0 ? filename.substring(dot).toLowerCase() : '';
    if (mime.startsWith('image/')) return 'image';
    if (mime.startsWith('video/')) return 'video';
    if (mime.startsWith('audio/')) return 'audio';
    if (mime == 'application/pdf' || ext == '.pdf') return 'pdf';
    if (const {'.zip', '.tar', '.gz', '.7z', '.rar', '.apk'}.contains(ext)) {
      return 'archive';
    }
    if (mime.startsWith('text/') ||
        const {'.json', '.md', '.py', '.dart', '.js', '.ts', '.html', '.css', '.csv', '.txt'}
            .contains(ext)) {
      return 'text';
    }
    return 'file';
  }
}

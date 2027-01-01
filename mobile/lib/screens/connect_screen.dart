import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/lanbeam_models.dart';
import '../services/lan_discovery.dart';
import '../services/lanbeam_client.dart';
import '../services/native_bridge.dart';
import '../state/app_settings.dart';
import '../widgets/lanbeam_logo.dart';
import 'home_screen.dart';
import 'host_screen.dart';
import 'qr_scanner_screen.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key, required this.settings});

  final AppSettings settings;

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  static const _recentKey = 'lanbeam_recent_urls';

  final _urlCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  List<String> _recentUrls = [];
  final List<DiscoveredComputer> _nearby = [];
  StreamSubscription<DiscoveredComputer>? _scanSub;
  StreamSubscription<IncomingSharePayload>? _shareSub;
  IncomingSharePayload? _pendingShare;
  bool _scanning = false;
  bool _connecting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadRecent();
    _scanNearby();
    _initShareIntake();
  }

  @override
  void dispose() {
    _scanSub?.cancel();
    _shareSub?.cancel();
    _urlCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _initShareIntake() async {
    final initial = await NativeBridge.consumePendingShare();
    if (mounted && initial != null && !initial.isEmpty) {
      setState(() => _pendingShare = initial);
    }
    _shareSub = NativeBridge.onShareReceived.listen((payload) {
      if (mounted && !payload.isEmpty) {
        setState(() => _pendingShare = payload);
      }
    });
  }

  Future<void> _loadRecent() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_recentKey) ?? [];
      if (mounted) {
        setState(() {
          _recentUrls = saved;
          if (_urlCtrl.text.isEmpty && saved.isNotEmpty) {
            _urlCtrl.text = saved.first;
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _saveRecent(String url) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final updated = [url, ..._recentUrls.where((u) => u != url)].take(5).toList();
      await prefs.setStringList(_recentKey, updated);
      if (mounted) {
        setState(() => _recentUrls = updated);
      }
    } catch (_) {}
  }

  Future<void> _removeRecent(String url) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final updated = _recentUrls.where((u) => u != url).toList();
      await prefs.setStringList(_recentKey, updated);
      if (mounted) {
        setState(() => _recentUrls = updated);
      }
    } catch (_) {}
  }

  void _scanNearby() {
    _scanSub?.cancel();
    setState(() {
      _nearby.clear();
      _scanning = true;
    });
    _scanSub = LanDiscoveryService.discover().listen(
      (device) {
        if (!mounted) return;
        if (!_nearby.any((d) => d.url == device.url)) {
          setState(() => _nearby.add(device));
        }
      },
      onDone: () {
        if (mounted) setState(() => _scanning = false);
      },
      onError: (_) {
        if (mounted) setState(() => _scanning = false);
      },
    );
  }

  Future<void> _scanQr() async {
    final scanned = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => QrScannerScreen(isVietnamese: widget.settings.isVietnamese),
      ),
    );
    if (scanned == null || !mounted) return;

    final parsed = LanBeamUrlParser.parse(scanned);
    if (parsed == null) {
      setState(() {
        _error = widget.settings.isVietnamese
            ? 'Mã QR không phải địa chỉ LanBeam hợp lệ.'
            : 'QR code does not contain a valid LanBeam URL.';
      });
      return;
    }

    _urlCtrl.text = parsed.baseUrl;
    if (parsed.pin != null) {
      _pinCtrl.text = parsed.pin!;
    }
    await _connect(parsed.baseUrl, pin: parsed.pin);
  }

  Future<String?> _promptPinDialog(String hostName) async {
    final vi = widget.settings.isVietnamese;
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(vi ? 'Nhập mã PIN ($hostName)' : 'Enter PIN ($hostName)'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          obscureText: true,
          decoration: const InputDecoration(
            hintText: '••••',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: Text(vi ? 'Hủy' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: Text(vi ? 'Kết nối' : 'Connect'),
          ),
        ],
      ),
    );
  }

  Future<void> _connectDiscovered(DiscoveredComputer device) async {
    String? pin;
    if (device.pinRequired) {
      pin = await _promptPinDialog(device.hostName);
      if (pin == null || pin.isEmpty) return;
    }
    await _connect(device.url, pin: pin);
  }

  Future<void> _connect(String rawUrl, {String? pin}) async {
    final vi = widget.settings.isVietnamese;
    final parsed = LanBeamUrlParser.parse(rawUrl);
    if (parsed == null) {
      setState(() {
        _error = vi
            ? 'Vui lòng nhập địa chỉ LAN hợp lệ (VD: 192.168.1.10:8765)'
            : 'Please enter a valid LAN address (e.g. 192.168.1.10:8765)';
      });
      return;
    }

    final effectivePin = (pin ?? parsed.pin ?? _pinCtrl.text).trim();
    setState(() {
      _connecting = true;
      _error = null;
    });

    final client = LanBeamClient(baseUrl: parsed.baseUrl);

    try {
      ServerInfo info = await client.fetchInfo();
      if (info.pinRequired && !info.authenticated) {
        if (effectivePin.isEmpty) {
          client.close();
          if (mounted) {
            setState(() => _connecting = false);
            final entered = await _promptPinDialog(info.hostName);
            if (entered != null && entered.isNotEmpty) {
              await _connect(parsed.baseUrl, pin: entered);
            }
          }
          return;
        }
        await client.authenticate(effectivePin);
        info = await client.fetchInfo();
      }

      await _saveRecent(parsed.baseUrl);
      if (!mounted) {
        client.close();
        return;
      }

      final shareToSend = _pendingShare;
      setState(() {
        _connecting = false;
        _pendingShare = null;
      });
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => HomeScreen(
            client: client,
            initialInfo: info,
            settings: widget.settings,
            initialShare: shareToSend,
          ),
        ),
      );
    } catch (err) {
      client.close();
      if (mounted) {
        setState(() {
          _connecting = false;
          _error = vi
              ? 'Không thể kết nối tới ${parsed.baseUrl}. Kiểm tra lại Wi-Fi hoặc mã PIN.\n($err)'
              : 'Could not connect to ${parsed.baseUrl}. Check Wi-Fi or PIN.\n($err)';
        });
      }
    }
  }

  Future<void> _startHosting() async {
    final shareToHost = _pendingShare;
    if (shareToHost != null) {
      setState(() => _pendingShare = null);
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => HostScreen(
          settings: widget.settings,
          initialShare: shareToHost,
        ),
      ),
    );
    if (mounted) {
      _scanNearby();
    }
  }

  Future<void> _openManualConnectSheet() async {
    final vi = widget.settings.isVietnamese;
    final cs = Theme.of(context).colorScheme;
    final submitted = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        final bottomInset = MediaQuery.of(ctx).viewInsets.bottom;
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 20, bottomInset + 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                vi ? 'Nhập địa chỉ thủ công' : 'Manual LAN Address',
                style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                vi
                    ? 'Nhập địa chỉ IP hiển thị trên máy tính hoặc điện thoại đang phát LanBeam.'
                    : 'Enter the LAN IP shown on the computer or phone running LanBeam.',
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _urlCtrl,
                autofocus: _urlCtrl.text.isEmpty,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: vi ? 'Địa chỉ LAN' : 'LAN URL',
                  hintText: 'http://192.168.1.10:8765',
                  prefixIcon: const Icon(Icons.link_rounded),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _pinCtrl,
                keyboardType: TextInputType.number,
                obscureText: true,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => Navigator.of(ctx).pop(true),
                decoration: InputDecoration(
                  labelText: vi ? 'Mã PIN (nếu có)' : 'PIN (optional)',
                  hintText: '••••',
                  prefixIcon: const Icon(Icons.lock_outline_rounded),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: Text(
                  vi ? 'Kết nối ngay' : 'Connect',
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                ),
              ),
            ],
          ),
        );
      },
    );
    if (submitted == true && mounted) {
      await _connect(_urlCtrl.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.settings,
      builder: (context, _) {
        final vi = widget.settings.isVietnamese;
        final isDark = widget.settings.isDark;
        final cs = Theme.of(context).colorScheme;

        return Scaffold(
          appBar: AppBar(
            title: const Row(
              children: [
                LanBeamLogo(size: 30),
                SizedBox(width: 10),
                Text('LanBeam', style: TextStyle(fontWeight: FontWeight.w700, letterSpacing: -0.3)),
              ],
            ),
            actions: [
              TextButton(
                onPressed: widget.settings.toggleLanguage,
                child: Text(
                  vi ? 'VI' : 'EN',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                onPressed: widget.settings.toggleTheme,
                icon: Icon(isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
              ),
            ],
          ),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 32),
              children: [
                if (_pendingShare != null) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: cs.primary.withValues(alpha: 0.22)),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.send_to_mobile_rounded, color: cs.onPrimaryContainer),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _pendingShare!.files.isNotEmpty
                                ? (vi
                                    ? 'Sẵn sàng gửi ${_pendingShare!.files.length} tệp — chọn thiết bị bên dưới hoặc bấm Phát Wi-Fi'
                                    : 'Ready to beam ${_pendingShare!.files.length} file(s) — pick a device below or tap Host Wi-Fi')
                                : (vi
                                    ? 'Sẵn sàng gửi văn bản đã chia sẻ — chọn thiết bị bên dưới hoặc bấm Phát Wi-Fi'
                                    : 'Ready to beam shared text — pick a device below or tap Host Wi-Fi'),
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13.5,
                              color: cs.onPrimaryContainer,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.close_rounded, size: 18, color: cs.onPrimaryContainer),
                          onPressed: () => setState(() => _pendingShare = null),
                        ),
                      ],
                    ),
                  ),
                ],

                Text(
                  vi ? 'Chia sẻ qua Wi-Fi nội bộ' : 'Local Wi-Fi Sharing',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                      ),
                ),
                const SizedBox(height: 5),
                Text(
                  vi
                      ? 'Truyền ảnh, video, tài liệu và văn bản tốc độ gốc giữa 2 điện thoại hoặc với máy tính — 100% offline.'
                      : 'Send photos, videos, files, and clipboard at full LAN speed between 2 phones or a PC — 100% offline.',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                        height: 1.4,
                      ),
                ),
                const SizedBox(height: 18),

                // Primary QR Scan Action Card (Join a PC or another Phone)
                Material(
                  color: cs.primary,
                  borderRadius: BorderRadius.circular(16),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: _connecting ? null : _scanQr,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: cs.onPrimary.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: _connecting
                                ? Padding(
                                    padding: const EdgeInsets.all(11),
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.2,
                                      color: cs.onPrimary,
                                    ),
                                  )
                                : Icon(Icons.qr_code_scanner_rounded, color: cs.onPrimary, size: 22),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  vi ? 'Quét mã QR để kết nối' : 'Scan QR Code to Join',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: cs.onPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  vi
                                      ? 'Kết nối nhanh với máy tính hoặc điện thoại đang phát'
                                      : 'Join a PC or another phone sharing on this Wi-Fi',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: cs.onPrimary.withValues(alpha: 0.84),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            color: cs.onPrimary.withValues(alpha: 0.8),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),

                // Phone-to-Phone Host Mode Action Card
                Material(
                  color: cs.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: cs.outlineVariant),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: _connecting ? null : _startHosting,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: cs.primaryContainer,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              Icons.wifi_tethering_rounded,
                              color: cs.onPrimaryContainer,
                              size: 22,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  vi
                                      ? 'Phát Wi-Fi từ máy này (2 điện thoại)'
                                      : 'Host from This Phone (Phone-to-Phone)',
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w700,
                                    color: cs.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  vi
                                      ? 'Tạo mã QR để máy khác hoặc iPhone quét gửi/nhận'
                                      : 'Create a QR code for another phone or iPhone to join',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
                        ],
                      ),
                    ),
                  ),
                ),

                if (_error != null) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                    decoration: BoxDecoration(
                      color: cs.errorContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.error_outline_rounded, size: 18, color: cs.onErrorContainer),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _error!,
                            style: TextStyle(color: cs.onErrorContainer, fontSize: 13),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: Icon(Icons.close_rounded, size: 17, color: cs.onErrorContainer),
                          onPressed: () => setState(() => _error = null),
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: 22),

                // Auto-discovered nearby computers & phones on same Wi-Fi (UDP + HTTP fallback)
                Row(
                  children: [
                    Text(
                      vi ? 'Thiết bị trên cùng Wi-Fi' : 'Nearby on Wi-Fi',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: _scanning ? null : _scanNearby,
                      icon: _scanning
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.radar_rounded, size: 17),
                      label: Text(_scanning ? (vi ? 'Đang quét...' : 'Scanning...') : (vi ? 'Quét lại' : 'Rescan')),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                if (_nearby.isEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                    decoration: BoxDecoration(
                      color: cs.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: cs.outlineVariant),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.wifi_find_rounded, size: 20, color: cs.onSurfaceVariant),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            _scanning
                                ? (vi ? 'Đang dò tìm máy tính & điện thoại chạy LanBeam...' : 'Searching for LanBeam computers & phones...')
                                : (vi ? 'Chưa thấy thiết bị nào tự động. Hãy quét QR, bật Phát Wi-Fi hoặc nhập IP thủ công bên dưới.' : 'No devices detected yet. Scan QR, start Host Mode, or enter an IP below.'),
                            style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant, height: 1.38),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  ..._nearby.map(
                    (device) => Card(
                      elevation: 0,
                      margin: const EdgeInsets.only(bottom: 8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(color: cs.primary.withValues(alpha: 0.35)),
                      ),
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                        leading: CircleAvatar(
                          backgroundColor: cs.primaryContainer,
                          foregroundColor: cs.onPrimaryContainer,
                          child: Icon(
                            device.isMobile ? Icons.smartphone_rounded : Icons.computer_rounded,
                            size: 20,
                          ),
                        ),
                        title: Text(device.hostName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
                        subtitle: Text(
                          '${device.isMobile ? (vi ? "Điện thoại" : "Phone") : "PC"} · ${device.ip}:${device.port}${device.pinRequired ? " · PIN" : ""}',
                          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                        ),
                        trailing: FilledButton.tonal(
                          onPressed: _connecting ? null : () => _connectDiscovered(device),
                          child: Text(vi ? 'Kết nối' : 'Join'),
                        ),
                        onTap: _connecting ? null : () => _connectDiscovered(device),
                      ),
                    ),
                  ),

                if (_recentUrls.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Text(
                    vi ? 'Kết nối gần đây' : 'Recent Connections',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  ..._recentUrls.map(
                    (url) => Card(
                      elevation: 0,
                      margin: const EdgeInsets.only(bottom: 8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(color: cs.outlineVariant),
                      ),
                      child: ListTile(
                        dense: true,
                        leading: Icon(Icons.history_rounded, size: 20, color: cs.onSurfaceVariant),
                        title: Text(url, style: const TextStyle(fontFamily: 'monospace', fontSize: 13)),
                        trailing: IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () => _removeRecent(url),
                        ),
                        onTap: _connecting ? null : () => _connect(url),
                      ),
                    ),
                  ),
                ],

                const SizedBox(height: 16),

                // Subtle secondary button opening the manual IP/PIN bottom sheet
                OutlinedButton.icon(
                  onPressed: _connecting ? null : _openManualConnectSheet,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    side: BorderSide(color: cs.outlineVariant),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: const Icon(Icons.keyboard_alt_outlined, size: 18),
                  label: Text(
                    vi ? 'Nhập địa chỉ IP thủ công' : 'Enter LAN IP Manually',
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

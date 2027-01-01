import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../models/lanbeam_models.dart';
import '../services/lanbeam_mobile_server.dart';
import '../services/native_bridge.dart';
import '../state/app_settings.dart';
import '../widgets/qr_code_view.dart';

/// Phone-to-Phone (P2P) Host Mode: turns this phone into a full LanBeam Wi-Fi server
/// with scannable QR code, UDP auto-discovery, live receive progress, Gallery auto-save,
/// PIN lock, Read-Only mode, and built-in Web UI for iPhones/browsers without the app.
class HostScreen extends StatefulWidget {
  const HostScreen({
    super.key,
    required this.settings,
    this.initialShare,
  });

  final AppSettings settings;
  final IncomingSharePayload? initialShare;

  @override
  State<HostScreen> createState() => _HostScreenState();
}

class _HostScreenState extends State<HostScreen> {
  static final _urlRegex = RegExp(r'https?://[^\s<>"]+');

  int _tabIndex = 0;
  bool _starting = true;
  String? _startError;
  LanBeamMobileServer? _server;
  String? _selectedIp;
  bool _pinEnabled = false;
  String _pinValue = '';
  bool _readOnly = false;
  bool _autoSaveToGallery = Platform.isAndroid;
  IncomingTransferProgress? _incomingProgress;

  final _textCtrl = TextEditingController();
  StreamSubscription<IncomingSharePayload>? _shareSub;

  bool get _vi => widget.settings.isVietnamese;

  @override
  void initState() {
    super.initState();
    _bootServer();
    _shareSub = NativeBridge.onShareReceived.listen((payload) {
      if (mounted && !payload.isEmpty) {
        _ingestIncomingShare(payload);
      }
    });
  }

  Future<void> _stopServer() async {
    final srv = _server;
    _server = null;
    if (srv != null) {
      await srv.stop(cleanupStaging: true);
    }
    await NativeBridge.setKeepScreenOn(false);
    await NativeBridge.stopHostService();
  }

  @override
  void dispose() {
    _shareSub?.cancel();
    _textCtrl.dispose();
    unawaited(_stopServer());
    super.dispose();
  }

  Future<void> _bootServer() async {
    try {
      final tmp = await getTemporaryDirectory();
      final stagingDir = Directory(
        '${tmp.path}/lanbeam_host_${DateTime.now().millisecondsSinceEpoch}',
      );
      final deviceName = await NativeBridge.getDeviceName();

      final server = LanBeamMobileServer(
        stagingDir: stagingDir,
        hostName: deviceName,
        onStateChanged: () {
          if (mounted) setState(() {});
        },
        onIncomingProgress: (progress) {
          if (mounted) setState(() => _incomingProgress = progress);
        },
        onFileReceived: _handlePeerUploadedFile,
      );
      _pinValue = server.generatePin(4);
      await server.start();

      if (!mounted) {
        await server.stop(cleanupStaging: true);
        return;
      }

      _server = server;
      _selectedIp = server.addresses.isNotEmpty ? server.addresses.first.ip : null;
      await NativeBridge.setKeepScreenOn(true);
      await NativeBridge.startHostService(
        title: _vi ? 'LanBeam đang phát Wi-Fi' : 'LanBeam Wi-Fi Host',
        text: server.buildShareUrl(ip: _selectedIp, includePin: false),
      );

      setState(() {
        _starting = false;
        _startError = null;
      });

      if (widget.initialShare != null && !widget.initialShare!.isEmpty) {
        await _ingestIncomingShare(widget.initialShare!);
      }
    } catch (err) {
      if (mounted) {
        setState(() {
          _starting = false;
          _startError = err.toString();
        });
      }
    }
  }

  Future<void> _handlePeerUploadedFile(HostedFileRecord rec) async {
    if (Platform.isAndroid && _autoSaveToGallery) {
      final saved = await NativeBridge.saveToPublicDownloads(
        sourceFile: rec.file,
        fileName: rec.name,
        mimeType: rec.mimeType,
      );
      if (saved != null) {
        rec.savedPublicPath = saved.displayPath;
        rec.savedPublicUri = saved.uriOrPath;
        if (mounted) {
          setState(() {});
          _toast(
            '${_vi ? "Đã nhận & lưu:" : "Received & saved:"} ${saved.displayPath}',
            action: SnackBarAction(
              label: _vi ? 'Mở' : 'Open',
              onPressed: () {
                NativeBridge.openFile(
                  uriOrPath: saved.uriOrPath,
                  mimeType: rec.mimeType,
                );
              },
            ),
          );
        }
        return;
      }
    }
    if (mounted) {
      _toast('${_vi ? "Tệp mới nhận:" : "Received:"} ${rec.name}');
    }
  }

  Future<void> _ingestIncomingShare(IncomingSharePayload payload) async {
    final srv = _server;
    if (srv == null) return;
    if (payload.text != null && payload.text!.isNotEmpty) {
      try {
        srv.addText(payload.text!);
      } catch (_) {}
    }
    int added = 0;
    for (final f in payload.files) {
      final rec = await srv.addLocalFile(File(f.path), customName: f.name);
      if (rec != null) added++;
    }
    if (mounted && added > 0) {
      setState(() => _tabIndex = 1);
      _toast(
        _vi
            ? 'Đã đưa $added tệp lên phiên phát Wi-Fi!'
            : 'Added $added file(s) to share session!',
      );
    }
  }

  void _toast(String message, {bool isError = false, SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Theme.of(context).colorScheme.error : null,
        behavior: SnackBarBehavior.floating,
        action: action,
      ),
    );
  }

  Future<void> _refreshIps() async {
    final srv = _server;
    if (srv == null) return;
    final list = await srv.refreshAddresses();
    if (!mounted) return;
    setState(() {
      if (list.isNotEmpty && !list.any((a) => a.ip == _selectedIp)) {
        _selectedIp = list.first.ip;
      }
    });
    final url = srv.buildShareUrl(ip: _selectedIp, includePin: false);
    await NativeBridge.startHostService(
      title: _vi ? 'LanBeam đang phát Wi-Fi' : 'LanBeam Wi-Fi Host',
      text: url,
    );
    _toast('IP: ${_selectedIp ?? "127.0.0.1"}');
  }

  void _togglePin(bool enabled) {
    final srv = _server;
    if (srv == null) return;
    if (enabled && _pinValue.isEmpty) {
      _pinValue = srv.generatePin(4);
    }
    setState(() => _pinEnabled = enabled);
    srv.updateSettings(pin: enabled ? _pinValue : null, updatePin: true);
  }

  void _regenPin() {
    final srv = _server;
    if (srv == null) return;
    final next = srv.generatePin(4);
    setState(() => _pinValue = next);
    if (_pinEnabled) {
      srv.updateSettings(pin: next, updatePin: true);
      _toast(_vi ? 'Đã đổi mã PIN mới: $next' : 'New PIN: $next');
    }
  }

  void _toggleReadOnly(bool enabled) {
    final srv = _server;
    if (srv == null) return;
    setState(() => _readOnly = enabled);
    srv.updateSettings(readOnly: enabled);
  }

  Future<void> _pickFilesToShare() async {
    final srv = _server;
    if (srv == null) return;
    final picked = await FilePicker.pickFiles();
    if (picked.isEmpty) return;
    int added = 0;
    for (final pf in picked) {
      if (pf.path != null) {
        final rec = await srv.addLocalFile(File(pf.path!), customName: pf.name);
        if (rec != null) added++;
      }
    }
    if (mounted && added > 0) {
      _toast(
        _vi
            ? 'Đã thêm $added tệp để chia sẻ!'
            : 'Added $added file(s) for sharing!',
      );
    }
  }

  Future<void> _saveHostedFileToGallery(HostedFileRecord rec) async {
    if (!Platform.isAndroid) return;
    final saved = await NativeBridge.saveToPublicDownloads(
      sourceFile: rec.file,
      fileName: rec.name,
      mimeType: rec.mimeType,
    );
    if (saved != null && mounted) {
      setState(() {
        rec.savedPublicPath = saved.displayPath;
        rec.savedPublicUri = saved.uriOrPath;
      });
      _toast(
        '${_vi ? "Đã lưu:" : "Saved:"} ${saved.displayPath}',
        action: SnackBarAction(
          label: _vi ? 'Mở' : 'Open',
          onPressed: () => NativeBridge.openFile(
            uriOrPath: saved.uriOrPath,
            mimeType: rec.mimeType,
          ),
        ),
      );
    }
  }

  Future<void> _confirmDeleteFile(HostedFileRecord rec) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_vi ? 'Xóa tệp?' : 'Remove file?'),
        content: Text(
          _vi
              ? 'Xóa "${rec.name}" khỏi phiên chia sẻ hiện tại?'
              : 'Remove "${rec.name}" from this share session?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(_vi ? 'Hủy' : 'Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(_vi ? 'Xóa' : 'Delete'),
          ),
        ],
      ),
    );
    if (ok == true) {
      _server?.deleteFile(rec.id);
    }
  }

  void _sendText([String? overrideText]) {
    final srv = _server;
    if (srv == null) return;
    final content = (overrideText ?? _textCtrl.text).trim();
    if (content.isEmpty) return;
    try {
      srv.addText(content);
      if (overrideText == null) _textCtrl.clear();
    } catch (err) {
      _toast(err.toString(), isError: true);
    }
  }

  Future<void> _pasteAndSendClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      _toast(_vi ? 'Clipboard đang trống.' : 'Clipboard is empty.');
      return;
    }
    _sendText(text);
    _toast(_vi ? 'Đã gửi nội dung clipboard!' : 'Clipboard beamed!');
  }

  Future<void> _confirmClearTexts() async {
    final srv = _server;
    if (srv == null || srv.texts.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_vi ? 'Xóa toàn bộ văn bản?' : 'Clear all text?'),
        content: Text(
          _vi
              ? 'Xóa tất cả ${srv.texts.length} ghi chú đã chia sẻ?'
              : 'Delete all ${srv.texts.length} shared text snippets?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(_vi ? 'Hủy' : 'Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(_vi ? 'Xóa' : 'Delete'),
          ),
        ],
      ),
    );
    if (ok == true) {
      srv.clearTexts();
    }
  }

  Future<bool> _confirmStopIfPeersConnected() async {
    final peers = _server?.connectedPeersCount ?? 0;
    if (peers <= 0) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_vi ? 'Dừng phát Wi-Fi?' : 'Stop hosting?'),
        content: Text(
          _vi
              ? 'Đang có $peers thiết bị kết nối. Bạn có chắc muốn dừng phát chia sẻ không?'
              : '$peers device(s) are currently connected. Stop hosting and disconnect them?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(_vi ? 'Ở lại' : 'Keep hosting'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(_vi ? 'Dừng phát' : 'Stop'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.settings,
      builder: (context, _) {
        final vi = widget.settings.isVietnamese;
        final isDark = widget.settings.isDark;
        final cs = Theme.of(context).colorScheme;
        final srv = _server;

        return PopScope(
          canPop: (srv?.connectedPeersCount ?? 0) == 0,
          onPopInvokedWithResult: (didPop, _) async {
            if (didPop) {
              unawaited(_stopServer());
              return;
            }
            final nav = Navigator.of(context);
            final shouldLeave = await _confirmStopIfPeersConnected();
            if (shouldLeave && mounted) {
              await _stopServer();
              if (mounted) {
                nav.pop();
              }
            }
          },
          child: Scaffold(
            appBar: AppBar(
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    vi ? 'Phát Wi-Fi (2 điện thoại)' : 'Phone Wi-Fi Host',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  if (srv != null)
                    Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: Color(0xFF15803D),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          vi
                              ? '${srv.displayName} · ${srv.connectedPeersCount} thiết bị'
                              : '${srv.displayName} · ${srv.connectedPeersCount} peer(s)',
                          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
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
            body: _starting
                ? const Center(child: CircularProgressIndicator())
                : _startError != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.wifi_off_rounded, size: 48, color: cs.error),
                              const SizedBox(height: 12),
                              Text(
                                _startError!,
                                textAlign: TextAlign.center,
                                style: TextStyle(color: cs.error),
                              ),
                              const SizedBox(height: 16),
                              FilledButton(
                                onPressed: () {
                                  setState(() {
                                    _starting = true;
                                    _startError = null;
                                  });
                                  _bootServer();
                                },
                                child: Text(vi ? 'Thử lại' : 'Retry'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : Column(
                        children: [
                          if (_incomingProgress != null)
                            _buildIncomingBanner(_incomingProgress!, vi, cs),
                          Expanded(
                            child: IndexedStack(
                              index: _tabIndex,
                              children: [
                                _buildQrTab(srv!, vi, cs),
                                _buildFilesTab(srv, vi, cs),
                                _buildTextsTab(srv, vi, cs),
                              ],
                            ),
                          ),
                        ],
                      ),
            floatingActionButton: (!_starting && _startError == null && _tabIndex == 1)
                ? FloatingActionButton.extended(
                    onPressed: _pickFilesToShare,
                    icon: const Icon(Icons.add_rounded),
                    label: Text(vi ? 'Thêm tệp gửi' : 'Add Files'),
                  )
                : null,
            bottomNavigationBar: NavigationBar(
              selectedIndex: _tabIndex,
              onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
              destinations: [
                NavigationDestination(
                  icon: const Icon(Icons.qr_code_2_outlined),
                  selectedIcon: const Icon(Icons.qr_code_2_rounded),
                  label: vi ? 'Mã QR' : 'QR Host',
                ),
                NavigationDestination(
                  icon: const Icon(Icons.folder_outlined),
                  selectedIcon: const Icon(Icons.folder_rounded),
                  label: '${vi ? "Tệp" : "Files"} (${srv?.files.length ?? 0})',
                ),
                NavigationDestination(
                  icon: const Icon(Icons.notes_outlined),
                  selectedIcon: const Icon(Icons.notes_rounded),
                  label: '${vi ? "Văn bản" : "Text"} (${srv?.texts.length ?? 0})',
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildIncomingBanner(
    IncomingTransferProgress p,
    bool vi,
    ColorScheme cs,
  ) {
    final pct = p.fraction != null ? '${(p.fraction! * 100).round()}%' : '';
    final speed = '${formatFileBytes(p.bytesPerSecond)}/s';
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(14, 10, 14, 2),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: cs.primaryContainer,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.primary.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${vi ? "Đang nhận" : "Receiving"} ${p.fileName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: cs.onPrimaryContainer,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                pct.isNotEmpty ? '$pct · $speed' : speed,
                style: TextStyle(
                  fontSize: 12,
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w600,
                  color: cs.onPrimaryContainer,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(value: p.fraction, minHeight: 5),
          ),
        ],
      ),
    );
  }

  Widget _buildQrTab(LanBeamMobileServer srv, bool vi, ColorScheme cs) {
    final displayUrl = srv.buildShareUrl(ip: _selectedIp, includePin: false);
    final qrUrl = srv.buildShareUrl(ip: _selectedIp, includePin: true);
    final addrs = srv.addresses;

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 32),
      children: [
        Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: cs.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              children: [
                Text(
                  vi ? 'Quét mã QR từ điện thoại kia' : 'Scan QR from Another Phone',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  vi
                      ? 'Dùng app LanBeam hoặc Camera iPhone/Android (cùng Wi-Fi hoặc Điểm phát sóng di động)'
                      : 'Use LanBeam app or stock iPhone/Android Camera (same Wi-Fi or Hotspot)',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 16),
                QrCodeView(data: qrUrl, size: 224),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          displayUrl,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        tooltip: vi ? 'Sao chép' : 'Copy',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: displayUrl));
                          _toast('${vi ? "Đã chép:" : "Copied:"} $displayUrl');
                        },
                      ),
                      IconButton(
                        tooltip: vi ? 'Làm mới IP' : 'Refresh IP',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.refresh_rounded, size: 20),
                        onPressed: _refreshIps,
                      ),
                    ],
                  ),
                ),
                if (addrs.isEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    vi
                        ? 'Chưa thấy IP Wi-Fi/Hotspot. Hãy bật Wi-Fi hoặc Điểm phát sóng cá nhân rồi bấm ↻.'
                        : 'No Wi-Fi/Hotspot IP found. Connect to Wi-Fi or enable Hotspot, then tap ↻.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12.5, color: cs.error),
                  ),
                ] else if (addrs.length > 1) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: addrs.map((a) {
                      final selected = a.ip == _selectedIp;
                      return ChoiceChip(
                        label: Text(
                          '${a.ip} (${a.isHotspot ? "Hotspot" : a.interfaceName})',
                          style: const TextStyle(fontSize: 12),
                        ),
                        selected: selected,
                        onSelected: (_) => setState(() => _selectedIp = a.ip),
                      );
                    }).toList(),
                  ),
                ],
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: () async {
                    await _pickFilesToShare();
                    if (mounted && srv.files.isNotEmpty) {
                      setState(() => _tabIndex = 1);
                    }
                  },
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  label: Text(vi ? 'Chọn ảnh / tệp để gửi đi' : 'Pick Photos / Files to Share'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: cs.outlineVariant),
          ),
          child: Column(
            children: [
              SwitchListTile(
                title: Text(vi ? 'Khóa mã PIN' : 'Require PIN'),
                subtitle: Text(
                  _pinEnabled
                      ? '${vi ? "Mã PIN hiện tại:" : "Current PIN:"} $_pinValue'
                      : (vi ? 'Bảo vệ bằng mã PIN 4 số' : 'Protect with a 4-digit PIN'),
                ),
                value: _pinEnabled,
                onChanged: _togglePin,
                secondary: const Icon(Icons.lock_outline_rounded),
              ),
              if (_pinEnabled)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Row(
                    children: [
                      Chip(
                        label: Text(
                          _pinValue,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                            letterSpacing: 3,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        onPressed: _regenPin,
                        icon: const Icon(Icons.casino_outlined, size: 17),
                        label: Text(vi ? 'Đổi mã PIN' : 'New PIN'),
                      ),
                    ],
                  ),
                ),
              const Divider(height: 1),
              SwitchListTile(
                title: Text(vi ? 'Chế độ chỉ đọc' : 'Read-only mode'),
                subtitle: Text(
                  vi
                      ? 'Máy kia chỉ xem & tải về, không gửi lên hoặc xóa'
                      : 'Other phone can only download, not upload or delete',
                ),
                value: _readOnly,
                onChanged: _toggleReadOnly,
                secondary: const Icon(Icons.visibility_outlined),
              ),
              if (Platform.isAndroid) ...[
                const Divider(height: 1),
                SwitchListTile(
                  title: Text(vi ? 'Tự lưu tệp nhận vào Thư viện' : 'Auto-save received files'),
                  subtitle: Text(
                    vi
                        ? 'Tự động lưu ảnh/video vào Pictures, Movies, Downloads/LanBeam'
                        : 'Save incoming media to Pictures, Movies, Downloads/LanBeam',
                  ),
                  value: _autoSaveToGallery,
                  onChanged: (v) => setState(() => _autoSaveToGallery = v),
                  secondary: const Icon(Icons.save_alt_rounded),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: cs.secondaryContainer.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.tips_and_updates_outlined, size: 20, color: cs.onSecondaryContainer),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  vi
                      ? 'Mẹo khi không có Wi-Fi: Bật Điểm phát sóng di động (Hotspot) trên máy này, cho máy kia kết nối vào, rồi bấm ↻ để hiện IP Hotspot và truyền siêu tốc không tốn 4G.'
                      : 'No Wi-Fi router? Turn on Personal Hotspot on this phone, connect the other phone to it, tap ↻, and transfer at full Wi-Fi speed with zero mobile data.',
                  style: TextStyle(fontSize: 12.5, color: cs.onSecondaryContainer),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildFilesTab(LanBeamMobileServer srv, bool vi, ColorScheme cs) {
    final files = srv.files;
    if (files.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.swap_horiz_rounded, size: 52, color: cs.onSurfaceVariant),
              const SizedBox(height: 12),
              Text(
                vi ? 'Chưa có tệp nào trong phiên' : 'No files in this session yet',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
              ),
              const SizedBox(height: 6),
              Text(
                vi
                    ? 'Bấm "+ Thêm tệp gửi" để chọn ảnh/video từ máy này, hoặc gửi từ điện thoại kia sang.'
                    : 'Tap "+ Add Files" to share from this phone, or beam files from the other phone.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      itemCount: files.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, idx) {
        final f = files[idx];
        final isImage = f.category == 'image';
        return Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: cs.outlineVariant),
          ),
          child: ListTile(
            leading: isImage
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: Image.file(
                      f.file,
                      width: 44,
                      height: 44,
                      cacheWidth: 132,
                      cacheHeight: 132,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => CircleAvatar(
                        backgroundColor: cs.primaryContainer,
                        foregroundColor: cs.onPrimaryContainer,
                        child: const Icon(Icons.image_outlined, size: 20),
                      ),
                    ),
                  )
                : CircleAvatar(
                    backgroundColor: cs.primaryContainer,
                    foregroundColor: cs.onPrimaryContainer,
                    child: Icon(_categoryIcon(f.category), size: 20),
                  ),
            title: Text(
              f.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
            ),
            subtitle: Text(
              f.savedPublicPath != null
                  ? '${formatFileBytes(f.size)} · ${f.sender}\n✓ ${f.savedPublicPath}'
                  : '${formatFileBytes(f.size)} · ${f.sender}',
              style: const TextStyle(fontSize: 12),
            ),
            isThreeLine: f.savedPublicPath != null,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (Platform.isAndroid && f.managed)
                  IconButton(
                    tooltip: f.savedPublicUri != null
                        ? (vi ? 'Mở tệp' : 'Open')
                        : (vi ? 'Lưu vào Thư viện/Downloads' : 'Save to Gallery/Downloads'),
                    icon: Icon(
                      f.savedPublicUri != null
                          ? Icons.open_in_new_rounded
                          : Icons.save_alt_rounded,
                    ),
                    onPressed: () {
                      if (f.savedPublicUri != null) {
                        NativeBridge.openFile(
                          uriOrPath: f.savedPublicUri!,
                          mimeType: f.mimeType,
                        );
                      } else {
                        _saveHostedFileToGallery(f);
                      }
                    },
                  ),
                IconButton(
                  tooltip: vi ? 'Xóa' : 'Remove',
                  icon: Icon(Icons.delete_outline_rounded, color: cs.error),
                  onPressed: () => _confirmDeleteFile(f),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildTextsTab(LanBeamMobileServer srv, bool vi, ColorScheme cs) {
    final texts = srv.texts;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _textCtrl,
                      minLines: 1,
                      maxLines: 3,
                      decoration: InputDecoration(
                        hintText: vi
                            ? 'Gửi link, ghi chú hoặc mã OTP sang máy kia...'
                            : 'Send link, note, or OTP to connected phone...',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _sendText,
                    icon: const Icon(Icons.send_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  ActionChip(
                    avatar: const Icon(Icons.content_paste_go_rounded, size: 16),
                    label: Text(vi ? 'Dán & Gửi Clipboard' : 'Paste & Beam'),
                    onPressed: _pasteAndSendClipboard,
                  ),
                  const Spacer(),
                  if (texts.isNotEmpty)
                    TextButton.icon(
                      onPressed: _confirmClearTexts,
                      icon: Icon(Icons.delete_sweep_outlined, size: 18, color: cs.error),
                      label: Text(
                        vi ? 'Xóa hết' : 'Clear',
                        style: TextStyle(color: cs.error),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: texts.isEmpty
              ? Center(
                  child: Text(
                    vi ? 'Chưa có văn bản nào' : 'No snippets yet',
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  itemCount: texts.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, idx) {
                    final item = texts[idx];
                    final firstUrl = _urlRegex.firstMatch(item.content)?.group(0);
                    return Card(
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: cs.outlineVariant),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SelectableText(
                              item.content,
                              style: const TextStyle(fontSize: 14, height: 1.45),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    item.sender,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                                  ),
                                ),
                                if (firstUrl != null)
                                  TextButton.icon(
                                    onPressed: () => NativeBridge.openUrl(firstUrl),
                                    icon: const Icon(Icons.open_in_new_rounded, size: 15),
                                    label: Text(vi ? 'Mở link' : 'Open'),
                                  ),
                                TextButton.icon(
                                  onPressed: () async {
                                    await Clipboard.setData(ClipboardData(text: item.content));
                                    _toast(vi ? 'Đã sao chép!' : 'Copied!');
                                  },
                                  icon: const Icon(Icons.copy_rounded, size: 16),
                                  label: Text(vi ? 'Sao chép' : 'Copy'),
                                ),
                                IconButton(
                                  icon: Icon(Icons.close_rounded, size: 18, color: cs.error),
                                  onPressed: () => srv.deleteText(item.id),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  IconData _categoryIcon(String category) {
    switch (category) {
      case 'image':
        return Icons.image_outlined;
      case 'video':
        return Icons.videocam_outlined;
      case 'audio':
        return Icons.audiotrack_outlined;
      case 'pdf':
        return Icons.picture_as_pdf_outlined;
      case 'archive':
        return Icons.folder_zip_outlined;
      case 'text':
        return Icons.code_rounded;
      default:
        return Icons.insert_drive_file_outlined;
    }
  }
}

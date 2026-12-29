import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/lanbeam_models.dart';
import '../services/lanbeam_client.dart';
import 'home_screen.dart';
import 'qr_scanner_screen.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({
    super.key,
    required this.isVietnamese,
    required this.onToggleLanguage,
    required this.isDark,
    required this.onToggleTheme,
  });

  final bool isVietnamese;
  final VoidCallback onToggleLanguage;
  final bool isDark;
  final VoidCallback onToggleTheme;

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  static const _recentKey = 'lanbeam_recent_urls';

  final _urlCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  List<String> _recentUrls = [];
  bool _connecting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadRecent();
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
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

  Future<void> _scanQr() async {
    final scanned = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => QrScannerScreen(isVietnamese: widget.isVietnamese),
      ),
    );
    if (scanned == null || !mounted) return;

    final parsed = LanBeamUrlParser.parse(scanned);
    if (parsed == null) {
      setState(() {
        _error = widget.isVietnamese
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

  Future<void> _connect(String rawUrl, {String? pin}) async {
    final vi = widget.isVietnamese;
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

    final client = LanBeamClient(
      baseUrl: parsed.baseUrl,
      pin: effectivePin.isEmpty ? null : effectivePin,
    );

    try {
      ServerInfo info = await client.fetchInfo();
      if (info.pinRequired && !info.authenticated) {
        if (effectivePin.isEmpty) {
          client.close();
          if (mounted) {
            setState(() {
              _connecting = false;
              _error = vi
                  ? 'Máy tính này yêu cầu mã PIN. Hãy nhập PIN rồi thử lại.'
                  : 'This computer requires a PIN. Enter the PIN and retry.';
            });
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

      setState(() => _connecting = false);
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => HomeScreen(
            client: client,
            initialInfo: info,
            isVietnamese: widget.isVietnamese,
            onToggleLanguage: widget.onToggleLanguage,
            isDark: widget.isDark,
            onToggleTheme: widget.onToggleTheme,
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

  @override
  Widget build(BuildContext context) {
    final vi = widget.isVietnamese;
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.wifi_tethering_rounded, size: 22),
            SizedBox(width: 8),
            Text('LanBeam', style: TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: widget.onToggleLanguage,
            child: Text(
              vi ? 'VI' : 'EN',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          IconButton(
            onPressed: widget.onToggleTheme,
            icon: Icon(widget.isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const SizedBox(height: 8),
            Text(
              vi ? 'Kết nối với máy tính qua Wi-Fi' : 'Connect to Computer over Wi-Fi',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                  ),
            ),
            const SizedBox(height: 6),
            Text(
              vi
                  ? 'Gửi ảnh, video, tệp lớn và đồng bộ văn bản tốc độ cao hoàn toàn offline.'
                  : 'Transfer photos, videos, files, and clipboard snippets completely offline.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: 22),

            // Primary QR Scan CTA
            FilledButton.icon(
              onPressed: _connecting ? null : _scanQr,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(56),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              icon: const Icon(Icons.qr_code_scanner_rounded, size: 22),
              label: Text(
                vi ? 'Quét mã QR trên máy tính' : 'Scan Computer QR Code',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ),

            const SizedBox(height: 24),
            Row(
              children: [
                const Expanded(child: Divider()),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    vi ? 'Hoặc nhập địa chỉ thủ công' : 'Or enter address manually',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                  ),
                ),
                const Expanded(child: Divider()),
              ],
            ),
            const SizedBox(height: 18),

            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: cs.outlineVariant),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _urlCtrl,
                      keyboardType: TextInputType.url,
                      decoration: InputDecoration(
                        labelText: vi ? 'Địa chỉ LAN máy tính' : 'Computer LAN URL',
                        hintText: 'http://192.168.1.10:8765',
                        prefixIcon: const Icon(Icons.computer_rounded),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _pinCtrl,
                      keyboardType: TextInputType.number,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: vi ? 'Mã PIN (nếu có)' : 'PIN (optional)',
                        hintText: '••••',
                        prefixIcon: const Icon(Icons.lock_outline_rounded),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: cs.errorContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          _error!,
                          style: TextStyle(color: cs.onErrorContainer, fontSize: 13),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    FilledButton.tonal(
                      onPressed: _connecting ? null : () => _connect(_urlCtrl.text),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: _connecting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2.2),
                            )
                          : Text(
                              vi ? 'Kết nối ngay' : 'Connect',
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                    ),
                  ],
                ),
              ),
            ),

            if (_recentUrls.isNotEmpty) ...[
              const SizedBox(height: 22),
              Text(
                vi ? 'Máy tính gần đây' : 'Recent Computers',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 8),
              ..._recentUrls.map(
                (url) => Card(
                  elevation: 0,
                  margin: const EdgeInsets.only(bottom: 8),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: cs.outlineVariant),
                  ),
                  child: ListTile(
                    leading: const Icon(Icons.laptop_mac_rounded),
                    title: Text(url, style: const TextStyle(fontFamily: 'monospace', fontSize: 13.5)),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: _connecting ? null : () => _connect(url),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../models/lanbeam_models.dart';
import '../services/lanbeam_client.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.client,
    required this.initialInfo,
    required this.isVietnamese,
    required this.onToggleLanguage,
    required this.isDark,
    required this.onToggleTheme,
  });

  final LanBeamClient client;
  final ServerInfo initialInfo;
  final bool isVietnamese;
  final VoidCallback onToggleLanguage;
  final bool isDark;
  final VoidCallback onToggleTheme;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tabIndex = 0;
  bool _loading = true;
  bool _sseConnected = false;
  bool _disposed = false;
  List<SharedFileItem> _files = [];
  List<TextSnippetItem> _texts = [];
  String _search = '';
  String _categoryFilter = 'all';

  String? _activeTransferLabel;
  String? _activeTransferSpeed;
  double? _activeTransferProgress;

  final _textCtrl = TextEditingController();
  StreamSubscription<SseEvent>? _sseSub;
  Timer? _reconnectTimer;
  int _reconnectAttempt = 0;

  @override
  void initState() {
    super.initState();
    _refreshAll();
    _subscribeEvents();
  }

  @override
  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    _sseSub?.cancel();
    _textCtrl.dispose();
    widget.client.close();
    super.dispose();
  }

  void _toast(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Theme.of(context).colorScheme.error : null,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _refreshAll() async {
    try {
      final results = await Future.wait([
        widget.client.listFiles(),
        widget.client.listTexts(),
      ]);
      if (mounted) {
        setState(() {
          _files = results[0] as List<SharedFileItem>;
          _texts = results[1] as List<TextSnippetItem>;
          _loading = false;
        });
      }
    } catch (err) {
      if (mounted) {
        setState(() => _loading = false);
        _toast(err.toString(), isError: true);
      }
    }
  }

  void _scheduleReconnect() {
    if (_disposed) return;
    _reconnectTimer?.cancel();
    final delaySec = (_reconnectAttempt + 1).clamp(1, 8) * 2;
    _reconnectAttempt++;
    _reconnectTimer = Timer(Duration(seconds: delaySec), () {
      if (!_disposed) _subscribeEvents();
    });
  }

  void _subscribeEvents() {
    _sseSub?.cancel();
    _sseSub = widget.client.connectEvents().listen(
      (ev) {
        if (!mounted) return;
        setState(() {
          if (ev.event == 'connected') {
            _sseConnected = true;
            _reconnectAttempt = 0;
          } else if (ev.event == 'file_added') {
            final item = SharedFileItem.fromJson(ev.data);
            if (!_files.any((f) => f.id == item.id)) {
              _files = [item, ..._files];
            }
          } else if (ev.event == 'file_updated') {
            final updated = SharedFileItem.fromJson(ev.data);
            _files = _files.map((f) => f.id == updated.id ? updated : f).toList();
          } else if (ev.event == 'file_deleted') {
            final id = ev.data['id']?.toString();
            _files = _files.where((f) => f.id != id).toList();
          } else if (ev.event == 'text_added') {
            final item = TextSnippetItem.fromJson(ev.data);
            if (!_texts.any((x) => x.id == item.id)) {
              _texts = [item, ..._texts];
            }
          } else if (ev.event == 'text_deleted') {
            final id = ev.data['id']?.toString();
            _texts = _texts.where((x) => x.id != id).toList();
          }
        });
      },
      onError: (_) {
        if (mounted) setState(() => _sseConnected = false);
        _scheduleReconnect();
      },
      onDone: () {
        if (mounted) setState(() => _sseConnected = false);
        _scheduleReconnect();
      },
    );
  }

  Future<void> _pickAndUploadFiles() async {
    final vi = widget.isVietnamese;
    final picked = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (picked == null || picked.files.isEmpty) return;

    for (final pf in picked.files) {
      if (pf.path == null) continue;
      final file = File(pf.path!);
      final watch = Stopwatch()..start();
      setState(() {
        _activeTransferLabel = '${vi ? "Đang gửi" : "Sending"} ${pf.name}';
        _activeTransferSpeed = '0%';
        _activeTransferProgress = 0;
      });
      try {
        final uploaded = await widget.client.uploadFile(
          file,
          customName: pf.name,
          onProgress: (sent, total) {
            if (mounted && total > 0) {
              final secs = (watch.elapsedMilliseconds / 1000).clamp(0.1, 99999);
              final bps = (sent / secs).round();
              final pct = ((sent / total) * 100).round().clamp(0, 100);
              setState(() {
                _activeTransferProgress = sent / total;
                _activeTransferSpeed = '$pct% · ${formatFileBytes(bps)}/s';
              });
            }
          },
        );
        if (mounted && !_files.any((f) => f.id == uploaded.id)) {
          setState(() => _files = [uploaded, ..._files]);
        }
      } catch (err) {
        _toast('${vi ? "Lỗi gửi" : "Upload error"} ${pf.name}: $err', isError: true);
      }
    }

    if (mounted) {
      setState(() {
        _activeTransferLabel = null;
        _activeTransferSpeed = null;
        _activeTransferProgress = null;
      });
      _toast(vi ? 'Đã gửi xong tệp sang máy tính!' : 'Files sent to computer!');
    }
  }

  Future<Directory> _resolveDownloadDirectory() async {
    if (Platform.isAndroid) {
      final externalDir = await getExternalStorageDirectory();
      if (externalDir != null) {
        return Directory('${externalDir.path}/LanBeam');
      }
    }
    final docs = await getApplicationDocumentsDirectory();
    return Directory('${docs.path}/LanBeam');
  }

  Future<void> _downloadFile(SharedFileItem item) async {
    final vi = widget.isVietnamese;
    final watch = Stopwatch()..start();
    setState(() {
      _activeTransferLabel = '${vi ? "Đang tải" : "Downloading"} ${item.name}';
      _activeTransferSpeed = '0%';
      _activeTransferProgress = 0;
    });
    try {
      final dir = await _resolveDownloadDirectory();
      final saved = await widget.client.downloadFile(
        item,
        dir,
        onProgress: (received, total) {
          if (mounted && total > 0) {
            final secs = (watch.elapsedMilliseconds / 1000).clamp(0.1, 99999);
            final bps = (received / secs).round();
            final pct = ((received / total) * 100).round().clamp(0, 100);
            setState(() {
              _activeTransferProgress = received / total;
              _activeTransferSpeed = '$pct% · ${formatFileBytes(bps)}/s';
            });
          }
        },
      );
      if (mounted) {
        _toast('${vi ? "Đã lưu:" : "Saved:"} ${saved.path}');
      }
    } catch (err) {
      _toast('${vi ? "Tải thất bại:" : "Download failed:"} $err', isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _activeTransferLabel = null;
          _activeTransferSpeed = null;
          _activeTransferProgress = null;
        });
      }
    }
  }

  void _openImagePreview(SharedFileItem item) {
    final vi = widget.isVietnamese;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            title: Text(item.name, overflow: TextOverflow.ellipsis),
            actions: [
              IconButton(
                tooltip: vi ? 'Tải về máy' : 'Download',
                icon: const Icon(Icons.download_rounded),
                onPressed: () => _downloadFile(item),
              ),
            ],
          ),
          body: Center(
            child: InteractiveViewer(
              minScale: 0.7,
              maxScale: 4.5,
              child: Image.network(
                widget.client.previewUrl(item.id),
                headers: widget.client.authHeaders,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const Icon(
                  Icons.broken_image_outlined,
                  color: Colors.white54,
                  size: 48,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _deleteFile(SharedFileItem item) async {
    try {
      await widget.client.deleteFile(item.id);
      if (mounted) {
        setState(() => _files = _files.where((f) => f.id != item.id).toList());
      }
    } catch (err) {
      _toast(err.toString(), isError: true);
    }
  }

  Future<void> _sendText([String? overrideText]) async {
    final content = (overrideText ?? _textCtrl.text).trim();
    if (content.isEmpty) return;
    try {
      final snippet = await widget.client.sendText(content);
      if (overrideText == null) _textCtrl.clear();
      if (mounted && !_texts.any((x) => x.id == snippet.id)) {
        setState(() => _texts = [snippet, ..._texts]);
      }
    } catch (err) {
      _toast(err.toString(), isError: true);
    }
  }

  Future<void> _pasteAndSendClipboard() async {
    final vi = widget.isVietnamese;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      _toast(vi ? 'Clipboard đang trống.' : 'Clipboard is empty.');
      return;
    }
    await _sendText(text);
    _toast(vi ? 'Đã gửi nội dung clipboard!' : 'Clipboard beamed!');
  }

  Future<void> _deleteText(TextSnippetItem item) async {
    try {
      await widget.client.deleteText(item.id);
      if (mounted) {
        setState(() => _texts = _texts.where((x) => x.id != item.id).toList());
      }
    } catch (err) {
      _toast(err.toString(), isError: true);
    }
  }

  bool _matchesCategory(SharedFileItem f) {
    if (_categoryFilter == 'all') return true;
    if (_categoryFilter == 'image') return f.category == 'image';
    if (_categoryFilter == 'video') return f.category == 'video' || f.category == 'audio';
    if (_categoryFilter == 'docs') return f.category == 'pdf' || f.category == 'text';
    return !['image', 'video', 'audio', 'pdf', 'text'].contains(f.category);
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

  @override
  Widget build(BuildContext context) {
    final vi = widget.isVietnamese;
    final cs = Theme.of(context).colorScheme;
    final readOnly = widget.initialInfo.readOnly;

    final filteredFiles = _files.where((f) {
      if (!_matchesCategory(f)) return false;
      if (_search.isEmpty) return true;
      return f.name.toLowerCase().contains(_search.toLowerCase());
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.initialInfo.hostName,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _sseConnected ? const Color(0xFF15803D) : Colors.grey,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  widget.client.baseUrl.replaceFirst('http://', ''),
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: vi ? 'Làm mới' : 'Refresh',
            onPressed: _refreshAll,
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            onPressed: widget.onToggleTheme,
            icon: Icon(widget.isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_activeTransferLabel != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              color: cs.primaryContainer,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _activeTransferLabel!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: cs.onPrimaryContainer,
                          ),
                        ),
                      ),
                      if (_activeTransferSpeed != null)
                        Text(
                          _activeTransferSpeed!,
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
                    child: LinearProgressIndicator(value: _activeTransferProgress, minHeight: 5),
                  ),
                ],
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _tabIndex == 0
                    ? _buildFilesTab(filteredFiles, readOnly, vi, cs)
                    : _buildTextsTab(readOnly, vi, cs),
          ),
        ],
      ),
      floatingActionButton: _tabIndex == 0 && !readOnly
          ? FloatingActionButton.extended(
              onPressed: _pickAndUploadFiles,
              icon: const Icon(Icons.upload_file_rounded),
              label: Text(vi ? 'Gửi tệp' : 'Send Files'),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.folder_outlined),
            selectedIcon: const Icon(Icons.folder_rounded),
            label: '${vi ? "Tệp" : "Files"} (${_files.length})',
          ),
          NavigationDestination(
            icon: const Icon(Icons.notes_outlined),
            selectedIcon: const Icon(Icons.notes_rounded),
            label: '${vi ? "Văn bản" : "Text"} (${_texts.length})',
          ),
        ],
      ),
    );
  }

  Widget _buildFilesTab(
    List<SharedFileItem> files,
    bool readOnly,
    bool vi,
    ColorScheme cs,
  ) {
    final filterChips = <(String, String)>[
      ('all', vi ? 'Tất cả' : 'All'),
      ('image', vi ? 'Ảnh' : 'Images'),
      ('video', 'Video'),
      ('docs', vi ? 'Tài liệu' : 'Docs'),
      ('other', vi ? 'Khác' : 'Other'),
    ];

    return RefreshIndicator(
      onRefresh: _refreshAll,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: TextField(
              onChanged: (v) => setState(() => _search = v),
              decoration: InputDecoration(
                hintText: vi ? 'Tìm kiếm tệp...' : 'Search files...',
                prefixIcon: const Icon(Icons.search_rounded),
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
          if (_files.isNotEmpty)
            SizedBox(
              height: 44,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                scrollDirection: Axis.horizontal,
                itemCount: filterChips.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (_, idx) {
                  final (key, label) = filterChips[idx];
                  return ChoiceChip(
                    label: Text(label, style: const TextStyle(fontSize: 12.5)),
                    selected: _categoryFilter == key,
                    onSelected: (_) => setState(() => _categoryFilter = key),
                  );
                },
              ),
            ),
          Expanded(
            child: files.isEmpty
                ? ListView(
                    children: [
                      const SizedBox(height: 80),
                      Icon(Icons.cloud_done_outlined, size: 48, color: cs.onSurfaceVariant),
                      const SizedBox(height: 12),
                      Text(
                        vi ? 'Chưa có tệp nào' : 'No shared files yet',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                      ),
                      const SizedBox(height: 4),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32),
                        child: Text(
                          vi
                              ? 'Nhấn "Gửi tệp" để chuyển ảnh, video hoặc tài liệu sang máy tính.'
                              : 'Tap "Send Files" to transfer photos, videos, or documents to your PC.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                        ),
                      ),
                    ],
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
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
                          onTap: isImage ? () => _openImagePreview(f) : null,
                          leading: isImage
                              ? ClipRRect(
                                  borderRadius: BorderRadius.circular(9),
                                  child: Image.network(
                                    widget.client.previewUrl(f.id),
                                    headers: widget.client.authHeaders,
                                    width: 44,
                                    height: 44,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => CircleAvatar(
                                      backgroundColor: cs.primaryContainer,
                                      foregroundColor: cs.onPrimaryContainer,
                                      child: Icon(_categoryIcon(f.category), size: 20),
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
                            '${formatFileBytes(f.size)} · ${f.sender}',
                            style: const TextStyle(fontSize: 12),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: vi ? 'Tải về máy' : 'Download',
                                icon: const Icon(Icons.download_rounded),
                                onPressed: () => _downloadFile(f),
                              ),
                              if (!readOnly)
                                IconButton(
                                  tooltip: vi ? 'Xóa' : 'Delete',
                                  icon: Icon(Icons.delete_outline_rounded, color: cs.error),
                                  onPressed: () => _deleteFile(f),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildTextsTab(bool readOnly, bool vi, ColorScheme cs) {
    return Column(
      children: [
        if (!readOnly)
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
                              ? 'Gửi link, ghi chú hoặc mã OTP sang máy tính...'
                              : 'Send link, note, or OTP to computer...',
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
                Align(
                  alignment: Alignment.centerLeft,
                  child: ActionChip(
                    avatar: const Icon(Icons.content_paste_go_rounded, size: 16),
                    label: Text(vi ? 'Dán & Gửi Clipboard ngay' : 'Paste & Beam Clipboard'),
                    onPressed: _pasteAndSendClipboard,
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _refreshAll,
            child: _texts.isEmpty
                ? ListView(
                    children: [
                      const SizedBox(height: 80),
                      Icon(Icons.content_paste_go_rounded, size: 44, color: cs.onSurfaceVariant),
                      const SizedBox(height: 12),
                      Text(
                        vi ? 'Chưa có văn bản nào' : 'No snippets yet',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    itemCount: _texts.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final item = _texts[idx];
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
                                      style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                                    ),
                                  ),
                                  TextButton.icon(
                                    onPressed: () async {
                                      await Clipboard.setData(ClipboardData(text: item.content));
                                      _toast(vi ? 'Đã sao chép!' : 'Copied!');
                                    },
                                    icon: const Icon(Icons.copy_rounded, size: 16),
                                    label: Text(vi ? 'Sao chép' : 'Copy'),
                                  ),
                                  if (!readOnly)
                                    IconButton(
                                      icon: Icon(Icons.close_rounded, size: 18, color: cs.error),
                                      onPressed: () => _deleteText(item),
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
        ),
      ],
    );
  }
}

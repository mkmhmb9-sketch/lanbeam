import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lanbeam_mobile/main.dart';
import 'package:lanbeam_mobile/models/lanbeam_models.dart';
import 'package:lanbeam_mobile/services/lan_discovery.dart';
import 'package:lanbeam_mobile/services/lanbeam_client.dart';
import 'package:lanbeam_mobile/services/lanbeam_mobile_server.dart';
import 'package:lanbeam_mobile/services/qr_encoder.dart';

void main() {
  group('LanBeamUrlParser', () {
    test('parses QR URL with embedded PIN', () {
      final parsed = LanBeamUrlParser.parse('http://192.168.1.42:8765/?pin=4829');
      expect(parsed, isNotNull);
      expect(parsed!.baseUrl, 'http://192.168.1.42:8765');
      expect(parsed.pin, '4829');
    });

    test('adds http scheme for bare host:port input', () {
      final parsed = LanBeamUrlParser.parse('10.0.0.5:9000');
      expect(parsed, isNotNull);
      expect(parsed!.baseUrl, 'http://10.0.0.5:9000');
      expect(parsed.pin, isNull);
    });

    test('formats file bytes accurately', () {
      expect(formatFileBytes(512), '512 B');
      expect(formatFileBytes(1536), '1.5 KB');
      expect(formatFileBytes(2 * 1024 * 1024), '2.0 MB');
    });
  });

  group('LanBeamClient loopback integration', () {
    test('fetches info, sends text, uploads and downloads files', () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final uploadedBytes = <String, List<int>>{};

      server.listen((HttpRequest req) async {
        if (req.uri.path == '/api/ping') {
          req.response
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'ok': true,
              'app': 'LanBeam',
              'version': '1.0.0',
              'host_name': 'TestPC',
              'port': server.port,
              'pin_required': true,
            }));
          await req.response.close();
          return;
        }
        if (req.uri.path == '/api/info') {
          req.response
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'app': 'LanBeam',
              'version': '1.0.0',
              'host_name': 'TestPC',
              'port': server.port,
              'primary_url': 'http://127.0.0.1:${server.port}',
              'pin_required': false,
              'authenticated': true,
              'read_only': false,
            }));
          await req.response.close();
          return;
        }
        if (req.uri.path == '/api/upload' && req.method == 'POST') {
          final name = Uri.decodeComponent(req.headers.value('X-Filename') ?? 'f.bin');
          final bytes = await req.fold<List<int>>([], (acc, chunk) => acc..addAll(chunk));
          uploadedBytes[name] = bytes;
          req.response
            ..statusCode = 201
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'file': {
                'id': 'f1',
                'name': name,
                'size': bytes.length,
                'mime_type': 'text/plain',
                'category': 'text',
                'sha256_short': 'abc123',
                'sender': 'Android',
                'created_at': 1700000000.0,
              }
            }));
          await req.response.close();
          return;
        }
        if (req.uri.path == '/api/files/f1/download') {
          req.response.add(uploadedBytes['hello.txt'] ?? []);
          await req.response.close();
          return;
        }
        if (req.uri.path == '/api/texts' && req.method == 'POST') {
          final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
          req.response
            ..statusCode = 201
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'text': {
                'id': 't1',
                'content': body['content'],
                'sender': 'Phone',
                'created_at': 1700000000.0,
              }
            }));
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });

      final tmpDir = await Directory.systemTemp.createTemp('lanbeam_mobile_test_');
      final client = LanBeamClient(baseUrl: 'http://127.0.0.1:${server.port}');
      try {
        final discovered = await LanDiscoveryService.probeHost('127.0.0.1', port: server.port);
        expect(discovered, isNotNull);
        expect(discovered!.hostName, 'TestPC');
        expect(discovered.pinRequired, isTrue);

        final info = await client.fetchInfo();
        expect(info.hostName, 'TestPC');

        final srcFile = File('${tmpDir.path}/hello.txt');
        await srcFile.writeAsString('Hello from Flutter!');

        final uploaded = await client.uploadFile(srcFile);
        expect(uploaded.name, 'hello.txt');
        expect(uploaded.size, 19);

        final dlDir = Directory('${tmpDir.path}/downloads');
        final saved = await client.downloadFile(uploaded, dlDir);
        expect(await saved.readAsString(), 'Hello from Flutter!');

        final snippet = await client.sendText('OTP: 918273');
        expect(snippet.content, 'OTP: 918273');

        final preCancelled = TransferCancelToken()..cancel();
        await expectLater(
          client.uploadFile(srcFile, cancelToken: preCancelled),
          throwsA(isA<TransferCancelledException>()),
        );
      } finally {
        client.close();
        await server.close(force: true);
        await tmpDir.delete(recursive: true);
      }
    });
  });

  test('LanBeamClient authenticates once and uses cookie without resending PIN header', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    int pinHeaderCount = 0;
    int cookieHeaderCount = 0;

    server.listen((HttpRequest req) async {
      if (req.headers.value('X-LanBeam-Pin') != null) {
        pinHeaderCount++;
      }
      if ((req.headers.value('Cookie') ?? '').contains('lanbeam_session=tok123')) {
        cookieHeaderCount++;
      }

      if (req.uri.path == '/api/info') {
        final authed = (req.headers.value('Cookie') ?? '').contains('lanbeam_session=tok123');
        req.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'app': 'LanBeam',
            'version': '1.3.0',
            'host_name': 'PinPC',
            'port': server.port,
            'primary_url': 'http://127.0.0.1:${server.port}',
            'pin_required': true,
            'authenticated': authed,
            'read_only': false,
          }));
        await req.response.close();
        return;
      }
      if (req.uri.path == '/api/auth' && req.method == 'POST') {
        req.response
          ..headers.set('Set-Cookie', 'lanbeam_session=tok123; Path=/; HttpOnly')
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'ok': true}));
        await req.response.close();
        return;
      }
      if (req.uri.path == '/api/files') {
        req.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'files': []}));
        await req.response.close();
        return;
      }
      req.response.statusCode = 404;
      await req.response.close();
    });

    final client = LanBeamClient(baseUrl: 'http://127.0.0.1:${server.port}');
    try {
      final info1 = await client.fetchInfo();
      expect(info1.pinRequired, isTrue);
      expect(info1.authenticated, isFalse);

      await client.authenticate('2580');
      final info2 = await client.fetchInfo();
      expect(info2.authenticated, isTrue);
      await client.listFiles();

      expect(pinHeaderCount, 0);
      expect(cookieHeaderCount, 2);
      expect(client.authHeaders.containsKey('Cookie'), isTrue);
      expect(client.authHeaders.containsKey('X-LanBeam-Pin'), isFalse);
    } finally {
      client.close();
      await server.close(force: true);
    }
  });

  group('Pure-Dart QrEncoder', () {
    test('encodes LAN URLs across V2 and V7+ with valid finder patterns', () {
      final shortQr = QrEncoder.encode('http://192.168.43.1:8765/?pin=4829');
      expect(shortQr.version, greaterThanOrEqualTo(2));
      expect(shortQr.size, 17 + 4 * shortQr.version);
      // Top-left finder corner must be dark 7x7 outer ring
      for (int i = 0; i < 7; i++) {
        expect(shortQr.modules[0][i], 1);
        expect(shortQr.modules[6][i], 1);
        expect(shortQr.modules[i][0], 1);
        expect(shortQr.modules[i][6], 1);
      }
      // Mandatory dark module at (size - 8, 8)
      expect(shortQr.modules[shortQr.size - 8][8], 1);

      final longQr = QrEncoder.encode('https://192.168.100.250:8765/?pin=${'9' * 110}');
      expect(longQr.version, greaterThanOrEqualTo(7));
      expect(longQr.size, 17 + 4 * longQr.version);
    });
  });

  group('Phone-to-Phone P2P (LanBeamMobileServer <-> LanBeamClient)', () {
    test('transfers files & texts bi-directionally with PIN, web UI, XSS sandbox, and read-only', () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);

      final tmpDir = await Directory.systemTemp.createTemp('lanbeam_p2p_test_');
      final stagingDir = Directory('${tmpDir.path}/staging');
      final receivedIds = <String>[];

      final hostServer = LanBeamMobileServer(
        stagingDir: stagingDir,
        hostName: 'Pixel Phone A',
        preferredPort: 0,
        pin: '5821',
        enableDiscovery: false,
        onFileReceived: (rec) async {
          receivedIds.add(rec.id);
        },
      );

      final phoneBClient = LanBeamClient(baseUrl: 'http://127.0.0.1:0');
      phoneBClient.close();

      try {
        await hostServer.start(bindAddress: InternetAddress.loopbackIPv4);

        // Phone A adds a local file & text to share with Phone B
        final fileA = File('${tmpDir.path}/from_phone_a.txt');
        await fileA.writeAsString('Photo & note from Phone A!');
        await hostServer.addLocalFile(fileA);
        hostServer.addText('Hello from Phone A');

        // Phone B discovers Phone A via /api/ping
        final discovered = await LanDiscoveryService.probeHost(
          '127.0.0.1',
          port: hostServer.port,
        );
        expect(discovered, isNotNull);
        expect(discovered!.isMobile, isTrue);
        expect(discovered.hostName, 'Pixel Phone A');
        expect(discovered.pinRequired, isTrue);

        // Embedded Web UI works for browsers/iPhones without the app
        final rawHttp = HttpClient();
        try {
          final req = await rawHttp.getUrl(Uri.parse('http://127.0.0.1:${hostServer.port}/'));
          final resp = await req.close();
          expect(resp.statusCode, 200);
          final html = await utf8.decoder.bind(resp).join();
          expect(html, contains('LanBeam'));
        } finally {
          rawHttp.close(force: true);
        }

        // Phone B connects via LanBeamClient and authenticates with PIN
        final client = LanBeamClient(baseUrl: 'http://127.0.0.1:${hostServer.port}');
        try {
          final infoBefore = await client.fetchInfo();
          expect(infoBefore.pinRequired, isTrue);
          expect(infoBefore.authenticated, isFalse);

          // Wrong PIN rejected
          await expectLater(
            client.authenticate('0000'),
            throwsA(isA<LanBeamApiException>()),
          );

          // Correct PIN succeeds with cookie
          await client.authenticate('5821');
          final infoAfter = await client.fetchInfo();
          expect(infoAfter.authenticated, isTrue);

          // Phone B lists & downloads Phone A's file
          final filesOnA = await client.listFiles();
          expect(filesOnA.length, 1);
          expect(filesOnA.first.name, 'from_phone_a.txt');

          final dlDir = Directory('${tmpDir.path}/phone_b_downloads');
          final downloaded = await client.downloadFile(filesOnA.first, dlDir);
          expect(await downloaded.readAsString(), 'Photo & note from Phone A!');

          // Phone B uploads a file to Phone A
          final fileB = File('${tmpDir.path}/from_phone_b.html');
          await fileB.writeAsString('<script>alert(1)</script>');
          final uploaded = await client.uploadFile(fileB);
          expect(uploaded.name, 'from_phone_b.html');
          expect(hostServer.files.any((f) => f.id == uploaded.id), isTrue);
          expect(receivedIds, contains(uploaded.id));

          // Previewing HTML on Mobile Host returns sandboxed text/plain (no XSS)
          final previewHttp = HttpClient();
          try {
            final req = await previewHttp.getUrl(
              Uri.parse(client.previewUrl(uploaded.id)),
            );
            client.authHeaders.forEach((k, v) => req.headers.set(k, v));
            final resp = await req.close();
            expect(resp.statusCode, 200);
            expect(resp.headers.value(HttpHeaders.contentTypeHeader), startsWith('text/plain'));
            expect(resp.headers.value('content-security-policy'), 'sandbox');
          } finally {
            previewHttp.close(force: true);
          }

          // Phone B sends Quick Text to Phone A
          final sentText = await client.sendText('Reply from Phone B');
          expect(sentText.content, 'Reply from Phone B');
          expect(hostServer.texts.any((t) => t.content == 'Reply from Phone B'), isTrue);

          // Switching Phone A to Read-Only blocks Phone B mutations
          hostServer.updateSettings(readOnly: true);
          await expectLater(
            client.sendText('blocked'),
            throwsA(isA<LanBeamApiException>()),
          );
        } finally {
          client.close();
        }
      } finally {
        await hostServer.stop(cleanupStaging: true);
        expect(await stagingDir.exists(), isFalse);
        await tmpDir.delete(recursive: true);
      }
    });
  });

  test('LanDiscoveryService excludes local device IP by default during UDP discovery', () async {
    final sock = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    sock.listen((event) {
      if (event != RawSocketEvent.read) return;
      final dg = sock.receive();
      if (dg == null) return;
      final reply = utf8.encode(jsonEncode({
        'ok': true,
        'app': 'LanBeam',
        'version': '1.5.1',
        'host_name': 'SelfPhone',
        'port': 8765,
        'device_type': 'mobile',
        'pin_required': false,
      }));
      sock.send(reply, dg.address, dg.port);
    });

    try {
      final filtered = await LanDiscoveryService.discoverViaUdp(
        udpPort: sock.port,
        listenDuration: const Duration(milliseconds: 350),
        extraTargets: const ['127.0.0.1'],
        excludeSelf: true,
      ).toList();
      expect(filtered, isEmpty);

      final unfiltered = await LanDiscoveryService.discoverViaUdp(
        udpPort: sock.port,
        listenDuration: const Duration(milliseconds: 350),
        extraTargets: const ['127.0.0.1'],
        excludeSelf: false,
      ).toList();
      expect(unfiltered.length, 1);
      expect(unfiltered.first.hostName, 'SelfPhone');
    } finally {
      sock.close();
    }
  });

  testWidgets('LanBeamMobileApp renders ConnectScreen with QR & Phone-to-Phone Host CTAs',
      (tester) async {
    await tester.pumpWidget(const LanBeamMobileApp());
    await tester.pump();
    expect(find.text('LanBeam'), findsOneWidget);
    expect(find.text('Quét mã QR để kết nối'), findsOneWidget);
    expect(find.text('Phát Wi-Fi từ máy này (2 điện thoại)'), findsOneWidget);
  });
}

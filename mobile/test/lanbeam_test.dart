import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lanbeam_mobile/main.dart';
import 'package:lanbeam_mobile/models/lanbeam_models.dart';
import 'package:lanbeam_mobile/services/lan_discovery.dart';
import 'package:lanbeam_mobile/services/lanbeam_client.dart';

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

  testWidgets('LanBeamMobileApp renders ConnectScreen with QR CTA', (tester) async {
    await tester.pumpWidget(const LanBeamMobileApp());
    await tester.pump();
    expect(find.text('LanBeam'), findsOneWidget);
    expect(find.text('Quét mã QR trên máy tính'), findsOneWidget);
  });
}

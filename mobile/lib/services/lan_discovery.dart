import 'dart:async';
import 'dart:convert';
import 'dart:io';

class DiscoveredComputer {
  const DiscoveredComputer({
    required this.hostName,
    required this.ip,
    required this.port,
    required this.pinRequired,
    this.deviceType = 'desktop',
    this.scheme = 'http',
  });

  final String hostName;
  final String ip;
  final int port;
  final bool pinRequired;
  final String deviceType;
  final String scheme;

  bool get isMobile => deviceType == 'mobile';
  String get url => '$scheme://$ip:$port';
}

/// Discovers running LanBeam computers and phones over Wi-Fi using instant UDP broadcast
/// (works on ANY TCP port in <100ms), falling back to /api/ping subnet scanning.
class LanDiscoveryService {
  static const int discoveryUdpPort = 45876;
  static const String discoveryMagic = 'LANBEAM_DISCOVER';

  static Future<DiscoveredComputer?> probeHost(
    String ip, {
    int port = 8765,
    Duration timeout = const Duration(milliseconds: 300),
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client
          .getUrl(Uri.parse('http://$ip:$port/api/ping'))
          .timeout(timeout);
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode != 200) return null;
      final body = await utf8.decoder.bind(resp).join().timeout(timeout);
      final json = jsonDecode(body);
      if (json is Map<String, dynamic> &&
          json['ok'] == true &&
          json['app'] == 'LanBeam') {
        return DiscoveredComputer(
          hostName: (json['host_name'] ?? ip).toString(),
          ip: ip,
          port: (json['port'] as num?)?.toInt() ?? port,
          pinRequired: json['pin_required'] == true,
          deviceType: (json['device_type'] ?? 'desktop').toString(),
          scheme: (json['scheme'] ?? 'http').toString(),
        );
      }
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
    return null;
  }

  static Future<Set<String>> localIpAddresses() async {
    final ips = <String>{'127.0.0.1'};
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: true,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          ips.add(addr.address);
        }
      }
    } catch (_) {}
    return ips;
  }

  static Future<List<String>> _localSubnetPrefixes() async {
    final prefixes = <String>{};
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (ip.startsWith('192.168.') ||
              ip.startsWith('10.') ||
              RegExp(r'^172\.(1[6-9]|2\d|3[0-1])\.').hasMatch(ip)) {
            final parts = ip.split('.');
            if (parts.length == 4) {
              prefixes.add('${parts[0]}.${parts[1]}.${parts[2]}');
            }
          }
        }
      }
    } catch (_) {}
    return prefixes.toList();
  }

  /// Phase 1: Instant UDP broadcast discovery (<100ms, discovers computers & phones on ANY port).
  static Stream<DiscoveredComputer> discoverViaUdp({
    int udpPort = discoveryUdpPort,
    Duration listenDuration = const Duration(milliseconds: 750),
    List<String>? extraTargets,
    bool excludeSelf = true,
  }) {
    final controller = StreamController<DiscoveredComputer>();
    RawDatagramSocket? socket;
    Timer? timer;

    () async {
      try {
        final selfIps = excludeSelf ? await localIpAddresses() : const <String>{};
        socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
        socket!.broadcastEnabled = true;

        final seen = <String>{};
        socket!.listen((event) {
          if (event != RawSocketEvent.read) return;
          final datagram = socket?.receive();
          if (datagram == null) return;
          try {
            final text = utf8.decode(datagram.data);
            final json = jsonDecode(text);
            if (json is Map<String, dynamic> && json['app'] == 'LanBeam') {
              final ip = datagram.address.address;
              if (excludeSelf && selfIps.contains(ip)) return;
              final port = (json['port'] as num?)?.toInt() ?? 8765;
              final key = '$ip:$port';
              if (seen.add(key) && !controller.isClosed) {
                controller.add(
                  DiscoveredComputer(
                    hostName: (json['host_name'] ?? ip).toString(),
                    ip: ip,
                    port: port,
                    pinRequired: json['pin_required'] == true,
                    deviceType: (json['device_type'] ?? 'desktop').toString(),
                    scheme: (json['scheme'] ?? 'http').toString(),
                  ),
                );
              }
            }
          } catch (_) {}
        });

        final targets = <String>{'255.255.255.255', ...?extraTargets};
        final prefixes = await _localSubnetPrefixes();
        for (final prefix in prefixes) {
          targets.add('$prefix.255');
        }

        final packet = utf8.encode(discoveryMagic);
        for (int attempt = 0; attempt < 2; attempt++) {
          for (final target in targets) {
            try {
              socket?.send(packet, InternetAddress(target), udpPort);
            } catch (_) {}
          }
          if (attempt == 0) {
            await Future<void>.delayed(const Duration(milliseconds: 180));
          }
        }

        timer = Timer(listenDuration, () {
          socket?.close();
          if (!controller.isClosed) controller.close();
        });
      } catch (_) {
        socket?.close();
        if (!controller.isClosed) await controller.close();
      }
    }();

    controller.onCancel = () {
      timer?.cancel();
      socket?.close();
    };

    return controller.stream;
  }

  /// Combined discovery: instant UDP broadcast first, then fast parallel HTTP /api/ping fallback.
  static Stream<DiscoveredComputer> discover({
    int port = 8765,
    int batchSize = 64,
    bool excludeSelf = true,
  }) async* {
    final seen = <String>{};
    final selfIps = excludeSelf ? await localIpAddresses() : const <String>{};

    // 1. Fast UDP broadcast (finds LanBeam on any TCP port in <1s)
    await for (final device in discoverViaUdp(excludeSelf: excludeSelf)) {
      if (seen.add(device.url)) {
        yield device;
      }
    }

    // 2. Fallback HTTP /api/ping sweep if router isolates UDP broadcasts
    final prefixes = await _localSubnetPrefixes();
    for (final prefix in prefixes) {
      for (int start = 1; start <= 254; start += batchSize) {
        final end = (start + batchSize - 1).clamp(1, 254);
        final futures = <Future<DiscoveredComputer?>>[];
        for (int host = start; host <= end; host++) {
          final candidateIp = '$prefix.$host';
          if (excludeSelf && selfIps.contains(candidateIp)) continue;
          futures.add(
            probeHost(
              candidateIp,
              port: port,
              timeout: const Duration(milliseconds: 220),
            ),
          );
        }
        final results = await Future.wait(futures);
        for (final item in results) {
          if (item != null && seen.add(item.url)) {
            yield item;
          }
        }
      }
    }
  }
}

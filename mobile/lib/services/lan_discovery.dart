import 'dart:async';
import 'dart:convert';
import 'dart:io';

class DiscoveredComputer {
  const DiscoveredComputer({
    required this.hostName,
    required this.ip,
    required this.port,
    required this.pinRequired,
  });

  final String hostName;
  final String ip;
  final int port;
  final bool pinRequired;

  String get url => 'http://$ip:$port';
}

/// Scans the phone's local private IPv4 /24 subnet for running LanBeam servers via /api/ping.
class LanDiscoveryService {
  static Future<DiscoveredComputer?> probeHost(
    String ip, {
    int port = 8765,
    Duration timeout = const Duration(milliseconds: 320),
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
        );
      }
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
    return null;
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

  /// Stream discovered LanBeam computers on the same Wi-Fi subnet with bounded concurrency.
  static Stream<DiscoveredComputer> discover({
    int port = 8765,
    int batchSize = 32,
  }) async* {
    final prefixes = await _localSubnetPrefixes();
    if (prefixes.isEmpty) return;

    final seen = <String>{};
    for (final prefix in prefixes) {
      for (int start = 1; start <= 254; start += batchSize) {
        final end = (start + batchSize - 1).clamp(1, 254);
        final futures = <Future<DiscoveredComputer?>>[];
        for (int host = start; host <= end; host++) {
          futures.add(probeHost('$prefix.$host', port: port));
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

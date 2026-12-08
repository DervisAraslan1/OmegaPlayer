import 'dart:convert';
import 'dart:io';

import 'config.dart';
import 'util.dart';

const discoveryPort = 8421;
const discoveryMagic = 'OMEGA_DISCOVER';

/// Uygulamalar ağa "OMEGA_DISCOVER" yayınlar; sunucu adını ve portunu söyler. IP girmeye gerek kalmaz.
class Discovery {
  final Config cfg;
  RawDatagramSocket? _s;
  Discovery(this.cfg);

  Future<void> start() async {
    try {
      final s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, discoveryPort, reuseAddress: true);
      s.broadcastEnabled = true;
      s.listen((ev) {
        if (ev != RawSocketEvent.read) return;
        final d = s.receive();
        if (d == null) return;
        final msg = utf8.decode(d.data, allowMalformed: true).trim();
        if (msg != discoveryMagic) return;
        final reply = utf8.encode(jsonEncode({'omega': 1, 'name': cfg.serverName, 'id': cfg.serverId, 'port': cfg.activePort, 'version': appVersion}));
        s.send(reply, d.address, d.port);
      });
      _s = s;
      log('Ağda bulunabilir (UDP $discoveryPort)');
    } catch (e) {
      log('Ağ keşfi başlatılamadı: $e');
    }
  }

  void close() => _s?.close();
}

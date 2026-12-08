import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'api.dart';
import 'discovery.dart';

/// Ağa "OMEGA_DISCOVER" yayınlar, gelen yanıtları toplar (server/lib/discovery.dart). Aynı bilgisayardaki sunucuyu da dener.
Future<List<FoundServer>> discoverServers() async {
  final found = <String, FoundServer>{};
  RawDatagramSocket? s;
  try {
    s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    s.broadcastEnabled = true;
    final sock = s;
    sock.listen((e) {
      if (e != RawSocketEvent.read) return;
      final d = sock.receive();
      if (d == null) return;
      try {
        final j = jsonDecode(utf8.decode(d.data)) as Map<String, dynamic>;
        if (j['omega'] == 1) {
          found['${j['id']}'] = FoundServer('${j['name']}', 'http://${d.address.address}:${j['port']}', '${j['id']}');
        }
      } catch (_) {}
    });
    // 255.255.255.255 bazı telefon/TV + Windows ikililerinde karşıya ulaşmıyor (Mi Stick'te denendi);
    // ağın kendi yayın adresine (ör. 192.168.1.255) de gönder.
    final targets = <String>{'255.255.255.255'};
    try {
      for (final ni in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in ni.addresses) {
          if (a.isLoopback) continue;
          final p = a.address.split('.');
          if (p.length == 4) targets.add('${p[0]}.${p[1]}.${p[2]}.255');
        }
      }
    } catch (_) {}
    for (var i = 0; i < 3; i++) {
      for (final t in targets) {
        sock.send(utf8.encode('OMEGA_DISCOVER'), InternetAddress(t), 8421);
      }
      await Future<void>.delayed(const Duration(milliseconds: 700));
    }
  } catch (_) {
    // Ağ yayını desteklenmiyorsa yalnızca yerel denemeye kalır.
  } finally {
    s?.close();
  }
  if (found.isEmpty) {
    final local = await ServerApi.ping('http://127.0.0.1:8420');
    if (local != null) found['${local['id']}'] = FoundServer('${local['name']}', 'http://127.0.0.1:8420', '${local['id']}');
  }
  return found.values.toList();
}

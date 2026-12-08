import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'local_media.dart';

/// Telefonu TV'ye sunucu olarak açar. Stick'teki uygulama onu bilgisayardaki sunucu gibi bulur ve bağlanır;
/// hiçbir değişiklik gerekmez. Trafik ev Wi-Fi'ında kalır (internet harcamaz).
///
/// Paylaşılan: Ayarlar'da açılan telefon klasörleri (MediaStore, dosya yolu olanlar). Klasör seçiciyle
/// eklenen (SAF/USB) klasörler şimdilik paylaşılmaz: onların dosya yolu yok.
/// Telefon kilitliyken de çalışsın diye yerel ön plan hizmeti (ShareService.kt) Wi-Fi/işlemciyi uyanık tutar.
class ShareServer {
  ShareServer._();
  static final ShareServer I = ShareServer._();
  static const _ch = MethodChannel('omega/share');

  /// null = kapalı; açıksa ağdaki adres (http://192.168.1.15:8420).
  final ValueNotifier<String?> status = ValueNotifier(null);

  HttpServer? _http;
  RawDatagramSocket? _udp;
  final Map<String, Map<String, dynamic>> _byId = {};
  String _id = '';
  String name = 'Telefon';

  bool get supported => Platform.isAndroid;
  bool get running => _http != null;

  Future<bool> get enabled async => (await SharedPreferences.getInstance()).getBool('shareOn') ?? false;

  Future<void> autoStart() async {
    if (supported && await enabled) await _start();
  }

  Future<void> setEnabled(bool on) async {
    await (await SharedPreferences.getInstance()).setBool('shareOn', on);
    on ? await _start() : await _stop();
  }

  Future<void> _start() async {
    if (running || !supported) return;
    final p = await SharedPreferences.getInstance();
    var id = p.getString('shareId');
    if (id == null) {
      final r = Random.secure();
      id = 'tel-${List.generate(8, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
      await p.setString('shareId', id);
    }
    _id = id;
    name = p.getString('shareName') ?? 'Telefon';
    try {
      _http = await HttpServer.bind(InternetAddress.anyIPv4, 8420);
    } catch (_) {
      _http = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    }
    _http!.listen(_handle);
    try {
      _udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 8421, reuseAddress: true);
      _udp!.listen(_onUdp);
    } catch (_) {}
    try {
      await _ch.invokeMethod('start');
    } catch (_) {}
    status.value = await _address();
  }

  Future<void> _stop() async {
    await _http?.close(force: true);
    _http = null;
    _udp?.close();
    _udp = null;
    try {
      await _ch.invokeMethod('stop');
    } catch (_) {}
    status.value = null;
  }

  Future<String> _address() async {
    try {
      for (final ni in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in ni.addresses) {
          final s = a.address;
          if (!a.isLoopback && (s.startsWith('192.168.') || s.startsWith('10.') || s.startsWith('172.'))) {
            return 'http://$s:${_http!.port}';
          }
        }
      }
    } catch (_) {}
    return 'port ${_http?.port}';
  }

  void _onUdp(RawSocketEvent e) {
    final s = _udp;
    if (e != RawSocketEvent.read || s == null || _http == null) return;
    final d = s.receive();
    if (d == null) return;
    if (utf8.decode(d.data, allowMalformed: true).trim() != 'OMEGA_DISCOVER') return;
    s.send(utf8.encode(jsonEncode({'omega': 1, 'name': name, 'id': _id, 'port': _http!.port, 'version': 'telefon'})), d.address, d.port);
  }

  static String _fnv(String s) {
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(36);
  }

  Future<void> _json(HttpResponse res, Object body, [int code = 200]) async {
    res.statusCode = code;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
    await res.close();
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    res.headers.set('Access-Control-Allow-Origin', '*');
    try {
      final seg = req.uri.pathSegments;
      final path = req.uri.path;
      if (path == '/api/ping') return _json(res, {'name': name, 'id': _id, 'version': 'telefon', 'port': _http!.port});
      if (path == '/api/library') return _json(res, await _library());
      if (seg.length == 4 && seg[0] == 'api' && seg[1] == 'items' && seg[3] == 'progress' && req.method == 'POST') {
        final b = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
        final j = _byId[seg[2]];
        if (j != null) {
          await ServerApi.saveLocalProgress('${j['id']}', (b['positionSec'] as num?)?.toDouble() ?? 0);
        }
        return _json(res, {'ok': true});
      }
      if (seg.length == 3 && seg[0] == 'img' && seg[2] == 'thumb') {
        final j = _byId[seg[1]];
        final bytes = j == null ? null : await localThumbBytes('${j['localAsset']}');
        if (bytes == null) return _json(res, {'error': 'yok'}, 404);
        res.headers.contentType = ContentType('image', 'jpeg');
        res.add(bytes);
        return res.close();
      }
      if (seg.length == 2 && seg[0] == 'stream') return _stream(req, _byId[seg[1]]);
      return _json(res, {'error': 'Bulunamadı'}, 404);
    } catch (e) {
      try {
        await _json(res, {'error': '$e'}, 500);
      } catch (_) {}
    }
  }

  /// Bilgisayardaki sunucunun /api/library biçimi.
  Future<Map<String, dynamic>> _library() async {
    final maps = await ServerApi.localMaps();
    _byId.clear();
    final libs = <String, Map<String, dynamic>>{};
    final items = <Map<String, dynamic>>[];
    for (final j in maps) {
      final fp = j['filePath'] as String?;
      if (fp == null || !File(fp).existsSync()) continue;
      final sid = 'p${_fnv('${j['id']}')}';
      _byId[sid] = j;
      final libId = 'tel-${_fnv('${j['libraryId']}')}';
      libs.putIfAbsent(libId, () => {'id': libId, 'name': '${j['libraryName']}', 'kind': 'film'});
      items.add({
        ...j,
        'id': sid,
        'libraryId': libId,
        'thumbUrl': '/img/$sid/thumb',
        'webDirect': true,
      }
        ..remove('localAsset')
        ..remove('filePath'));
    }
    return {
      'server': {'name': name, 'id': _id},
      'libraries': libs.values.toList(),
      'items': items,
    };
  }

  /// Range destekli doğrudan yayın (ileri/geri sarma).
  Future<void> _stream(HttpRequest req, Map<String, dynamic>? j) async {
    final res = req.response;
    final fp = j?['filePath'] as String?;
    if (fp == null || !File(fp).existsSync()) return _json(res, {'error': 'Dosya yok'}, 404);
    final f = File(fp);
    final len = await f.length();
    final ext = fp.toLowerCase().split('.').last;
    res.headers
      ..set('Accept-Ranges', 'bytes')
      ..set('Content-Type', switch (ext) {
        'mp4' || 'm4v' || 'mov' => 'video/mp4',
        'mkv' => 'video/x-matroska',
        'webm' => 'video/webm',
        _ => 'application/octet-stream',
      });
    var start = 0, end = len - 1;
    final range = req.headers.value('range');
    if (range != null) {
      final m = RegExp(r'bytes=(\d*)-(\d*)').firstMatch(range);
      if (m != null) {
        final a = m.group(1)!, b = m.group(2)!;
        if (a.isEmpty && b.isNotEmpty) {
          start = max(0, len - int.parse(b));
        } else if (a.isNotEmpty) {
          start = int.parse(a);
          if (b.isNotEmpty) end = int.parse(b);
        }
        if (end >= len) end = len - 1;
        if (start > end) {
          res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          res.headers.set('Content-Range', 'bytes */$len');
          return res.close();
        }
        res.statusCode = HttpStatus.partialContent;
        res.headers.set('Content-Range', 'bytes $start-$end/$len');
      }
    }
    res.contentLength = end - start + 1;
    if (req.method == 'HEAD') return res.close();
    try {
      await res.addStream(f.openRead(start, end + 1));
    } catch (_) {
      // izleyici sardı ya da kapattı
    }
    try {
      await res.close();
    } catch (_) {}
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'config.dart';
import 'media.dart';
import 'scanner.dart';
import 'store.dart';
import 'parse.dart';
import 'repair.dart';
import 'tmdb.dart';
import 'util.dart';

class StreamInfo {
  final String deviceId, deviceName, platform, itemId;
  String mode;
  double position;
  DateTime last;
  StreamInfo(this.deviceId, this.deviceName, this.platform, this.itemId, this.mode, this.position) : last = DateTime.now();
}

/// HTTP sunucusu: panel (yalnızca bu bilgisayardan), uygulama API'si ve video yayını.
class Api {
  final Config cfg;
  final Store store;
  final Scanner scanner;
  final Tmdb tmdb;
  final Directory thumbDir, imgDir;
  final String? webDir;
  final bool ffmpegOk;
  final DateTime started = DateTime.now();
  final Map<String, StreamInfo> streams = {};
  final Map<String, Process> _transcodes = {};
  String lanAddress = 'localhost';

  /// Panelden ya da `omega_server --stop` ile kapatma (bin/omega_server.dart bağlar).
  Future<void> Function()? onShutdown;

  /// Onarılmış kopya varsa yayın ondan yapılır (lib/repair.dart).
  Repairer? repairer;
  HttpServer? _server;

  Api(this.cfg, this.store, this.scanner, this.tmdb, {required this.thumbDir, required this.imgDir, required this.webDir, required this.ffmpegOk});

  Future<void> start() async {
    lanAddress = await _findLan();
    final s = await HttpServer.bind(InternetAddress.anyIPv4, cfg.activePort);
    s.autoCompress = false;
    s.listen((req) async {
      try {
        await _handle(req);
      } on ApiError catch (e) {
        await _safeJson(req, {'error': e.message}, e.code);
      } catch (e) {
        log('İstek hatası ${req.method} ${req.uri.path}: $e');
        await _safeJson(req, {'error': 'Sunucu hatası: $e'}, 500);
      }
    });
    _server = s;
  }

  Future<void> close() async {
    for (final p in _transcodes.values) {
      p.kill();
    }
    await _server?.close(force: true);
  }

  static Future<String> _findLan() async {
    // Windows bağlı olmayan kartın eski adresini de listeliyor (kablosuz Ethernet: 192.168.0.11).
    // Dışarıya açılan bağlantının yerel adresi, gerçekten kullanılan ağın adresidir.
    // Bu yüzden Windows'ta "bağlı (Up) ve ağ geçidi olan" kartı sistemden soruyoruz.
    if (Platform.isWindows) {
      try {
        final r = await Process.run('powershell', [
          '-NoProfile',
          '-Command',
          r"Get-NetIPConfiguration | ? { $_.NetAdapter.Status -eq 'Up' -and $_.IPv4DefaultGateway } | % { $_.IPv4Address.IPAddress }",
        ]).timeout(const Duration(seconds: 8));
        final a = '${r.stdout}'
            .split(RegExp(r'\s+'))
            .firstWhere((x) => RegExp(r'^\d+\.\d+\.\d+\.\d+$').hasMatch(x) && !x.startsWith('169.254.'), orElse: () => '');
        if (a.isNotEmpty) return a;
      } catch (_) {}
    }
    try {
      final ifs = await NetworkInterface.list(type: InternetAddressType.IPv4);
      final all = [
        for (final i in ifs)
          if (!RegExp(r'vEthernet|VirtualBox|VMware|WSL|Hyper-V|Loopback', caseSensitive: false).hasMatch(i.name))
            for (final a in i.addresses) a.address
      ];
      for (final pre in ['192.168.', '10.', '172.']) {
        final hit = all.where((a) => a.startsWith(pre)).firstOrNull;
        if (hit != null) return hit;
      }
      if (all.isNotEmpty) return all.first;
    } catch (_) {}
    return 'localhost';
  }

  // ---------------------------------------------------------------- yönlendirme
  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path, seg = req.uri.pathSegments, m = req.method;
    final local = req.connectionInfo?.remoteAddress.isLoopback ?? false;

    if (m == 'OPTIONS') {
      _cors(req);
      req.response.statusCode = 204;
      await req.response.close();
      return;
    }
    if (path == '/' || path == '/index.html' || path == '/panel') {
      if (local) {
        final f = webDir == null ? null : File(joinPath(webDir!, 'panel.html'));
        if (f == null || !f.existsSync()) return _html(req, _page('Panel dosyası bulunamadı', 'web/panel.html sunucunun yanında olmalı.'));
        return _serveFile(req, f, 'text/html; charset=utf-8', noCache: true);
      }
      return _redirect(req, '/app/');
    }
    if (seg.isNotEmpty && seg[0] == 'app') return _serveApp(req, seg);
    if (path == '/favicon.ico') {
      req.response.statusCode = 204;
      await req.response.close();
      return;
    }
    if (path == '/api/ping') {
      _cors(req);
      return _json(req, {'name': cfg.serverName, 'id': cfg.serverId, 'version': appVersion, 'port': cfg.activePort});
    }

    if (seg.length >= 2 && seg[0] == 'api' && _isAdmin(seg, m, req.uri.queryParameters)) {
      if (!local || !_trustedOrigin(req)) {
        throw ApiError('Bu işlem yalnızca sunucunun çalıştığı bilgisayardan yapılabilir.', 403);
      }
      return _admin(req, seg.sublist(1));
    }

    // Uygulama uçları: bu bilgisayar serbest, diğer cihazlar onay ister.
    _cors(req);
    final dev = local ? null : _device(req);
    if (!local && (dev == null || dev.status != 'approved')) {
      final blocked = dev?.status == 'blocked';
      return _json(req, {
        'error': dev == null
            ? 'Cihaz kimliği gönderilmedi.'
            : blocked
                ? 'Bu cihaz sunucu panelinden engellendi.'
                : 'Bu cihazın sunucu panelinden onaylanması gerekiyor.',
        'pending': !blocked && dev != null,
        'blocked': blocked,
      }, 403);
    }
    final devId = dev?.id ?? 'local', devName = dev?.name ?? 'Bu bilgisayar', plat = dev?.platform ?? 'windows';

    if (seg.length >= 2 && seg[0] == 'api') {
      if (seg[1] == 'library' && m == 'GET') return _json(req, _libraryJson());
      if (seg[1] == 'identify' && m == 'POST') return _json(req, await _identify(await _body(req)));
      if (seg[1] == 'items' && seg.length >= 3) {
        final it = _visibleItem(seg[2]);
        if (seg.length == 3 && m == 'GET') return _json(req, it.clientJson(_libName(it)));
        if (seg.length == 4 && seg[3] == 'progress' && m == 'POST') {
          final b = await _body(req);
          final pos = ((b['positionSec'] as num?)?.toDouble() ?? 0).clamp(0, max(0.0, it.durationSec)).toDouble();
          // Sona çok yakınsa izlendi say (kısa videolarda süreye orantılı).
          final tail = min(60.0, it.durationSec * .1);
          it
            ..progressSec = (it.durationSec > 0 && pos > it.durationSec - tail) ? 0 : pos
            ..progressAt = nowMs();
          store.changed();
          final key = '$devId|${it.id}';
          _touch(devId, devName, plat, it.id, '${b['mode'] ?? streams[key]?.mode ?? 'direct'}', pos);
          return _json(req, {'ok': true});
        }
      }
      throw ApiError('Bilinmeyen istek', 404);
    }
    if (seg.length == 3 && seg[0] == 'img' && (m == 'GET' || m == 'HEAD')) {
      final it = store.items[seg[1]];
      if (it == null) throw ApiError('Bulunamadı', 404);
      final f = switch (seg[2]) {
        'poster' => it.posterFile == null ? null : File(joinPath(imgDir.path, it.posterFile!)),
        'backdrop' => it.backdropFile == null ? null : File(joinPath(imgDir.path, it.backdropFile!)),
        'thumb' => it.hasThumb ? File(joinPath(thumbDir.path, '${it.id}.jpg')) : null,
        _ => null,
      };
      if (f == null || !f.existsSync()) throw ApiError('Görsel yok', 404);
      return _serveFile(req, f, 'image/jpeg', maxAge: 604800);
    }
    if (seg.length >= 2 && seg[0] == 'stream' && (m == 'GET' || m == 'HEAD')) {
      final it = _visibleItem(seg[1]);
      if (seg.length == 3 && seg[2] == 'web') return _streamWeb(req, it, devId, devName, plat);
      return _streamDirect(req, it, devId, devName, plat);
    }
    throw ApiError('Bulunamadı', 404);
  }

  bool _isAdmin(List<String> seg, String m, Map<String, String> q) {
    const admin = {'status', 'libraries', 'browse', 'devices', 'settings', 'tmdb', 'shutdown'};
    if (admin.contains(seg[1])) return true;
    if (seg[1] == 'items') {
      if (seg.length == 4 && seg[3] == 'progress') return false;
      if (m != 'GET') return true;
      if (q.containsKey('unmatched')) return true;
    }
    return false;
  }

  /// Başka bir web sitesinin tarayıcı üzerinden paneli kullanmasını engeller.
  bool _trustedOrigin(HttpRequest req) {
    final host = (req.headers.host ?? '').toLowerCase();
    if (host != 'localhost' && host != '127.0.0.1') return false;
    final origin = req.headers.value('origin');
    if (origin == null) return true;
    final p = cfg.activePort;
    return origin == 'http://localhost:$p' || origin == 'http://127.0.0.1:$p';
  }

  DeviceCfg? _device(HttpRequest req) {
    final q = req.uri.queryParameters;
    final id = req.headers.value('x-omega-device') ?? q['d'];
    if (id == null || id.isEmpty || id.length > 80) return null;
    final ip = req.connectionInfo?.remoteAddress.address ?? '';
    var d = cfg.devices.where((x) => x.id == id).firstOrNull;
    final now = nowMs();
    if (d == null) {
      if (cfg.devices.where((x) => x.status == 'pending').length >= 20) return null;
      var name = req.headers.value('x-omega-device-name') ?? q['dn'] ?? 'Bilinmeyen cihaz';
      try {
        name = Uri.decodeComponent(name);
      } catch (_) {}
      d = DeviceCfg(
        id: id,
        name: name.substring(0, min(name.length, 60)),
        platform: req.headers.value('x-omega-platform') ?? q['dp'] ?? 'web',
        status: 'pending',
        ip: ip,
        lastSeen: now,
      );
      cfg.devices.add(d);
      cfg.save();
      log('Yeni cihaz onay bekliyor: ${d.name} ($ip)');
    } else {
      d.ip = ip;
      final old = d.lastSeen;
      d.lastSeen = now;
      if (now - old > 60000) cfg.save();
    }
    return d;
  }

  bool _visible(Item it) => it.probed && (cfg.lib(it.libraryId)?.enabled ?? false);

  Item _visibleItem(String id) {
    final it = store.items[id];
    if (it == null || !_visible(it)) throw ApiError('Bulunamadı', 404);
    return it;
  }

  String _libName(Item it) => cfg.lib(it.libraryId)?.name ?? '';

  Map<String, dynamic> _libraryJson() {
    final vis = store.items.values.where(_visible).toList()..sort((a, b) => b.addedAt.compareTo(a.addedAt));
    return {
      'server': {'name': cfg.serverName, 'id': cfg.serverId, 'version': appVersion},
      'libraries': [
        for (final l in cfg.libraries.where((l) => l.enabled)) {'id': l.id, 'name': l.name, 'kind': l.kind}
      ],
      'items': [for (final i in vis) i.clientJson(_libName(i))],
    };
  }

  void _touch(String devId, String devName, String plat, String itemId, String mode, double pos) {
    streams.removeWhere((k, v) => v.deviceId == devId && v.itemId != itemId);
    final key = '$devId|$itemId';
    final s = streams[key];
    if (s == null) {
      streams[key] = StreamInfo(devId, devName, plat, itemId, mode, pos);
    } else {
      s
        ..mode = mode
        ..position = pos > 0 ? pos : s.position
        ..last = DateTime.now();
    }
  }

  // ---------------------------------------------------------------- yayın
  Future<void> _streamDirect(HttpRequest req, Item it, String devId, String devName, String plat) async {
    final src = repairer?.pathFor(it) ?? it.path;
    final f = File(src);
    if (!f.existsSync()) throw ApiError('Dosya diskte bulunamadı', 404);
    final len = await f.length();
    final res = req.response;
    res.headers
      ..set('Accept-Ranges', 'bytes')
      ..set('Content-Type', mimeFor(src))
      ..set('Cache-Control', 'no-store');
    var start = 0, end = len - 1;
    final range = req.headers.value('range');
    if (range != null) {
      final mm = RegExp(r'bytes=(\d*)-(\d*)').firstMatch(range);
      if (mm != null) {
        final a = mm.group(1)!, b = mm.group(2)!;
        if (a.isEmpty && b.isNotEmpty) {
          start = max(0, len - int.parse(b));
        } else {
          start = int.parse(a.isEmpty ? '0' : a);
          if (b.isNotEmpty) end = min(len - 1, int.parse(b));
        }
        if (start > end || start >= len) {
          res.statusCode = 416;
          res.headers.set('Content-Range', 'bytes */$len');
          await res.close();
          return;
        }
        res.statusCode = 206;
        res.headers.set('Content-Range', 'bytes $start-$end/$len');
      }
    }
    res.contentLength = end - start + 1;
    _touch(devId, devName, plat, it.id, 'direct', streams['$devId|${it.id}']?.position ?? it.progressSec);
    if (req.method == 'HEAD') {
      await res.close();
      return;
    }
    try {
      await res.addStream(f.openRead(start, end + 1));
    } catch (_) {/* izleyici bağlantıyı kapattı (ileri sarma vb.) */}
    try {
      await res.close();
    } catch (_) {}
  }

  Future<void> _streamWeb(HttpRequest req, Item it, String devId, String devName, String plat) async {
    if (!ffmpegOk) throw ApiError('ffmpeg kurulu olmadığı için dönüştürme yapılamıyor.', 503);
    final t = (double.tryParse(req.uri.queryParameters['t'] ?? '') ?? 0).clamp(0, max(0.0, it.durationSec - 1)).toDouble();
    final h = switch (cfg.transcodeQuality) { '720p' => 720, '4K' => 2160, _ => 1080 };
    _transcodes.remove(devId)?.kill(); // aynı cihazın önceki dönüştürmesi (ileri sarınca yenisi başlar)
    final proc = await Process.start(ffmpegBin, transcodeArgs(it.path, t, h));
    _transcodes[devId] = proc;
    proc.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen((s) {
      if (s.trim().isNotEmpty) log('ffmpeg: ${s.trim()}');
    });
    final res = req.response;
    res.bufferOutput = false;
    res.headers
      ..set('Content-Type', 'video/mp4')
      ..set('Cache-Control', 'no-store')
      ..chunkedTransferEncoding = true;
    _touch(devId, devName, plat, it.id, 'transcode', t);
    try {
      await res.addStream(proc.stdout);
    } catch (_) {
      /* izleyici kapattı */
    } finally {
      proc.kill();
      if (_transcodes[devId] == proc) _transcodes.remove(devId);
    }
    try {
      await res.close();
    } catch (_) {}
  }

  // ---------------------------------------------------------------- telefon videoları için TMDB
  final Map<String, Map<String, dynamic>?> _idCache = {};

  /// Telefondaki/USB'deki videoların dosya adlarından TMDB bilgisi. Afiş yolları TMDB'nin kendi
  /// adresleri (uygulama image.tmdb.org'dan yükler), böylece sunucu kapalıyken de görünür.
  /// Ağ hatasında o ad yanıtta olmaz (uygulama sonra yeniden sorar); bulunamadıysa null döner.
  Future<Map<String, dynamic>> _identify(Map<String, dynamic> b) async {
    final names = [for (final n in (b['files'] as List? ?? const [])) '$n'].take(40).toList();
    final out = <String, dynamic>{};
    if (!tmdb.enabled) return {'enabled': false, 'results': out};
    for (final n in names) {
      if (_idCache.containsKey(n)) {
        out[n] = _idCache[n];
        continue;
      }
      Map<String, dynamic>? r;
      try {
        final p = parseName(n);
        if (p.season != null && p.episode != null) {
          final d = await tmdb.showFor(p.show ?? p.title, p.year);
          if (d != null) {
            final e = await tmdb.episode((d['id'] as num).toInt(), p.season!, p.episode!);
            r = _tmdbMeta(d, 'tv')
              ..addAll({'season': p.season, 'episode': p.episode, 'episodeTitle': e?['name']});
          }
        } else {
          final mm = await tmdb.bestMatch(p.title, p.year, 'movie');
          if (mm != null) r = _tmdbMeta(await tmdb.details((mm['id'] as num).toInt(), 'movie'), 'movie');
        }
      } catch (_) {
        continue;
      }
      _idCache[n] = r;
      out[n] = r;
    }
    return {'enabled': true, 'results': out};
  }

  Map<String, dynamic> _tmdbMeta(Map<String, dynamic> d, String type) {
    final date = '${d['release_date'] ?? d['first_air_date'] ?? ''}';
    return {
      'tmdbId': d['id'],
      'mediaType': type,
      'title': '${d['title'] ?? d['name'] ?? ''}',
      'year': date.length >= 4 ? int.tryParse(date.substring(0, 4)) : null,
      'overview': '${d['overview'] ?? ''}',
      'poster': d['poster_path'],
      'backdrop': d['backdrop_path'],
      'rating': (d['vote_average'] as num?)?.toDouble(),
      'genres': [for (final g in (d['genres'] as List? ?? const [])) '${(g as Map)['name']}'],
    };
  }

  // ---------------------------------------------------------------- panel uçları
  Future<void> _admin(HttpRequest req, List<String> s) async {
    final m = req.method;
    switch (s[0]) {
      case 'status':
        return _json(req, _status());
      case 'shutdown':
        if (m != 'POST') throw ApiError('Yöntem desteklenmiyor', 405);
        await _json(req, {'ok': true});
        // Yanıt gittikten sonra kapan (kütüphane ve ayarlar kaydedilir).
        Future<void>.delayed(const Duration(milliseconds: 300), () => onShutdown?.call());
        return;
      case 'browse':
        return _json(req, await _browse(req.uri.queryParameters['path'] ?? ''));
      case 'libraries':
        return _libraries(req, s, m);
      case 'items':
        if (m == 'GET') {
          return _json(req, [
            for (final u in _unmatched())
              {
                'id': u.id, 'file': u.file, 'durationSec': u.durationSec, 'height': u.height, 'vcodec': u.vcodec,
                'sizeBytes': u.sizeBytes, 'thumbUrl': u.thumbUrl, 'frame': fmtTime(u.thumbAt), 'path': u.path,
              }
          ]);
        }
        if (m == 'PATCH' && s.length == 2) {
          final it = store.items[s[1]];
          if (it == null) throw ApiError('Bulunamadı', 404);
          final b = await _body(req);
          if (b['tmdbId'] != null) {
            if (!tmdb.enabled) throw ApiError('Önce Ayarlar sayfasından TMDB anahtarını gir.');
            await scanner.matchManually(it, (b['tmdbId'] as num).toInt(), b['mediaType'] == 'tv' ? 'tv' : 'movie');
          } else if ((b['title'] as String?)?.trim().isNotEmpty ?? false) {
            it
              ..manualTitle = (b['title'] as String).trim()
              ..keepFrame = true;
          } else if (b['keepFrame'] == true) {
            it.keepFrame = true;
          }
          store.changed();
          return _json(req, it.clientJson(_libName(it)));
        }
        break;
      case 'tmdb':
        if (s.length == 2 && s[1] == 'search' && m == 'GET') {
          if (!tmdb.enabled) throw ApiError('TMDB anahtarı girilmemiş. Ayarlar sayfasından ekleyebilirsin.');
          final q = (req.uri.queryParameters['q'] ?? '').trim();
          if (q.isEmpty) return _json(req, []);
          final mv = await tmdb.search(q, 'movie');
          final tv = await tmdb.search(q, 'tv');
          Map<String, dynamic> pick(Map<String, dynamic> r, String type) => {
                'id': r['id'],
                'title': r['title'] ?? r['name'],
                'year': Tmdb.yearOf(r),
                'overview': r['overview'],
                'posterUrl': Tmdb.imageUrl(r['poster_path'] as String?),
                'mediaType': type,
              };
          return _json(req, [for (final r in mv.take(5)) pick(r, 'movie'), for (final r in tv.take(3)) pick(r, 'tv')]);
        }
        break;
      case 'devices':
        if (m == 'GET') {
          final list = [...cfg.devices]..sort((a, b) => a.status == 'pending' && b.status != 'pending' ? -1 : b.lastSeen.compareTo(a.lastSeen));
          return _json(req, [for (final d in list) d.toJson()]);
        }
        if (s.length == 2) {
          final d = cfg.devices.where((x) => x.id == s[1]).firstOrNull;
          if (d == null) throw ApiError('Cihaz bulunamadı', 404);
          if (m == 'DELETE') {
            cfg.devices.remove(d);
            cfg.save();
            return _json(req, {'ok': true});
          }
          if (m == 'PATCH') {
            final b = await _body(req);
            final st = b['status'];
            if (st == 'approved' || st == 'blocked') d.status = st as String;
            final nm = (b['name'] as String?)?.trim();
            if (nm != null && nm.isNotEmpty) d.name = nm.substring(0, min(nm.length, 60));
            cfg.save();
            log('Cihaz ${d.status == 'approved' ? 'onaylandı' : 'engellendi'}: ${d.name}');
            return _json(req, d.toJson());
          }
        }
        break;
      case 'settings':
        if (s.length == 1 && m == 'GET') return _json(req, _settingsJson());
        if (s.length == 1 && m == 'PATCH') return _patchSettings(req);
        if (s.length == 2 && s[1] == 'test-tmdb' && m == 'POST') {
          final b = await _body(req);
          final k = (b['key'] as String?)?.trim();
          return _json(req, {'ok': await tmdb.test(k == null || k.isEmpty ? cfg.tmdbKey : k)});
        }
        break;
    }
    throw ApiError('Bilinmeyen istek', 404);
  }

  Iterable<Item> _unmatched() =>
      store.items.values.where((i) => _visible(i) && !i.matched && i.kind != 'ambiyans' && !i.keepFrame && i.manualTitle == null);

  Map<String, dynamic> _status() {
    final now = DateTime.now();
    streams.removeWhere((k, v) => now.difference(v.last).inSeconds > 45 && !_transcodes.containsKey(v.deviceId));
    final vis = store.items.values.where(_visible).toList();
    final recent = [...vis]..sort((a, b) => b.addedAt.compareTo(a.addedAt));
    return {
      'name': cfg.serverName,
      'version': appVersion,
      'address': lanAddress,
      'port': cfg.activePort,
      'uptimeSec': now.difference(started).inSeconds,
      'items': vis.length,
      'sizeBytes': vis.fold<int>(0, (a, i) => a + i.sizeBytes),
      'libraries': cfg.libraries.length,
      'unmatched': _unmatched().length,
      'pendingDevices': cfg.devices.where((d) => d.status == 'pending').length,
      'scan': scanner.state.toJson(),
      'ffmpeg': ffmpegOk,
      'tmdb': {'configured': tmdb.enabled},
      'streams': [
        for (final st in streams.values)
          if (store.items[st.itemId] case final it?)
            {
              'device': st.deviceName, 'platform': st.platform, 'title': it.title, 'subtitle': it.subtitle, 'mode': st.mode,
              'position': st.position, 'duration': it.durationSec, 'posterUrl': it.posterUrl ?? it.thumbUrl,
            }
      ],
      'recent': [for (final i in recent.take(12)) {'id': i.id, 'title': i.title, 'posterUrl': i.posterUrl ?? i.thumbUrl}],
    };
  }

  Future<void> _libraries(HttpRequest req, List<String> s, String m) async {
    Map<String, dynamic> libJson(LibraryCfg l) {
      final items = store.ofLibrary(l.id).where((i) => i.probed);
      return {
        ...l.toJson(),
        'items': items.length,
        'sizeBytes': items.fold<int>(0, (a, i) => a + i.sizeBytes),
        'scanning': scanner.isScanning(l.id),
        'missing': !Directory(l.path).existsSync(),
      };
    }

    if (s.length == 1 && m == 'GET') return _json(req, [for (final l in cfg.libraries) libJson(l)]);
    if (s.length == 1 && m == 'POST') {
      final b = await _body(req);
      var path = (b['path'] as String? ?? '').trim();
      if (path.isEmpty) throw ApiError('Klasör seçilmedi');
      path = Directory(path).absolute.path;
      if (path.length > 3 && (path.endsWith('\\') || path.endsWith('/'))) path = path.substring(0, path.length - 1);
      if (!Directory(path).existsSync()) throw ApiError('Klasör bulunamadı: $path');
      if (cfg.libraries.any((l) => l.path.toLowerCase() == path.toLowerCase())) throw ApiError('Bu klasör zaten ekli');
      const kinds = {'film', 'dizi', 'ambiyans', 'karisik'};
      final kind = kinds.contains(b['kind']) ? b['kind'] as String : 'karisik';
      final name = (b['name'] as String?)?.trim();
      final lib = LibraryCfg(id: newId('l'), name: name == null || name.isEmpty ? baseName(path) : name, path: path, kind: kind);
      cfg.libraries.add(lib);
      cfg.save();
      log('Kütüphane eklendi: ${lib.name} (${lib.path})');
      unawaited(scanner.scanLibrary(lib));
      scanner.watch(lib);
      return _json(req, {...libJson(lib), 'scanning': true});
    }
    if (s.length >= 2) {
      final lib = cfg.lib(s[1]);
      if (lib == null) throw ApiError('Kütüphane bulunamadı', 404);
      if (s.length == 3 && s[2] == 'scan' && m == 'POST') {
        final b = await _body(req);
        unawaited(scanner.scanLibrary(lib, force: b['force'] == true));
        return _json(req, {'ok': true});
      }
      if (s.length == 2 && m == 'PATCH') {
        final b = await _body(req);
        final nm = (b['name'] as String?)?.trim();
        if (nm != null && nm.isNotEmpty) lib.name = nm;
        var rescan = false;
        if (b['kind'] is String && b['kind'] != lib.kind && {'film', 'dizi', 'ambiyans', 'karisik'}.contains(b['kind'])) {
          lib.kind = b['kind'] as String;
          rescan = true;
        }
        if (b['enabled'] is bool && b['enabled'] != lib.enabled) {
          lib.enabled = b['enabled'] as bool;
          if (lib.enabled) {
            scanner.watch(lib);
            rescan = true;
          } else {
            scanner.unwatch(lib.id);
          }
        }
        cfg.save();
        if (rescan) unawaited(scanner.scanLibrary(lib, force: b.containsKey('kind')));
        return _json(req, libJson(lib));
      }
      if (s.length == 2 && m == 'DELETE') {
        scanner.removeLibrary(lib);
        cfg.libraries.remove(lib);
        cfg.save();
        log('Kütüphane kaldırıldı: ${lib.name}');
        return _json(req, {'ok': true});
      }
    }
    throw ApiError('Bilinmeyen istek', 404);
  }

  Future<Map<String, dynamic>> _browse(String p) async {
    if (p.isEmpty) {
      if (Platform.isWindows) {
        final drives = <Map<String, dynamic>>[];
        for (var c = 65; c <= 90; c++) {
          final d = '${String.fromCharCode(c)}:\\';
          try {
            if (await Directory(d).exists().timeout(const Duration(seconds: 2), onTimeout: () => false)) {
              drives.add({'name': d, 'path': d, 'drive': true});
            }
          } catch (_) {}
        }
        return {'path': '', 'parent': null, 'dirs': drives};
      }
      p = '/';
    }
    final dir = Directory(p);
    if (!await dir.exists()) throw ApiError('Klasör bulunamadı: $p', 404);
    final dirs = <Map<String, dynamic>>[];
    try {
      await for (final e in dir.list(followLinks: false).handleError((_) {})) {
        if (e is! Directory) continue;
        final n = baseName(e.path);
        if (n.startsWith(r'$') || n.startsWith('.') || n == 'System Volume Information') continue;
        dirs.add({'name': n, 'path': e.path});
      }
    } catch (_) {/* izin yok */}
    dirs.sort((a, b) => (a['name'] as String).toLowerCase().compareTo((b['name'] as String).toLowerCase()));
    final isRoot = RegExp(r'^[A-Za-z]:\\?$').hasMatch(p) || p == '/';
    var parent = isRoot ? '' : dirName(p);
    if (RegExp(r'^[A-Za-z]:$').hasMatch(parent)) parent = '$parent\\';
    return {'path': p, 'parent': parent, 'dirs': dirs};
  }

  Map<String, dynamic> _settingsJson() => {
        'serverName': cfg.serverName,
        'port': cfg.port,
        'transcodeQuality': cfg.transcodeQuality,
        'autostart': cfg.autostart,
        'tmdbKeySet': cfg.tmdbKey.isNotEmpty,
        'tmdbKeyHint': cfg.tmdbKey.length >= 4 ? '••••${cfg.tmdbKey.substring(cfg.tmdbKey.length - 4)}' : '',
        'ffmpeg': ffmpegOk,
      };

  Future<void> _patchSettings(HttpRequest req) async {
    final b = await _body(req);
    final nm = (b['serverName'] as String?)?.trim();
    if (nm != null && nm.isNotEmpty) cfg.serverName = nm.substring(0, min(nm.length, 40));
    final port = (b['port'] as num?)?.toInt();
    if (port != null) {
      if (port < 1024 || port > 65535) throw ApiError('Port 1024 ile 65535 arasında olmalı');
      cfg.port = port;
    }
    if (const {'720p', '1080p', '4K'}.contains(b['transcodeQuality'])) cfg.transcodeQuality = b['transcodeQuality'] as String;
    if (b['tmdbKey'] is String) {
      final k = (b['tmdbKey'] as String).trim();
      if (k.isNotEmpty && !await tmdb.test(k)) throw ApiError('TMDB bu anahtarı kabul etmedi');
      final wasOff = !tmdb.enabled;
      cfg.tmdbKey = k;
      tmdb.setKey(k);
      if (k.isNotEmpty && wasOff) unawaited(scanner.rematchAll());
    }
    if (b['autostart'] is bool && b['autostart'] != cfg.autostart) {
      final err = await _setAutostart(b['autostart'] as bool);
      if (err != null) throw ApiError(err);
      cfg.autostart = b['autostart'] as bool;
    }
    await cfg.saveNow();
    return _json(req, _settingsJson());
  }

  Future<String?> _setAutostart(bool on) async {
    if (!Platform.isWindows) return 'Otomatik başlatma yalnızca Windows\'ta destekleniyor.';
    final exe = Platform.resolvedExecutable;
    if (baseName(exe).toLowerCase() == 'dart.exe') {
      return 'Otomatik başlatma, derlenmiş omega_server.exe ile çalışırken açılabilir.';
    }
    const key = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
    final r = on
        ? await Process.run('reg', ['add', key, '/v', 'OmegaPlayerServer', '/t', 'REG_SZ', '/d', 'conhost.exe --headless "$exe" --background', '/f'])
        : await Process.run('reg', ['delete', key, '/v', 'OmegaPlayerServer', '/f']);
    if (on && r.exitCode != 0) return 'Windows başlangıç kaydı yazılamadı.';
    return null;
  }

  /// Flutter web uygulaması (web/app). Bilinmeyen yollar index.html'e düşer.
  Future<void> _serveApp(HttpRequest req, List<String> seg) async {
    final root = webDir == null ? null : joinPath(webDir!, 'app');
    if (root == null || !File(joinPath(root, 'index.html')).existsSync()) {
      return _html(req, _page('Omega Player', 'Web uygulaması bu sunucuya henüz kurulmamış.'));
    }
    if (req.uri.path == '/app') return _redirect(req, '/app/');
    final rel = seg.skip(1).where((s) => s.isNotEmpty).toList();
    if (rel.any((s) => s == '..' || s.contains('\\') || s.contains(':'))) throw ApiError('Bulunamadı', 404);
    var f = File(rel.isEmpty ? joinPath(root, 'index.html') : rel.fold(root, joinPath));
    if (!f.existsSync()) f = File(joinPath(root, 'index.html'));
    // Flutter dosya adlarına sürüm eklemez; güncellemeden sonra eski kod kalmasın diye kod dosyaları önbelleğe alınmaz.
    final e = extOf(f.path);
    final code = e == '.html' || e == '.js' || e == '.mjs' || e == '.json' || e == '.wasm';
    return _serveFile(req, f, mimeFor(f.path), noCache: code, maxAge: 86400);
  }

  Future<void> _redirect(HttpRequest req, String to) async {
    req.response
      ..statusCode = 302
      ..headers.set('Location', to);
    await req.response.close();
  }

  // ---------------------------------------------------------------- yardımcılar
  void _cors(HttpRequest req) {
    req.response.headers
      ..set('Access-Control-Allow-Origin', '*')
      ..set('Access-Control-Allow-Headers', 'x-omega-device, x-omega-device-name, x-omega-platform, content-type, range')
      ..set('Access-Control-Allow-Methods', 'GET, POST, HEAD, OPTIONS')
      ..set('Access-Control-Expose-Headers', 'Content-Range, Content-Length, Accept-Ranges');
  }

  Future<Map<String, dynamic>> _body(HttpRequest req) async {
    final bytes = <int>[];
    await for (final chunk in req) {
      bytes.addAll(chunk);
      if (bytes.length > 1 << 20) throw ApiError('İstek çok büyük', 413);
    }
    if (bytes.isEmpty) return {};
    try {
      final j = jsonDecode(utf8.decode(bytes));
      if (j is Map<String, dynamic>) return j;
    } catch (_) {}
    throw ApiError('Geçersiz istek gövdesi');
  }

  Future<void> _json(HttpRequest req, Object? data, [int code = 200]) async {
    final res = req.response;
    res.statusCode = code;
    res.headers
      ..contentType = ContentType.json
      ..set('Cache-Control', 'no-store');
    res.write(jsonEncode(data));
    await res.close();
  }

  Future<void> _safeJson(HttpRequest req, Object? data, int code) async {
    try {
      await _json(req, data, code);
    } catch (_) {}
  }

  Future<void> _html(HttpRequest req, String html) async {
    final res = req.response;
    res.headers.contentType = ContentType.html;
    res.write(html);
    await res.close();
  }

  Future<void> _serveFile(HttpRequest req, File f, String type, {bool noCache = false, int maxAge = 0}) async {
    final res = req.response;
    res.headers
      ..set('Content-Type', type)
      ..set('Cache-Control', noCache ? 'no-store' : 'public, max-age=$maxAge');
    res.contentLength = await f.length();
    if (req.method == 'HEAD') {
      await res.close();
      return;
    }
    await res.addStream(f.openRead());
    await res.close();
  }

  String _page(String title, String msg) => '''<!doctype html><html lang="tr"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>$title</title><body style="margin:0;min-height:100vh;display:grid;place-items:center;background:#07080d;color:#eef0f7;font-family:Segoe UI,system-ui,sans-serif;padding:24px">
<div style="max-width:460px;text-align:center"><svg viewBox="0 0 120 104" width="64" height="56" fill="none" stroke="#ffb36b" stroke-width="8" stroke-linecap="round" stroke-linejoin="round"><path d="M14 96 H40 L38.2 77.1 A38 38 0 1 1 81.8 77.1 L80 96 H106"/></svg>
<h1 style="font-weight:600;font-size:22px;margin:18px 0 8px">$title</h1><p style="color:#a3a8bb;line-height:1.5;margin:0">$msg</p></div></body></html>''';
}

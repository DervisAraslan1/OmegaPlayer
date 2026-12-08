import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'local_media.dart';
import 'pip.dart';
import 'tmdb_direct.dart';
import 'models.dart';

/// Bu cihazın kimliği: sunucu panelinde bu adla onay bekler.
class Identity {
  final String id, name, platform;
  const Identity(this.id, this.name, this.platform);

  static Future<Identity> load() async {
    final p = await SharedPreferences.getInstance();
    var id = p.getString('deviceId');
    if (id == null) {
      final r = Random.secure();
      id = List.generate(12, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      await p.setString('deviceId', id);
    }
    return Identity(id, p.getString('deviceName') ?? _defaultName(), _platform());
  }

  static String _platform() {
    if (kIsWeb) return 'web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      TargetPlatform.windows => 'windows',
      TargetPlatform.macOS => 'mac',
      _ => 'other',
    };
  }

  static String _defaultName() {
    if (kIsWeb) return 'Tarayıcı';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => Pip.tv ? 'Android TV' : 'Android cihaz',
      TargetPlatform.iOS => 'iPhone',
      TargetPlatform.windows => 'Windows bilgisayar',
      _ => 'Cihaz',
    };
  }

  static Future<String?> savedServer() async => (await SharedPreferences.getInstance()).getString('server');
  static Future<void> saveServer(String? url) async {
    final p = await SharedPreferences.getInstance();
    url == null ? await p.remove('server') : await p.setString('server', url);
  }
}

class ApprovalPending implements Exception {
  final bool blocked;
  ApprovalPending(this.blocked);
}

/// Omega sunucusuyla konuşur (server/lib/api.dart).
class ServerApi {
  final String base;
  final Identity me;

  ServerApi(String base, this.me) : base = base.endsWith('/') ? base.substring(0, base.length - 1) : base;

  /// Sunucusuz kullanım (adres boş): yalnız bu telefonun videoları.
  bool get offline => base.isEmpty;

  Map<String, String> get _headers => {
        'x-omega-device': me.id,
        'x-omega-device-name': Uri.encodeComponent(me.name),
        'x-omega-platform': me.platform,
      };

  String get _query =>
      'd=${Uri.encodeQueryComponent(me.id)}&dn=${Uri.encodeQueryComponent(me.name)}&dp=${Uri.encodeQueryComponent(me.platform)}';

  /// Görsel ve yayın adresleri; başlık gönderemeyen oynatıcılar için kimlik sorguda gider.
  String abs(String path) {
    final u = path.startsWith('http') ? path : '$base$path';
    return '$u${u.contains('?') ? '&' : '?'}$_query';
  }

  String? img(String? path) =>
      path == null ? null : (path.startsWith(localThumbPrefix) || path.startsWith('https://') ? path : abs(path));

  /// Telefon videolarına TMDB bilgisi gelince artar; ana sayfa dinler ve yeniden yükler.
  static final localMetaChanged = ValueNotifier<int>(0);
  static bool _identifying = false;

  /// Bu cihaza girilen TMDB anahtarı (bilgisayarsız ad/afiş bulma). Yalnızca bu cihazda saklanır.
  static Future<String?> tmdbKey() async {
    final k = (await SharedPreferences.getInstance()).getString('tmdbKey');
    return k == null || k.isEmpty ? null : k;
  }

  static Future<void> setTmdbKey(String? key) async {
    final p = await SharedPreferences.getInstance();
    key == null || key.isEmpty ? await p.remove('tmdbKey') : await p.setString('tmdbKey', key);
    // Daha önce bulunamayanlar yeni anahtarla yeniden denensin.
    for (final k in p.getKeys().where((k) => k.startsWith('tmdb:')).toList()) {
      if (p.getString(k) == '{}') await p.remove(k);
    }
  }

  /// Henüz sorulmamış telefon/USB videolarının adını/afişini bulur (arka planda), sonucu cihazda saklar.
  /// Bu cihazda TMDB anahtarı varsa doğrudan TMDB'ye, yoksa bağlıysa bilgisayardaki sunucuya sorar.
  Future<void> _identifyMissing() async {
    final raw = _localCache;
    if (_identifying || raw == null || raw.isEmpty) return;
    final key = await tmdbKey();
    if (key == null && offline) return;
    _identifying = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final need = <String>{for (final j in raw) if (prefs.getString('tmdb:${j['file']}') == null) '${j['file']}'}.toList();
      var got = false;
      if (key != null) {
        for (final n in need) {
          final r = await identifyDirect(key, n); // ağ hatasında istisna: döngü biter, sonra yeniden denenir
          await prefs.setString('tmdb:$n', jsonEncode(r ?? const {}));
          got = true;
        }
        need.clear();
      }
      for (var i = 0; i < need.length; i += 40) {
        final part = need.sublist(i, i + 40 > need.length ? need.length : i + 40);
        final r = await http
            .post(Uri.parse('$base/api/identify'), headers: {..._headers, 'content-type': 'application/json'}, body: jsonEncode({'files': part}))
            .timeout(const Duration(seconds: 90));
        if (r.statusCode != 200) break;
        final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
        if (j['enabled'] == false) break;
        for (final e in ((j['results'] as Map?) ?? const {}).entries) {
          await prefs.setString('tmdb:${e.key}', jsonEncode(e.value ?? const {}));
          got = true;
        }
      }
      if (got) localMetaChanged.value++;
    } catch (_) {
      // sunucuya ulaşılamadı: sonraki yüklemede yeniden denenir
    } finally {
      _identifying = false;
    }
  }

  /// Telefondaki video için oynatıcı adresi (content:// URI).
  Future<String?> localSource(MediaItem it) async => it.localAsset == null ? null : localMediaUrl(it.localAsset!);

  String stream(MediaItem it) => abs('/stream/${it.id}');
  String webStream(MediaItem it, double t) => abs('/stream/${it.id}/web?t=${t.toStringAsFixed(1)}');

  /// Tarayıcı bu formatı oynatamıyorsa sunucu dönüştürür.
  bool needsTranscode(MediaItem it) => kIsWeb && !it.webDirect && !it.isLocal;

  static Future<Map<String, dynamic>?> ping(String base) async {
    try {
      final r = await http.get(Uri.parse('$base/api/ping')).timeout(const Duration(seconds: 3));
      if (r.statusCode == 200) return jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    } catch (_) {}
    return null;
  }

  /// Sunucu kütüphanesi + bu telefonun videoları tek listede. Sunucuya ulaşılamazsa ve telefonda
  /// video varsa yalnızca onlar gösterilir (evden uzaktayken de çalışsın).
  Future<LibraryData> library({bool rescanLocal = false}) async {
    final localF = _localLibrary(rescan: rescanLocal);
    Future<LibraryData> localOnly() async {
      final (libs, items) = await localF;
      unawaited(_identifyMissing()); // bu cihazda TMDB anahtarı varsa bilgisayarsız da ad/afiş bulunur
      return LibraryData(offline ? 'Bu telefon' : 'Sunucu yok', '', libs, items, offline: true);
    }

    // Sunucu kapalıysa 20 sn beklemeden telefon videolarıyla aç (kısa yoklama).
    if (offline || await ping(base) == null) return localOnly();
    LibraryData d;
    try {
      d = await _serverLibrary();
    } on ApprovalPending {
      rethrow;
    } catch (_) {
      return localOnly();
    }
    final (libs, items) = await localF;
    d.libraries.addAll(libs);
    d.items.addAll(items);
    unawaited(_identifyMissing());
    return d;
  }

  Future<LibraryData> _serverLibrary() async {
    final r = await http.get(Uri.parse('$base/api/library'), headers: _headers).timeout(const Duration(seconds: 20));
    if (r.statusCode == 403) {
      final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
      throw ApprovalPending(j['blocked'] == true);
    }
    if (r.statusCode != 200) throw Exception('Sunucu ${r.statusCode} döndü');
    return LibraryData.fromJson(jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>);
  }

  static List<Map<String, dynamic>>? _localCache;
  static DateTime _localAt = DateTime(2000);

  /// Ayarlarda seçilen telefon klasörleri (photo_manager albüm kimlikleri). Hiç seçilmediyse telefon videosu yok.
  static const _albumsKey = 'localAlbums';
  static Future<Set<String>> localAlbums() async => ((await SharedPreferences.getInstance()).getStringList(_albumsKey) ?? const []).toSet();
  static Future<void> setLocalAlbums(Set<String> ids) async {
    await (await SharedPreferences.getInstance()).setStringList(_albumsKey, ids.toList());
    _localCache = null; // bir sonraki yüklemede yeniden tara
  }

  /// Klasör seçiciyle eklenen klasörler (USB bellek vb.): (uri, ad).
  static const _foldersKey = 'localFolders';
  static Future<List<(String, String)>> localFolders() async => [
        for (final e in (await SharedPreferences.getInstance()).getStringList(_foldersKey) ?? const <String>[])
          if (e.contains('\n')) (e.substring(0, e.indexOf('\n')), e.substring(e.indexOf('\n') + 1)),
      ];
  static Future<void> addLocalFolder(String uri, String name) async {
    final p = await SharedPreferences.getInstance();
    final l = [...?p.getStringList(_foldersKey)]..removeWhere((e) => e.startsWith('$uri\n'));
    await p.setStringList(_foldersKey, [...l, '$uri\n$name']);
    _localCache = null;
  }

  static Future<void> removeLocalFolder(String uri) async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_foldersKey, [...?p.getStringList(_foldersKey)]..removeWhere((e) => e.startsWith('$uri\n')));
    await releaseLocalFolder(uri);
    _localCache = null;
  }

  /// Telefon taraması pahalı; 2 dakika önbellekte tutulur (yenile düğmesi zorlar).
  /// Telefon/USB videoları: TMDB bilgisi ve kaldığı yer eklenmiş ham kayıtlar (MediaItem.fromJson biçimi).
  /// Telefonun TV'ye paylaşım sunucusu (share_server_io.dart) da bunu kullanır.
  static Future<List<Map<String, dynamic>>> localMaps({bool rescan = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final albums = (prefs.getStringList(_albumsKey) ?? const []).toSet();
    final folders = await localFolders();
    if (albums.isEmpty && folders.isEmpty) return const []; // izin de istenmez
    if (rescan || _localCache == null || DateTime.now().difference(_localAt).inMinutes >= 2) {
      _localCache = [
        if (albums.isNotEmpty) ...await scanLocalVideos(albums: albums),
        for (final (uri, name) in folders) ...await scanFolderVideos(uri, name),
      ];
      _localAt = DateTime.now();
    }
    final raw = _localCache!;
    final out = <Map<String, dynamic>>[];
    for (final j in raw) {
      final p = prefs.getString('lp:${j['id']}')?.split('|');
      var sec = p != null && p.length == 2 ? double.tryParse(p[0]) ?? 0 : 0.0;
      // Sunucudaki kuralın aynısı: sona yakınsa izlendi say, baştan başlasın
      // (yoksa "Oynat" videoyu sonundan açar ve anında biter).
      final dur = (j['durationSec'] as num?)?.toDouble() ?? 0;
      final tail = dur * .1 < 60 ? dur * .1 : 60.0;
      if (dur > 0 && sec >= dur - tail) sec = 0;
      out.add({
        ...j,
        ..._tmdbFields(prefs.getString('tmdb:${j['file']}')),
        'progressSec': sec,
        if (p != null && p.length == 2) 'progressAt': int.tryParse(p[1]) ?? 0,
      });
    }
    return out;
  }

  Future<(List<Library>, List<MediaItem>)> _localLibrary({bool rescan = false}) async {
    final maps = await localMaps(rescan: rescan);
    final libs = <String, Library>{};
    for (final j in maps) {
      libs.putIfAbsent('${j['libraryId']}', () => Library('${j['libraryId']}', '${j['libraryName']}', 'yerel'));
    }
    return (libs.values.toList(), [for (final j in maps) MediaItem.fromJson(j)]);
  }

  /// Telefon videosunun kaldığı yer (bu cihazda ve TV'ye paylaşımda ortak).
  static Future<void> saveLocalProgress(String id, double pos) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('lp:$id', '$pos|${DateTime.now().millisecondsSinceEpoch}');
  }

  /// Saklanan TMDB bilgisini MediaItem alanlarına çevirir (bulunamadıysa boş).
  static Map<String, dynamic> _tmdbFields(String? saved) {
    if (saved == null) return const {};
    try {
      final m = jsonDecode(saved) as Map<String, dynamic>;
      final title = '${m['title'] ?? ''}'.trim();
      if (title.isEmpty) return const {};
      final tv = m['mediaType'] == 'tv';
      return {
        'title': title,
        'year': m['year'],
        'overview': m['overview'] ?? '',
        'rating': m['rating'],
        'genres': m['genres'] ?? const [],
        'matched': true,
        if (m['poster'] != null) 'posterUrl': 'https://image.tmdb.org/t/p/w500${m['poster']}',
        if (m['backdrop'] != null) 'backdropUrl': 'https://image.tmdb.org/t/p/w1280${m['backdrop']}',
        if (tv) ...{
          'show': title,
          'season': m['season'],
          'episode': m['episode'],
          'episodeTitle': m['episodeTitle'],
          'subtitle': ['S${m['season']} · B${m['episode']}', if (m['episodeTitle'] != null) '${m['episodeTitle']}'].join(' · '),
        },
      };
    } catch (_) {
      return const {};
    }
  }

  Future<void> progress(String id, double pos, {String mode = 'direct'}) async {
    if (id.startsWith(localIdPrefix)) return saveLocalProgress(id, pos);
    try {
      await http
          .post(Uri.parse('$base/api/items/$id/progress'),
              headers: {..._headers, 'content-type': 'application/json'}, body: jsonEncode({'positionSec': pos, 'mode': mode}))
          .timeout(const Duration(seconds: 5));
    } catch (_) {}
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'util.dart';

class TmdbError implements Exception {
  final int code;
  TmdbError(this.code);
  @override
  String toString() => 'TMDB $code';
}

/// TMDB istemcisi: arama, ayrıntı, bölüm adları ve afiş önbelleği.
class Tmdb {
  String key;
  final Directory imgDir;
  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..userAgent = 'OmegaPlayer/$appVersion';
  final Map<String, Map<String, dynamic>?> _showCache = {};
  final Map<String, Map<int, Map<String, dynamic>>> _seasonCache = {};

  Tmdb(this.key, this.imgDir);

  bool get enabled => key.isNotEmpty;

  void setKey(String k) {
    key = k;
    _showCache.clear();
    _seasonCache.clear();
  }

  Future<dynamic> _get(String path, [Map<String, String> q = const {}, String? withKey]) async {
    final uri = Uri.https('api.themoviedb.org', '/3$path', {...q, 'api_key': withKey ?? key});
    // Bağlantı sık sıfırlanıyor (WinError 10054); ağ hatalarında 4 kez dene, HTTP hatasında deneme.
    for (var attempt = 1;; attempt++) {
      try {
        final req = await _http.getUrl(uri).timeout(const Duration(seconds: 15));
        final res = await req.close().timeout(const Duration(seconds: 15));
        final body = await res.transform(utf8.decoder).join();
        if (res.statusCode != 200) throw TmdbError(res.statusCode);
        return jsonDecode(body);
      } on TmdbError {
        rethrow;
      } catch (_) {
        if (attempt >= 4) rethrow;
        await Future.delayed(Duration(milliseconds: 600 * attempt));
      }
    }
  }

  Future<bool> test(String k) async {
    if (k.isEmpty) return false;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await _get('/configuration', const {}, k);
        return true;
      } on TmdbError catch (e) {
        log('TMDB anahtarı reddetti: $e');
        return false;
      } catch (e) {
        log('TMDB\'ye bağlanılamadı (deneme ${attempt + 1}): $e');
      }
    }
    return false;
  }

  Future<List<Map<String, dynamic>>> search(String query, String type, {int? year}) async {
    final q = {'query': query, 'language': 'tr-TR', 'include_adult': 'false'};
    if (year != null) q[type == 'tv' ? 'first_air_date_year' : 'year'] = '$year';
    final j = await _get('/search/$type', q);
    return ((j['results'] as List?) ?? []).cast<Map<String, dynamic>>();
  }

  static String norm(String s) {
    const m = {'ı': 'i', 'İ': 'i', 'ş': 's', 'Ş': 's', 'ğ': 'g', 'Ğ': 'g', 'ü': 'u', 'Ü': 'u', 'ö': 'o', 'Ö': 'o', 'ç': 'c', 'Ç': 'c', 'â': 'a', 'é': 'e', 'è': 'e', '&': 'and'};
    final b = StringBuffer();
    for (final ch in s.split('')) {
      b.write(m[ch] ?? ch);
    }
    return b.toString().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  }

  /// İki başlığın benzerliği (0–1), harf ikilileri üzerinden Dice katsayısı.
  static double sim(String a, String b) {
    a = norm(a).replaceAll(' ', '');
    b = norm(b).replaceAll(' ', '');
    if (a.isEmpty || b.isEmpty) return 0;
    if (a == b) return 1;
    if (a.length < 2 || b.length < 2) return 0;
    final ga = <String, int>{};
    for (var i = 0; i < a.length - 1; i++) {
      final g = a.substring(i, i + 2);
      ga[g] = (ga[g] ?? 0) + 1;
    }
    var inter = 0;
    for (var i = 0; i < b.length - 1; i++) {
      final g = b.substring(i, i + 2);
      final c = ga[g] ?? 0;
      if (c > 0) {
        inter++;
        ga[g] = c - 1;
      }
    }
    return 2 * inter / ((a.length - 1) + (b.length - 1));
  }

  static int? yearOf(Map<String, dynamic> r) {
    final d = '${r['release_date'] ?? r['first_air_date'] ?? ''}';
    return d.length >= 4 ? int.tryParse(d.substring(0, 4)) : null;
  }

  /// En iyi sonucu seçer; yeterince benzemiyorsa null (yanlış afiş göstermektense kare kapak).
  Future<Map<String, dynamic>?> bestMatch(String title, int? year, String type) async {
    if (title.trim().length < 2) return null;
    var res = await search(title, type, year: year);
    if (res.isEmpty && year != null) {
      // Yılla hiçbir şey çıkmadıysa yıl büyük ihtimalle yanlış (ör. dosya sonundaki site numarası).
      year = null;
      res = await search(title, type);
    }
    Map<String, dynamic>? best;
    var bs = 0.0;
    final seen = <Object?>{};
    void rank(Iterable<Map<String, dynamic>> list) {
      for (final r in list) {
        if (!seen.add(r['id'])) continue;
        final t = '${r['title'] ?? r['name'] ?? ''}', o = '${r['original_title'] ?? r['original_name'] ?? ''}';
        var sc = max(sim(title, t), sim(title, o));
        final ry = yearOf(r);
        if (year != null && ry != null) {
          if (ry == year) {
            sc += .2;
          } else if ((ry - year).abs() > 1) {
            sc -= .15;
          }
        }
        if (sc > bs) {
          bs = sc;
          best = r;
        }
      }
    }

    rank(res.take(6));
    // Harfleri düşmüş adlar ("Yzklerin Efendisi ki Kule") tam aramada bulunmaz: daha kısa sorgularla
    // aday topla, en benzeyeni seç.
    if (bs < .8) {
      for (final q in _fallbackQueries(title)) {
        try {
          rank((await search(q, type)).take(20));
        } catch (_) {}
        if (bs >= .8) break;
      }
    }
    return bs >= .62 ? best : null;
  }

  /// Baştan kısalan kelime grupları, sonra tek tek uzun kelimeler (en çok 6 sorgu).
  static List<String> _fallbackQueries(String title) {
    final w = norm(title).split(' ').where((s) => s.isNotEmpty).toList();
    final out = <String>[];
    for (var n = w.length - 1; n >= 1; n--) {
      final q = w.take(n).join(' ');
      if (q.length >= 4) out.add(q);
    }
    final longWords = w.where((s) => s.length >= 5 && int.tryParse(s) == null).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final s in longWords) {
      if (!out.contains(s)) out.add(s);
    }
    return out.take(6).toList();
  }

  Future<Map<String, dynamic>> details(int id, String type) async {
    final j = await _get('/$type/$id', {'language': 'tr-TR'}) as Map<String, dynamic>;
    if ('${j['overview'] ?? ''}'.trim().isEmpty) {
      try {
        final en = await _get('/$type/$id', {'language': 'en-US'});
        j['overview'] = en['overview'];
      } catch (_) {}
    }
    return j;
  }

  /// Dizi bilgisi; aynı dizinin bölümleri için tekrar aramamak üzere önbellekli.
  Future<Map<String, dynamic>?> showFor(String name, int? year) async {
    final k = '${norm(name)}|$year';
    if (_showCache.containsKey(k)) return _showCache[k];
    final m = await bestMatch(name, year, 'tv');
    Map<String, dynamic>? d;
    if (m != null) d = await details((m['id'] as num).toInt(), 'tv');
    _showCache[k] = d;
    return d;
  }

  Future<Map<String, dynamic>?> episode(int tvId, int season, int ep) async {
    final k = '$tvId|$season';
    var s = _seasonCache[k];
    if (s == null) {
      s = {};
      try {
        final j = await _get('/tv/$tvId/season/$season', {'language': 'tr-TR'});
        for (final e in (j['episodes'] as List? ?? [])) {
          s[(e['episode_number'] as num).toInt()] = e as Map<String, dynamic>;
        }
      } catch (_) {}
      _seasonCache[k] = s;
    }
    return s[ep];
  }

  /// Afiş/arka planı indirip img klasöründe saklar; dosya adını döndürür.
  Future<String?> cacheImage(String? tmdbPath, String size, String name) async {
    if (tmdbPath == null || tmdbPath.isEmpty) return null;
    final f = File(joinPath(imgDir.path, name));
    if (f.existsSync() && f.lengthSync() > 0) return name;
    try {
      final req = await _http.getUrl(Uri.parse('https://image.tmdb.org/t/p/$size$tmdbPath'));
      final res = await req.close().timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) {
        await res.drain<void>();
        return null;
      }
      await res.pipe(f.openWrite());
      return name;
    } catch (_) {
      try {
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
      return null;
    }
  }

  static String? imageUrl(String? p, [String size = 'w185']) => p == null ? null : 'https://image.tmdb.org/t/p/$size$p';
}

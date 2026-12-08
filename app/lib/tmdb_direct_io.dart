import 'dart:io';

import 'package:omega_server/parse.dart';
import 'package:omega_server/tmdb.dart';

Tmdb? _client;

Tmdb _tmdb(String key) {
  final c = _client;
  if (c != null && c.key == key) return c;
  return _client = Tmdb(key, Directory.systemTemp);
}

/// Anahtar geçerli mi (TMDB /configuration).
Future<bool> testTmdbKey(String key) => _tmdb(key).test(key);

/// Dosya adından film/dizi bilgisi; sunucudaki /api/identify ile aynı biçim.
/// Bulunamazsa null; ağ hatasında istisna (çağıran sonra yeniden dener).
Future<Map<String, dynamic>?> identifyDirect(String key, String file) async {
  final t = _tmdb(key);
  final p = parseName(file);
  if (p.season != null && p.episode != null) {
    final d = await t.showFor(p.show ?? p.title, p.year);
    if (d == null) return null;
    final e = await t.episode((d['id'] as num).toInt(), p.season!, p.episode!);
    return _meta(d, 'tv')..addAll({'season': p.season, 'episode': p.episode, 'episodeTitle': e?['name']});
  }
  final m = await t.bestMatch(p.title, p.year, 'movie');
  if (m == null) return null;
  return _meta(await t.details((m['id'] as num).toInt(), 'movie'), 'movie');
}

Map<String, dynamic> _meta(Map<String, dynamic> d, String type) {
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

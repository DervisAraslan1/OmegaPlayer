import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'util.dart';

/// Kütüphanedeki tek bir video dosyası.
class Item {
  String id, libraryId, path, file;
  int sizeBytes, mtime, addedAt;
  String kind = 'film'; // film | dizi | ambiyans
  bool probed = false, probeFailed = false;
  double durationSec = 0;
  int width = 0, height = 0;
  String vcodec = '', acodec = '';

  // dosya adından
  String parsedTitle = '';
  int? year;
  String? show;
  int? season, episode;

  // TMDB
  bool matched = false, matchTried = false, keepFrame = false;
  int? tmdbId;
  String? mediaType, tmdbTitle, overview, episodeTitle, episodeOverview;
  double? rating;
  List<String> genres = [];
  String? posterFile, backdropFile;

  // kare kapak
  bool hasThumb = false;
  double thumbAt = 0;

  String? manualTitle;
  double progressSec = 0;
  int progressAt = 0;

  Item({required this.id, required this.libraryId, required this.path, required this.file, required this.sizeBytes, required this.mtime, required this.addedAt});

  /// Kütüphanede görünen ad: elle yazılan > TMDB > dosya adından.
  String get title => manualTitle ?? tmdbTitle ?? (kind == 'dizi' ? (show ?? parsedTitle) : parsedTitle);

  String get subtitle {
    if (kind == 'dizi' && season != null && episode != null) {
      return '$season. sezon · $episode. bölüm${episodeTitle != null && episodeTitle!.isNotEmpty ? ' · $episodeTitle' : ''}';
    }
    if (kind == 'ambiyans') return 'Ambiyans';
    if (!matched) return file;
    return '${year ?? ''} · Film'.trim();
  }

  /// Uygulamanın gördüğü tür: eşleşmeyen film "klip" olarak gösterilir (dosya adı + kare kapak).
  String get clientKind => kind == 'film' && !matched ? 'klip' : kind;

  /// Tarayıcı dönüştürmeden oynatabilir mi?
  bool get webDirect {
    final e = extOf(path);
    if ((e == '.mp4' || e == '.m4v') && vcodec == 'h264' && (acodec.isEmpty || acodec == 'aac' || acodec == 'mp3')) return true;
    if (e == '.webm' && (vcodec == 'vp9' || vcodec == 'vp8' || vcodec == 'av1')) return true;
    return false;
  }

  String? get posterUrl => posterFile == null ? null : '/img/$id/poster?v=${posterFile!.hashCode.toRadixString(36)}';
  String? get backdropUrl => backdropFile == null ? null : '/img/$id/backdrop?v=${backdropFile!.hashCode.toRadixString(36)}';
  String? get thumbUrl => hasThumb ? '/img/$id/thumb?v=${thumbAt.round()}' : null;

  Map<String, dynamic> clientJson(String libraryName) => {
        'id': id,
        'libraryId': libraryId,
        'libraryName': libraryName,
        'title': title,
        'subtitle': subtitle,
        'file': file,
        'kind': clientKind,
        'year': year,
        'show': show,
        'season': season,
        'episode': episode,
        'episodeTitle': episodeTitle,
        'durationSec': durationSec,
        'width': width,
        'height': height,
        'vcodec': vcodec,
        'acodec': acodec,
        'container': extOf(path).replaceFirst('.', ''),
        'sizeBytes': sizeBytes,
        'webDirect': webDirect,
        'matched': matched,
        'overview': (kind == 'dizi' ? (episodeOverview ?? overview) : overview) ?? '',
        'rating': rating,
        'genres': genres,
        'posterUrl': posterUrl,
        'backdropUrl': backdropUrl,
        'thumbUrl': thumbUrl,
        'thumbAt': thumbAt,
        'progressSec': progressSec,
        'progressAt': progressAt,
        'addedAt': addedAt,
      };

  Map<String, dynamic> toJson() => {
        'id': id, 'libraryId': libraryId, 'path': path, 'file': file, 'sizeBytes': sizeBytes, 'mtime': mtime, 'addedAt': addedAt,
        'kind': kind, 'probed': probed, 'probeFailed': probeFailed, 'durationSec': durationSec, 'width': width, 'height': height,
        'vcodec': vcodec, 'acodec': acodec, 'parsedTitle': parsedTitle, 'year': year, 'show': show, 'season': season, 'episode': episode,
        'matched': matched, 'matchTried': matchTried, 'keepFrame': keepFrame, 'tmdbId': tmdbId, 'mediaType': mediaType,
        'tmdbTitle': tmdbTitle, 'overview': overview, 'episodeTitle': episodeTitle, 'episodeOverview': episodeOverview,
        'rating': rating, 'genres': genres, 'posterFile': posterFile, 'backdropFile': backdropFile, 'hasThumb': hasThumb,
        'thumbAt': thumbAt, 'manualTitle': manualTitle, 'progressSec': progressSec, 'progressAt': progressAt,
      };

  factory Item.fromJson(Map<String, dynamic> j) {
    double d(String k) => (j[k] as num?)?.toDouble() ?? 0;
    int? i(String k) => (j[k] as num?)?.toInt();
    String? s(String k) => j[k] as String?;
    return Item(id: s('id')!, libraryId: s('libraryId')!, path: s('path')!, file: s('file')!, sizeBytes: i('sizeBytes') ?? 0, mtime: i('mtime') ?? 0, addedAt: i('addedAt') ?? 0)
      ..kind = s('kind') ?? 'film'
      ..probed = j['probed'] == true
      ..probeFailed = j['probeFailed'] == true
      ..durationSec = d('durationSec')
      ..width = i('width') ?? 0
      ..height = i('height') ?? 0
      ..vcodec = s('vcodec') ?? ''
      ..acodec = s('acodec') ?? ''
      ..parsedTitle = s('parsedTitle') ?? ''
      ..year = i('year')
      ..show = s('show')
      ..season = i('season')
      ..episode = i('episode')
      ..matched = j['matched'] == true
      ..matchTried = j['matchTried'] == true
      ..keepFrame = j['keepFrame'] == true
      ..tmdbId = i('tmdbId')
      ..mediaType = s('mediaType')
      ..tmdbTitle = s('tmdbTitle')
      ..overview = s('overview')
      ..episodeTitle = s('episodeTitle')
      ..episodeOverview = s('episodeOverview')
      ..rating = (j['rating'] as num?)?.toDouble()
      ..genres = [for (final g in (j['genres'] as List? ?? [])) '$g']
      ..posterFile = s('posterFile')
      ..backdropFile = s('backdropFile')
      ..hasThumb = j['hasThumb'] == true
      ..thumbAt = d('thumbAt')
      ..manualTitle = s('manualTitle')
      ..progressSec = d('progressSec')
      ..progressAt = i('progressAt') ?? 0;
  }
}

/// library.json: taranmış tüm öğeler.
class Store {
  final File file;
  final Map<String, Item> items = {};
  Timer? _t;

  Store(this.file);

  static Store load(Directory dataDir) {
    final s = Store(File(joinPath(dataDir.path, 'library.json')));
    if (s.file.existsSync()) {
      try {
        final j = jsonDecode(s.file.readAsStringSync()) as Map<String, dynamic>;
        for (final e in (j['items'] as List? ?? [])) {
          final it = Item.fromJson(e as Map<String, dynamic>);
          s.items[it.id] = it;
        }
        log('Kütüphane yüklendi: ${s.items.length} öğe');
      } catch (e) {
        log('library.json okunamadı, kütüphane yeniden taranacak: $e');
      }
    }
    return s;
  }

  Iterable<Item> ofLibrary(String libId) => items.values.where((i) => i.libraryId == libId);

  void changed() {
    _t?.cancel();
    _t = Timer(const Duration(seconds: 2), saveNow);
  }

  Future<void> saveNow() async {
    _t?.cancel();
    try {
      await writeAtomic(file, jsonEncode({'version': 1, 'items': [for (final i in items.values) i.toJson()]}));
    } catch (e) {
      log('library.json yazılamadı: $e');
    }
  }
}

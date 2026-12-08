/// Sunucunun /api/library yanıtındaki tek bir video (server/lib/store.dart → clientJson ile aynı alanlar).
class MediaItem {
  final String id, libraryId, libraryName, title, subtitle, file, kind, overview, container, vcodec, acodec;
  final int? year, season, episode;
  final String? show, episodeTitle, posterUrl, backdropUrl, thumbUrl;

  /// Telefondaki video ise MediaStore kimliği; sunucu öğelerinde null.
  final String? localAsset;
  final double durationSec, thumbAt;
  final double? rating;
  final int width, height, sizeBytes, addedAt;
  final bool webDirect, matched;
  final List<String> genres;
  double progressSec;
  int progressAt;

  MediaItem.fromJson(Map<String, dynamic> j)
      : id = '${j['id']}',
        libraryId = '${j['libraryId'] ?? ''}',
        libraryName = '${j['libraryName'] ?? ''}',
        title = '${j['title'] ?? ''}',
        subtitle = '${j['subtitle'] ?? ''}',
        file = '${j['file'] ?? ''}',
        kind = '${j['kind'] ?? 'film'}',
        overview = '${j['overview'] ?? ''}',
        container = '${j['container'] ?? ''}',
        vcodec = '${j['vcodec'] ?? ''}',
        acodec = '${j['acodec'] ?? ''}',
        year = (j['year'] as num?)?.toInt(),
        season = (j['season'] as num?)?.toInt(),
        episode = (j['episode'] as num?)?.toInt(),
        show = j['show'] as String?,
        episodeTitle = j['episodeTitle'] as String?,
        posterUrl = j['posterUrl'] as String?,
        backdropUrl = j['backdropUrl'] as String?,
        thumbUrl = j['thumbUrl'] as String?,
        localAsset = j['localAsset'] as String?,
        durationSec = (j['durationSec'] as num?)?.toDouble() ?? 0,
        thumbAt = (j['thumbAt'] as num?)?.toDouble() ?? 0,
        rating = (j['rating'] as num?)?.toDouble(),
        width = (j['width'] as num?)?.toInt() ?? 0,
        height = (j['height'] as num?)?.toInt() ?? 0,
        sizeBytes = (j['sizeBytes'] as num?)?.toInt() ?? 0,
        addedAt = (j['addedAt'] as num?)?.toInt() ?? 0,
        webDirect = j['webDirect'] == true,
        matched = j['matched'] == true,
        genres = [for (final g in (j['genres'] as List? ?? [])) '$g'],
        progressSec = (j['progressSec'] as num?)?.toDouble() ?? 0,
        progressAt = (j['progressAt'] as num?)?.toInt() ?? 0;

  double get progress => durationSec > 0 ? (progressSec / durationSec).clamp(0.0, 1.0) : 0;
  double get remaining => (durationSec - progressSec).clamp(0, double.infinity).toDouble();

  /// Kaldığı yerden devam edilecek kadar izlenmiş ama bitmemiş (kısa videolarda süreye orantılı).
  bool get resumable => progressSec > (durationSec * .05).clamp(1, 5) && remaining > (durationSec * .1).clamp(1, 30);
  bool get isLocal => localAsset != null;
  bool get isShow => kind == 'dizi';
  bool get isClip => kind == 'klip';
  bool get isAmbient => kind == 'ambiyans';

  String get quality {
    if (height >= 1800) return '4K';
    if (height >= 1000) return '1080p';
    if (height >= 700) return '720p';
    return height > 0 ? '${height}p' : '';
  }

  String get codecLabel => vcodec == 'hevc' ? 'HEVC' : vcodec == 'h264' ? 'H.264' : vcodec.toUpperCase();

  String get episodeCode => season != null && episode != null ? 'S$season · B$episode' : '';
}

class Library {
  final String id, name, kind;
  Library(this.id, this.name, this.kind);
  Library.fromJson(Map<String, dynamic> j)
      : id = '${j['id']}',
        name = '${j['name']}',
        kind = '${j['kind']}';
}

class LibraryData {
  final String serverName, serverId;
  final List<Library> libraries;
  final List<MediaItem> items;

  /// Sunucu verisi yok (sunucusuz kullanım ya da sunucuya ulaşılamadı): yalnız telefon videoları.
  final bool offline;
  LibraryData(this.serverName, this.serverId, this.libraries, this.items, {this.offline = false});
  LibraryData.fromJson(Map<String, dynamic> j)
      : offline = false,
        serverName = '${(j['server'] as Map?)?['name'] ?? 'Omega'}',
        serverId = '${(j['server'] as Map?)?['id'] ?? ''}',
        libraries = [for (final l in (j['libraries'] as List? ?? [])) Library.fromJson(l as Map<String, dynamic>)],
        items = [for (final i in (j['items'] as List? ?? [])) MediaItem.fromJson(i as Map<String, dynamic>)];
}

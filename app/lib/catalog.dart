import 'models.dart';
import 'theme.dart';

/// Ekranda tek kart: bir film/video ya da bölümleriyle birlikte bir dizi.
class Entry {
  final String key, title, meta;
  final String? poster, wide, backdrop, fileTag;
  final MediaItem? item;
  final List<MediaItem> episodes;
  final double progress;
  final bool showTitleOnPoster;

  Entry({
    required this.key,
    required this.title,
    required this.meta,
    this.poster,
    this.wide,
    this.backdrop,
    this.fileTag,
    this.item,
    this.episodes = const [],
    this.progress = 0,
    this.showTitleOnPoster = false,
  });

  bool get isShow => episodes.isNotEmpty;
  MediaItem get primary => item ?? nextEpisode;

  /// Dizide kaldığı yerden devam edilecek bölüm: yarım kalan, yoksa son izlenenin sonraki bölümü, yoksa ilk bölüm.
  MediaItem get nextEpisode {
    final started = episodes.where((e) => e.progressSec > 0).toList()..sort((a, b) => b.progressAt.compareTo(a.progressAt));
    if (started.isNotEmpty) return started.first;
    return episodes.first;
  }

  String get overview => (item?.overview.isNotEmpty ?? false) ? item!.overview : (episodes.isNotEmpty ? episodes.first.overview : '');
}

class Shelf {
  final String id, title, subtitle;
  final bool wide;
  final List<Entry> entries;
  Shelf(this.id, this.title, this.subtitle, this.wide, this.entries);
}

class Catalog {
  final List<Entry> hero;
  final List<Shelf> shelves;
  final List<MediaItem> all;
  Catalog(this.hero, this.shelves, this.all);

  static Catalog build(LibraryData d) {
    Entry movie(MediaItem i) => Entry(
          key: i.id,
          title: i.title,
          meta: [if (i.year != null) '${i.year}', i.isAmbient ? 'Döngü · ${fmtDur(i.durationSec)}' : fmtDur(i.durationSec), if (i.quality.isNotEmpty) i.quality].join(' · '),
          poster: i.posterUrl ?? i.thumbUrl,
          wide: i.backdropUrl ?? i.thumbUrl,
          backdrop: i.backdropUrl ?? i.thumbUrl,
          fileTag: i.isClip ? i.file : null,
          item: i,
          showTitleOnPoster: i.posterUrl == null,
        );

    // Diziler: aynı kütüphanedeki aynı ad bir kart olur.
    final shows = <String, List<MediaItem>>{};
    for (final i in d.items.where((i) => i.isShow)) {
      shows.putIfAbsent('${i.libraryId}|${(i.show ?? i.title).toLowerCase()}', () => []).add(i);
    }
    Entry show(String key, List<MediaItem> eps) {
      eps.sort((a, b) => ((a.season ?? 0) * 1000 + (a.episode ?? 0)).compareTo((b.season ?? 0) * 1000 + (b.episode ?? 0)));
      final f = eps.firstWhere((e) => e.posterUrl != null, orElse: () => eps.first);
      final seasons = eps.map((e) => e.season ?? 0).toSet().length;
      return Entry(
        key: 'show:$key',
        title: f.title,
        meta: [if (f.year != null) '${f.year}', seasons > 1 ? '$seasons sezon' : '${eps.length} bölüm'].join(' · '),
        poster: f.posterUrl ?? f.thumbUrl,
        wide: f.backdropUrl ?? f.thumbUrl,
        backdrop: f.backdropUrl ?? f.thumbUrl,
        episodes: eps,
        showTitleOnPoster: f.posterUrl == null,
      );
    }

    final showEntries = {for (final e in shows.entries) e.key: show(e.key, e.value)};

    final shelves = <Shelf>[];

    // İzlemeye devam et
    final started = d.items.where((i) => i.resumable && !i.isAmbient).toList()..sort((a, b) => b.progressAt.compareTo(a.progressAt));
    if (started.isNotEmpty) {
      shelves.add(Shelf('cont', 'İzlemeye devam et', 'Kaldığın saniyeden', true, [
        for (final i in started)
          Entry(
            key: 'c:${i.id}',
            title: i.title,
            meta: '${i.isShow ? '${i.episodeCode} · ' : ''}${fmtDur(i.remaining)} kaldı',
            poster: i.posterUrl ?? i.thumbUrl,
            wide: i.thumbUrl ?? i.backdropUrl,
            backdrop: i.backdropUrl ?? i.thumbUrl,
            item: i,
            progress: i.progress,
          )
      ]));
    }

    for (final lib in d.libraries) {
      final items = d.items.where((i) => i.libraryId == lib.id).toList();
      if (items.isEmpty) continue;
      if (lib.kind == 'yerel') {
        items.sort((a, b) => b.addedAt.compareTo(a.addedAt));
        shelves.add(Shelf('l:${lib.id}', lib.name, 'Bu telefon · ${items.length} video', true, [for (final i in items) movie(i)]));
        continue;
      }
      if (lib.kind == 'ambiyans') {
        shelves.add(Shelf('l:${lib.id}', lib.name, 'Kesintisiz döngü', true, [for (final i in items) movie(i)]));
        continue;
      }
      final entries = <Entry>[
        for (final e in showEntries.entries)
          if (e.key.startsWith('${lib.id}|')) e.value,
        for (final i in items.where((i) => i.kind == 'film')) movie(i),
      ];
      if (entries.isNotEmpty) {
        shelves.add(Shelf('l:${lib.id}', lib.name, lib.kind == 'dizi' ? '${entries.length} dizi' : '${entries.length} başlık', false, entries));
      }
    }

    final clips = d.items.where((i) => i.isClip).toList();
    if (clips.isNotEmpty) {
      shelves.add(Shelf('clips', 'Videolar', 'Eşleşme bulunamadı · kapak videodan seçildi', true, [for (final i in clips) movie(i)]));
    }

    final hero = <Entry>[
      ...showEntries.values.where((e) => e.episodes.any((x) => x.backdropUrl != null)),
      ...d.items.where((i) => i.kind == 'film' && i.backdropUrl != null).map(movie),
    ]..sort((a, b) => b.primary.addedAt.compareTo(a.primary.addedAt));
    if (hero.isEmpty) hero.addAll(d.items.where((i) => i.thumbUrl != null).take(5).map(movie));

    return Catalog(hero.take(6).toList(), shelves, d.items);
  }
}

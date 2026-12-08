import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'config.dart';
import 'media.dart';
import 'parse.dart';
import 'repair.dart';
import 'store.dart';
import 'tmdb.dart';
import 'util.dart';

class ScanState {
  bool active = false;
  int done = 0, total = 0;
  String current = '';
  Map<String, dynamic> toJson() => {'active': active, 'done': done, 'total': total, 'current': current};
}

class _Job {
  final Item item;
  final LibraryCfg lib;
  _Job(this.item, this.lib);
}

/// Klasörleri tarar, değişiklikleri izler, her yeni dosyayı işler (ffprobe → ad ayrıştırma → kare → TMDB).
class Scanner {
  final Config cfg;
  final Store store;
  final Tmdb tmdb;
  final Directory thumbDir;
  final ScanState state = ScanState();
  final List<_Job> _queue = [];
  final Set<String> _listing = {};
  final Map<String, StreamSubscription<FileSystemEvent>> _watch = {};
  final Map<String, Timer> _deb = {};
  String? _currentLib;
  bool _running = false;
  Timer? _periodic;

  /// Bozuk zaman dizinli MP4'leri onarır (bin/omega_server.dart bağlar).
  Repairer? repairer;

  Scanner(this.cfg, this.store, this.tmdb, this.thumbDir);

  bool isScanning(String libId) => _listing.contains(libId) || _currentLib == libId || _queue.any((j) => j.lib.id == libId);

  void startAll() {
    for (final l in cfg.libraries.where((l) => l.enabled)) {
      scanLibrary(l);
      watch(l);
    }
    // İzleyicinin kaçırdığı değişiklikler (ör. ağ sürücüleri) için yarım saatte bir hızlı kontrol.
    _periodic = Timer.periodic(const Duration(minutes: 30), (_) {
      for (final l in cfg.libraries.where((l) => l.enabled)) {
        scanLibrary(l);
      }
    });
  }

  void dispose() {
    _periodic?.cancel();
    for (final id in _watch.keys.toList()) {
      unwatch(id);
    }
  }

  Future<void> scanLibrary(LibraryCfg lib, {bool force = false}) async {
    if (_listing.contains(lib.id)) return;
    final dir = Directory(lib.path);
    if (!dir.existsSync()) {
      log('Klasör bulunamadı: ${lib.path}');
      return;
    }
    _listing.add(lib.id);
    final found = <String>{};
    var added = 0;
    try {
      await for (final e in dir.list(recursive: true, followLinks: false).handleError((_) {})) {
        if (e is! File) continue;
        if (!videoExts.contains(extOf(e.path))) continue;
        final name = baseName(e.path);
        if (name.startsWith('.') || name.startsWith('~')) continue;
        FileStat st;
        try {
          st = await e.stat();
        } catch (_) {
          continue;
        }
        final id = stableId(e.path);
        found.add(id);
        final ex = store.items[id];
        final mt = st.modified.millisecondsSinceEpoch;
        if (!force && ex != null && ex.libraryId == lib.id && ex.sizeBytes == st.size && ex.mtime == mt && ex.probed) continue;
        final it = ex ?? Item(id: id, libraryId: lib.id, path: e.path, file: name, sizeBytes: st.size, mtime: mt, addedAt: nowMs());
        it
          ..libraryId = lib.id
          ..path = e.path
          ..file = name
          ..sizeBytes = st.size
          ..mtime = mt;
        if (force) {
          it
            ..probed = false
            ..matched = false
            ..matchTried = false;
        }
        if (ex == null) added++;
        store.items[id] = it;
        _enqueue(it, lib);
      }
    } catch (e) {
      log('Tarama hatası (${lib.path}): $e');
    }
    final gone = store.ofLibrary(lib.id).where((i) => !found.contains(i.id)).map((i) => i.id).toList();
    for (final id in gone) {
      _removeItem(id);
    }
    if (added > 0) log('${lib.name}: $added yeni dosya bulundu');
    if (gone.isNotEmpty) log('${lib.name}: ${gone.length} dosya kütüphaneden kaldırıldı');
    _listing.remove(lib.id);
    lib.lastScan = nowMs();
    cfg.save();
    store.changed();
  }

  void _enqueue(Item it, LibraryCfg lib) {
    if (_queue.any((j) => j.item.id == it.id)) return;
    _queue.add(_Job(it, lib));
    state.total++;
    state.active = true;
    _run();
  }

  Future<void> _run() async {
    if (_running) return;
    _running = true;
    while (_queue.isNotEmpty) {
      final job = _queue.removeAt(0);
      state.current = job.item.path;
      _currentLib = job.lib.id;
      try {
        await _process(job);
      } catch (e) {
        log('İşlenemedi: ${job.item.file}: $e');
      }
      state.done++;
    }
    _currentLib = null;
    _running = false;
    state
      ..active = false
      ..done = 0
      ..total = 0
      ..current = '';
    store.changed();
  }

  Future<void> _process(_Job job) async {
    final it = job.item, lib = job.lib;
    if (!store.items.containsKey(it.id)) return;
    final info = await probe(it.path);
    if (info == null) {
      it
        ..probeFailed = true
        ..probed = false;
      log('Okunamadı (kopyalanıyor olabilir): ${it.file}');
      return;
    }
    it
      ..durationSec = info.duration
      ..width = info.width
      ..height = info.height
      ..vcodec = info.vcodec
      ..acodec = info.acodec
      ..probed = true
      ..probeFailed = false;
    repairer?.check(it);
    final p = parseName(it.path);
    it
      ..parsedTitle = p.title
      ..year = p.year
      ..show = p.show
      ..season = p.season
      ..episode = p.episode;
    it.kind = switch (lib.kind) {
      'film' => 'film',
      'dizi' => 'dizi',
      'ambiyans' => 'ambiyans',
      _ => p.episode != null ? 'dizi' : 'film',
    };
    if (it.kind == 'dizi') it.show ??= p.title;

    final d = it.durationSec;
    final double at = d <= 2 ? 0.0 : (d * (it.kind == 'ambiyans' ? .1 : .22)).clamp(1.0, max(1.0, d - 1)).toDouble();
    it.hasThumb = await grabFrame(it.path, at, joinPath(thumbDir.path, '${it.id}.jpg'));
    it.thumbAt = at;

    await matchItem(it);
    store.changed();
  }

  Future<void> matchItem(Item it, {bool force = false}) async {
    if (!tmdb.enabled || it.kind == 'ambiyans' || it.keepFrame || it.manualTitle != null) return;
    if (it.matched && !force) return;
    try {
      if (it.kind == 'dizi') {
        final show = await tmdb.showFor(it.show ?? it.parsedTitle, it.year);
        it.matchTried = true;
        if (show == null) return;
        await applyDetails(it, show, 'tv');
        await _episode(it);
      } else {
        final m = await tmdb.bestMatch(it.parsedTitle, it.year, 'movie');
        it.matchTried = true;
        if (m == null) return;
        await applyDetails(it, await tmdb.details((m['id'] as num).toInt(), 'movie'), 'movie');
      }
    } on TmdbError catch (e) {
      log('TMDB yanıt vermedi (${e.code}): ${it.file}');
    } catch (e) {
      log('TMDB\'ye ulaşılamadı: $e');
    }
  }

  Future<void> _episode(Item it) async {
    if (it.tmdbId == null || it.season == null || it.episode == null) return;
    final e = await tmdb.episode(it.tmdbId!, it.season!, it.episode!);
    if (e == null) return;
    final name = '${e['name'] ?? ''}'.trim();
    if (name.isNotEmpty) it.episodeTitle = name;
    final ov = '${e['overview'] ?? ''}'.trim();
    if (ov.isNotEmpty) it.episodeOverview = ov;
  }

  Future<void> applyDetails(Item it, Map<String, dynamic> d, String type) async {
    it
      ..tmdbId = (d['id'] as num).toInt()
      ..mediaType = type
      ..tmdbTitle = '${d['title'] ?? d['name'] ?? it.parsedTitle}'
      ..overview = '${d['overview'] ?? ''}'.trim()
      ..rating = (d['vote_average'] as num?)?.toDouble()
      ..genres = [for (final g in (d['genres'] as List? ?? [])) '${(g as Map)['name']}'];
    final y = Tmdb.yearOf(d);
    if (y != null) it.year = y;
    final pre = '${type == 'tv' ? 't' : 'm'}${it.tmdbId}';
    it.posterFile = await tmdb.cacheImage(d['poster_path'] as String?, 'w500', '${pre}_p.jpg');
    it.backdropFile = await tmdb.cacheImage(d['backdrop_path'] as String?, 'w1280', '${pre}_b.jpg');
    it.matched = true;
  }

  /// Panelden elle eşleştirme.
  Future<void> matchManually(Item it, int tmdbId, String type) async {
    final d = await tmdb.details(tmdbId, type);
    it
      ..manualTitle = null
      ..keepFrame = false
      ..kind = type == 'tv' ? 'dizi' : (it.kind == 'ambiyans' ? 'ambiyans' : 'film');
    await applyDetails(it, d, type);
    if (type == 'tv') await _episode(it);
    store.changed();
  }

  /// TMDB anahtarı yeni girildiğinde eşleşmemiş her şeyi yeniden dener.
  Future<void> rematchAll() async {
    final todo = store.items.values.where((i) => i.probed && !i.matched && i.kind != 'ambiyans' && !i.keepFrame && i.manualTitle == null).toList();
    if (todo.isEmpty) return;
    log('TMDB ile ${todo.length} öğe yeniden eşleştiriliyor');
    for (final it in todo) {
      await matchItem(it);
    }
    store.changed();
  }

  void _removeItem(String id) {
    store.items.remove(id);
    _queue.removeWhere((j) => j.item.id == id);
    try {
      final f = File(joinPath(thumbDir.path, '$id.jpg'));
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  void removeLibrary(LibraryCfg lib) {
    unwatch(lib.id);
    _queue.removeWhere((j) => j.lib.id == lib.id);
    for (final id in store.ofLibrary(lib.id).map((i) => i.id).toList()) {
      _removeItem(id);
    }
    store.changed();
  }

  void watch(LibraryCfg lib) {
    unwatch(lib.id);
    final d = Directory(lib.path);
    if (!d.existsSync()) return;
    try {
      _watch[lib.id] = d.watch(recursive: true).listen((_) {
        _deb[lib.id]?.cancel();
        _deb[lib.id] = Timer(const Duration(seconds: 4), () {
          final l = cfg.lib(lib.id);
          if (l != null && l.enabled) scanLibrary(l);
        });
      }, onError: (Object e) => log('Klasör izleme hatası (${lib.path}): $e'));
    } catch (e) {
      log('Klasör izlenemiyor (${lib.path}): $e');
    }
  }

  void unwatch(String libId) {
    _watch.remove(libId)?.cancel();
    _deb.remove(libId)?.cancel();
  }
}

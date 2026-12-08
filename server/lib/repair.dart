import 'dart:async';
import 'dart:io';

import 'media.dart';
import 'store.dart';
import 'util.dart';

/// Zaman dizini bozuk MP4'leri onarır (yeniden kodlamadan, yalnızca kap yeniden yazılır).
///
/// Neden: tarayıcı tabanlı HLS indiricilerinin (hls.js) ürettiği bazı MP4'lerde edit list,
/// önünde anahtar kare olmayan bir zamanı gösteriyor. ffmpeg bunu geçiştiriyor ama uygulamanın
/// oynatıcısı (libmpv) ilk kareyi bulamayıp sonsuza dek "yükleniyor"da kalıyor (Hobbit 3, 2026-11-20;
/// hem Mi Stick'te hem emülatörde). Özgün dosyaya dokunulmaz; onarılmış kopya veri klasörüne yazılır
/// ve yayın oradan yapılır. Ad "<öğe>_<mtime>.mp4": dosya değişirse eski kopya kullanılmaz.
class Repairer {
  final Directory dir;
  final Store store;
  final List<Item> _queue = [];
  final Set<String> _checked = {};
  bool _busy = false;

  Repairer(this.dir, this.store);

  File _fileFor(Item it) => File(joinPath(dir.path, '${it.id}_${it.mtime}.mp4'));

  /// Onarılmış kopya hazırsa onun yolu, yoksa null.
  String? pathFor(Item it) {
    final f = _fileFor(it);
    return f.existsSync() ? f.path : null;
  }

  /// Taramadan sonra çağrılır; gerekiyorsa arka planda onarır.
  void check(Item it) {
    if (!_checked.add('${it.id}_${it.mtime}')) return;
    final p = it.path.toLowerCase();
    if (!(p.endsWith('.mp4') || p.endsWith('.m4v') || p.endsWith('.mov'))) return;
    if (_fileFor(it).existsSync()) return;
    _queue.add(it);
    unawaited(_run());
  }

  /// Sunucu açılışında kütüphanedeki tüm dosyalar için bir kez.
  void checkAll() {
    for (final it in store.items.values.toList()) {
      check(it);
    }
  }

  Future<void> _run() async {
    if (_busy) return;
    _busy = true;
    try {
      while (_queue.isNotEmpty) {
        final it = _queue.removeAt(0);
        if (!store.items.containsKey(it.id)) continue;
        if (await _broken(it.path)) await _repair(it);
      }
    } finally {
      _busy = false;
    }
  }

  /// İlk saniyeyi çözmeyi dener; ffmpeg edit list uyarısı veriyorsa bozuk say.
  static Future<bool> _broken(String path) async {
    try {
      final r = await Process.run(ffmpegBin, ['-v', 'warning', '-i', path, '-t', '1', '-f', 'null', '-'])
          .timeout(const Duration(seconds: 60));
      final e = '${r.stderr}';
      return e.contains('Missing key frame while searching') || e.contains('Cannot find an index entry');
    } catch (_) {
      return false;
    }
  }

  Future<void> _repair(Item it) async {
    final out = _fileFor(it);
    final part = File('${out.path}.part');
    log('Onarılıyor (bozuk zaman dizini): ${it.file}');
    try {
      final r = await Process.run(ffmpegBin, [
        '-y', '-v', 'error', '-ignore_editlist', '1', '-i', it.path, //
        '-map', '0', '-c', 'copy', '-movflags', '+faststart', '-f', 'mp4', part.path,
      ]);
      if (r.exitCode == 0 && part.existsSync()) {
        await part.rename(out.path);
        log('Onarıldı: ${it.file}');
        return;
      }
      log('Onarılamadı: ${it.file} (${'${r.stderr}'.trim().split('\n').last})');
    } catch (e) {
      log('Onarılamadı: ${it.file} ($e)');
    }
    try {
      if (part.existsSync()) part.deleteSync();
    } catch (_) {}
  }
}

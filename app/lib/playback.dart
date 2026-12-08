import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'accent.dart';
import 'api.dart';
import 'models.dart';
import 'pip.dart';
import 'theme.dart';

/// Uygulama genelinde tek oynatma. Tam ekran oynatıcı ve mini oynatıcı aynı nesneyi gösterir;
/// tam ekrandan çıkınca video durmaz, mini pencerede sürer (YouTube/Netflix gibi).
class Playback extends ChangeNotifier {
  Playback._();
  static final Playback I = Playback._();

  /// Mini oynatıcıdan tam ekrana dönmek için (MaterialApp.navigatorKey).
  static final navigatorKey = GlobalKey<NavigatorState>();

  ServerApi? _api;
  MediaItem? _item;
  List<MediaItem> queue = const [];
  Player? _player;
  VideoController? _vc;

  bool mini = false, transcode = false, playing = false, buffering = true;

  /// Ambiyans: kesintisiz döngü, ilerleme kaydı yok, arayüz çabuk gizlenir (şömine, akvaryum...).
  /// Ambiyans kütüphanesindeki videolarda kendiliğinden açık; oynatıcıdaki ∞ düğmesiyle her videoda açılır.
  bool ambient = false;

  /// Kullanıcı zaman çubuğunu sürüklerken konum akışı yok sayılır.
  bool scrubbing = false;
  double offset = 0, pos = 0;
  String? error;
  Color glow = accentNotifier.value;

  int _gen = 0;
  final _subs = <StreamSubscription>[];
  Timer? _progT;

  bool get active => _player != null && _item != null;
  MediaItem get item => _item!;
  Player get player => _player!;
  VideoController get vc => _vc!;
  ServerApi get api => _api!;

  MediaItem? get next {
    final i = queue.indexWhere((e) => e.id == _item?.id);
    return i >= 0 && i + 1 < queue.length ? queue[i + 1] : null;
  }

  /// Yeni video başlatır; aynı oynatıcı yeniden kullanılır (mini pencerede başka video çalıyorsa onun yerine geçer).
  Future<void> start(ServerApi api, MediaItem it, double at, List<MediaItem> queue) async {
    _api = api;
    this.queue = queue;
    mini = false;
    if (_player == null) {
      _create(it.title);
    } else if (_item != null && _item!.id != it.id) {
      await commitProgress();
    }
    await _begin(it, at);
  }

  void _create(String title) {
    final p = Player(configuration: PlayerConfiguration(title: title));
    _player = p;
    _vc = VideoController(p);
    _subs.addAll([
      p.stream.position.listen((d) {
        if (scrubbing) return;
        final v = offset + d.inMilliseconds / 1000;
        if ((v - pos).abs() >= .25) {
          pos = v;
          notifyListeners();
        }
      }),
      p.stream.playing.listen((v) {
        playing = v;
        _keepAwake(v);
        Pip.setEnabled(v); // Android: oynarken ana ekrana çıkınca yüzen pencereye geç
        notifyListeners();
      }),
      p.stream.buffering.listen((v) {
        buffering = v;
        notifyListeners();
      }),
      p.stream.completed.listen((done) {
        if (done) _ended();
      }),
      p.stream.error.listen((e) {
        // İleri/geri sararken kaynak değişince tarayıcının verdiği "kesildi" uyarıları gerçek hata değildir.
        if (e.isEmpty || e.contains('interrupted') || e.contains('AbortError') || e.contains('removed from the document')) return;
        error = e;
        notifyListeners();
      }),
    ]);
    _progT = Timer.periodic(const Duration(seconds: 10), (_) => saveProgress());
  }

  /// Oynarken ekran kararmasın (TV'de şömine saatlerce açık kalabilir).
  void _keepAwake(bool on) {
    WakelockPlus.toggle(enable: on).catchError((_) {});
  }

  void setAmbient(bool on) {
    ambient = on;
    _player?.setPlaylistMode(on ? PlaylistMode.single : PlaylistMode.none);
    notifyListeners();
  }

  Future<void> _begin(MediaItem it, double at) async {
    // Sondan başlatma anında "bitti" sayılıp kapanır; baştan başlat.
    if (it.durationSec > 0 && at >= it.durationSec - 2) at = 0;
    _item = it;
    ambient = it.isAmbient;
    await _player?.setPlaylistMode(ambient ? PlaylistMode.single : PlaylistMode.none);
    if (ambient) at = 0; // döngü baştan başlar, kaldığı yer tutulmaz
    transcode = api.needsTranscode(it);
    error = null;
    pos = at;
    notifyListeners();
    accentFor(api.img(it.posterUrl ?? it.thumbUrl)).then((c) {
      if (_item?.id == it.id) setGlow(c);
    });
    await open(at);
  }

  void setGlow(Color c) {
    glow = c;
    notifyListeners();
  }

  Future<void> open(double at) async {
    final p = _player;
    if (p == null) return;
    final gen = ++_gen;
    if (transcode) {
      offset = at;
      // Kaynak değişince önceki play() iptal olur; yeni kaynağı duraklatılmış açıp açıkça başlat.
      await p.open(Media(api.webStream(item, at)), play: false);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (gen != _gen || _player != p) return;
      await p.play();
      Future<void>.delayed(const Duration(milliseconds: 1500), () {
        if (gen == _gen && _player == p && !playing) p.play();
      });
      return;
    }
    offset = 0;
    final local = await api.localSource(item);
    if (gen != _gen || _player != p) return;
    if (item.isLocal && local == null) {
      error = 'Video telefonda bulunamadı (silinmiş ya da taşınmış olabilir).';
      notifyListeners();
      return;
    }
    await p.open(Media(local ?? api.stream(item)), play: false);
    if (at > 1) {
      try {
        await p.stream.duration.firstWhere((d) => d > Duration.zero).timeout(const Duration(seconds: 10));
      } catch (_) {}
      if (gen != _gen || _player != p) return;
      await p.seek(Duration(milliseconds: (at * 1000).round()));
    }
    await p.play();
  }

  Future<void> seek(double t) async {
    if (!active) return;
    t = t.clamp(0, item.durationSec > 0 ? item.durationSec - 1 : t).toDouble();
    pos = t;
    notifyListeners();
    if (transcode) {
      await open(t);
    } else {
      await player.seek(Duration(milliseconds: (t * 1000).round()));
    }
  }

  void toggle() => _player?.playOrPause();

  void retryTranscode() {
    transcode = true;
    error = null;
    notifyListeners();
    open(pos);
  }

  void saveProgress() {
    if (active && !ambient) api.progress(item.id, pos, mode: transcode ? 'transcode' : 'direct');
  }

  /// Konumu öğeye ve sunucuya yazar; ana sayfa "İzlemeye devam et"i güncel görür.
  Future<void> commitProgress() async {
    if (!active || ambient) return;
    final it = item, p = pos;
    final tail = it.durationSec * .1 < 60 ? it.durationSec * .1 : 60.0;
    it.progressSec = it.durationSec > 0 && p > it.durationSec - tail ? 0 : p;
    it.progressAt = DateTime.now().millisecondsSinceEpoch;
    await api.progress(it.id, p, mode: transcode ? 'transcode' : 'direct').timeout(const Duration(seconds: 3), onTimeout: () {});
  }

  /// Mini pencereden tam ekrana.
  void expand() {
    mini = false;
    notifyListeners();
  }

  /// Tam ekrandan çıkış: video sürer, mini pencere açılır.
  Future<void> minimize() async {
    mini = true;
    notifyListeners();
    await commitProgress();
  }

  Future<void> _ended() async {
    if (!active || ambient) return; // döngüde bitiş yok
    final it = item;
    it.progressSec = 0;
    await api.progress(it.id, it.durationSec);
    final n = next;
    if (n != null) {
      await _begin(n, n.progressSec);
    } else {
      await stop(save: false);
    }
  }

  /// Oynatmayı tamamen bitirir (mini penceredeki ✕, video sonu).
  Future<void> stop({bool save = true}) async {
    if (_player == null) return;
    if (save) await commitProgress();
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    _progT?.cancel();
    final p = _player;
    _player = null;
    _vc = null;
    _item = null;
    mini = false;
    playing = false;
    Pip.setEnabled(false);
    _keepAwake(false);
    ambient = false;
    notifyListeners();
    await p?.dispose();
  }
}

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../accent.dart';
import '../api.dart';
import '../models.dart';
import '../pip.dart';
import '../playback.dart';
import '../theme.dart';

/// Oynatıcıyı açar. Aynı video mini pencerede çalıyorsa yeniden başlatmadan büyütür.
Future<void> openPlayer(BuildContext context, ServerApi api, MediaItem it, {double start = 0, List<MediaItem> queue = const []}) {
  final pb = Playback.I;
  if (pb.active && pb.item.id == it.id) {
    pb.expand();
  } else {
    unawaited(pb.start(api, it, start, queue));
  }
  return _pushPlayer(Navigator.of(context));
}

/// Mini oynatıcıdan tam ekrana.
Future<void> expandPlayer() async {
  final nav = Playback.navigatorKey.currentState;
  if (nav == null || !Playback.I.active) return;
  Playback.I.expand();
  await _pushPlayer(nav);
}

Future<void> _pushPlayer(NavigatorState nav) => nav.push(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 450),
        pageBuilder: (_, a, __) => FadeTransition(opacity: a, child: const PlayerScreen()),
      ),
    );

/// Tam ekran oynatıcı: Playback.I'yi gösterir; geri basınca video mini pencerede sürer.
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key});
  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  final pb = Playback.I;
  final focus = FocusNode();

  /// Üst çubuktaki ∞ (ambiyans) düğmesi: kumandada yukarı tuşu buraya çıkar.
  final topFocus = FocusNode();
  Timer? hideT, ambT, clockT;
  String clock = '';
  bool ui = true, ambi = true, dragging = false;
  double dragPos = 0;
  IconData? flash;
  int flashN = 0;
  bool _closing = false;

  MediaItem get item => pb.item;
  Player get player => pb.player;
  VideoController get vc => pb.vc;
  double get pos => pb.pos;
  bool get playing => pb.playing;
  bool get buffering => pb.buffering;
  bool get transcode => pb.transcode;
  String? get error => pb.error;
  Color get glow => pb.glow;
  MediaItem? get next => pb.next;

  // Masaüstü/TV düzeni (alt düğme sırası, ambilight kenarı). Telefon yatayda da 900'ü geçer; orada istenmez.
  bool get wideScreen => MediaQuery.sizeOf(context).width > 900 && !canRotate;
  bool get canSample => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
  bool get canRotate => !kIsWeb && !Pip.tv && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  /// Dikey ↔ yatay. Çıkınca telefonun kendi döndürme ayarına dönülür (dispose).
  void _rotate() {
    final land = MediaQuery.orientationOf(context) == Orientation.landscape;
    SystemChrome.setPreferredOrientations(
      land ? const [DeviceOrientation.portraitUp] : const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
    );
    _wake();
  }

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    pb.addListener(_changed);
    if (canSample) ambT = Timer.periodic(const Duration(milliseconds: 1500), (_) => _sample());
    _tick();
    clockT = Timer.periodic(const Duration(seconds: 15), (_) => _tick());
    _wake();
  }

  void _changed() {
    if (!mounted) return;
    if (!pb.active) {
      // Video bitti ya da durduruldu: tam ekranı kapat.
      if (!_closing) {
        _closing = true;
        Navigator.of(context).pop();
      }
      return;
    }
    setState(() {});
  }

  Future<void> _seek(double t) => pb.seek(t);
  void _saveProgress() => pb.saveProgress();
  Future<void> _start(MediaItem it, double at) => pb.start(pb.api, it, at, pb.queue);

  Future<void> _sample() async {
    if (!ambi || !playing || !pb.active) return;
    try {
      final shot = await player.screenshot(format: 'image/jpeg');
      if (shot == null) return;
      final c = await colorFromBytes(shot);
      if (mounted) pb.setGlow(c);
    } catch (_) {}
  }

  void _toggle() {
    final hidden = !ui;
    pb.toggle();
    // Kontroller açıksa ortadaki düğme zaten görünüyor; ikinci simgeyi gösterme.
    if (hidden) _flash(playing ? Icons.pause_rounded : Icons.play_arrow_rounded);
    _wake();
  }

  void _tick() {
    final n = DateTime.now();
    final t = '${n.hour.toString().padLeft(2, '0')}:${n.minute.toString().padLeft(2, '0')}';
    if (t != clock && mounted) setState(() => clock = t);
  }

  void _toggleAmbient() {
    pb.setAmbient(!pb.ambient);
    _flash(Icons.all_inclusive_rounded);
    _wake();
  }

  /// Ambiyansta arayüz gizliyken köşede soluk saat (şömine/akvaryum ekranı saat gibi de kullanılır).
  Widget _clock() => Positioned(
        right: 28 + MediaQuery.paddingOf(context).right,
        bottom: 22 + MediaQuery.paddingOf(context).bottom,
        child: IgnorePointer(
          child: AnimatedOpacity(
            opacity: ui ? 0 : .5,
            duration: const Duration(milliseconds: 600),
            child: Text(clock, style: display(wideScreen ? 46 : 30, w: FontWeight.w300, c: Colors.white, ls: .02)),
          ),
        ),
      );

  void _flash(IconData i) => setState(() {
    flash = i;
    flashN++;
  });

  void _wake() {
    if (!ui) setState(() => ui = true);
    hideT?.cancel();
    hideT = Timer(Duration(milliseconds: pb.ambient ? 1600 : 2800), () {
      // Kumanda üst çubuktayken gizleme (odak görünmez olurdu).
      if (mounted && playing && !dragging && focus.hasPrimaryFocus) setState(() => ui = false);
    });
  }

  /// Geri: video durmaz, mini pencereye iner (ilerleme kaydedilir).
  /// TV'de mini pencere kumandayla seçilemez; orada geri = kaydet ve kapat.
  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    if (Pip.tv) {
      await pb.stop();
    } else {
      await pb.minimize();
    }
    if (mounted) Navigator.of(context).pop();
  }

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.escape || k == LogicalKeyboardKey.goBack || k == LogicalKeyboardKey.browserBack) {
      _close();
      return KeyEventResult.handled;
    }
    // Kumanda: yukarı = üst çubuğa (∞, döndür), aşağı = geri; üst çubuktayken sağ/sol/OK düğmelere gider.
    final onChild = !focus.hasPrimaryFocus;
    if (k == LogicalKeyboardKey.arrowDown) {
      if (onChild) focus.requestFocus();
      _wake();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp) {
      _wake();
      if (!onChild) topFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (onChild) {
      _wake();
      return KeyEventResult.ignored;
    }
    if (k == LogicalKeyboardKey.space ||
        k == LogicalKeyboardKey.keyK ||
        k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.mediaPlayPause) {
      if (e is KeyDownEvent) _toggle();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.mediaRewind) {
      _seek(pos - 10);
      _flash(Icons.replay_10_rounded);
      _wake();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.mediaFastForward) {
      _seek(pos + 10);
      _flash(Icons.forward_10_rounded);
      _wake();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyA) {
      setState(() => ambi = !ambi);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    pb.removeListener(_changed);
    // _close dışından kapandıysa (sistem) oynatma görünmez kalmasın: mini pencereye al.
    if (pb.active && !pb.mini) pb.minimize();
    hideT?.cancel();
    ambT?.cancel();
    clockT?.cancel();
    focus.dispose();
    topFocus.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (canRotate) SystemChrome.setPreferredOrientations(const []);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!pb.active) return const Scaffold(backgroundColor: Colors.black);
    final size = MediaQuery.sizeOf(context);
    final inset = ambi && wideScreen ? size.width * .045 : 0.0;
    final shown = dragging ? dragPos : pos;
    final dur = item.durationSec;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Focus(
        focusNode: focus,
        autofocus: true,
        onKeyEvent: _key,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: MouseRegion(
            cursor: ui ? SystemMouseCursors.basic : SystemMouseCursors.none,
            onHover: (_) => _wake(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              // Dokunmatik: boş alana dokunmak yalnızca kontrolleri açar/kapatır; durdurma ortadaki düğmede.
              // Fare: masaüstü alışkanlığı, tıklama oynat/durdur.
              onTapUp: (d) {
                if (d.kind == PointerDeviceKind.mouse) {
                  _toggle();
                } else if (ui) {
                  hideT?.cancel();
                  setState(() => ui = false);
                } else {
                  _wake();
                }
              },
              onDoubleTapDown: (d) {
                final left = d.localPosition.dx < size.width / 2;
                _seek(pos + (left ? -10 : 10));
                _flash(left ? Icons.replay_10_rounded : Icons.forward_10_rounded);
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Ambilight: görüntünün renkleri arkaya taşar.
                  AnimatedOpacity(
                    opacity: ambi && wideScreen ? 1 : 0,
                    duration: const Duration(milliseconds: 800),
                    child: TweenAnimationBuilder<Color?>(
                      tween: ColorTween(end: glow),
                      duration: const Duration(milliseconds: 1200),
                      builder: (_, c, __) => DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            radius: .85,
                            colors: [(c ?? glow).withValues(alpha: .55), (c ?? glow).withValues(alpha: .12), Colors.black],
                            stops: const [.35, .7, 1],
                          ),
                        ),
                      ),
                    ),
                  ),
                  AnimatedPadding(
                    duration: const Duration(milliseconds: 600),
                    curve: Curves.easeOutCubic,
                    padding: EdgeInsets.all(inset),
                    child: Video(controller: vc, controls: NoVideoControls, fill: Colors.transparent),
                  ),
                  if (buffering && error == null && !ui) const Center(child: SizedBox(width: 46, height: 46, child: CircularProgressIndicator(strokeWidth: 3))),
                  if (flash != null)
                    Center(
                      child: TweenAnimationBuilder<double>(
                        key: ValueKey(flashN),
                        tween: Tween(begin: 0, end: 1),
                        duration: const Duration(milliseconds: 650),
                        builder: (_, v, __) => Opacity(
                          opacity: (1 - v).clamp(0.0, 1.0),
                          child: Transform.scale(
                            scale: .7 + v * .7,
                            child: Container(
                              width: 92,
                              height: 92,
                              decoration: BoxDecoration(color: Colors.black.withValues(alpha: .45), shape: BoxShape.circle),
                              child: Icon(flash, size: 40, color: Colors.white),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (error != null) _errorBox(),
                  _top(),
                  if (error == null) _center(),
                  if (pb.ambient) _clock(),
                  _bottom(shown, dur),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _top() => Positioned(
    top: 0,
    left: 0,
    right: 0,
    child: IgnorePointer(
      ignoring: !ui,
      child: AnimatedOpacity(
        opacity: ui ? 1 : 0,
        duration: const Duration(milliseconds: 400),
        child: AnimatedSlide(
          offset: ui ? Offset.zero : const Offset(0, -.2),
          duration: const Duration(milliseconds: 400),
          child: Container(
            padding: EdgeInsets.fromLTRB(16, MediaQuery.paddingOf(context).top + 14, 20, 36),
            decoration: const BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xB8000000), Colors.transparent]),
            ),
            child: Row(
              children: [
                IconButton(
                  onPressed: _close,
                  icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                  tooltip: 'Geri',
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: display(17, w: FontWeight.w600, ls: -.01),
                      ),
                      Text(
                        pb.ambient
                            ? 'Ambiyans · kesintisiz döngü'
                            : item.isShow
                                ? item.subtitle
                                : (item.isClip ? item.file : [if (item.year != null) '${item.year}', fmtDur(item.durationSec)].join(' · ')),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: body(13, c: OC.dim),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  focusNode: topFocus,
                  focusColor: Colors.white.withValues(alpha: .28),
                  onPressed: _toggleAmbient,
                  icon: Icon(Icons.all_inclusive_rounded, color: pb.ambient ? glow : Colors.white),
                ),
                if (canRotate)
                  IconButton(
                    onPressed: _rotate,
                    icon: const Icon(Icons.screen_rotation_rounded, color: Colors.white),
                  ),
                if (wideScreen) ...[
                  _pill([item.quality, item.codecLabel].where((s) => s.isNotEmpty).join(' · ')),
                  const SizedBox(width: 8),
                  _pill(transcode ? 'Sunucu dönüştürüyor' : 'Doğrudan oynatma', accent: !transcode),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );

  /// Ortadaki kontroller: 10 sn geri · oynat/durdur · 10 sn ileri. Durdurma yalnızca buradan (dokunmatikte).
  Widget _center() => Center(
    child: IgnorePointer(
      ignoring: !ui,
      child: AnimatedOpacity(
        opacity: ui ? 1 : 0,
        duration: const Duration(milliseconds: 300),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _round(Icons.replay_10_rounded, 58, () {
              _seek(pos - 10);
              _wake();
            }),
            const SizedBox(width: 34),
            buffering
                ? Container(
                    width: 84,
                    height: 84,
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(color: Colors.black.withValues(alpha: .45), shape: BoxShape.circle),
                    child: const CircularProgressIndicator(strokeWidth: 3),
                  )
                : _round(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, 84, _toggle),
            const SizedBox(width: 34),
            _round(Icons.forward_10_rounded, 58, () {
              _seek(pos + 10);
              _wake();
            }),
          ],
        ),
      ),
    ),
  );

  Widget _round(IconData i, double d, VoidCallback f) => Material(
    color: Colors.black.withValues(alpha: .45),
    shape: const CircleBorder(),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: f,
      child: SizedBox(width: d, height: d, child: Icon(i, color: Colors.white, size: d * .5)),
    ),
  );

  Widget _pill(String t, {bool accent = false}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: .07),
      borderRadius: BorderRadius.circular(99),
      border: Border.all(color: accent ? glow.withValues(alpha: .5) : OC.line2),
    ),
    child: Text(
      t,
      style: body(12, w: FontWeight.w700, c: accent ? glow : OC.fg),
    ),
  );

  Widget _bottom(double shown, double dur) {
    final n = next;
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        ignoring: !ui,
        child: AnimatedOpacity(
          opacity: ui ? 1 : 0,
          duration: const Duration(milliseconds: 400),
          child: AnimatedSlide(
            offset: ui ? Offset.zero : const Offset(0, .2),
            duration: const Duration(milliseconds: 400),
            child: Container(
              padding: EdgeInsets.fromLTRB(20, 50, 20, MediaQuery.paddingOf(context).bottom + 14),
              decoration: const BoxDecoration(
                gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Color(0xD0000000), Colors.transparent]),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _SeekBar(
                    value: dur > 0 ? (shown / dur).clamp(0.0, 1.0) : 0,
                    color: glow,
                    onStart: () => setState(() {
                      dragging = true;
                      pb.scrubbing = true;
                      dragPos = pos;
                    }),
                    onChange: (f) {
                      setState(() => dragPos = f * dur);
                      _wake();
                    },
                    onEnd: (f) {
                      setState(() => dragging = false);
                      pb.scrubbing = false;
                      _seek(f * dur);
                    },
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      if (wideScreen) ...[
                        _ib(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, _toggle, big: true),
                        _ib(Icons.replay_10_rounded, () => _seek(pos - 10)),
                        _ib(Icons.forward_10_rounded, () => _seek(pos + 10)),
                        const SizedBox(width: 10),
                      ] else
                        const SizedBox(width: 4),
                      Text('${fmtTime(shown)} / ${fmtTime(dur)}', style: mono(13, c: const Color(0xFFD8DBE6))),
                      const Spacer(),
                      if (wideScreen) _toggleBtn('Ambilight', Icons.wb_sunny_outlined, ambi, () => setState(() => ambi = !ambi)),
                      if (n != null) ...[
                        const SizedBox(width: 8),
                        _toggleBtn('Sonraki bölüm', Icons.skip_next_rounded, false, () {
                          _saveProgress();
                          _start(n, n.progressSec);
                        }),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _ib(IconData i, VoidCallback f, {bool big = false}) => IconButton(
    onPressed: () {
      f();
      _wake();
    },
    icon: Icon(i, color: Colors.white, size: big ? 34 : 26),
  );

  Widget _toggleBtn(String t, IconData i, bool on, VoidCallback f) => GestureDetector(
    onTap: () {
      f();
      _wake();
    },
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: on ? glow.withValues(alpha: .14) : Colors.transparent,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: on ? glow.withValues(alpha: .55) : Colors.white24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(i, size: 17, color: on ? OC.fg : OC.dim),
          const SizedBox(width: 8),
          Text(
            t,
            style: body(13, w: FontWeight.w700, c: on ? OC.fg : OC.dim),
          ),
        ],
      ),
    ),
  );

  Widget _errorBox() => Center(
    child: Container(
      constraints: const BoxConstraints(maxWidth: 460),
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: OC.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: OC.line2),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline_rounded, color: OC.bad, size: 36),
          const SizedBox(height: 12),
          Text('Video oynatılamadı', style: display(18, w: FontWeight.w600)),
          const SizedBox(height: 8),
          Text(
            error!,
            textAlign: TextAlign.center,
            style: body(13, c: OC.dim),
          ),
          const SizedBox(height: 16),
          if (!transcode)
            TextButton(
              onPressed: pb.retryTranscode,
              child: Text(
                'Sunucuda dönüştürerek dene',
                style: body(14, w: FontWeight.w800, c: OC.accent),
              ),
            ),
        ],
      ),
    ),
  );
}

/// İnce zaman çubuğu: üzerine gelince kalınlaşır, sürüklenebilir.
class _SeekBar extends StatefulWidget {
  final double value;
  final Color color;
  final VoidCallback onStart;
  final ValueChanged<double> onChange, onEnd;
  const _SeekBar({required this.value, required this.color, required this.onStart, required this.onChange, required this.onEnd});
  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  bool hover = false;
  double? drag;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, c) {
      double f(Offset p) => (p.dx / c.maxWidth).clamp(0.0, 1.0);
      final v = drag ?? widget.value;
      final thick = hover || drag != null ? 7.0 : 4.0;
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => hover = true),
        onExit: (_) => setState(() => hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (d) {
            widget.onStart();
            setState(() => drag = f(d.localPosition));
          },
          onHorizontalDragUpdate: (d) {
            setState(() => drag = f(d.localPosition));
            widget.onChange(drag!);
          },
          onHorizontalDragEnd: (_) {
            widget.onEnd(drag ?? v);
            setState(() => drag = null);
          },
          onTapUp: (d) => widget.onEnd(f(d.localPosition)),
          child: SizedBox(
            height: 26,
            child: Stack(
              alignment: Alignment.centerLeft,
              clipBehavior: Clip.none,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  height: thick,
                  decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(4)),
                ),
                FractionallySizedBox(
                  widthFactor: v,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    height: thick,
                    decoration: BoxDecoration(
                      color: widget.color,
                      borderRadius: BorderRadius.circular(4),
                      boxShadow: [BoxShadow(color: widget.color.withValues(alpha: .7), blurRadius: 14)],
                    ),
                  ),
                ),
                Positioned(
                  left: v * c.maxWidth - 8,
                  child: AnimatedScale(
                    scale: hover || drag != null ? 1 : 0,
                    duration: const Duration(milliseconds: 150),
                    child: Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        boxShadow: [BoxShadow(color: widget.color.withValues(alpha: .5), spreadRadius: 4)],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

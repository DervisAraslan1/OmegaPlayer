import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../accent.dart';
import '../api.dart';
import '../catalog.dart';
import '../local_thumb.dart';
import 'settings_screen.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/media_card.dart';
import '../widgets/omega_logo.dart';
import 'connect_screen.dart';
import 'detail_screen.dart';
import 'player_screen.dart';

double gutter(BuildContext c) => (MediaQuery.sizeOf(c).width * .04).clamp(16.0, 64.0);

/// Ana sayfa: canlı vitrin + raflar. Onay bekleyen cihazda bekleme ekranı gösterir.
class HomeScreen extends StatefulWidget {
  final ServerApi api;
  const HomeScreen({super.key, required this.api});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Catalog? cat;
  String serverName = '';
  bool offline = false;
  Object? error;
  ApprovalPending? pending;
  Timer? poll;
  final scroll = ScrollController();
  bool scrolled = false;

  @override
  void initState() {
    super.initState();
    _load();
    ServerApi.localMetaChanged.addListener(_metaChanged);
    scroll.addListener(() {
      final s = scroll.offset > 40;
      if (s != scrolled) setState(() => scrolled = s);
    });
  }

  @override
  void dispose() {
    poll?.cancel();
    scroll.dispose();
    super.dispose();
  }

  /// Telefon videolarına TMDB adı/afişi geldi: sessizce yeniden yükle.
  void _metaChanged() {
    if (mounted) _load();
  }

  Future<void> _load({bool rescan = false}) async {
    try {
      final d = await widget.api.library(rescanLocal: rescan);
      poll?.cancel();
      poll = null;
      if (!mounted) return;
      setState(() {
        cat = Catalog.build(d);
        serverName = d.serverName;
        offline = d.offline;
        error = null;
        pending = null;
      });
    } on ApprovalPending catch (p) {
      if (!mounted) return;
      setState(() => pending = p);
      poll ??= Timer.periodic(const Duration(seconds: 3), (_) => _load());
    } catch (e) {
      if (!mounted) return;
      setState(() => error = e);
    }
  }

  Future<void> _openEntry(Entry e, String tag) async {
    await Navigator.of(context).push(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 650),
        reverseTransitionDuration: const Duration(milliseconds: 450),
        pageBuilder: (_, a, __) => FadeTransition(
          opacity: CurvedAnimation(parent: a, curve: Curves.easeOut),
          child: DetailScreen(api: widget.api, entry: e, heroTag: tag),
        ),
      ),
    );
    _load();
  }

  Future<void> _play(MediaItem it, {double? at, List<MediaItem> queue = const []}) async {
    await openPlayer(context, widget.api, it, start: at ?? it.progressSec, queue: queue);
    _load();
  }

  /// "İzlemeye devam et" kartına basılı tutunca: listeden kaldır (ilerleme sıfırlanır).
  Future<void> _continueMenu(Entry e) async {
    final it = e.item;
    if (it == null) return;
    HapticFeedback.mediumImpact();
    final remove = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: OC.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
              child: Text(it.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: display(17, w: FontWeight.w600)),
            ),
            ListTile(
              leading: const Icon(Icons.play_arrow_rounded, color: OC.fg),
              title: Text('Devam et', style: body(15, w: FontWeight.w600)),
              onTap: () => Navigator.of(ctx).pop(false),
            ),
            ListTile(
              leading: const Icon(Icons.remove_circle_outline_rounded, color: OC.bad),
              title: Text("İzlemeye devam et'ten kaldır", style: body(15, w: FontWeight.w600)),
              onTap: () => Navigator.of(ctx).pop(true),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted || remove == null) return;
    if (!remove) return _play(it);
    it.progressSec = 0;
    await widget.api.progress(it.id, 0);
    if (mounted) _load();
  }

  Future<void> _openSettings() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => SettingsScreen(api: widget.api, onChangeServer: kIsWeb ? null : _changeServer)),
    );
    if (changed == true && mounted) _load(rescan: true);
  }

  /// Onay beklerken: bu oturumda sunucusuz devam (kayıtlı sunucu silinmez, sonraki açılışta yine denenir).
  void _goLocal() {
    poll?.cancel();
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => HomeScreen(api: ServerApi('', widget.api.me))));
  }

  void _changeServer() async {
    await Identity.saveServer(null);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => ConnectScreen(me: widget.api.me)));
  }

  @override
  Widget build(BuildContext context) {
    if (pending != null) {
      return _Waiting(api: widget.api, blocked: pending!.blocked, onChange: kIsWeb ? null : _changeServer, onLocal: kIsWeb ? null : _goLocal);
    }
    if (cat == null) {
      return Scaffold(
        body: Center(
          child: error == null
              ? const _Pulse()
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const OmegaLogo(size: 64, stroke: 6),
                    const SizedBox(height: 20),
                    Text('Kütüphane yüklenemedi', style: display(20, w: FontWeight.w600)),
                    const SizedBox(height: 8),
                    Text(
                      '$error',
                      style: body(13.5, c: OC.dim),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    Wrap(
                      spacing: 10,
                      children: [
                        OButton('Tekrar dene', primary: true, icon: Icons.refresh_rounded, autofocus: true, onTap: _load),
                        if (!kIsWeb && !widget.api.offline) OButton('Yerelden devam et', icon: Icons.phone_android_rounded, onTap: _goLocal),
                        if (!kIsWeb) OButton('Başka sunucu seç', onTap: _changeServer),
                      ],
                    ),
                  ],
                ),
        ),
      );
    }
    final c = cat!;
    final g = gutter(context);
    return Scaffold(
      body: Stack(
        children: [
          const AccentGlow(),
          RefreshIndicator(
            onRefresh: () => _load(rescan: true),
            color: OC.accent,
            child: CustomScrollView(
              controller: scroll,
              slivers: [
                SliverToBoxAdapter(
                  child: c.hero.isEmpty
                      ? SizedBox(height: 120 + MediaQuery.paddingOf(context).top)
                      : HeroBanner(
                          entries: c.hero,
                          api: widget.api,
                          onPlay: (e) => _play(e.primary, queue: e.episodes),
                          onInfo: (e) => _openEntry(e, 'hero-${e.key}'),
                        ),
                ),
                if (c.shelves.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(g, 40, g, 40),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(offline ? 'Henüz video yok' : 'Kütüphane boş', style: display(24, w: FontWeight.w600)),
                          const SizedBox(height: 8),
                          Text(
                            offline
                                ? "Telefondaki videolar için Ayarlar'dan klasör seç. Evdeki bilgisayarın filmleri için sunucuya bağlan."
                                : 'Sunucu bilgisayarında kontrol panelini aç ve Kütüphaneler sayfasından film klasörünü ekle. Taranan videolar burada belirir.',
                            style: body(15, c: OC.dim),
                          ),
                          if (offline) ...[
                            const SizedBox(height: 18),
                            Wrap(spacing: 10, runSpacing: 10, children: [
                              OButton('Klasör seç', primary: true, icon: Icons.folder_rounded, onTap: _openSettings),
                              if (!kIsWeb) OButton('Sunucuya bağlan', icon: Icons.link_rounded, onTap: _changeServer),
                            ]),
                          ],
                        ],
                      ),
                    ),
                  ),
                for (final s in c.shelves)
                  SliverToBoxAdapter(
                    child: ShelfView(
                      shelf: s,
                      api: widget.api,
                      onTap: (e, tag) => s.id == 'cont' || (e.item?.isAmbient ?? false) ? _play(e.item!) : _openEntry(e, tag),
                      onLongPress: s.id == 'cont' ? _continueMenu : null,
                    ),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 90)),
              ],
            ),
          ),
          _TopBar(scrolled: scrolled, serverName: serverName, offline: offline, onRefresh: () => _load(rescan: true), onSettings: _openSettings, onChange: kIsWeb ? null : _changeServer),
        ],
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  final bool scrolled;
  final String serverName;
  final bool offline;
  final VoidCallback onRefresh, onSettings;
  final VoidCallback? onChange;
  const _TopBar({required this.scrolled, required this.serverName, this.offline = false, required this.onRefresh, required this.onSettings, this.onChange});

  @override
  Widget build(BuildContext context) {
    final g = gutter(context);
    final top = MediaQuery.paddingOf(context).top;
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: scrolled ? 18 : 0, sigmaY: scrolled ? 18 : 0),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 350),
            padding: EdgeInsets.fromLTRB(g, top + 14, g, 14),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: scrolled ? [OC.bg.withValues(alpha: .9), OC.bg.withValues(alpha: .7)] : [Colors.black.withValues(alpha: .55), Colors.transparent],
              ),
              border: Border(bottom: BorderSide(color: scrolled ? OC.line : Colors.transparent)),
            ),
            child: Row(
              children: [
                ValueListenableBuilder<Color>(
                  valueListenable: accentNotifier,
                  builder: (_, c, __) => OmegaLogo(size: 30, color: c),
                ),
                const SizedBox(width: 11),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('OMEGA', style: display(15, w: FontWeight.w600, ls: .18)),
                    Text(
                      'PLAYER',
                      style: body(9, w: FontWeight.w700, c: OC.dim).copyWith(letterSpacing: 3.6),
                    ),
                  ],
                ),
                const Spacer(),
                GestureDetector(
                  onTap: onChange,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(10, 7, 13, 7),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: .05),
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(color: OC.line),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(color: offline ? OC.faint : OC.ok, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 8),
                        Text(serverName, style: body(12.5, w: FontWeight.w600)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  onPressed: onRefresh,
                  tooltip: 'Yenile',
                  icon: const Icon(Icons.refresh_rounded, color: OC.dim),
                ),
                IconButton(
                  onPressed: onSettings,
                  tooltip: 'Ayarlar',
                  icon: const Icon(Icons.settings_rounded, color: OC.dim),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Vitrin: arka planda yavaşça yakınlaşan görüntü, harf harf beliren başlık, 10 sn'de bir değişim.
class HeroBanner extends StatefulWidget {
  final List<Entry> entries;
  final ServerApi api;
  final void Function(Entry) onPlay, onInfo;
  const HeroBanner({super.key, required this.entries, required this.api, required this.onPlay, required this.onInfo});
  @override
  State<HeroBanner> createState() => _HeroBannerState();
}

class _HeroBannerState extends State<HeroBanner> {
  int i = 0;
  Timer? t;

  /// Kumanda vitrindeyken dönme: düğmeler yeniden kurulunca odak kaybolurdu.
  bool focused = false;

  @override
  void initState() {
    super.initState();
    _accent();
    t = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!mounted || widget.entries.length < 2 || focused) return;
      if (ModalRoute.of(context)?.isCurrent == false) return;
      setState(() => i = (i + 1) % widget.entries.length);
      _accent();
    });
  }

  void _accent() {
    final e = widget.entries[i % widget.entries.length];
    final src = e.poster ?? e.backdrop;
    if (src != null) accentFor(widget.api.img(src)).then((c) => accentNotifier.value = c);
  }

  @override
  void dispose() {
    t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final e = widget.entries[i % widget.entries.length];
    final h = (size.height * .74).clamp(460.0, 780.0);
    final g = gutter(context);
    final narrow = size.width < 700;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (v) => focused = v,
      child: _heroBody(context, e, h, g, narrow),
    );
  }

  Widget _heroBody(BuildContext context, Entry e, double h, double g, bool narrow) {
    return SizedBox(
      height: h,
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 1500),
              layoutBuilder: (cur, prev) => Stack(fit: StackFit.expand, children: [...prev, if (cur != null) cur]),
              child: KeyedSubtree(
                key: ValueKey(e.key),
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 1.14, end: 1.02),
                  duration: const Duration(seconds: 16),
                  curve: Curves.easeOut,
                  builder: (_, s, child) => Transform.scale(scale: s, child: child),
                  child: e.backdrop == null
                      ? NetImage(null, fallbackTitle: e.title)
                      : DecoratedBox(
                          decoration: BoxDecoration(
                            color: OC.bg,
                            image: DecorationImage(image: imageFor(widget.api.img(e.backdrop)!), fit: BoxFit.cover, alignment: const Alignment(.3, -.3)),
                          ),
                          child: const SizedBox.expand(),
                        ),
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    OC.bg.withValues(alpha: .94),
                    OC.bg.withValues(alpha: narrow ? .5 : .55),
                    Colors.transparent,
                  ],
                  stops: const [0, .38, .7],
                ),
              ),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [OC.bg, Colors.transparent], stops: [.02, .5]),
              ),
            ),
            ValueListenableBuilder<Color>(
              valueListenable: accentNotifier,
              builder: (_, c, __) => TweenAnimationBuilder<Color?>(
                tween: ColorTween(end: c),
                duration: const Duration(milliseconds: 1400),
                builder: (_, v, __) => DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(center: const Alignment(-.9, 1), radius: 1.1, colors: [(v ?? c).withValues(alpha: .24), Colors.transparent]),
                  ),
                ),
              ),
            ),
            // Yazılar üst çubuğun altında kalan alana sığmazsa küçülür (TV'de ekran kısa, uzun başlıklar logoya biniyordu).
            Positioned(
              left: g,
              right: g,
              top: MediaQuery.paddingOf(context).top + 84,
              bottom: narrow ? 36 : 64,
              child: LayoutBuilder(
                builder: (_, c) => Align(
                  alignment: Alignment.bottomLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.bottomLeft,
                    child: SizedBox(
                      width: c.maxWidth < 660 ? c.maxWidth : 660.0,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 600),
                        child: _HeroCopy(key: ValueKey(e.key), entry: e, onPlay: () => widget.onPlay(e), onInfo: () => widget.onInfo(e)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (widget.entries.length > 1 && !narrow)
              Positioned(
                right: g,
                bottom: 70,
                child: Row(
                  children: [
                    for (var k = 0; k < widget.entries.length; k++)
                      GestureDetector(
                        onTap: () {
                          setState(() => i = k);
                          _accent();
                        },
                        child: Container(
                          margin: const EdgeInsets.only(left: 8),
                          width: 34,
                          height: 4,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: k == i ? .95 : .22),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _HeroCopy extends StatelessWidget {
  final Entry entry;
  final VoidCallback onPlay, onInfo;
  const _HeroCopy({super.key, required this.entry, required this.onPlay, required this.onInfo});

  @override
  Widget build(BuildContext context) {
    final p = entry.primary;
    final narrow = MediaQuery.sizeOf(context).width < 700;
    final resume = p.resumable;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            Chip2(p.libraryName, icon: Icons.dns_rounded),
            if (entry.isShow) Chip2('${entry.episodes.length} bölüm', icon: Icons.video_library_rounded),
          ],
        ),
        const SizedBox(height: 16),
        AnimatedTitle(entry.title, size: narrow ? 38 : (MediaQuery.sizeOf(context).width * .065).clamp(44.0, 100.0)),
        const SizedBox(height: 14),
        MetaRow(item: p, show: entry.isShow ? entry : null),
        if (entry.overview.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            entry.overview,
            maxLines: narrow ? 2 : 3,
            overflow: TextOverflow.ellipsis,
            style: body(narrow ? 14 : 16, c: const Color(0xFFCDD0DC)),
          ),
        ],
        const SizedBox(height: 24),
        Wrap(
          spacing: 12,
          runSpacing: 10,
          children: [
            OButton(
              resume ? 'Devam et' : 'Oynat',
              primary: true,
              autofocus: true,
              icon: Icons.play_arrow_rounded,
              trailing: resume ? (entry.isShow ? p.episodeCode : fmtTime(p.progressSec)) : (entry.isShow ? p.episodeCode : null),
              onTap: onPlay,
            ),
            OButton('Detaylar', icon: Icons.info_outline_rounded, onTap: onInfo),
          ],
        ),
      ],
    );
  }
}

/// Puan, yıl, süre, kalite, türler.
class MetaRow extends StatelessWidget {
  final MediaItem item;
  final Entry? show;
  const MetaRow({super.key, required this.item, this.show});
  @override
  Widget build(BuildContext context) {
    final parts = <String>[
      if (item.year != null) '${item.year}',
      if (show != null)
        show!.meta.split(' · ').last
      else if (item.durationSec > 0)
        (item.isAmbient ? 'Döngü · ${fmtDur(item.durationSec)}' : fmtDur(item.durationSec)),
      if (item.quality.isNotEmpty) item.quality,
      if (item.genres.isNotEmpty) item.genres.take(3).join(' · '),
    ];
    return ValueListenableBuilder<Color>(
      valueListenable: accentNotifier,
      builder: (_, c, __) => Wrap(
        spacing: 14,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (item.rating != null && item.rating! > 0)
            Text(
              '★ ${item.rating!.toStringAsFixed(1)}',
              style: body(14, w: FontWeight.w800, c: c),
            ),
          for (final s in parts) Text(s, style: body(14, c: OC.dim)),
        ],
      ),
    );
  }
}

/// Harfleri bulanıklıktan netleşerek sırayla beliren başlık.
class AnimatedTitle extends StatefulWidget {
  final String text;
  final double size;
  const AnimatedTitle(this.text, {super.key, required this.size});
  @override
  State<AnimatedTitle> createState() => _AnimatedTitleState();
}

class _AnimatedTitleState extends State<AnimatedTitle> with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: 900 + widget.text.length * 32),
  )..forward();

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (_, cons) => _letters(_fitSize(cons.maxWidth)));

  /// En uzun kelime satıra sığmıyorsa yazı boyutunu küçültür (ör. "Yıldızlararası"); taşan satır hiç çizilmiyordu.
  double _fitSize(double maxW) {
    if (!maxW.isFinite) return widget.size;
    var longest = 0.0;
    for (final w in widget.text.split(' ')) {
      final tp = TextPainter(
        text: TextSpan(text: w, style: display(widget.size, h: .95, ls: -.035)),
        textDirection: TextDirection.ltr,
      )..layout();
      if (tp.width > longest) longest = tp.width;
    }
    return longest > maxW * .94 ? widget.size * maxW * .94 / longest : widget.size;
  }

  Widget _letters(double size) {
    final style = display(size, h: .95, ls: -.035);
    final total = c.duration!.inMilliseconds;
    final words = widget.text.split(' ');
    return AnimatedBuilder(
      animation: c,
      builder: (_, __) {
        var idx = 0; // her karede baştan sayılmalı
        return Wrap(
          children: [
            for (var w = 0; w < words.length; w++)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final ch in [...words[w].characters, if (w < words.length - 1) ' '])
                    () {
                      final k = idx++;
                      final start = (k * 32) / total, end = ((k * 32) + 900) / total;
                      final v = Curves.easeOutCubic.transform(((c.value - start) / (end - start)).clamp(0.0, 1.0));
                      return Opacity(
                        opacity: v,
                        child: Transform.translate(
                          offset: Offset(0, (1 - v) * size * .35),
                          child: Transform.scale(
                            scale: 1 + (1 - v) * .15,
                            child: Text(ch, style: style),
                          ),
                        ),
                      );
                    }(),
                ],
              ),
          ],
        );
      },
    );
  }
}

/// Yatay raf.
class ShelfView extends StatelessWidget {
  final Shelf shelf;
  final ServerApi api;
  final void Function(Entry, String heroTag) onTap;
  final void Function(Entry)? onLongPress;
  const ShelfView({super.key, required this.shelf, required this.api, required this.onTap, this.onLongPress});

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    final g = gutter(context);
    final cw = shelf.wide ? (w * .22).clamp(236.0, 400.0) : (w * .125).clamp(132.0, 214.0);
    final ch = shelf.wide ? cw * 9 / 16 : cw * 3 / 2;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: g),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: 14,
              runSpacing: 2,
              children: [
                Text(shelf.title, style: display(18, w: FontWeight.w600, ls: -.01)),
                Text(shelf.subtitle, style: body(13, c: OC.faint)),
              ],
            ),
          ),
          SizedBox(
            height: ch + 52 + 44,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: EdgeInsets.fromLTRB(g, 22, g, 22),
              itemCount: shelf.entries.length,
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (_, k) {
                final e = shelf.entries[k];
                final tag = '${shelf.id}-${e.key}';
                return MediaCard(entry: e, wide: shelf.wide, width: cw, heroTag: tag, img: (s) => api.img(s)!, onTap: () => onTap(e, tag), onLongPress: onLongPress == null ? null : () => onLongPress!(e));
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _Pulse extends StatefulWidget {
  const _Pulse();
  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..repeat(reverse: true);
  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (_, __) => Opacity(opacity: .35 + .65 * c.value, child: const OmegaLogo(size: 64, stroke: 6)),
  );
}

class _Waiting extends StatelessWidget {
  final ServerApi api;
  final bool blocked;
  final VoidCallback? onChange, onLocal;
  const _Waiting({required this.api, required this.blocked, this.onChange, this.onLocal});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      children: [
        const AccentGlow(),
        Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  blocked ? const OmegaLogo(size: 80, stroke: 5, color: OC.bad) : const _Pulse(),
                  const SizedBox(height: 26),
                  Text(
                    blocked ? 'Bu cihaz engellendi' : 'Onay bekleniyor',
                    style: display(26, w: FontWeight.w600),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    blocked ? 'Sunucu bilgisayarında kontrol paneli → Cihazlar sayfasından bu cihaza tekrar izin verebilirsin.' : 'Sunucu bilgisayarında kontrol panelini aç, Cihazlar sayfasında bu cihaz için "İzin ver"e bas. Onaylanınca kütüphane kendiliğinden açılır.',
                    textAlign: TextAlign.center,
                    style: body(15, c: OC.dim),
                  ),
                  const SizedBox(height: 22),
                  Chip2('${api.me.name} · ${api.base.replaceFirst('http://', '')}', icon: Icons.devices_rounded),
                  if (onChange != null || onLocal != null) ...[
                    const SizedBox(height: 22),
                    Wrap(alignment: WrapAlignment.center, spacing: 10, runSpacing: 10, children: [
                      if (onLocal != null) OButton('Yerelden devam et', icon: Icons.phone_android_rounded, onTap: onLocal!),
                      if (onChange != null) OButton('Başka sunucu seç', icon: Icons.swap_horiz_rounded, onTap: onChange!),
                    ]),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

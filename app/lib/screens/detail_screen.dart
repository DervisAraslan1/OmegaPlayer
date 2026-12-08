import 'package:flutter/material.dart';

import '../accent.dart';
import '../api.dart';
import '../catalog.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'home_screen.dart';
import 'player_screen.dart';

/// Film/dizi ayrıntısı: afiş karttan uçarak gelir, dizide sezon ve bölüm listesi.
class DetailScreen extends StatefulWidget {
  final ServerApi api;
  final Entry entry;
  final String heroTag;
  const DetailScreen({super.key, required this.api, required this.entry, required this.heroTag});
  @override
  State<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends State<DetailScreen> {
  late int season;

  @override
  void initState() {
    super.initState();
    final e = widget.entry;
    season = e.isShow ? (e.nextEpisode.season ?? 0) : 0;
    final src = e.poster ?? e.backdrop;
    if (src != null) accentFor(widget.api.img(src)).then((c) => accentNotifier.value = c);
  }

  Future<void> _play(MediaItem it, {double? at}) async {
    final queue = widget.entry.isShow ? widget.entry.episodes : <MediaItem>[];
    await openPlayer(context, widget.api, it, start: at ?? it.progressSec, queue: queue);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    final p = e.primary;
    final size = MediaQuery.sizeOf(context);
    final narrow = size.width < 760;
    final g = gutter(context);
    final bh = (size.height * .62).clamp(320.0, 720.0);
    final pw = narrow ? 128.0 : 236.0;
    final resume = p.resumable;

    final poster = Hero(
      tag: widget.heroTag,
      child: Container(
        width: pw,
        height: e.poster != null || !narrow ? pw * 1.5 : pw * 9 / 16,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(color: Colors.black.withValues(alpha: .9), blurRadius: 60, offset: const Offset(0, 30), spreadRadius: -20),
            BoxShadow(color: accentNotifier.value.withValues(alpha: .35), blurRadius: 90, offset: const Offset(0, 30), spreadRadius: -30),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: NetImage(widget.api.img(e.poster ?? e.wide), fallbackTitle: e.title),
      ),
    );

    final info = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 8, runSpacing: 6, children: [
        Chip2(p.libraryName, icon: Icons.dns_rounded),
        if (p.quality.isNotEmpty) Chip2([p.quality, p.codecLabel].where((s) => s.isNotEmpty).join(' · '), accent: true),
        if (p.matched) const Chip2('TMDB ile eşleşti', icon: Icons.check_rounded),
        if (p.isClip) Chip2('Kapak ${fmtTime(p.thumbAt)} karesinden', icon: Icons.auto_fix_high_rounded),
        if (p.isAmbient) const Chip2('Ambiyans · döngü', icon: Icons.all_inclusive_rounded),
      ]),
      const SizedBox(height: 16),
      Text(e.title, style: display(narrow ? 30 : (size.width * .045).clamp(34.0, 68.0), h: .98, ls: -.035)),
      if (p.isClip) ...[const SizedBox(height: 8), Text(p.file, style: mono(13))],
      const SizedBox(height: 14),
      MetaRow(item: p, show: e.isShow ? e : null),
      if (e.overview.isNotEmpty) ...[
        const SizedBox(height: 16),
        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 680), child: Text(e.overview, style: body(15.5, c: const Color(0xFFCDD0DC)))),
      ],
      const SizedBox(height: 26),
      Wrap(spacing: 12, runSpacing: 10, children: [
        OButton(resume ? 'Devam et' : 'Oynat',
            primary: true,
            autofocus: true,
            icon: Icons.play_arrow_rounded,
            trailing: e.isShow ? p.episodeCode : (resume ? fmtTime(p.progressSec) : null),
            onTap: () => _play(p)),
        if (resume) OButton('Baştan başlat', icon: Icons.replay_rounded, onTap: () => _play(p, at: 0)),
      ]),
      if (resume) ...[
        const SizedBox(height: 14),
        Row(children: [
          SizedBox(
            width: 180,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: p.progress, minHeight: 4, backgroundColor: Colors.white.withValues(alpha: .15), color: accentNotifier.value),
            ),
          ),
          const SizedBox(width: 12),
          Text('${fmtTime(p.progressSec)} / ${fmtTime(p.durationSec)} · ${fmtDur(p.remaining)} kaldı', style: body(13, c: OC.dim)),
        ]),
      ],
    ]);

    return BackKeys(
      onBack: () => Navigator.of(context).maybePop(),
      child: Scaffold(
        body: Stack(children: [
          const AccentGlow(),
          CustomScrollView(slivers: [
            SliverToBoxAdapter(
              child: Stack(children: [
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: bh,
                  child: Stack(fit: StackFit.expand, children: [
                    NetImage(widget.api.img(e.backdrop), fallbackTitle: e.title, alignment: const Alignment(.3, -.4)),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [OC.bg, OC.bg.withValues(alpha: .55), OC.bg.withValues(alpha: .15)],
                          stops: const [0, .45, 1],
                        ),
                      ),
                    ),
                  ]),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(g, bh * (narrow ? .42 : .48), g, 0),
                  child: narrow
                      ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [poster, const SizedBox(height: 22), info])
                      : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [poster, const SizedBox(width: 48), Expanded(child: info)]),
                ),
              ]),
            ),
            if (e.isShow) ..._episodes(e, g, narrow),
            const SliverToBoxAdapter(child: SizedBox(height: 90)),
          ]),
          Positioned(
            top: MediaQuery.paddingOf(context).top + 16,
            left: g - 8,
            child: _RoundBtn(icon: Icons.arrow_back_rounded, onTap: () => Navigator.of(context).maybePop()),
          ),
        ]),
      ),
    );
  }

  List<Widget> _episodes(Entry e, double g, bool narrow) {
    final seasons = e.episodes.map((x) => x.season ?? 0).toSet().toList()..sort();
    final eps = e.episodes.where((x) => (x.season ?? 0) == season).toList();
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(g, 46, g, 14),
          child: Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('BÖLÜMLER', style: label(12)),
            const SizedBox(width: 8),
            if (seasons.length > 1)
              for (final s in seasons)
                OButton(s == 0 ? 'Diğer' : '$s. sezon', small: true, primary: s == season, onTap: () => setState(() => season = s)),
          ]),
        ),
      ),
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: g),
        sliver: SliverList.separated(
          itemCount: eps.length,
          separatorBuilder: (_, __) => const SizedBox(height: 6),
          itemBuilder: (_, k) => _EpisodeRow(item: eps[k], api: widget.api, narrow: narrow, onTap: () => _play(eps[k])),
        ),
      ),
    ];
  }
}

class _EpisodeRow extends StatefulWidget {
  final MediaItem item;
  final ServerApi api;
  final bool narrow;
  final VoidCallback onTap;
  const _EpisodeRow({required this.item, required this.api, required this.narrow, required this.onTap});
  @override
  State<_EpisodeRow> createState() => _EpisodeRowState();
}

class _EpisodeRowState extends State<_EpisodeRow> {
  bool on = false;
  @override
  Widget build(BuildContext context) {
    final it = widget.item;
    final tw = widget.narrow ? 132.0 : 220.0;
    return FocusableActionDetector(
      onShowFocusHighlight: (v) {
        setState(() => on = v);
        if (v) Scrollable.ensureVisible(context, alignment: .5, duration: const Duration(milliseconds: 300));
      },
      onShowHoverHighlight: (v) => setState(() => on = v),
      mouseCursor: SystemMouseCursors.click,
      actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap())},
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: on ? Colors.white.withValues(alpha: .05) : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: on ? accentNotifier.value.withValues(alpha: .6) : Colors.transparent),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: tw,
              height: tw * 9 / 16,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(11)),
              clipBehavior: Clip.antiAlias,
              child: Stack(fit: StackFit.expand, children: [
                NetImage(widget.api.img(it.thumbUrl ?? it.backdropUrl), fallbackTitle: it.episodeTitle ?? it.title),
                const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Color(0xAA000000)]))),
                Positioned(left: 8, bottom: 6, child: Text('${it.episode ?? ''}', style: display(24))),
                if (on) const Center(child: Icon(Icons.play_circle_fill_rounded, size: 42, color: Colors.white)),
                if (it.progress > 0)
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 4,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(value: it.progress, minHeight: 3, backgroundColor: Colors.white24, color: accentNotifier.value),
                    ),
                  ),
              ]),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(it.episodeTitle?.isNotEmpty == true ? it.episodeTitle! : '${it.episode}. bölüm', style: body(15, w: FontWeight.w800)),
                const SizedBox(height: 2),
                Text([fmtDur(it.durationSec), if (it.progressSec > 5) 'Kaldığın yer ${fmtTime(it.progressSec)}'].join(' · '), style: body(12.5, c: OC.faint)),
                if (!widget.narrow && it.overview.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(it.overview, maxLines: 2, overflow: TextOverflow.ellipsis, style: body(13.5, c: OC.dim)),
                ],
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _RoundBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _RoundBtn({required this.icon, required this.onTap});
  @override
  Widget build(BuildContext context) => Material(
        color: Colors.black.withValues(alpha: .45),
        shape: const CircleBorder(side: BorderSide(color: OC.line2)),
        child: IconButton(onPressed: onTap, icon: Icon(icon, color: OC.fg), tooltip: 'Geri'),
      );
}

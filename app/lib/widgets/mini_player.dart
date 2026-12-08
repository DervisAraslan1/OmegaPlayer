import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../playback.dart';
import '../screens/player_screen.dart';
import '../theme.dart';

/// Tam ekrandan çıkınca alt köşede süren küçük oynatıcı (YouTube/Netflix gibi).
/// Dokun → tam ekran, ✕ ya da yana kaydır → kapat. MaterialApp.builder içinde, tüm sayfaların üstünde durur.
class MiniPlayerHost extends StatelessWidget {
  const MiniPlayerHost({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Playback.I,
        builder: (context, _) {
          final pb = Playback.I;
          final show = pb.active && pb.mini;
          final size = MediaQuery.sizeOf(context);
          final pad = MediaQuery.paddingOf(context);
          final w = size.width > 900 ? 380.0 : (size.width * .64).clamp(220.0, 340.0);
          return Stack(
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 380),
                curve: Curves.easeOutCubic,
                right: 12,
                bottom: show ? pad.bottom + 14 : -w,
                width: w,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 250),
                  opacity: show ? 1 : 0,
                  child: show ? _MiniCard(key: ValueKey(pb.item.id), width: w) : const SizedBox.shrink(),
                ),
              ),
            ],
          );
        },
      );
}

class _MiniCard extends StatelessWidget {
  final double width;
  const _MiniCard({super.key, required this.width});

  @override
  Widget build(BuildContext context) {
    final pb = Playback.I;
    final dur = pb.item.durationSec;
    final f = dur > 0 ? (pb.pos / dur).clamp(0.0, 1.0) : 0.0;
    return Dismissible(
      key: const ValueKey('mini'),
      direction: DismissDirection.horizontal,
      onDismissed: (_) => pb.stop(),
      child: Material(
        color: OC.card,
        elevation: 14,
        shadowColor: Colors.black,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: pb.glow.withValues(alpha: .45)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              onTap: expandPlayer,
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const ColoredBox(color: Colors.black),
                    Video(controller: pb.vc, controls: NoVideoControls, fill: Colors.black),
                    if (pb.buffering) const Center(child: SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.5))),
                  ],
                ),
              ),
            ),
            // İlerleme çizgisi
            Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: f,
                child: Container(height: 3, color: pb.glow),
              ),
            ),
            SizedBox(
              height: 50,
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: expandPlayer,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(pb.item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: body(13, w: FontWeight.w700)),
                            Text(
                              pb.item.isShow ? pb.item.episodeCode : '${fmtTime(pb.pos)} / ${fmtTime(dur)}',
                              maxLines: 1,
                              style: body(11, c: OC.dim),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  _btn(pb.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, pb.toggle),
                  _btn(Icons.close_rounded, pb.stop),
                  const SizedBox(width: 4),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _btn(IconData i, VoidCallback f) => InkResponse(
        onTap: f,
        radius: 22,
        child: SizedBox(width: 42, height: 50, child: Icon(i, color: Colors.white, size: 24)),
      );
}

/// Android yüzen penceresindeyken (resim içinde resim) yalnızca video görünür.
class PipView extends StatelessWidget {
  const PipView({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Playback.I,
        builder: (context, _) => ColoredBox(
          color: Colors.black,
          child: Playback.I.active ? Video(controller: Playback.I.vc, controls: NoVideoControls, fill: Colors.black) : const SizedBox.expand(),
        ),
      );
}

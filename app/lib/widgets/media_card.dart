import 'package:flutter/material.dart';

import '../accent.dart';
import '../catalog.dart';
import '../theme.dart';
import 'common.dart';

/// Afiş ya da geniş kart: fareyle eğilir ve parlar, TV kumandasında büyüyüp ışık halesi alır.
class MediaCard extends StatefulWidget {
  final Entry entry;
  final bool wide;
  final double width;
  final String heroTag;
  final String Function(String?) img;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  const MediaCard({super.key, required this.entry, required this.wide, required this.width, required this.heroTag, required this.img, required this.onTap, this.onLongPress});

  @override
  State<MediaCard> createState() => _MediaCardState();
}

class _MediaCardState extends State<MediaCard> {
  bool hover = false, focus = false;
  Offset tilt = Offset.zero, glare = const Offset(.5, 0);
  Color color = OC.accent;

  @override
  void initState() {
    super.initState();
    final e = widget.entry;
    final src = e.poster ?? e.wide;
    if (src != null) {
      accentFor(widget.img(src)).then((c) {
        if (mounted) setState(() => color = c);
      });
    }
  }

  void _active(bool v) {
    if (v) accentNotifier.value = color;
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    final w = widget.width, h = widget.wide ? w * 9 / 16 : w * 3 / 2;
    final src = widget.wide ? (e.wide ?? e.poster) : (e.poster ?? e.wide);
    final scale = focus ? 1.1 : (hover ? 1.04 : 1.0);
    final m = Matrix4.identity()
      ..setEntry(3, 2, .0012)
      ..rotateX(-tilt.dy * .2)
      ..rotateY(tilt.dx * .28);

    return FocusableActionDetector(
      onShowFocusHighlight: (v) {
        setState(() => focus = v);
        _active(v);
        if (v) Scrollable.ensureVisible(context, alignment: .5, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
      },
      onShowHoverHighlight: (v) {
        setState(() {
          hover = v;
          if (!v) tilt = Offset.zero;
        });
        _active(v);
      },
      mouseCursor: SystemMouseCursors.click,
      actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap())},
      child: GestureDetector(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: MouseRegion(
          onHover: (ev) {
            final x = ev.localPosition.dx / w, y = ev.localPosition.dy / h;
            setState(() {
              tilt = Offset((x - .5).clamp(-.5, .5), (y - .5).clamp(-.5, .5));
              glare = Offset(x, y);
            });
          },
          child: SizedBox(
            width: w,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              AnimatedScale(
                scale: scale,
                duration: const Duration(milliseconds: 380),
                curve: Curves.easeOutCubic,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 380),
                  curve: Curves.easeOutCubic,
                  transform: hover ? m : Matrix4.identity(),
                  transformAlignment: Alignment.center,
                  width: w,
                  height: h,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: focus ? Border.all(color: OC.fg, width: 3) : null,
                    boxShadow: [
                      BoxShadow(color: Colors.black.withValues(alpha: .7), blurRadius: 24, offset: const Offset(0, 12), spreadRadius: -10),
                      if (hover || focus) BoxShadow(color: color.withValues(alpha: focus ? .65 : .5), blurRadius: focus ? 60 : 44, spreadRadius: focus ? 4 : -6, offset: Offset(0, focus ? 0 : 18)),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(focus ? 11 : 14),
                    child: Stack(fit: StackFit.expand, children: [
                      Hero(tag: widget.heroTag, child: NetImage(src == null ? null : widget.img(src), fallbackTitle: e.title)),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: [.45, 1], colors: [Colors.transparent, Color(0xC7000000)]),
                        ),
                      ),
                      if (!widget.wide && e.showTitleOnPoster)
                        Positioned(
                          left: 12,
                          right: 12,
                          bottom: 13,
                          child: Text(e.title.toUpperCase(), maxLines: 3, overflow: TextOverflow.ellipsis, style: display(w * .105, h: .95, ls: -.02)),
                        ),
                      if (e.fileTag != null)
                        Positioned(
                          left: 9,
                          top: 9,
                          right: 9,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                              decoration: BoxDecoration(color: Colors.black.withValues(alpha: .55), borderRadius: BorderRadius.circular(6)),
                              child: Text(e.fileTag!, maxLines: 1, overflow: TextOverflow.ellipsis, style: mono(10.5, c: Colors.white)),
                            ),
                          ),
                        ),
                      if (e.progress > 0)
                        Positioned(
                          left: 10,
                          right: 10,
                          bottom: 10,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: Stack(children: [
                              Container(height: 4, color: Colors.white.withValues(alpha: .2)),
                              FractionallySizedBox(
                                widthFactor: e.progress,
                                child: Container(height: 4, decoration: BoxDecoration(color: color, boxShadow: [BoxShadow(color: color, blurRadius: 10)])),
                              ),
                            ]),
                          ),
                        ),
                      IgnorePointer(
                        child: AnimatedOpacity(
                          opacity: hover ? 1 : 0,
                          duration: const Duration(milliseconds: 300),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                center: Alignment(glare.dx * 2 - 1, glare.dy * 2 - 1),
                                radius: .9,
                                colors: [Colors.white.withValues(alpha: .22), Colors.transparent],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
              const SizedBox(height: 11),
              Text(e.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: body(14, w: FontWeight.w700)),
              Text(e.meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: body(12, c: OC.faint)),
            ]),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../local_thumb.dart';
import '../theme.dart';

/// Ağ görseli; yoksa ya da yüklenemezse başlıktan renkli zemin.
class NetImage extends StatelessWidget {
  final String? url;
  final String fallbackTitle;
  final BoxFit fit;
  final Alignment alignment;
  const NetImage(this.url, {super.key, this.fallbackTitle = '', this.fit = BoxFit.cover, this.alignment = Alignment.center});

  @override
  Widget build(BuildContext context) {
    final ph = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [hueColor(fallbackTitle), hueColor('$fallbackTitle!', l: .1)]),
      ),
    );
    if (url == null) return ph;
    return Image(
      image: imageFor(url!),
      fit: fit,
      width: double.infinity,
      height: double.infinity,
      alignment: alignment,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => ph,
      frameBuilder: (_, child, frame, sync) => sync
          ? child
          : AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: const Duration(milliseconds: 450), curve: Curves.easeOut, child: child),
    );
  }
}

/// Uygulamanın ana düğmesi; fare, dokunma ve TV kumandasıyla çalışır.
class OButton extends StatefulWidget {
  final String text;
  final IconData? icon;
  final VoidCallback onTap;
  final bool primary, autofocus, small;
  final String? trailing;
  const OButton(this.text, {super.key, this.icon, required this.onTap, this.primary = false, this.autofocus = false, this.small = false, this.trailing});

  @override
  State<OButton> createState() => _OButtonState();
}

class _OButtonState extends State<OButton> {
  bool hover = false, focus = false;

  @override
  Widget build(BuildContext context) {
    final on = hover || focus;
    final h = widget.small ? 40.0 : 50.0;
    return FocusableActionDetector(
      autofocus: widget.autofocus,
      onShowHoverHighlight: (v) => setState(() => hover = v),
      onShowFocusHighlight: (v) => setState(() => focus = v),
      mouseCursor: SystemMouseCursors.click,
      actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap())},
      child: GestureDetector(
        onTap: widget.onTap,
        child: ValueListenableBuilder<Color>(
          valueListenable: accentNotifier,
          builder: (_, acc, __) => AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            height: h,
            padding: EdgeInsets.symmetric(horizontal: widget.small ? 16 : 24),
            transform: Matrix4.translationValues(0, on ? -2 : 0, 0),
            decoration: BoxDecoration(
              color: widget.primary ? OC.fg : Colors.white.withValues(alpha: on ? .18 : .1),
              borderRadius: BorderRadius.circular(13),
              // Ana düğme beyaz: beyaz odak çerçevesi görünmez, vurgu rengiyle kalın çerçeve (TV kumandası).
              border: Border.all(
                color: focus ? (widget.primary ? acc : OC.fg) : (widget.primary ? Colors.transparent : Colors.white.withValues(alpha: .14)),
                width: focus ? (widget.primary ? 3 : 2) : 1,
              ),
              boxShadow: [
                if (widget.primary) BoxShadow(color: acc.withValues(alpha: on ? .75 : .45), blurRadius: on ? 40 : 28, offset: const Offset(0, 12), spreadRadius: -10),
              ],
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (widget.icon != null) ...[Icon(widget.icon, size: 20, color: widget.primary ? const Color(0xFF0A0B10) : OC.fg), const SizedBox(width: 10)],
              Text(widget.text, style: body(widget.small ? 14 : 15, w: FontWeight.w800, c: widget.primary ? const Color(0xFF0A0B10) : OC.fg)),
              if (widget.trailing != null) ...[
                const SizedBox(width: 8),
                Text(widget.trailing!, style: body(14, w: FontWeight.w600, c: (widget.primary ? const Color(0xFF0A0B10) : OC.fg).withValues(alpha: .6))),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

class Chip2 extends StatelessWidget {
  final String text;
  final IconData? icon;
  final bool accent;
  const Chip2(this.text, {super.key, this.icon, this.accent = false});
  @override
  Widget build(BuildContext context) {
    final c = accent ? accentNotifier.value : OC.fg;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .07),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: accent ? c.withValues(alpha: .45) : OC.line2),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 14, color: c), const SizedBox(width: 6)],
        Text(text, style: body(12, w: FontWeight.w700, c: c)),
      ]),
    );
  }
}

/// Arka planda vurgu rengiyle yavaşça değişen ışıma.
class AccentGlow extends StatelessWidget {
  const AccentGlow({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Color>(
        valueListenable: accentNotifier,
        builder: (_, c, __) => TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: c),
          duration: const Duration(milliseconds: 1400),
          builder: (_, v, __) => DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(center: const Alignment(.6, 1.2), radius: 1.1, colors: [(v ?? c).withValues(alpha: .16), Colors.transparent]),
            ),
            child: const SizedBox.expand(),
          ),
        ),
      );
}

/// Geri tuşu / Esc ile kapanan ekranlar için.
class BackKeys extends StatelessWidget {
  final Widget child;
  final VoidCallback onBack;
  const BackKeys({super.key, required this.child, required this.onBack});
  @override
  Widget build(BuildContext context) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): onBack,
          const SingleActivator(LogicalKeyboardKey.goBack): onBack,
          const SingleActivator(LogicalKeyboardKey.browserBack): onBack,
        },
        child: child,
      );
}

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import 'api.dart';
import 'pip.dart';
import 'share_server.dart';
import 'playback.dart';
import 'screens/connect_screen.dart';
import 'screens/home_screen.dart';
import 'theme.dart';
import 'widgets/mini_player.dart';
import 'widgets/omega_logo.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await Pip.init();
  // TV kumandayla kullanılır: odak çerçevesi her zaman görünsün (Android kendini dokunmatik sanıyor).
  if (Pip.tv) FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
  // Telefonu TV'ye sunucu olarak açma (Ayarlar'da açıksa).
  unawaited(ShareServer.I.autoStart());
  runApp(const OmegaApp());
}

class OmegaApp extends StatelessWidget {
  const OmegaApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Omega Player',
        debugShowCheckedModeBanner: false,
        theme: omegaTheme(),
        shortcuts: {
          ...WidgetsApp.defaultShortcuts,
          const SingleActivator(LogicalKeyboardKey.select): const ActivateIntent(),
          const SingleActivator(LogicalKeyboardKey.enter): const ActivateIntent(),
        },
        navigatorKey: Playback.navigatorKey,
        // Mini oynatıcı tüm sayfaların üstünde; Android yüzen penceresinde yalnız video.
        // Sayfalar Offstage'de kalır, böylece pencereden dönünce gezinme durumu kaybolmaz.
        builder: (context, child) => ValueListenableBuilder<bool>(
          valueListenable: Pip.active,
          builder: (context, pip, _) => Stack(
            fit: StackFit.expand,
            children: [
              Offstage(offstage: pip, child: child),
              if (!pip) const MiniPlayerHost(),
              if (pip) const PipView(),
            ],
          ),
        ),
        home: const BootScreen(),
      );
}

/// Açılış: kayıtlı sunucuya bağlanmayı dener, yoksa sunucu arama ekranına geçer.
class BootScreen extends StatefulWidget {
  const BootScreen({super.key});
  @override
  State<BootScreen> createState() => _BootScreenState();
}

class _BootScreenState extends State<BootScreen> with SingleTickerProviderStateMixin {
  late final AnimationController draw = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..forward();

  @override
  void initState() {
    super.initState();
    _boot();
  }

  @override
  void dispose() {
    draw.dispose();
    super.dispose();
  }

  Future<void> _boot() async {
    final me = await Identity.load();
    ServerApi? api;
    String? msg;
    if (kIsWeb) {
      api = ServerApi(Uri.base.origin, me);
    } else {
      // '' = sunucusuz kullanım. Kayıtlı sunucu kapalı olsa da ana sayfa açılır (telefon videolarıyla).
      final saved = await Identity.savedServer();
      if (saved != null) api = ServerApi(saved, me);
    }
    await Future<void>.delayed(const Duration(milliseconds: 1200)); // açılış çizimi bitsin
    if (!mounted) return;
    Navigator.of(context).pushReplacement(PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 800),
      pageBuilder: (_, a, __) => FadeTransition(
        opacity: CurvedAnimation(parent: a, curve: Curves.easeOut),
        child: api != null ? HomeScreen(api: api) : ConnectScreen(me: me, message: msg),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFF040509),
        body: Center(
          child: AnimatedBuilder(
            animation: draw,
            builder: (_, __) => Column(mainAxisSize: MainAxisSize.min, children: [
              OmegaLogo(size: 150, stroke: 4.5, progress: Curves.easeInOutCubic.transform(draw.value)),
              const SizedBox(height: 26),
              Opacity(
                opacity: Curves.easeOut.transform(((draw.value - .55) / .45).clamp(0.0, 1.0)),
                child: Text('OMEGA PLAYER', style: display(14, w: FontWeight.w500, ls: .6)),
              ),
            ]),
          ),
        ),
      );
}

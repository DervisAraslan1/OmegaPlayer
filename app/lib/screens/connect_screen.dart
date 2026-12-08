import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../api.dart';
import '../pip.dart';
import '../discovery.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/omega_logo.dart';
import 'home_screen.dart';

/// Ağdaki Omega sunucusunu bulur; bulunamazsa adres elle girilir.
class ConnectScreen extends StatefulWidget {
  final Identity me;
  final String? message;
  const ConnectScreen({super.key, required this.me, this.message});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> with SingleTickerProviderStateMixin {
  late final AnimationController logo = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))..repeat();
  final ctl = TextEditingController();
  bool searching = true, connecting = false;
  List<FoundServer> found = [];
  String? err;

  @override
  void initState() {
    super.initState();
    err = widget.message;
    _search();
  }

  @override
  void dispose() {
    logo.dispose();
    ctl.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() => searching = true);
    final r = await discoverServers();
    if (!mounted) return;
    setState(() {
      found = r;
      searching = false;
    });
  }

  Future<void> _connect(String raw) async {
    var url = raw.trim();
    if (url.isEmpty) return;
    if (!url.startsWith('http')) url = 'http://$url';
    final u = Uri.tryParse(url);
    if (u == null || u.host.isEmpty) {
      setState(() => err = 'Adres anlaşılamadı.');
      return;
    }
    if (!u.hasPort) url = '${u.scheme}://${u.host}:8420';
    setState(() {
      connecting = true;
      err = null;
    });
    final p = await ServerApi.ping(url);
    if (!mounted) return;
    if (p == null) {
      setState(() {
        connecting = false;
        err = '$url adresinde Omega sunucusuna ulaşılamadı. Sunucunun açık olduğundan ve aynı ağda olduğundan emin ol.';
      });
      return;
    }
    await Identity.saveServer(url);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 700),
      pageBuilder: (_, a, __) => FadeTransition(opacity: a, child: HomeScreen(api: ServerApi(url, widget.me))),
    ));
  }

  /// Sunucu olmadan: yalnız telefondaki videolar (Ayarlar'dan klasör seçilir).
  Future<void> _offline() async {
    await Identity.saveServer('');
    if (!mounted) return;
    Navigator.of(context).pushReplacement(PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 700),
      pageBuilder: (_, a, __) => FadeTransition(opacity: a, child: HomeScreen(api: ServerApi('', widget.me))),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(children: [
        const AccentGlow(),
        Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Center(
                  child: AnimatedBuilder(
                    animation: logo,
                    builder: (_, __) => OmegaLogo(size: 92, stroke: 5, progress: searching ? Curves.easeInOutCubic.transform(logo.value) : 1),
                  ),
                ),
                const SizedBox(height: 28),
                Text(searching ? 'Sunucu aranıyor' : (found.isEmpty ? 'Sunucu bulunamadı' : 'Sunucu bulundu'),
                    textAlign: TextAlign.center, style: display(26, w: FontWeight.w600)),
                const SizedBox(height: 10),
                Text(
                  searching
                      ? 'Ev ağındaki Omega sunucusu aranıyor…'
                      : found.isEmpty
                          ? 'Sunucu bilgisayarında Omega sunucusu açık olmalı. Adresi panelin Genel bakış sayfasında görebilirsin.'
                          : 'Bağlanmak için seç.',
                  textAlign: TextAlign.center,
                  style: body(14.5, c: OC.dim),
                ),
                const SizedBox(height: 26),
                for (var i = 0; i < found.length; i++) ...[
                  _ServerTile(server: found[i], autofocus: i == 0, onTap: () => _connect(found[i].url)),
                  const SizedBox(height: 10),
                ],
                if (!searching) ...[
                  const SizedBox(height: 10),
                  Text('Adresi elle gir', style: body(12.5, w: FontWeight.w700, c: OC.dim)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: ctl,
                    // TV'de kendiliğinden seçilirse ekran klavyesi hemen açılıyor; odak Bağlan'da başlasın.
                    autofocus: found.isEmpty && !kIsWeb && !Pip.tv,
                    onSubmitted: _connect,
                    style: mono(15, c: OC.fg),
                    decoration: InputDecoration(
                      hintText: '192.168.1.24',
                      hintStyle: mono(15, c: OC.faint),
                      filled: true,
                      fillColor: Colors.black.withValues(alpha: .35),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: OC.line2)),
                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: OC.accent, width: 1.5)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(spacing: 10, runSpacing: 10, children: [
                    OButton(connecting ? 'Bağlanıyor…' : 'Bağlan', primary: true, icon: Icons.link_rounded, autofocus: Pip.tv && found.isEmpty, onTap: () => _connect(ctl.text)),
                    OButton('Tekrar ara', icon: Icons.refresh_rounded, onTap: _search),
                  ]),
                ],
                if (err != null) ...[
                  const SizedBox(height: 16),
                  Text(err!, textAlign: TextAlign.center, style: body(13.5, c: OC.bad)),
                ],
                // Sunucu aranırken de görünür: sunucuya bağlanmadan telefondaki videolarla devam.
                if (!kIsWeb) ...[
                  const SizedBox(height: 22),
                  const Divider(color: OC.line),
                  const SizedBox(height: 14),
                  Text('Sunucuya bağlanmadan bu telefondaki videoları izleyebilirsin.', textAlign: TextAlign.center, style: body(13.5, c: OC.dim)),
                  const SizedBox(height: 10),
                  Center(child: OButton('Yerelden devam et', icon: Icons.phone_android_rounded, onTap: _offline)),
                ],
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}

class _ServerTile extends StatefulWidget {
  final FoundServer server;
  final bool autofocus;
  final VoidCallback onTap;
  const _ServerTile({required this.server, required this.autofocus, required this.onTap});
  @override
  State<_ServerTile> createState() => _ServerTileState();
}

class _ServerTileState extends State<_ServerTile> {
  bool on = false;
  @override
  Widget build(BuildContext context) => FocusableActionDetector(
        autofocus: widget.autofocus,
        onShowFocusHighlight: (v) => setState(() => on = v),
        onShowHoverHighlight: (v) => setState(() => on = v),
        mouseCursor: SystemMouseCursors.click,
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap())},
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: on ? OC.accent.withValues(alpha: .1) : OC.card,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: on ? OC.accent : OC.line, width: on ? 1.5 : 1),
            ),
            child: Row(children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: OC.accent.withValues(alpha: .12), borderRadius: BorderRadius.circular(12)),
                child: const Icon(Icons.dns_rounded, color: OC.accent),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(widget.server.name, style: body(15.5, w: FontWeight.w800)),
                  Text(widget.server.url.replaceFirst('http://', ''), style: mono(12.5)),
                ]),
              ),
              const Icon(Icons.chevron_right_rounded, color: OC.dim),
            ]),
          ),
        ),
      );
}

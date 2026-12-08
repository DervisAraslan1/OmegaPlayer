// Uygulama simgesini uygulamanın kendi Ω çiziminden üretir:
//   flutter test tool/render_icon_test.dart  →  assets/icon/icon.png, foreground.png
// Sonra: dart run flutter_launcher_icons
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omega_player/theme.dart';
import 'package:omega_player/widgets/omega_logo.dart';

Future<void> _render(WidgetTester t, Widget w, String path) async {
  final key = GlobalKey();
  await t.pumpWidget(Directionality(
    textDirection: TextDirection.ltr,
    child: Center(child: RepaintBoundary(key: key, child: SizedBox(width: 1024, height: 1024, child: w))),
  ));
  final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final bytes = await t.runAsync(() async {
    final img = await b.toImage();
    final d = await img.toByteData(format: ui.ImageByteFormat.png);
    return d!.buffer.asUint8List();
  });
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(bytes!);
}

void main() {
  testWidgets('simge', (t) async {
    t.view.physicalSize = const Size(1024, 1024);
    t.view.devicePixelRatio = 1;
    // Tam simge (eski Android, Windows, web): koyu zemin, ortada sıcak ışıma.
    await _render(
      t,
      const DecoratedBox(
        decoration: BoxDecoration(gradient: RadialGradient(radius: .8, colors: [Color(0xFF2B1B0E), OC.bg])),
        child: Center(child: OmegaLogo(size: 600, stroke: 11)),
      ),
      'assets/icon/icon.png',
    );
    // Uyarlanır simge ön katmanı (Android 8+): şeffaf, güvenli alanda kalacak kadar küçük.
    await _render(t, const Center(child: OmegaLogo(size: 470, stroke: 11)), 'assets/icon/foreground.png');
  });
}

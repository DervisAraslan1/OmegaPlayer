import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'local_media.dart';
import 'theme.dart';

final Map<String, Future<Color>> _cache = {};

/// Afişin en canlı rengini çıkarır; arayüzün vurgu rengi buradan gelir.
Future<Color> accentFor(String? url) {
  if (url == null) return Future.value(OC.accent);
  return _cache.putIfAbsent(url, () async {
    try {
      if (url.startsWith(localThumbPrefix)) {
        final b = await localThumbBytes(url.substring(localThumbPrefix.length));
        return b == null ? OC.accent : await colorFromBytes(b);
      }
      final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
      if (r.statusCode != 200) return OC.accent;
      return await colorFromBytes(r.bodyBytes);
    } catch (_) {
      return OC.accent;
    }
  });
}

Future<Color> colorFromBytes(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes, targetWidth: 32);
  final frame = await codec.getNextFrame();
  final img = frame.image;
  final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  img.dispose();
  if (data == null) return OC.accent;
  return vividAverage(data.buffer.asUint8List());
}

/// Doygun ve parlak piksellere ağırlık veren ortalama, okunur bir parlaklığa sabitlenir.
Color vividAverage(Uint8List rgba) {
  var r = 0.0, g = 0.0, b = 0.0, w = 0.0;
  for (var i = 0; i + 3 < rgba.length; i += 4) {
    final R = rgba[i] / 255, G = rgba[i + 1] / 255, B = rgba[i + 2] / 255;
    final mx = [R, G, B].reduce((a, c) => a > c ? a : c), mn = [R, G, B].reduce((a, c) => a < c ? a : c);
    final sat = mx > 0 ? (mx - mn) / mx : 0.0;
    final k = sat * sat * mx * mx + .001;
    r += R * k;
    g += G * k;
    b += B * k;
    w += k;
  }
  final c = Color.fromARGB(255, (r / w * 255).round(), (g / w * 255).round(), (b / w * 255).round());
  final hsl = HSLColor.fromColor(c);
  return hsl.withSaturation(hsl.saturation.clamp(.6, .92)).withLightness(hsl.lightness.clamp(.62, .7)).toColor();
}

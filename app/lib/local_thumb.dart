import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'local_media.dart';

/// Telefondaki videonun küçük resmi; ağ görselleriyle aynı yerlerde kullanılır.
class LocalThumb extends ImageProvider<LocalThumb> {
  final String assetId;
  const LocalThumb(this.assetId);

  @override
  Future<LocalThumb> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(LocalThumb key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final bytes = await localThumbBytes(assetId);
    if (bytes == null || bytes.isEmpty) throw StateError('Küçük resim yok: $assetId');
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) => other is LocalThumb && other.assetId == assetId;

  @override
  int get hashCode => assetId.hashCode;
}

/// Adres türüne göre görsel kaynağı: `localthumb:` → telefon, diğerleri → ağ.
ImageProvider imageFor(String url) =>
    url.startsWith(localThumbPrefix) ? LocalThumb(url.substring(localThumbPrefix.length)) : NetworkImage(url);

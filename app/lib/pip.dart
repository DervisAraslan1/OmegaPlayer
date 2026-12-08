import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android resim içinde resim (Netflix gibi): video oynarken ana ekrana çıkınca sistem yüzen penceresi.
/// Yerel tarafı android/.../MainActivity.kt. Diğer platformlarda hiçbir şey yapmaz.
class Pip {
  static const _ch = MethodChannel('omega/pip');
  static final ValueNotifier<bool> active = ValueNotifier(false);
  static bool _init = false;
  static bool? _last;

  static bool get _supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Android TV (Mi Stick vb.): kumandayla kullanılır, dokunmatik yok.
  static bool tv = false;

  static Future<void> init() async {
    if (!_supported || _init) return;
    _init = true;
    try {
      tv = await _ch.invokeMethod<bool>('isTv') ?? false;
    } catch (_) {}
    _ch.setMethodCallHandler((c) async {
      if (c.method == 'changed') active.value = c.arguments == true;
    });
  }

  static void setEnabled(bool on) {
    if (!_supported || _last == on) return;
    _last = on;
    _ch.invokeMethod('enable', on).catchError((_) => null);
  }
}

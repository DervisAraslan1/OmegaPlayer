import 'package:flutter/foundation.dart';

/// Web: paylaşım yok.
class ShareServer {
  ShareServer._();
  static final ShareServer I = ShareServer._();
  final ValueNotifier<String?> status = ValueNotifier(null);
  String get name => 'Telefon';
  bool get supported => false;
  Future<bool> get enabled async => false;
  Future<void> autoStart() async {}
  Future<void> setEnabled(bool on) async {}
}

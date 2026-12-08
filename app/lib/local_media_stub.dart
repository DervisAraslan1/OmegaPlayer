import 'dart:typed_data';

/// Web ve desteklenmeyen platformlar: cihaz videosu yok.
const bool localSupported = false;
Future<List<Map<String, dynamic>>> listLocalAlbums() async => const [];
Future<List<Map<String, dynamic>>> scanLocalVideos({Set<String>? albums}) async => const [];
Future<Uint8List?> localThumbBytes(String assetId) async => null;
Future<String?> localMediaUrl(String assetId) async => null;
Future<Map<String, String>?> pickLocalFolder() async => null;
Future<bool> canPickLocalFolder() async => false;
Future<void> releaseLocalFolder(String uri) async {}
Future<List<Map<String, dynamic>>> scanFolderVideos(String uri, String name) async => const [];

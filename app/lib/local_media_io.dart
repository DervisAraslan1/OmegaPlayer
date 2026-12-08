import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

final Map<String, AssetEntity> _assets = {};
final Map<String, Future<Uint8List?>> _thumbs = {};

String _stripExt(String s) {
  final i = s.lastIndexOf('.');
  return i > 0 ? s.substring(0, i) : s;
}

bool get localSupported => Platform.isAndroid;

Future<bool> _permission() async {
  final ps = await PhotoManager.requestPermissionExtend(
    requestOption: const PermissionRequestOption(androidPermission: AndroidPermission(type: RequestType.video, mediaLocation: false)),
  );
  return ps.hasAccess;
}

/// Ayarlar ekranı için: içinde video olan klasörler ({id, name, count}), en kalabalık önce.
/// İzin burada istenir (uygulama açılışında değil).
Future<List<Map<String, dynamic>>> listLocalAlbums() async {
  if (!Platform.isAndroid) return const [];
  try {
    if (!await _permission()) return const [];
    final paths = await PhotoManager.getAssetPathList(type: RequestType.video);
    final out = <Map<String, dynamic>>[];
    for (final p in paths.where((p) => !p.isAll)) {
      final n = await p.assetCountAsync;
      if (n > 0) out.add({'id': p.id, 'name': p.name, 'count': n});
    }
    out.sort((a, b) => (b['count'] as int).compareTo(a['count'] as int));
    return out;
  } catch (_) {
    return const [];
  }
}

/// Seçili klasörlerdeki videolar; her klasör ("Camera", "Download", USB...) ayrı kütüphane olur.
/// İzin yoksa ya da Android değilse boş liste. Dönen kayıtlar MediaItem.fromJson biçiminde.
Future<List<Map<String, dynamic>>> scanLocalVideos({Set<String>? albums}) async {
  if (!Platform.isAndroid || (albums != null && albums.isEmpty)) return const [];
  try {
    if (!await _permission()) return const [];
    final paths = await PhotoManager.getAssetPathList(type: RequestType.video);
    final out = <Map<String, dynamic>>[];
    final seen = <String>{};
    for (final p in paths.where((p) => !p.isAll && (albums == null || albums.contains(p.id)))) {
      final n = await p.assetCountAsync;
      if (n == 0) continue;
      final list = await p.getAssetListRange(start: 0, end: n);
      for (final a in list) {
        if (!seen.add(a.id)) continue;
        _assets[a.id] = a;
        final name = a.title ?? await a.titleAsync;
        out.add({
          'id': 'local:${a.id}',
          'libraryId': 'local:${p.id}',
          'libraryName': p.name,
          'libraryKind': 'yerel',
          'title': _stripExt(name).replaceAll(RegExp(r'[._]+'), ' ').trim(),
          'file': name,
          'kind': 'film',
          'durationSec': a.duration,
          'width': a.width,
          'height': a.height,
          'addedAt': a.createDateTime.millisecondsSinceEpoch,
          'thumbUrl': 'localthumb:${a.id}',
          'localAsset': a.id,
          // Dahili depolamadaki gerçek yol (Android 10+ relativePath "Depo/Film/"). TV'ye paylaşım bunu okur.
          if (a.relativePath != null) 'filePath': '/storage/emulated/0/${a.relativePath!.endsWith('/') ? a.relativePath : '${a.relativePath}/'}$name',
          'webDirect': true,
        });
      }
    }
    return out;
  } catch (_) {
    return const [];
  }
}

Future<AssetEntity?> _asset(String id) async {
  final c = _assets[id];
  if (c != null) return c;
  final a = await AssetEntity.fromId(id);
  if (a != null) _assets[id] = a;
  return a;
}

Future<Uint8List?> localThumbBytes(String assetId) => _thumbs.putIfAbsent(assetId, () async {
      try {
        if (assetId.startsWith(_safPrefix)) return await _saf.invokeMethod<Uint8List>('thumb', {'uri': assetId.substring(_safPrefix.length)});
        return await (await _asset(assetId))?.thumbnailDataWithSize(const ThumbnailSize(512, 288), quality: 85);
      } catch (_) {
        return null;
      }
    });

/// Oynatıcıya verilecek adres (Android'de content:// URI; dosya kopyalanmaz).
Future<String?> localMediaUrl(String assetId) async {
  if (assetId.startsWith(_safPrefix)) return assetId.substring(_safPrefix.length);
  try {
    return await (await _asset(assetId))?.getMediaUrl();
  } catch (_) {
    return null;
  }
}

// ---------------------------------------------------------------- USB bellek / seçilen klasörler (SAF)
// Android'in klasör seçicisiyle eklenen klasörler. MediaStore çoğu telefonda USB belleği görmez.
// Yerel tarafı android/.../FolderAccess.kt (kanal "omega/saf"). Öğe kimliği "saf|<belge uri>".

const _saf = MethodChannel('omega/saf');
const _safPrefix = 'saf|';

/// Sabit kısa kimlik (FNV-1a); String.hashCode çalıştırmalar arasında garanti değil.
String _fnv(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(36);
}

/// Bu cihazda sistem klasör seçicisi var mı (Mi Stick gibi TV'lerde yok).
Future<bool> canPickLocalFolder() async {
  if (!Platform.isAndroid) return false;
  try {
    return await _saf.invokeMethod<bool>('canPick') ?? false;
  } catch (_) {
    return false;
  }
}

/// Sistem klasör seçicisini açar; {uri, name} ya da vazgeçildiyse null.
Future<Map<String, String>?> pickLocalFolder() async {
  if (!Platform.isAndroid) return null;
  try {
    final r = await _saf.invokeMapMethod<String, dynamic>('pick');
    return r == null ? null : {'uri': '${r['uri']}', 'name': '${r['name']}'};
  } catch (_) {
    return null;
  }
}

Future<void> releaseLocalFolder(String uri) async {
  try {
    await _saf.invokeMethod('release', {'uri': uri});
  } catch (_) {}
}

/// Klasördeki videolar (alt klasörler dahil). Bellek takılı değilse boş liste.
/// Süre ve boyut, dosya değişmedikçe önbellekten gelir ('safmeta:<uri>' = "değişme|süreMs|g|y").
Future<List<Map<String, dynamic>>> scanFolderVideos(String uri, String name) async {
  if (!Platform.isAndroid) return const [];
  try {
    final list = await _saf.invokeListMethod<Map>('list', {'uri': uri});
    if (list == null || list.isEmpty) return const [];
    final prefs = await SharedPreferences.getInstance();
    final mod = {for (final f in list) '${f['uri']}': '${f['modified']}'};
    final need = [for (final u in mod.keys) if (prefs.getString('safmeta:$u')?.split('|').first != mod[u]) u];
    for (var i = 0; i < need.length; i += 16) {
      final part = need.sublist(i, i + 16 > need.length ? need.length : i + 16);
      final res = await _saf.invokeListMethod<Map>('probe', {'uris': part}) ?? const [];
      for (final r in res) {
        final u = '${r['uri']}';
        await prefs.setString('safmeta:$u', '${mod[u]}|${r['durationMs']}|${r['width']}|${r['height']}');
      }
    }
    final libId = 'local:saf:${_fnv(uri)}';
    return [
      for (final f in list)
        () {
          final u = '${f['uri']}', n = '${f['name']}';
          final m = (prefs.getString('safmeta:$u') ?? '').split('|');
          int at(int i) => m.length > i ? int.tryParse(m[i]) ?? 0 : 0;
          return <String, dynamic>{
            'id': 'local:saf:${_fnv(u)}',
            'libraryId': libId,
            'libraryName': name,
            'title': _stripExt(n).replaceAll(RegExp(r'[._]+'), ' ').trim(),
            'file': n,
            'kind': 'film',
            'durationSec': at(1) / 1000,
            'width': at(2),
            'height': at(3),
            'addedAt': (f['modified'] as num?)?.toInt() ?? 0,
            'thumbUrl': 'localthumb:$_safPrefix$u',
            'localAsset': '$_safPrefix$u',
            'webDirect': true,
          };
        }(),
    ];
  } catch (_) {
    return const [];
  }
}

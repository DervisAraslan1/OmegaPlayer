import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'util.dart';

class LibraryCfg {
  String id, name, path, kind;
  bool enabled;
  int? lastScan;
  LibraryCfg({required this.id, required this.name, required this.path, required this.kind, this.enabled = true, this.lastScan});

  factory LibraryCfg.fromJson(Map<String, dynamic> j) => LibraryCfg(
        id: '${j['id']}',
        name: '${j['name']}',
        path: '${j['path']}',
        kind: '${j['kind'] ?? 'karisik'}',
        enabled: j['enabled'] != false,
        lastScan: (j['lastScan'] as num?)?.toInt(),
      );

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'path': path, 'kind': kind, 'enabled': enabled, 'lastScan': lastScan};
}

class DeviceCfg {
  String id, name, platform, status, ip;
  int lastSeen;
  DeviceCfg({required this.id, required this.name, required this.platform, required this.status, required this.ip, required this.lastSeen});

  factory DeviceCfg.fromJson(Map<String, dynamic> j) => DeviceCfg(
        id: '${j['id']}',
        name: '${j['name'] ?? 'Cihaz'}',
        platform: '${j['platform'] ?? 'web'}',
        status: '${j['status'] ?? 'pending'}',
        ip: '${j['ip'] ?? ''}',
        lastSeen: (j['lastSeen'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'platform': platform, 'status': status, 'ip': ip, 'lastSeen': lastSeen};
}

/// %APPDATA%\OmegaPlayer\config.json. TMDB anahtarı yalnızca bu yerel dosyada durur.
class Config {
  final File file;
  String serverId = '';
  String serverName = 'OMEGA-PC';
  int port = 8420;
  int? portOverride;
  String transcodeQuality = '1080p';
  bool autostart = false;
  String tmdbKey = '';
  List<LibraryCfg> libraries = [];
  List<DeviceCfg> devices = [];
  Timer? _t;

  Config(this.file);

  int get activePort => portOverride ?? port;

  static Config load(Directory dataDir) {
    final c = Config(File(joinPath(dataDir.path, 'config.json')));
    if (c.file.existsSync()) {
      try {
        final j = jsonDecode(c.file.readAsStringSync()) as Map<String, dynamic>;
        c.serverId = '${j['serverId'] ?? ''}';
        c.serverName = '${j['serverName'] ?? 'OMEGA-PC'}';
        c.port = (j['port'] as num?)?.toInt() ?? 8420;
        c.transcodeQuality = '${j['transcodeQuality'] ?? '1080p'}';
        c.autostart = j['autostart'] == true;
        c.tmdbKey = '${j['tmdbKey'] ?? ''}';
        c.libraries = [for (final l in (j['libraries'] as List? ?? [])) LibraryCfg.fromJson(l as Map<String, dynamic>)];
        c.devices = [for (final d in (j['devices'] as List? ?? [])) DeviceCfg.fromJson(d as Map<String, dynamic>)];
      } catch (e) {
        log('config.json okunamadı, varsayılanlar kullanılıyor: $e');
      }
    }
    if (c.serverId.isEmpty) {
      final r = Random.secure();
      c.serverId = List.generate(12, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      c.save();
    }
    return c;
  }

  Map<String, dynamic> toJson() => {
        'serverId': serverId,
        'serverName': serverName,
        'port': port,
        'transcodeQuality': transcodeQuality,
        'autostart': autostart,
        'tmdbKey': tmdbKey,
        'libraries': [for (final l in libraries) l.toJson()],
        'devices': [for (final d in devices) d.toJson()],
      };

  void save() {
    _t?.cancel();
    _t = Timer(const Duration(milliseconds: 300), saveNow);
  }

  Future<void> saveNow() async {
    _t?.cancel();
    try {
      await writeAtomic(file, pretty.convert(toJson()));
    } catch (e) {
      log('config.json yazılamadı: $e');
    }
  }

  LibraryCfg? lib(String id) => libraries.where((l) => l.id == id).firstOrNull;
}

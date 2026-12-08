import 'dart:async';
import 'dart:io';

import 'package:omega_server/api.dart';
import 'package:omega_server/config.dart';
import 'package:omega_server/discovery.dart';
import 'package:omega_server/repair.dart';
import 'package:omega_server/media.dart';
import 'package:omega_server/scanner.dart';
import 'package:omega_server/store.dart';
import 'package:omega_server/tmdb.dart';
import 'package:omega_server/util.dart';

/// Kullanım: omega_server [--data <klasör>] [--port <port>] [--background] [--no-open] [--open] [--stop] [--console]
///
/// Çift tıklayınca (argümansız): sunucu zaten açıksa yalnız paneli açar; değilse kendini
/// pencere göstermeden (conhost --headless) yeniden başlatır ve hazır olunca paneli açar.
/// `--stop`: çalışan sunucuyu düzgünce kapatır. `--console`: bu pencerede, görünür çalışır.
Future<void> main(List<String> args) async {
  String? arg(String n) {
    final i = args.indexOf(n);
    return i >= 0 && i + 1 < args.length ? args[i + 1] : null;
  }

  final background = args.contains('--background');
  final dataPath = arg('--data') ?? joinPath(Platform.environment['APPDATA'] ?? Directory.current.path, 'OmegaPlayer');
  final dataDir = Directory(dataPath)..createSync(recursive: true);
  final thumbDir = Directory(joinPath(dataPath, 'thumbs'))..createSync(recursive: true);
  final imgDir = Directory(joinPath(dataPath, 'img'))..createSync(recursive: true);

  log('Omega Player sunucusu $appVersion · veri klasörü: $dataPath');
  final cfg = Config.load(dataDir);
  cfg.portOverride = int.tryParse(arg('--port') ?? '');
  final port = cfg.activePort;
  final panelUrl = 'http://localhost:$port';

  if (args.contains('--stop')) {
    final ok = await _request('POST', port, '/api/shutdown');
    log(ok ? 'Sunucu kapatılıyor.' : 'Çalışan sunucu bulunamadı.');
    exit(0);
  }
  if (await _request('GET', port, '/api/ping')) {
    log('Sunucu zaten açık: $panelUrl');
    if (!background && Platform.isWindows) await Process.run('cmd', ['/c', 'start', '', panelUrl]);
    exit(0);
  }
  final exe = Platform.resolvedExecutable;
  if (Platform.isWindows && !background && !args.contains('--console') && baseName(exe).toLowerCase() != 'dart.exe') {
    final pass = <String>[
      for (final n in ['--data', '--port'])
        if (arg(n) != null) ...[n, arg(n)!],
    ];
    // Pencere göstermeden yeniden başlat. (conhost --headless + detached alt süreci yaşatmadı;
    // PowerShell Start-Process -WindowStyle Hidden bağımsız süreç açar.)
    final argList = ['--background', if (!args.contains('--no-open')) '--open', ...pass].map((a) => "'${a.replaceAll("'", "''")}'").join(',');
    await Process.run('powershell', [
      '-NoProfile',
      '-WindowStyle',
      'Hidden',
      '-Command',
      "Start-Process -FilePath '${exe.replaceAll("'", "''")}' -ArgumentList $argList -WindowStyle Hidden",
    ]);
    log('Sunucu arka planda başlatıldı.');
    exit(0);
  }

  final ff = await ffmpegAvailable();
  if (!ff) log('UYARI: ffmpeg/ffprobe bulunamadı. Süre, kare kapak ve dönüştürme çalışmaz.');
  final store = Store.load(dataDir);
  final tmdb = Tmdb(cfg.tmdbKey, imgDir);
  if (!tmdb.enabled) log('TMDB anahtarı yok: kapaklar videodan seçilecek (panel → Ayarlar).');
  final scanner = Scanner(cfg, store, tmdb, thumbDir);
  final api = Api(cfg, store, scanner, tmdb, thumbDir: thumbDir, imgDir: imgDir, webDir: _findWebDir(), ffmpegOk: ff);
  final repairer = ff ? Repairer(Directory(joinPath(dataPath, 'repaired'))..createSync(recursive: true), store) : null;
  scanner.repairer = repairer;
  api.repairer = repairer;

  try {
    await api.start();
  } on SocketException catch (e) {
    log('Port ${cfg.activePort} kullanılamıyor; sunucu zaten açık olabilir. (${e.message})');
    exit(1);
  }
  final discovery = Discovery(cfg);
  await discovery.start();
  log('Panel: http://localhost:${cfg.activePort}   ·   Ağdaki adres: http://${api.lanAddress}:${cfg.activePort}');
  scanner.startAll();
  repairer?.checkAll();

  if (((!background && !args.contains('--no-open')) || args.contains('--open')) && Platform.isWindows) {
    unawaited(Process.run('cmd', ['/c', 'start', '', panelUrl]));
  }

  var closing = false;
  Future<void> shutdown() async {
    if (closing) return;
    closing = true;
    log('Kapatılıyor…');
    scanner.dispose();
    discovery.close();
    await api.close();
    await store.saveNow();
    await cfg.saveNow();
    exit(0);
  }

  api.onShutdown = shutdown;
  ProcessSignal.sigint.watch().listen((_) => shutdown());
}

/// Bu bilgisayardaki sunucuya kısa istek; yanıt 200 ise true.
Future<bool> _request(String method, int port, String path) async {
  final c = HttpClient()..connectionTimeout = const Duration(seconds: 2);
  try {
    final req = await c.openUrl(method, Uri.parse('http://127.0.0.1:$port$path'));
    final res = await req.close().timeout(const Duration(seconds: 3));
    await res.drain<void>();
    return res.statusCode == 200;
  } catch (_) {
    return false;
  } finally {
    c.close(force: true);
  }
}

String? _findWebDir() {
  final candidates = <String>[
    joinPath(dirName(Platform.resolvedExecutable), 'web'),
    joinPath(dirName(dirName(Platform.script.toFilePath())), 'web'),
    joinPath(Directory.current.path, 'web'),
  ];
  for (final c in candidates) {
    if (File(joinPath(c, 'panel.html')).existsSync()) return c;
  }
  return null;
}

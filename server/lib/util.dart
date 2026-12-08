import 'dart:async';
import 'dart:convert';
import 'dart:io';

const appVersion = '0.1.0';

const videoExts = {
  '.mkv', '.mp4', '.m4v', '.avi', '.mov', '.webm', '.ts', '.m2ts', '.wmv', '.flv', '.mpg', '.mpeg'
};

final String sep = Platform.pathSeparator;
final _slash = RegExp(r'[\\/]');

String joinPath(String a, String b) => a.endsWith(sep) ? '$a$b' : '$a$sep$b';

String baseName(String p) {
  final i = p.lastIndexOf(_slash);
  return i < 0 ? p : p.substring(i + 1);
}

String dirName(String p) {
  final i = p.lastIndexOf(_slash);
  return i <= 0 ? p : p.substring(0, i);
}

String extOf(String p) {
  final b = baseName(p);
  final i = b.lastIndexOf('.');
  return i < 0 ? '' : b.substring(i).toLowerCase();
}

String stripExt(String name) {
  final i = name.lastIndexOf('.');
  return i <= 0 ? name : name.substring(0, i);
}

/// Dosya yolundan kararlı, kısa bir kimlik üretir (iki ayrı 32 bit FNV-1a).
String stableId(String s) {
  var h1 = 0x811c9dc5, h2 = 0x9747b28c;
  for (final c in s.toLowerCase().codeUnits) {
    h1 = ((h1 ^ c) * 0x01000193) & 0xffffffff;
    h2 = ((h2 ^ (c + 31)) * 0x01000193) & 0xffffffff;
  }
  return h1.toRadixString(16).padLeft(8, '0') + h2.toRadixString(16).padLeft(8, '0');
}

String newId(String prefix) => '$prefix${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

int nowMs() => DateTime.now().millisecondsSinceEpoch;

void log(String m) {
  final t = DateTime.now().toIso8601String().substring(11, 19);
  stdout.writeln('[$t] $m');
}

String mimeFor(String path) => switch (extOf(path)) {
      '.mp4' || '.m4v' => 'video/mp4',
      '.mkv' => 'video/x-matroska',
      '.webm' => 'video/webm',
      '.mov' => 'video/quicktime',
      '.avi' => 'video/x-msvideo',
      '.ts' || '.m2ts' => 'video/mp2t',
      '.wmv' => 'video/x-ms-wmv',
      '.flv' => 'video/x-flv',
      '.mpg' || '.mpeg' => 'video/mpeg',
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.png' => 'image/png',
      '.html' => 'text/html; charset=utf-8',
      '.js' || '.mjs' => 'text/javascript; charset=utf-8',
      '.css' => 'text/css; charset=utf-8',
      '.json' || '.map' => 'application/json',
      '.wasm' => 'application/wasm',
      '.svg' => 'image/svg+xml',
      '.ico' => 'image/x-icon',
      '.ttf' => 'font/ttf',
      '.otf' => 'font/otf',
      '.woff2' => 'font/woff2',
      _ => 'application/octet-stream',
    };

String fmtTime(double sec) {
  final s = sec.floor();
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, x = s % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(x)}' : '$m:${two(x)}';
}

const pretty = JsonEncoder.withIndent('  ');

/// Önce geçici dosyaya yazar, sonra yerine taşır; yarım kalmış yazma ayar dosyasını bozmaz.
Future<void> writeAtomic(File f, String content) async {
  final tmp = File('${f.path}.tmp');
  await tmp.writeAsString(content, flush: true);
  try {
    await tmp.rename(f.path);
  } on FileSystemException {
    if (await f.exists()) await f.delete();
    await tmp.rename(f.path);
  }
}

/// Bir süreci çalıştırır; süre aşılırsa öldürür.
Future<ProcessResult?> runWithTimeout(String exe, List<String> args, Duration limit) async {
  Process p;
  try {
    p = await Process.start(exe, args);
  } catch (_) {
    return null;
  }
  final out = p.stdout.transform(const Utf8Decoder(allowMalformed: true)).join();
  final err = p.stderr.transform(const Utf8Decoder(allowMalformed: true)).join();
  final code = await p.exitCode.timeout(limit, onTimeout: () {
    p.kill(ProcessSignal.sigkill);
    return -999;
  });
  return ProcessResult(p.pid, code, await out, await err);
}

class ApiError implements Exception {
  final String message;
  final int code;
  ApiError(this.message, [this.code = 400]);
  @override
  String toString() => message;
}

import 'dart:convert';
import 'dart:io';

import 'util.dart';

String ffprobeBin = 'ffprobe';
String ffmpegBin = 'ffmpeg';

class ProbeInfo {
  final double duration;
  final int width, height;
  final String vcodec, acodec;
  ProbeInfo({required this.duration, required this.width, required this.height, required this.vcodec, required this.acodec});
}

Future<bool> ffmpegAvailable() async {
  final a = await runWithTimeout(ffprobeBin, ['-version'], const Duration(seconds: 10));
  final b = await runWithTimeout(ffmpegBin, ['-version'], const Duration(seconds: 10));
  return a != null && a.exitCode == 0 && b != null && b.exitCode == 0;
}

/// Süre, çözünürlük ve codec bilgisi. Okunamayan (ör. hâlâ kopyalanan) dosyada null döner.
Future<ProbeInfo?> probe(String path) async {
  final r = await runWithTimeout(
      ffprobeBin, ['-v', 'error', '-print_format', 'json', '-show_format', '-show_streams', path], const Duration(seconds: 60));
  if (r == null || r.exitCode != 0) return null;
  try {
    final j = jsonDecode(r.stdout as String) as Map<String, dynamic>;
    final streams = (j['streams'] as List? ?? []).cast<Map<String, dynamic>>();
    final v = streams
        .where((s) => s['codec_type'] == 'video' && ((s['disposition'] as Map?)?['attached_pic'] ?? 0) == 0)
        .firstOrNull;
    if (v == null) return null;
    final a = streams.where((s) => s['codec_type'] == 'audio').firstOrNull;
    final fmt = j['format'] as Map<String, dynamic>? ?? {};
    final dur = double.tryParse('${fmt['duration'] ?? ''}') ?? double.tryParse('${v['duration'] ?? ''}') ?? 0;
    return ProbeInfo(
      duration: dur,
      width: (v['width'] as num?)?.toInt() ?? 0,
      height: (v['height'] as num?)?.toInt() ?? 0,
      vcodec: '${v['codec_name'] ?? ''}',
      acodec: '${a?['codec_name'] ?? ''}',
    );
  } catch (_) {
    return null;
  }
}

/// Videonun [at] saniyesindeki kareyi 640 px genişliğinde JPEG olarak kaydeder.
Future<bool> grabFrame(String path, double at, String out) async {
  final r = await runWithTimeout(
      ffmpegBin,
      ['-hide_banner', '-loglevel', 'error', '-ss', at.toStringAsFixed(2), '-i', path, '-frames:v', '1', '-vf', 'scale=640:-2', '-q:v', '3', '-y', out],
      const Duration(seconds: 60));
  final f = File(out);
  return r != null && r.exitCode == 0 && f.existsSync() && f.lengthSync() > 0;
}

/// Tarayıcıların oynatabileceği parçalı MP4 (H.264 + AAC) üreten ffmpeg argümanları.
List<String> transcodeArgs(String path, double start, int maxHeight) => [
      '-hide_banner', '-loglevel', 'error',
      if (start > 0) ...['-ss', start.toStringAsFixed(2)],
      '-i', path,
      '-map', '0:v:0', '-map', '0:a:0?',
      '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '22', '-pix_fmt', 'yuv420p',
      '-vf', "scale=-2:'min($maxHeight,ih)'",
      '-c:a', 'aac', '-b:a', '160k', '-ac', '2',
      '-movflags', 'frag_keyframe+empty_moov+default_base_moof',
      '-f', 'mp4', 'pipe:1',
    ];

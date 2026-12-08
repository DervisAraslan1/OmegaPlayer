import 'util.dart';

/// Dosya adından çıkarılan bilgiler.
class Parsed {
  final String title;
  final int? year;
  final String? show;
  final int? season, episode;
  const Parsed(this.title, {this.year, this.show, this.season, this.episode});
  @override
  String toString() => 'Parsed($title, $year, show:$show, S$season E$episode)';
}

final _bracket = RegExp(r'[\[\{][^\]\}]*[\]\}]');
final _junk = RegExp(
  r'(^|\s)(2160p|1080p|720p|576p|480p|4k|uhd|hdr10\+?|hdr|dovi|bluray|blu-ray|bdrip|brrip|bdremux|webrip|web-dl|webdl|hdtv|dvdrip|x264|x265|h 264|h 265|h264|h265|hevc|avc|aac|ac3|eac3|dts|ddp|dd5|atmos|10bit|8bit|remux|proper|repack|extended|unrated|imax|turkce|türkçe|dublaj|altyazi|altyazılı)(\s|$).*$',
  caseSensitive: false,
);
final _tv = RegExp(r'^(.*?)[\s\-]*\bs(\d{1,2})\s?e(\d{1,3})\b', caseSensitive: false);
final _tvx = RegExp(r'^(.*?)[\s\-]*\b(\d{1,2})x(\d{2,3})\b', caseSensitive: false);
final _year = RegExp(r'^(.+)[\s(]+((?:19|20)\d{2})(?:[\s)]|$)');
final _tailYear = RegExp(r'\s*\(?((?:19|20)\d{2})\)?$');
final _folderYear = RegExp(r'^(.+?)\s*\((\d{4})\)\s*$');
final _seasonDir = RegExp(r'^(season|sezon|s)\s*\d+$', caseSensitive: false);

final _siteId = RegExp(r'\s(\d{3,6})(?:-\d{1,2})?$');
bool _plausibleYear(String d) {
  final y = int.tryParse(d);
  return d.length == 4 && y != null && y >= 1900 && y <= DateTime.now().year + 1;
}

String _spaces(String s) =>
    s.replaceAll(_bracket, ' ').replaceAll(RegExp(r'[._]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

String _clean(String s) => s
    .replaceAll(_junk, ' ')
    .replaceAll(RegExp(r'[()]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAll(RegExp(r'^[\s\-–]+|[\s\-–]+$'), '')
    .trim();

/// "Neon.Rain.S02E04.1080p.mkv" → dizi, "Low.Tide.2023.2160p.mkv" → film + yıl.
Parsed parseName(String path) {
  final file = baseName(path);
  final parent = baseName(dirName(path));
  var s = _spaces(stripExt(file));
  // İndirme sitelerinin eklediği sondaki numara: "..._Kadehi_22130", "..._Dn_986-1" (yıl değilse).
  final id = _siteId.firstMatch(s);
  if (id != null && id.start > 0 && !_plausibleYear(id.group(1)!)) s = s.substring(0, id.start).trim();

  final tv = _tv.firstMatch(s) ?? _tvx.firstMatch(s);
  if (tv != null) {
    var show = _clean(tv.group(1)!);
    int? year;
    final ty = _tailYear.firstMatch(show);
    if (ty != null && ty.start > 0) {
      year = int.parse(ty.group(1)!);
      show = show.substring(0, ty.start).trim();
    }
    if (show.isEmpty) {
      var d = parent;
      if (_seasonDir.hasMatch(_spaces(d))) d = baseName(dirName(dirName(path)));
      final fy = _folderYear.firstMatch(_spaces(d));
      if (fy != null) {
        show = _clean(fy.group(1)!);
        year ??= int.tryParse(fy.group(2)!);
      } else {
        show = _clean(_spaces(d));
      }
    }
    return Parsed(show, year: year, show: show, season: int.parse(tv.group(2)!), episode: int.parse(tv.group(3)!));
  }

  String title;
  int? year;
  final y = _year.firstMatch(s);
  if (y != null && _clean(y.group(1)!).isNotEmpty) {
    title = _clean(y.group(1)!);
    year = int.parse(y.group(2)!);
  } else {
    title = _clean(s);
  }
  if (year == null) {
    final fy = _folderYear.firstMatch(_spaces(parent));
    if (fy != null) {
      title = _clean(fy.group(1)!);
      year = int.tryParse(fy.group(2)!);
    }
  }
  if (title.isEmpty) title = stripExt(file);
  return Parsed(title, year: year);
}

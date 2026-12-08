import 'package:flutter_test/flutter_test.dart';
import 'package:omega_player/catalog.dart';
import 'package:omega_player/models.dart';

Map<String, dynamic> _item(String id, String kind, {String? show, int? s, int? e, double progress = 0, String? backdrop}) => {
      'id': id,
      'libraryId': kind == 'dizi' ? 'l2' : 'l1',
      'libraryName': kind == 'dizi' ? 'Diziler' : 'Filmler',
      'title': show ?? 'Film $id',
      'kind': kind,
      'show': show,
      'season': s,
      'episode': e,
      'durationSec': 3000,
      'progressSec': progress,
      'progressAt': progress > 0 ? 1 : 0,
      'backdropUrl': backdrop,
      'thumbUrl': '/img/$id/thumb',
      'addedAt': 1,
    };

void main() {
  test('Kütüphane raflara ayrılır, bölümler tek dizi kartında toplanır', () {
    final d = LibraryData.fromJson({
      'server': {'name': 'OMEGA-PC', 'id': 'x'},
      'libraries': [
        {'id': 'l1', 'name': 'Filmler', 'kind': 'film'},
        {'id': 'l2', 'name': 'Diziler', 'kind': 'dizi'},
      ],
      'items': [
        _item('a', 'film', backdrop: '/img/a/backdrop'),
        _item('b', 'klip'),
        _item('c', 'dizi', show: 'Breaking Bad', s: 1, e: 2),
        _item('d', 'dizi', show: 'Breaking Bad', s: 1, e: 1, progress: 600),
      ],
    });
    final c = Catalog.build(d);
    expect(c.shelves.map((s) => s.id), ['cont', 'l:l1', 'l:l2', 'clips']);
    final show = c.shelves.firstWhere((s) => s.id == 'l:l2').entries.single;
    expect(show.episodes.map((e) => e.episode), [1, 2]);
    expect(show.nextEpisode.id, 'd');
    expect(c.hero.first.item?.id, 'a');
  });
}

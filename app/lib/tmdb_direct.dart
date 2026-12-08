// Bilgisayar olmadan TMDB: telefon/TV kendi anahtarıyla doğrudan sorar. Sunucunun ayrıştırıcısı ve
// eşleştiricisi (server/lib/parse.dart, tmdb.dart) aynen kullanılır. Web'de yok.
export 'tmdb_direct_stub.dart' if (dart.library.io) 'tmdb_direct_io.dart';

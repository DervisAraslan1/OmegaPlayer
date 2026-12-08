// Telefonun kendisini TV'ye (Mi Stick) sunucu olarak açması: bilgisayardaki sunucuyla aynı uçlar
// (/api/ping, /api/library, /stream, /img, ilerleme) ve UDP 8421 keşfi. Web'de yok.
export 'share_server_stub.dart' if (dart.library.io) 'share_server_io.dart';

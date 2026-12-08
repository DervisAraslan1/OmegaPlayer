// Cihazın kendi videoları (4. aşama). Android'de MediaStore (photo_manager), web/Windows'ta boş.
// Telefon videoları sunucu öğeleriyle aynı MediaItem modeline girer; kimlikleri `local:` ile başlar.
export 'local_media_stub.dart' if (dart.library.io) 'local_media_io.dart';

/// Kapak adresi biçimi: `localthumb:<assetId>` (ağ adresi değil, telefondan okunur).
const localThumbPrefix = 'localthumb:';
const localIdPrefix = 'local:';

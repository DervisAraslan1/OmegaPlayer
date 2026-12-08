export 'discovery_stub.dart' if (dart.library.io) 'discovery_io.dart';

/// Ağda bulunan bir Omega sunucusu.
class FoundServer {
  final String name, url, id;
  const FoundServer(this.name, this.url, this.id);
}

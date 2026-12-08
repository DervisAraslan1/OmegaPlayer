import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../api.dart';
import '../local_media.dart';
import '../pip.dart';
import '../share_server.dart';
import '../tmdb_direct.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Ayarlar'ın altında görünür; telefondaki sürümün güncel olup olmadığını anlamak için.
const appVersionLabel = '1.4.0';

/// Ayarlar: bağlı sunucu ve ana sayfada görünecek telefon klasörleri.
/// Telefon videoları yalnızca burada seçilen klasörlerden gelir (hepsini göstermek yerine).
class SettingsScreen extends StatefulWidget {
  final ServerApi api;
  final VoidCallback? onChangeServer;
  const SettingsScreen({super.key, required this.api, this.onChangeServer});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  List<Map<String, dynamic>>? albums; // null = yükleniyor
  Set<String> selected = {};
  List<(String, String)> folders = [];
  bool canPick = true;
  final keyCtl = TextEditingController();
  bool hasKey = false, testing = false;
  String? keyMsg;

  @override
  void dispose() {
    keyCtl.dispose();
    super.dispose();
  }

  Future<void> _saveKey() async {
    final k = keyCtl.text.trim();
    if (k.isEmpty) return;
    setState(() {
      testing = true;
      keyMsg = null;
    });
    final ok = await testTmdbKey(k);
    if (ok) {
      await ServerApi.setTmdbKey(k);
      changed = true;
      keyCtl.clear();
    }
    if (!mounted) return;
    setState(() {
      testing = false;
      hasKey = hasKey || ok;
      keyMsg = ok ? 'Anahtar çalışıyor. Telefon videolarının adları ve afişleri bulunacak.' : 'TMDB bu anahtarı kabul etmedi ya da internete ulaşılamadı.';
    });
  }
  bool changed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!localSupported) return;
    final hk = await ServerApi.tmdbKey() != null;
    if (mounted) setState(() => hasKey = hk);
    final sel = await ServerApi.localAlbums();
    final f = await ServerApi.localFolders();
    final cp = await canPickLocalFolder();
    if (mounted) {
      setState(() {
        folders = f;
        canPick = cp;
      });
    }
    final list = await listLocalAlbums();
    if (!mounted) return;
    setState(() {
      selected = sel;
      albums = list;
    });
  }

  /// USB bellek ya da başka bir klasör: Android'in klasör seçicisi açılır.
  Future<void> _addFolder() async {
    final f = await pickLocalFolder();
    if (f == null) return;
    await ServerApi.addLocalFolder(f['uri']!, f['name']!);
    changed = true;
    final l = await ServerApi.localFolders();
    if (mounted) setState(() => folders = l);
  }

  Future<void> _removeFolder(String uri) async {
    await ServerApi.removeLocalFolder(uri);
    changed = true;
    final l = await ServerApi.localFolders();
    if (mounted) setState(() => folders = l);
  }

  Future<void> _set(String id, bool on) async {
    setState(() => on ? selected.add(id) : selected.remove(id));
    changed = true;
    await ServerApi.setLocalAlbums(selected);
  }

  @override
  Widget build(BuildContext context) {
    final g = (MediaQuery.sizeOf(context).width * .04).clamp(16.0, 64.0);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(changed);
      },
      child: Scaffold(
        backgroundColor: OC.bg,
        appBar: AppBar(
          backgroundColor: OC.bg,
          surfaceTintColor: Colors.transparent,
          leading: IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: () => Navigator.of(context).pop(changed)),
          title: Text('Ayarlar', style: display(20, w: FontWeight.w600)),
        ),
        body: ListView(
          padding: EdgeInsets.fromLTRB(g, 8, g, 40),
          children: [
            _section('Sunucu'),
            _card(Row(
              children: [
                Container(width: 9, height: 9, decoration: BoxDecoration(color: widget.api.offline ? OC.faint : OC.ok, shape: BoxShape.circle)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.api.offline ? 'Sunucu yok' : widget.api.base.replaceFirst('http://', ''), style: body(15, w: FontWeight.w700)),
                      Text('Bu cihaz: ${widget.api.me.name}', style: body(12.5, c: OC.dim)),
                    ],
                  ),
                ),
                if (!kIsWeb && widget.onChangeServer != null) OButton(widget.api.offline ? 'Bağlan' : 'Değiştir', small: true, onTap: widget.onChangeServer!),
              ],
            )),
            if (localSupported) ...[
              const SizedBox(height: 26),
              _section('Film adları ve afişler (TMDB)'),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  hasKey
                      ? 'Bu cihazda TMDB anahtarı kayıtlı: bilgisayar olmadan da adlar ve afişler bulunur. Değiştirmek için yenisini gir.'
                      : 'Bilgisayar yanında değilken telefondaki videoların adını ve afişini bulmak için TMDB API anahtarını gir (themoviedb.org → Ayarlar → API). Anahtar yalnızca bu cihazda saklanır.',
                  style: body(13, c: OC.dim),
                ),
              ),
              _card(Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: keyCtl,
                      obscureText: true,
                      autocorrect: false,
                      style: mono(14, c: OC.fg),
                      onSubmitted: (_) => _saveKey(),
                      decoration: InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        hintText: hasKey ? 'Yeni anahtar' : '32 karakterlik API anahtarı',
                        hintStyle: mono(14, c: OC.faint),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  OButton(testing ? 'Deneniyor…' : 'Dene ve kaydet', small: true, icon: Icons.key_rounded, onTap: _saveKey),
                ],
              )),
              if (keyMsg != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(keyMsg!, style: body(12.5, c: keyMsg!.startsWith('Anahtar çalışıyor') ? OC.ok : OC.bad)),
                ),
            ],
            if (ShareServer.I.supported && !Pip.tv) ...[
              const SizedBox(height: 26),
              _section('TV\'ye aç'),
              FutureBuilder<bool>(
                future: ShareServer.I.enabled,
                builder: (_, en) => ValueListenableBuilder<String?>(
                  valueListenable: ShareServer.I.status,
                  builder: (_, addr, __) => _card(SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: addr != null || (en.data ?? false),
                    onChanged: (v) async {
                      await ShareServer.I.setEnabled(v);
                      if (mounted) setState(() {});
                    },
                    activeThumbColor: OC.accent,
                    secondary: const Icon(Icons.cast_rounded, color: OC.dim),
                    title: Text('Bu telefonu TV\'ye aç', style: body(15, w: FontWeight.w600)),
                    subtitle: Text(
                      addr != null
                          ? 'TV\'de "${ShareServer.I.name}" olarak görünür · $addr'
                          : 'Aşağıda açtığın klasörler ev Wi-Fi\'ında TV\'ye açılır. İnternet harcamaz; bilgisayar gerekmez.',
                      style: body(12.5, c: OC.dim),
                    ),
                  )),
                ),
              ),
            ],
            if (localSupported) ...[
              // Klasör seçici yalnızca olan cihazlarda (telefon). TV'de (Mi Stick) yok: OTG bellek aşağıdaki listeye düşer.
              if (canPick || folders.isNotEmpty) ...[
                const SizedBox(height: 26),
                _section('USB bellek ve diğer klasörler'),
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    'Flaş belleği taktıktan sonra "Klasör ekle"ye bas ve içindeki klasörü seç. Alt klasörler de taranır. Bellek takılı değilken raf görünmez, takınca geri gelir.',
                    style: body(13, c: OC.dim),
                  ),
                ),
                if (folders.isNotEmpty) ...[
                  _card(Column(
                    children: [
                      for (final (i, (uri, name)) in folders.indexed) ...[
                        if (i > 0) const Divider(height: 1, color: OC.line),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.usb_rounded, color: OC.dim),
                          title: Text(name, style: body(15, w: FontWeight.w600)),
                          trailing: IconButton(
                            icon: const Icon(Icons.close_rounded, color: OC.dim),
                            tooltip: 'Kaldır',
                            onPressed: () => _removeFolder(uri),
                          ),
                        ),
                      ],
                    ],
                  )),
                  const SizedBox(height: 12),
                ],
                if (canPick)
                  Align(alignment: Alignment.centerLeft, child: OButton('Klasör ekle (USB bellek)', primary: true, icon: Icons.create_new_folder_rounded, onTap: _addFolder)),
              ],
              const SizedBox(height: 26),
              _section(Pip.tv ? 'Bu cihazdaki klasörler' : 'Bu telefondaki klasörler'),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  canPick
                      ? 'Yalnızca açtığın klasörlerdeki videolar ana sayfada "Bu telefon" rafı olarak görünür.'
                      : 'Bu cihazın ve ona takılı USB belleğin video klasörleri. Açtıkların ana sayfada raf olur. Mi Stick için bellek OTG ile stick’e takılı olmalı; TV’nin kendi USB girişi bu cihazdan görünmez.',
                  style: body(13, c: OC.dim),
                ),
              ),
              if (albums == null)
                const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator(strokeWidth: 3)))
              else if (albums!.isEmpty)
                _infoCard(Text(
                  Pip.tv
                      ? 'Video bulunamadı ya da video izni verilmedi. USB belleği yeni taktıysan birkaç saniye bekleyip "Yeniden tara"ya bas.'
                      : 'Video bulunamadı ya da video erişim izni verilmedi. İzin için telefonun Ayarlar → Uygulamalar → Omega Player → İzinler bölümüne bak.',
                  style: body(13.5, c: OC.dim),
                ))
              else
                _card(Column(
                  children: [
                    for (final (i, a) in albums!.indexed) ...[
                      if (i > 0) const Divider(height: 1, color: OC.line),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: selected.contains(a['id']),
                        onChanged: (v) => _set('${a['id']}', v),
                        activeThumbColor: OC.accent,
                        title: Text('${a['name']}', style: body(15, w: FontWeight.w600)),
                        subtitle: Text('${a['count']} video', style: body(12.5, c: OC.dim)),
                        secondary: const Icon(Icons.folder_rounded, color: OC.dim),
                      ),
                    ],
                  ],
                )),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: OButton('Yeniden tara', small: true, icon: Icons.refresh_rounded, onTap: () {
                  setState(() => albums = null);
                  _load();
                }),
              ),
            ],
            const SizedBox(height: 34),
            Center(child: Text('Omega Player $appVersionLabel', style: body(12, c: OC.faint))),
          ],
        ),
      ),
    );
  }

  Widget _section(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(t, style: display(15, w: FontWeight.w600, c: OC.fg)),
      );

  /// Yalnız yazı içeren kart: TV'de kumandayla seçilebilir ki sayfa aşağı kaysın.
  Widget _infoCard(Widget child) => Pip.tv ? _FocusCard(child: child) : _card(child);

  Widget _card(Widget child) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(color: OC.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: OC.line)),
        child: child,
      );
}

/// TV için seçilebilir yazı kartı (odaklanınca vurgu rengi çerçeve).
class _FocusCard extends StatefulWidget {
  final Widget child;
  const _FocusCard({required this.child});
  @override
  State<_FocusCard> createState() => _FocusCardState();
}

class _FocusCardState extends State<_FocusCard> {
  bool focus = false;

  @override
  Widget build(BuildContext context) => Focus(
        onFocusChange: (v) => setState(() => focus = v),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: OC.card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: focus ? OC.accent : OC.line, width: focus ? 2 : 1),
          ),
          child: widget.child,
        ),
      );
}

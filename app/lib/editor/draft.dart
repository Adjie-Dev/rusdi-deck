import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../theme.dart' show withColors;

typedef Json = Map<String, dynamic>;

/// Folder yang isinya dibuat PC dari berkas suara.
const soundboardId = 'soundboard';

/// Susunan yang sedang diubah. Setiap perubahan tersimpan sendiri dan bisa diurungkan.
class DeckDraft extends ChangeNotifier {
  DeckDraft({required this.onSave});

  /// `false` kalau PC tidak bisa dihubungi. Perubahan ditahan dan dicoba lagi.
  final bool Function(Json deck) onSave;

  static const _saveAfter = Duration(milliseconds: 350);
  static const _retryAfter = Duration(seconds: 1);
  static const maxSide = 12;

  Json _deck = const {};
  final _undo = <String>[];
  String? _merging;
  Timer? _saving;
  int _counter = 0;

  String? _profileId;
  String? _folderId;
  String? _tileId;

  /// Semua widget yang dipilih. Yang terakhir ditandai [tileId].
  Set<String> chosen = const {};

  /// Halaman ubah widget sedang terbuka untuk [tileId].
  bool editing = false;

  /// Terkunci berarti widget dijalankan saat diklik, bukan diubah.
  bool locked = false;

  /// Kotak kosong yang dipilih untuk diisi.
  ({int x, int y})? cell;

  String? get tileId => _tileId;
  set tileId(String? id) {
    _tileId = id;
    chosen = {?id};
  }

  bool get ready => _deck.isNotEmpty;
  bool get canUndo => _undo.isNotEmpty;
  bool get saving => _saving != null;

  List<Json> get profiles => (_deck['profiles'] as List).cast<Json>();
  Json get profile =>
      profiles.firstWhere((p) => p['id'] == _profileId, orElse: () => profiles.first);
  int get cols => profile['cols'];
  int get rows => profile['rows'];
  List<Json> get folders => (profile['folders'] as List).cast<Json>();
  Json get folder =>
      folders.firstWhere((f) => f['id'] == _folderId, orElse: () => folders.first);
  List<Json> get tiles => (folder['tiles'] as List).cast<Json>();
  Json? get tile => tiles.where((t) => t['id'] == tileId).firstOrNull;
  List<Json> get chosenTiles => [for (final t in tiles) if (chosen.contains(t['id'])) t];

  /// Warna bernama di deck ini, misalnya `utama`.
  Json get colors => (_deck['colors'] as Map? ?? const {}).cast();
  Json get gridProps =>
      withColors((profile['props'] as Map? ?? const {}).cast<String, dynamic>(), colors);

  /// Kiriman PC diabaikan selama masih ada perubahan yang belum tersimpan.
  void load(Json deck) {
    if (_saving != null || jsonEncode(deck) == jsonEncode(_deck)) return;
    _deck = _copy(deck);
    notifyListeners();
  }

  /// [merge] menggabungkan perubahan beruntun, misalnya mengetik, jadi satu langkah urungkan.
  void change(VoidCallback edit, {String? merge}) {
    if (merge == null || merge != _merging) {
      _undo.add(jsonEncode(_deck));
      if (_undo.length > 100) _undo.removeAt(0);
    }
    _merging = merge;
    edit();
    _save();
  }

  void undo() {
    if (_undo.isEmpty) return;
    _merging = null;
    _deck = jsonDecode(_undo.removeLast());
    _save();
  }

  void _save() {
    _saving?.cancel();
    _saving = Timer(_saveAfter, flush);
    notifyListeners();
  }

  void flush() {
    if (_saving == null) return;
    _saving!.cancel();
    _saving = onSave(_copy(_deck)) ? null : Timer(_retryAfter, flush);
    notifyListeners();
  }

  @override
  void dispose() {
    _saving?.cancel();
    super.dispose();
  }

  /// Folder boleh ada di profil lain.
  void openFolder(String id) {
    final home = profiles.where((p) => (p['folders'] as List).any((f) => f['id'] == id));
    if (home.isNotEmpty) _profileId = home.first['id'];
    _folderId = id;
    tileId = null;
    cell = null;
    editing = false;
    notifyListeners();
  }

  void edit(String id) {
    select(id);
    editing = true;
  }

  void closeTile() {
    editing = false;
    notifyListeners();
  }

  void toggleLock() {
    locked = !locked;
    select(null);
  }

  void select(String? id) {
    editing = false;
    tileId = id;
    cell = null;
    notifyListeners();
  }

  /// Menambah atau mengurangi pilihan, untuk Ctrl+klik.
  void toggle(String id) {
    final next = {...chosen};
    if (!next.remove(id)) next.add(id);
    chooseAll(next);
  }

  void chooseAll([Iterable<String>? ids]) {
    editing = false;
    cell = null;
    final all = {...ids ?? tiles.map((t) => t['id'] as String)};
    _tileId = all.lastOrNull;
    chosen = all;
    notifyListeners();
  }

  void selectCell(int x, int y) {
    tileId = null;
    cell = (x: x, y: y);
    notifyListeners();
  }

  bool free(int x, int y, int w, int h, {String? except, Set<String> without = const {}}) {
    if (x < 0 || y < 0 || w < 1 || h < 1 || x + w > cols || y + h > rows) return false;
    return tiles.every((t) =>
        t['id'] == except ||
        without.contains(t['id']) ||
        x >= t['x'] + t['w'] ||
        t['x'] >= x + w ||
        y >= t['y'] + t['h'] ||
        t['y'] >= y + h);
  }

  ({int x, int y})? firstFree([int w = 1, int h = 1]) {
    for (var y = 0; y + h <= rows; y++) {
      for (var x = 0; x + w <= cols; x++) {
        if (free(x, y, w, h)) return (x: x, y: y);
      }
    }
    return null;
  }

  /// Menaruh di kotak yang dipilih, atau di tempat kosong pertama. `false` kalau grid penuh.
  bool add(Json tile, {int w = 1, int h = 1}) {
    var at = cell;
    if (at != null && !free(at.x, at.y, w, h)) {
      // Ukuran yang diinginkan tidak muat di situ: pakai satu kotak saja.
      if (free(at.x, at.y, 1, 1)) {
        w = h = 1;
      } else {
        at = null;
      }
    }
    at ??= firstFree(w, h);
    if (at == null && (w > 1 || h > 1)) {
      w = h = 1;
      at = firstFree();
    }
    if (at == null) return false;
    final id = _newId();
    final placed = {
      'kind': 'button',
      'props': <String, dynamic>{},
      'triggers': <String, dynamic>{},
      ..._copy(tile),
      'id': id,
      'x': at.x,
      'y': at.y,
      'w': w,
      'h': h,
    };
    change(() => (folder['tiles'] as List).add(placed));
    select(id);
    return true;
  }

  /// Pindah ke tempat kosong, atau bertukar dengan tombol berukuran sama.
  bool move(String id, int x, int y) {
    final moved = tiles.firstWhere((t) => t['id'] == id);
    if (moved['x'] == x && moved['y'] == y) return true;
    if (free(x, y, moved['w'], moved['h'], except: id)) {
      change(() => moved.addAll({'x': x, 'y': y}));
      return true;
    }
    final other = swapTarget(id, x, y);
    if (other == null) return false;
    change(() {
      other.addAll({'x': moved['x'], 'y': moved['y']});
      moved.addAll({'x': x, 'y': y});
    });
    return true;
  }

  /// Widget yang menutupi kotak ini.
  Json? tileAt(int x, int y) => tiles
      .where((t) =>
          x >= t['x'] && y >= t['y'] && x < t['x'] + t['w'] && y < t['y'] + t['h'])
      .firstOrNull;

  /// Semua yang dipilih bergeser bersama. `false` kalau ada yang tidak muat.
  bool canShift(int dx, int dy) => chosenTiles.every(
      (t) => free(t['x'] + dx, t['y'] + dy, t['w'], t['h'], without: chosen));

  bool shift(int dx, int dy) {
    if (dx == 0 && dy == 0) return true;
    if (chosen.length == 1) return move(chosen.first, tile!['x'] + dx, tile!['y'] + dy);
    if (!canShift(dx, dy)) return false;
    change(() {
      for (final t in chosenTiles) {
        t.addAll({'x': t['x'] + dx, 'y': t['y'] + dy});
      }
    });
    return true;
  }

  static const _clipMark = 'rusdi_deck_widgets';

  /// Widget yang dipilih sebagai teks, supaya bisa ditempel di folder, profil, atau PC lain.
  String? copy() => chosen.isEmpty ? null : jsonEncode({_clipMark: chosenTiles});

  static List<Json>? clipOf(String? text) {
    if (text == null || !text.contains(_clipMark)) return null;
    try {
      final list = (jsonDecode(text) as Map)[_clipMark] as List;
      return [for (final t in list) (t as Map).cast()];
    } on Object {
      return null;
    }
  }

  /// Menempel di kotak yang dipilih dengan susunan yang sama. Kalau tidak muat, masing-masing
  /// mencari tempat kosong. Jawabannya jumlah yang tidak kebagian tempat.
  int paste(List<Json> clip) {
    if (clip.isEmpty) return 0;
    final left = clip.map((t) => t['x'] as int).reduce(min);
    final top = clip.map((t) => t['y'] as int).reduce(min);
    final at = cell ?? _roomFor(clip, left, top);
    bool fits(({int x, int y}) at) => clip.every(
        (t) => free(at.x + (t['x'] as int) - left, at.y + (t['y'] as int) - top, t['w'], t['h']));
    final together = at != null && fits(at);
    final added = <String>[];
    var lost = 0;
    change(() {
      for (final source in clip) {
        final spot = together
            ? (x: at.x + (source['x'] as int) - left, y: at.y + (source['y'] as int) - top)
            : firstFree(source['w'], source['h']);
        if (spot == null) {
          lost++;
          continue;
        }
        final id = _newId();
        (folder['tiles'] as List)
            .add({..._copy(source), 'id': id, 'x': spot.x, 'y': spot.y});
        added.add(id);
      }
    });
    chooseAll(added);
    return lost;
  }

  /// Tempat pertama yang memuat semuanya tanpa mengubah susunannya.
  ({int x, int y})? _roomFor(List<Json> clip, int left, int top) {
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < cols; x++) {
        if (clip.every((t) =>
            free(x + (t['x'] as int) - left, y + (t['y'] as int) - top, t['w'], t['h']))) {
          return (x: x, y: y);
        }
      }
    }
    return null;
  }

  static const _styleKeys = {
    'color', 'textColor', 'fill', 'border', 'borderWidth', 'iconColor', 'iconSize', 'font', //
    'bold', 'italic', 'size', 'pos', 'image', 'imageDim', 'zones', 'arc',
  };

  /// Hanya rupanya yang disalin. Tulisan, ikon, dan aksinya tetap.
  void pasteStyle(List<Json> clip) {
    if (clip.isEmpty || chosen.isEmpty) return;
    final from = (_copy(clip.first)['props'] as Map? ?? const {}).cast<String, dynamic>();
    change(() {
      for (final t in chosenTiles) {
        final props = t['props'] as Json;
        for (final key in _styleKeys) {
          from.containsKey(key) ? props[key] = from[key] : props.remove(key);
        }
      }
    });
  }

  void removeChosen() {
    final gone = chosen;
    if (gone.isEmpty) return;
    change(() => (folder['tiles'] as List).removeWhere((t) => gone.contains(t['id'])));
    select(null);
  }

  /// Berlaku untuk semua yang dipilih, misalnya mengganti warna sepuluh tombol sekaligus.
  void paintChosen(String key, Object? value) => change(() {
        for (final t in chosenTiles) {
          final props = t['props'] as Json;
          value == null || value == '' ? props.remove(key) : props[key] = value;
        }
      }, merge: 'pilihan/$key');

  Json? swapTarget(String id, int x, int y) {
    final moved = tiles.firstWhere((t) => t['id'] == id);
    return tiles
        .where((t) =>
            t['id'] != id &&
            t['x'] == x &&
            t['y'] == y &&
            t['w'] == moved['w'] &&
            t['h'] == moved['h'])
        .firstOrNull;
  }

  bool resize(String id, int w, int h) {
    final resized = tiles.firstWhere((t) => t['id'] == id);
    if (resized['w'] == w && resized['h'] == h) return true;
    if (!free(resized['x'], resized['y'], w, h, except: id)) return false;
    change(() => resized.addAll({'w': w, 'h': h}));
    return true;
  }

  bool duplicate(String id) {
    final source = tiles.firstWhere((t) => t['id'] == id);
    cell = null;
    return add(source, w: source['w'], h: source['h']);
  }

  void remove(String id) {
    change(() => (folder['tiles'] as List).removeWhere((t) => t['id'] == id));
    select(null);
  }

  void setProp(String key, Object? value) {
    final props = tile!['props'] as Json;
    change(
      () => value == null || value == '' ? props.remove(key) : props[key] = value,
      merge: '$tileId/$key',
    );
  }

  /// Beberapa bagian tampilan sekaligus. `null` berarti dihapus.
  void setProps(Json changes, {String? merge}) {
    final props = tile!['props'] as Json;
    change(() {
      for (final MapEntry(:key, :value) in changes.entries) {
        value == null ? props.remove(key) : props[key] = value;
      }
    }, merge: merge == null ? null : '$tileId/$merge');
  }

  /// Isi widget dari mode JSON. Letak dan ukurannya tidak ikut berubah.
  void replaceTile(Json next) => change(
        () => tile!.addAll({
          for (final key in const ['kind', 'props', 'triggers']) key: next[key],
        }),
        merge: '$tileId/json',
      );

  List<Json> steps(String trigger) =>
      ((tile!['triggers'] as Json)[trigger] as List? ?? const []).cast<Json>();

  void setSteps(String trigger, List<Json> steps, {String? merge}) {
    final triggers = tile!['triggers'] as Json;
    change(
      () => steps.isEmpty ? triggers.remove(trigger) : triggers[trigger] = steps,
      merge: merge == null ? null : '$tileId/$trigger/$merge',
    );
  }

  /// Jarak, sudut, dan latar grid di profil ini.
  void setLook(String key, Object? value) {
    final props = (profile['props'] ??= <String, dynamic>{}) as Json;
    change(() => value == null || value == '' ? props.remove(key) : props[key] = value,
        merge: 'grid/$key');
  }

  /// Isi `automations` atau `scripts`.
  List<Json> routines(String list) => (_deck[list] as List? ?? const []).cast<Json>();

  String addRoutine(String list, Json item) {
    final id = _newId();
    change(() => (_deck[list] ??= <dynamic>[]).add(<String, dynamic>{
          'steps': <dynamic>[],
          ..._copy(item),
          'id': id,
        }));
    return id;
  }

  void setRoutine(Json item, String key, Object? value, {String? merge}) => change(
        () => value == null ? item.remove(key) : item[key] = value,
        merge: merge == null ? null : '${item['id']}/$merge',
      );

  void removeRoutine(String list, String id) =>
      change(() => (_deck[list] as List).removeWhere((r) => r['id'] == id));

  void setProfileApps(List<String> apps) =>
      change(() => apps.isEmpty ? profile.remove('apps') : profile['apps'] = apps);

  /// Mengganti warna bernama di semua tempat yang memakainya.
  void setColor(String name, String color) => change(
        () => ((_deck['colors'] ??= <String, dynamic>{}) as Map)[name] = color,
        merge: 'warna/$name',
      );

  /// Yang memakainya menyimpan warnanya sendiri, jadi tampilannya tetap.
  void removeColor(String name) => change(() {
        final keep = {
          for (final MapEntry(:key, :value) in colors.entries) key: key == name ? value : '\$$key',
        };
        _deck = withColors(_deck, keep);
        (_deck['colors'] as Map).remove(name);
      });

  /// Berapa kali sebuah gambar atau huruf dipakai di seluruh deck.
  int uses(String asset) => '"$asset"'.allMatches(jsonEncode(_deck)).length;

  /// Profil ini beserta script dan warna yang dipakainya.
  Json exportProfile() {
    var text = jsonEncode(profile);
    final scripts = <Json>[];
    var found = true;
    while (found) {
      found = false;
      for (final script in routines('scripts')) {
        if (scripts.contains(script) || !text.contains('"${script['id']}"')) continue;
        scripts.add(script);
        text += jsonEncode(script);
        found = true;
      }
    }
    return _copy({
      'profile': profile,
      'scripts': scripts,
      'colors': {
        for (final MapEntry(:key, :value) in colors.entries)
          if (text.contains('"\$$key"')) key: value,
      },
    });
  }

  /// Menambah profil dari berkas. Semua id diganti baru, jadi tidak menabrak yang sudah ada.
  void importProfile(Json data) {
    final Json source = (data['profile'] as Map).cast();
    final scripts = (data['scripts'] as List? ?? const []).cast<Json>();
    final fresh = <String, String>{
      source['id']: _newId(),
      for (final script in scripts) script['id']: _newId(),
      for (final f in source['folders'] as List) ...{
        f['id']: _newId(),
        for (final t in f['tiles'] as List) t['id']: _newId(),
      },
    };
    Object? renew(Object? value) => switch (value) {
          final List list => [for (final item in list) renew(item)],
          final Map map => <String, dynamic>{
              for (final MapEntry(:key, :value) in map.entries)
                key as String: const {'id', 'parent', 'folder', 'profile'}.contains(key)
                    ? fresh[value] ?? value
                    : renew(value),
            },
          _ => value,
        };
    change(() {
      (_deck['profiles'] as List).add(renew(source));
      if (scripts.isNotEmpty) {
        ((_deck['scripts'] ??= <dynamic>[]) as List).addAll(renew(scripts)! as List);
      }
      final all = (_deck['colors'] ??= <String, dynamic>{}) as Map;
      for (final MapEntry(:key, :value) in (data['colors'] as Map? ?? const {}).entries) {
        all.putIfAbsent(key, () => value);
      }
    });
    openProfile(fresh[source['id']]!);
  }

  void openProfile(String id) {
    _profileId = id;
    openFolder(folders.first['id']);
  }

  void addProfile(String name) {
    final id = _newId();
    change(() => (_deck['profiles'] as List).add(<String, dynamic>{
          'id': id,
          'name': name,
          'cols': cols,
          'rows': rows,
          'props': _copy((profile['props'] as Map? ?? const {}).cast()),
          'folders': [
            <String, dynamic>{'id': _newId(), 'name': 'Beranda', 'tiles': <dynamic>[]},
          ],
        }));
    openProfile(id);
  }

  void renameProfile(String name) => change(() => profile['name'] = name);

  bool removeProfile() {
    if (profiles.length == 1) return false;
    final gone = profile['id'];
    change(() => (_deck['profiles'] as List).removeWhere((p) => p['id'] == gone));
    openProfile(profiles.first['id']);
    return true;
  }

  /// Folder pertama adalah yang terbuka saat HP tersambung.
  void makeFirst(String id) => change(() {
        final all = profile['folders'] as List;
        final at = all.indexWhere((f) => f['id'] == id);
        all.insert(0, all.removeAt(at));
      });

  /// `null` kalau berhasil, selain itu alasannya.
  String? setGrid(int newCols, int newRows) {
    if (newCols < 1 || newRows < 1 || newCols > maxSide || newRows > maxSide) {
      return 'Ukuran grid 1 sampai $maxSide.';
    }
    for (final f in folders) {
      for (final Json t in f['tiles']) {
        if (t['x'] + t['w'] > newCols || t['y'] + t['h'] > newRows) {
          return 'Ada tombol di tepi folder ${f['name']}. Pindahkan dulu supaya tidak terpotong.';
        }
      }
    }
    change(() => profile.addAll({'cols': newCols, 'rows': newRows}));
    cell = null;
    return null;
  }

  String addFolder(String name, {String? parent}) {
    final id = _newId();
    change(() => (profile['folders'] as List).add(<String, dynamic>{
          'id': id,
          'name': name,
          'parent': ?parent,
          'tiles': <dynamic>[],
        }));
    return id;
  }

  void renameFolder(String id, String name) => change(
        () => folders.firstWhere((f) => f['id'] == id)['name'] = name,
        merge: 'nama/$id',
      );

  /// Menghapus folder beserta folder di dalamnya. Satu folder selalu tersisa.
  bool removeFolder(String id) {
    final gone = {id};
    var before = 0;
    while (before != gone.length) {
      before = gone.length;
      gone.addAll([for (final f in folders) if (gone.contains(f['parent'])) f['id']]);
    }
    if (folders.every((f) => gone.contains(f['id']))) return false;
    change(() => (profile['folders'] as List).removeWhere((f) => gone.contains(f['id'])));
    openFolder(folders.first['id']);
    return true;
  }

  /// Nama variabel yang sudah dibuat lewat aksi, untuk ditawarkan sebagai pilihan.
  Set<String> get ownVars {
    final found = <String>{};
    void visit(Object? value) {
      if (value is List) value.forEach(visit);
      if (value is Map) {
        final args = value['args'];
        if (const {'set', 'add'}.contains(value['action']) && args is Map && args['var'] is String) {
          found.add(args['var']);
        }
        value.values.forEach(visit);
      }
    }

    visit(_deck);
    return found..remove('');
  }

  String _newId() => '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${_counter++}';

  static Json _copy(Json value) => jsonDecode(jsonEncode(value));
}

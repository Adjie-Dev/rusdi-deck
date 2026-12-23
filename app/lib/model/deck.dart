import 'dart:ui';

import '../theme.dart';

/// Susunan tombol yang dikirim PC.
class Deck {
  Deck.fromJson(Map<String, dynamic> json)
      : profiles = [
          for (final p in json['profiles'] as List)
            Profile.fromJson(withColors(
              (p as Map).cast<String, dynamic>(),
              (json['colors'] as Map? ?? const {}).cast(),
            )),
        ];

  final List<Profile> profiles;
}

class Profile {
  Profile.fromJson(Map<String, dynamic> json)
      : id = json['id'],
        name = json['name'],
        cols = json['cols'],
        rows = json['rows'],
        look = GridLook.fromProps((json['props'] as Map?)?.cast<String, dynamic>() ?? const {}),
        folders = [for (final f in json['folders'] as List) Folder.fromJson(f)];

  final String id;
  final String name;
  final int cols;
  final int rows;
  final GridLook look;
  final List<Folder> folders;
}

/// Jarak dan sudut dihitung untuk kotak selebar 120, lalu ikut membesar bersama kotaknya.
class GridLook {
  const GridLook({
    this.gap = 12,
    this.radius = 22,
    this.background,
    this.shadow = true,
    this.image,
    this.dim = 0,
  });

  GridLook.fromProps(Map<String, dynamic> props)
      : gap = (props['gap'] as num? ?? 12).toDouble(),
        radius = (props['radius'] as num? ?? 22).toDouble(),
        background = parseColor(props['background']),
        shadow = props['shadow'] != false,
        image = props['image'] as String?,
        dim = (props['imageDim'] as num? ?? 0) / 100;

  static const reference = 120.0;

  final double gap;
  final double radius;
  final Color? background;
  final bool shadow;

  /// Gambar di belakang seluruh grid.
  final String? image;

  /// Seberapa gelap gambarnya, 0 sampai 1.
  final double dim;

  /// Jarak isi dari tepi, supaya tidak terpotong lengkung sudut.
  double get inset => radius * 0.293 + 5.5;

  /// Sisi kotak terbesar yang membuat seluruh grid muat di [box].
  ///
  /// [edges] menyisakan jarak yang sama di sekeliling grid.
  double cellFor(int cols, int rows, Size box, {bool edges = false}) {
    final part = gap / reference;
    final more = edges ? 1 : -1;
    final wide = box.width / (cols + (cols + more) * part);
    final tall = box.height / (rows + (rows + more) * part);
    return (wide < tall ? wide : tall).clamp(8.0, double.infinity);
  }
}

class Folder {
  Folder.fromJson(Map<String, dynamic> json)
      : id = json['id'],
        name = json['name'],
        parent = json['parent'],
        flow = (json['props'] as Map?)?['flow'] == true,
        tiles = [for (final t in json['tiles'] as List) Tile.fromJson(t)];

  final String id;
  final String name;
  final String? parent;

  /// Tombol ditata otomatis mengikuti lebar layar, bukan pada posisi tetap.
  final bool flow;
  final List<Tile> tiles;
}

class Tile {
  Tile.fromJson(Map<String, dynamic> json)
      : id = json['id'],
        kind = json['kind'],
        x = json['x'],
        y = json['y'],
        w = json['w'],
        h = json['h'],
        props = (json['props'] as Map?)?.cast<String, dynamic>() ?? const {},
        sound = json['sound'],
        triggers = switch (json['triggers']) {
          final List names => {...names.cast<String>()},
          final Map steps => {for (final e in steps.entries) if ((e.value as List).isNotEmpty) e.key},
          _ => const {},
        };

  final String id;
  final String kind;
  final int x;
  final int y;
  final int w;
  final int h;
  final Map<String, dynamic> props;
  final Set<String> triggers;

  /// Suara yang diputar tombol ini, supaya bisa ditandai selagi berbunyi.
  final String? sound;

  String get label => props['label'] as String? ?? '';
}

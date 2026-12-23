import 'model/deck.dart';
import 'theme.dart';
import 'tiles/tile_face.dart';

/// Tombol tiap folder untuk widget di layar utama HP, yang menekan PC tanpa membuka aplikasi.
List<Map<String, dynamic>> homeButtons(Deck deck, AppColors colors) {
  final many = deck.profiles.length > 1;
  return [
    for (final profile in deck.profiles)
      for (final folder in profile.folders)
        if ([for (final tile in folder.tiles) ?_button(tile, colors)] case final buttons
            when buttons.isNotEmpty)
          {
            'id': folder.id,
            'name': many ? '${profile.name} · ${folder.name}' : folder.name,
            'buttons': buttons,
          },
  ];
}

Map<String, dynamic>? _button(Tile tile, AppColors colors) {
  final kind = ['down', 'tap'].where(tile.triggers.contains).firstOrNull;
  if (kind == null || (tile.kind != 'button' && tile.kind != 'sound')) return null;
  final color = TileFace.colorOf(tile, tile.props, colors);
  // Nilai yang berubah-ubah tidak bisa ditampilkan di sana.
  final label = tile.label.replaceAll(RegExp(r'\{\{.*?\}\}'), '').trim();
  final sound = tile.sound ?? (tile.kind == 'sound' ? tile.id : null);
  final file = sound?.split(RegExp(r'[:/\\]')).last.replaceFirst(RegExp(r'\.\w+$'), '');
  return {
    'tile': tile.id,
    'kind': kind,
    'name': label.isNotEmpty ? label : file ?? 'Tombol',
    'color': colorHex(color),
    'ink': colorHex(parseColor(tile.props['textColor']) ?? inkOn(color)),
    'sound': sound != null,
  };
}

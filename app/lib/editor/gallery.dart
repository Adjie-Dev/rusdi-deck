import 'package:flutter/material.dart';

import '../lucide.dart';
import '../theme.dart';
import 'draft.dart';
import 'fields.dart';
import 'file_drop.dart';
import 'host_port.dart';
import 'palette.dart';

/// Memasukkan gambar atau huruf dari PC. Tanpa [paths] dibuka jendela pilih berkas.
Future<List<Json>> bringAssets(HostPort port, [List<String>? paths]) async {
  final got = paths == null
      ? await port.ask('pick_assets')
      : await port.ask('add_assets', {'paths': paths});
  return (got as List? ?? const []).cast<Json>();
}

/// Mengembalikan gambar yang dipilih, `null` berarti batal.
Future<String?> pickPicture(BuildContext context, {String? current}) => openSheet<String>(
      context,
      (sheet) => DeckScope.carry(
        context,
        Sheet(
          title: 'Pilih gambar',
          width: 560,
          height: 520,
          child: Gallery(current: current, onPick: (id) => Navigator.pop(sheet, id)),
        ),
      ),
    );

/// Semua gambar milik pengguna, dengan tombol untuk menambah.
class Gallery extends StatefulWidget {
  const Gallery({super.key, required this.current, required this.onPick});

  final String? current;
  final ValueChanged<String> onPick;

  @override
  State<Gallery> createState() => _GalleryState();
}

class _GalleryState extends State<Gallery> {
  bool _busy = false;

  /// Satu gambar langsung dipakai. Kalau banyak, pengguna memilih dari daftar.
  Future<void> _bring(HostPort port, [List<String>? paths]) async {
    setState(() => _busy = true);
    final added = [
      for (final asset in await bringAssets(port, paths))
        if (asset['kind'] == 'image') asset['id'] as String,
    ];
    if (!mounted) return;
    setState(() => _busy = false);
    if (added.length == 1) widget.onPick(added.single);
  }

  Future<void> _remove(DeckScope scope, Json picture) async {
    final used = scope.draft.uses(picture['id']);
    final sure = await confirm(
      context,
      title: 'Hapus gambar ${picture['name']}?',
      text: used == 0
          ? 'Tidak ada widget yang memakainya. Berkas aslinya di PC tidak disentuh.'
          : 'Dipakai di $used tempat, dan di sana gambarnya akan kosong. '
              'Berkas aslinya di PC tidak disentuh.',
      action: 'Hapus gambar',
    );
    if (sure) scope.port.send({'t': 'remove_asset', 'id': picture['id']});
  }

  @override
  Widget build(BuildContext context) {
    final scope = DeckScope.of(context)!;
    final port = scope.port;
    return DropArea(
      onDrop: (_, paths) => _bring(port, paths),
      child: ListenableBuilder(
        listenable: port,
        builder: (context, _) {
          final pictures = port.pictures;
          final add = FilledButton.icon(
            onPressed: _busy ? null : () => _bring(port),
            icon: const Icon(Lucide.imagePlus),
            label: Text(_busy ? 'Menunggu…' : 'Pilih dari PC'),
          );
          if (pictures.isEmpty) {
            return Nothing(
              icon: Lucide.image,
              title: 'Belum ada gambar',
              text: 'PNG, JPG, WebP, dan GIF. Boleh juga diseret dari Explorer ke sini, '
                  'satu folder sekaligus.',
              action: add,
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('Seret gambar atau folder dari Explorer ke sini.',
                        style: TextStyle(color: context.colors.muted)),
                  ),
                  add,
                ],
              ),
              const SizedBox(height: 13),
              Expanded(
                child: GridView.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 112,
                    mainAxisExtent: 124,
                    mainAxisSpacing: 6,
                    crossAxisSpacing: 6,
                  ),
                  itemCount: pictures.length,
                  itemBuilder: (context, i) => _PictureCell(
                    picture: pictures[i],
                    selected: pictures[i]['id'] == widget.current,
                    onTap: () => widget.onPick(pictures[i]['id']),
                    onRemove: () => _remove(scope, pictures[i]),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _PictureCell extends StatelessWidget {
  const _PictureCell({
    required this.picture,
    required this.selected,
    required this.onTap,
    required this.onRemove,
  });

  final Json picture;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final String name = picture['name'];
    return Near(
      label: 'Gambar $name',
      selected: selected,
      onTap: onTap,
      onMenu: (at) => openMenu(context, at: at, [
        MenuEntry('Hapus', onRemove, icon: Lucide.trash2, danger: true),
      ]),
      builder: (context, near) => Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: selected ? c.accentSoft : (near ? c.card : c.background),
          borderRadius: BorderRadius.circular(Corner.large),
          border: Border.all(color: selected ? c.accent : c.border),
        ),
        child: Stack(
          children: [
            Column(
              children: [
                Expanded(child: Center(child: Picture(picture['id'], size: 84))),
                const SizedBox(height: 6),
                Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: TextSize.small, height: 1.25, color: c.muted)),
              ],
            ),
            if (near)
              Positioned(
                right: 0,
                top: 0,
                child: SquareButton(
                  icon: Lucide.trash2,
                  tooltip: 'Hapus $name',
                  size: 28,
                  onTap: onRemove,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Gambar milik pengguna dalam ukuran kecil.
class Picture extends StatelessWidget {
  const Picture(this.id, {super.key, required this.size});

  final String? id;
  final double size;

  @override
  Widget build(BuildContext context) {
    final assets = DeckScope.of(context)?.port.feeds.assets;
    if (assets == null) return SizedBox.square(dimension: size);
    return ListenableBuilder(
      listenable: assets,
      builder: (context, _) {
        final image = assets.image(id, side: size * MediaQuery.devicePixelRatioOf(context));
        return SizedBox.square(
          dimension: size,
          child: image == null
              ? Icon(Lucide.image, size: size * 0.6, color: context.colors.faint)
              : Image(image: image, fit: BoxFit.contain, gaplessPlayback: true),
        );
      },
    );
  }
}

/// Isian gambar: contoh kecil, namanya, dan tombol untuk melepas.
class ImageField extends StatelessWidget {
  const ImageField({super.key, required this.value, required this.onChanged});

  final String? value;

  /// `null` berarti tanpa gambar.
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final own = DeckScope.of(context)
        ?.port
        .pictures
        .where((p) => p['id'] == value)
        .firstOrNull;
    return Row(
      children: [
        Expanded(
          child: Near(
            label: value == null ? 'Pilih gambar' : 'Ganti gambar',
            onTap: () async {
              final picked = await pickPicture(context, current: value);
              if (picked != null) onChanged(picked);
            },
            builder: (context, near) => Container(
              height: controlHeight,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: c.background,
                borderRadius: BorderRadius.circular(Corner.medium),
                border: Border.all(color: near ? c.borderLight : c.border),
              ),
              child: Row(
                children: [
                  if (value == null)
                    Icon(Lucide.imagePlus, size: 18, color: c.faint)
                  else
                    Picture(value, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      value == null ? 'Pilih gambar' : own?['name'] ?? 'Gambar tidak ditemukan',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(height: 1.25, color: value == null ? c.faint : c.text),
                    ),
                  ),
                  Icon(Lucide.chevronDown, size: 14, color: c.faint),
                ],
              ),
            ),
          ),
        ),
        if (value != null) ...[
          const SizedBox(width: 6),
          SquareButton(
            icon: Lucide.x,
            tooltip: 'Tanpa gambar',
            onTap: () => onChanged(null),
          ),
        ],
      ],
    );
  }
}

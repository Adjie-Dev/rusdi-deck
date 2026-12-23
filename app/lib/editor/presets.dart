import 'package:flutter/material.dart';

import '../lucide.dart';
import '../model/deck.dart';
import '../theme.dart';
import '../tiles/feeds.dart';
import '../tiles/tile_face.dart';
import 'board.dart';
import 'catalog.dart';
import 'draft.dart';
import 'fields.dart';
import 'host_port.dart';
import 'live_editors.dart';

/// Daftar widget siap pakai untuk kotak kosong yang dipilih.
Future<Preset?> showPresets(BuildContext context, HostPort port) =>
    openSheet<Preset>(context, (_) => _PresetSheet(port: port));

class _PresetSheet extends StatefulWidget {
  const _PresetSheet({required this.port});

  final HostPort port;

  @override
  State<_PresetSheet> createState() => _PresetSheetState();
}

class _PresetSheetState extends State<_PresetSheet> {
  String _query = '';

  /// Suara yang dipilih langsung jadi tombol di kotak ini.
  Future<void> _findSound() async {
    final file = await searchSounds(context, widget.port, picking: true);
    if (file == null || !mounted) return;
    final known = widget.port.sounds.where((s) => s['file'] == file).firstOrNull;
    final name = file.split(RegExp(r'[\\/]')).last.replaceFirst(RegExp(r'\.[^.]+$'), '');
    final sound = known ?? {'file': file, 'label': name.replaceAll('_', ' ').trim()};
    Navigator.pop(context, Preset(sound['label'], '', soundTile(sound)));
  }

  @override
  Widget build(BuildContext context) {
    final sounds = widget.port.sounds;
    final groups = {
      ...presets,
      if (sounds.isNotEmpty)
        'Dari Soundboard': [
          for (final sound in sounds)
            Preset(sound['label'], 'Langsung bunyi saat disentuh', soundTile(sound)),
        ],
    };
    final found = {
      for (final MapEntry(key: group, value: items) in groups.entries)
        group: [
          for (final preset in items)
            if ('${preset.name} ${preset.about} $group'.toLowerCase().contains(_query)) preset,
        ],
    }..removeWhere((_, items) => items.isEmpty);
    return Sheet(
      title: 'Tambah widget',
      width: 720,
      height: 560,
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Expanded(
                  child: SearchBox(
                      hint: 'Cari widget', onChanged: (q) => setState(() => _query = q)),
                ),
                const SizedBox(width: 10),
                OutlinedButton.icon(
                  onPressed: _findSound,
                  icon: const Icon(Lucide.megaphone),
                  label: const Text('Cari suara di PC'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 13),
          const Divider(),
          Expanded(
            child: found.isEmpty
                ? const Nothing(icon: Lucide.search, title: 'Tidak ada yang cocok')
                : ListView(
                    padding: const EdgeInsets.fromLTRB(20, 13, 20, 20),
                    children: [
                      for (final MapEntry(key: group, value: items) in found.entries) ...[
                        Caption(group),
                        LayoutBuilder(
                          builder: (context, box) => Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              for (final preset in items)
                                SizedBox(
                                  width: (box.maxWidth - 10) / 2,
                                  child: _PresetCard(preset, widget.port),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

final _sample = Feeds.sample();

class _PresetCard extends StatelessWidget {
  const _PresetCard(this.preset, this.port);

  final Preset preset;
  final HostPort port;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    const look = GridLook();
    final cell = look.cellFor(preset.w, preset.h, const Size(84, 64));
    double side(int n) => cell * (n + (n - 1) * look.gap / GridLook.reference);
    final Json tile = {
      'id': 'contoh',
      'x': 0,
      'y': 0,
      'w': preset.w,
      'h': preset.h,
      'props': <String, dynamic>{},
      ...preset.tile,
    };
    return Near(
      label: preset.name,
      onTap: () => Navigator.pop(context, preset),
      builder: (context, near) => Container(
        height: 84,
        padding: const EdgeInsets.symmetric(horizontal: 13),
        decoration: BoxDecoration(
          color: near ? c.card : c.panel,
          borderRadius: BorderRadius.circular(Corner.large),
          border: Border.all(color: near ? c.accent : c.border),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 84,
              child: Center(
                child: SizedBox(
                  width: side(preset.w),
                  height: side(preset.h),
                  child: ListenableBuilder(
                    listenable: port.live,
                    builder: (context, _) =>
                        TileFace(tile: faceOf(tile), cell: cell, vars: port.live.vars, feeds: _sample),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(preset.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: TextSize.subtitle, fontWeight: FontWeight.w600, height: 1.25)),
                  const SizedBox(height: 3),
                  Text(preset.about,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: TextSize.small, height: 1.25, color: c.muted)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Kotak pencarian yang langsung menyaring.
class SearchBox extends StatelessWidget {
  const SearchBox({super.key, required this.hint, required this.onChanged, this.autofocus = true});

  final String hint;

  /// Menerima kata yang sudah dikecilkan hurufnya.
  final ValueChanged<String> onChanged;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => TextField(
        autofocus: autofocus,
        onChanged: (text) => onChanged(text.trim().toLowerCase()),
        style: const TextStyle(height: 1.25),
        decoration: InputDecoration(
          hintText: hint,
          prefixIcon: const Icon(Lucide.search, size: 16),
          prefixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 36),
        ),
      );
}

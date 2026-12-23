import 'package:flutter/material.dart';

import '../lucide.dart';
import '../model/deck.dart';
import '../theme.dart';
import '../tiles/tile_face.dart';
import 'catalog.dart';
import 'draft.dart';
import 'fields.dart';
import 'file_drop.dart';
import 'host_port.dart';
import 'live_editors.dart';
import 'pickers.dart';

/// Semua suara di Soundboard. Klik untuk mendengar dan mengatur.
class SoundsPage extends StatefulWidget {
  const SoundsPage({super.key, required this.draft, required this.port});

  final DeckDraft draft;
  final HostPort port;

  @override
  State<SoundsPage> createState() => _SoundsPageState();
}

class _SoundsPageState extends State<SoundsPage> {
  static const _cell = 120.0;

  String? _file;
  double? _loudness;
  late Future<dynamic> _speakers = widget.port.ask('list_speakers');

  HostPort get port => widget.port;

  Tile _face(Json sound) => Tile.fromJson(withColors({
        'id': 'suara:${sound['file']}',
        'kind': 'sound',
        'x': 0,
        'y': 0,
        'w': 1,
        'h': 1,
        'props': {
          'label': sound['label'],
          ...?(sound['props'] as Map?)?.cast<String, dynamic>(),
        },
        'triggers': ['down'],
      }, widget.draft.colors));

  bool _dropping = false;

  /// Suara yang diseret dari Explorer langsung masuk Soundboard, tanpa dipindah.
  Future<void> _keep(List<String> paths) async {
    var kept = 0;
    for (final path in paths) {
      if (kindOf(path) != Dropped.sound) continue;
      if (await port.ask('keep_path', {'path': path}) is String) kept++;
    }
    if (!mounted) return;
    say(context, kept == 0 ? 'Tidak ada berkas suara di situ.' : '$kept suara masuk Soundboard.');
  }

  @override
  Widget build(BuildContext context) {
    final sound = port.sounds.where((s) => s['file'] == _file).firstOrNull;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(13, 8, 13, 13),
                child: PageHeader(
                  title: 'Soundboard',
                  subtitle: '${port.sounds.length} suara',
                  actions: [
                    ListenableBuilder(
                      listenable: port.live,
                      builder: (context, _) => OutlinedButton.icon(
                        onPressed: port.live.playing.isEmpty
                            ? null
                            : () => port.send({'t': 'stop_sounds'}),
                        icon: const Icon(Lucide.circleStop),
                        label: const Text('Hentikan'),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => port.send({'t': 'open_sounds'}),
                      icon: const Icon(Lucide.folderOpen),
                      label: const Text('Buka folder'),
                    ),
                    FilledButton.icon(
                      onPressed: () => searchSounds(context, port),
                      icon: const Icon(Lucide.search),
                      label: const Text('Cari suara di PC'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: DropArea(
                  onOver: (at) {
                    if ((at != null) != _dropping) setState(() => _dropping = at != null);
                  },
                  onDrop: (_, paths) => _keep(paths),
                  child: DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(
                      border: _dropping
                          ? Border.all(color: context.colors.accent, width: 3)
                          : null,
                    ),
                    child: port.sounds.isEmpty ? _empty() : _grid(),
                  ),
                ),
              ),
            ],
          ),
        ),
        const VerticalDivider(),
        SizedBox(
          width: 300,
          child: ColoredBox(
            color: context.colors.panel,
            child: ListView(
              padding: const EdgeInsets.all(13),
              children: [
                ..._all(),
                if (sound != null)
                  _SoundSettings(
                    key: ValueKey(_file),
                    sound: sound,
                    draft: widget.draft,
                    port: port,
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _empty() => const Nothing(
        icon: Lucide.megaphone,
        title: 'Belum ada suara',
        text: 'Klik Cari suara di PC, ketik nama berkas atau foldernya, lalu tekan Tambah. '
            'Berkasnya tidak perlu dipindah. Tombolnya langsung muncul di sini dan di HP.',
      );

  Widget _grid() => ListenableBuilder(
        listenable: port.live,
        builder: (context, _) => Align(
          alignment: Alignment.topLeft,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(13, 6, 13, 26),
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [for (final sound in port.sounds) _tile(sound)],
            ),
          ),
        ),
      );

  Widget _tile(Json sound) {
    final face = _face(sound);
    return SizedBox.square(
      dimension: _cell,
      child: Near(
        label: 'Putar ${face.label}',
        selected: sound['file'] == _file,
        onTap: () {
          setState(() => _file = sound['file']);
          port.send({'t': 'play_sound', 'file': sound['file']});
        },
        builder: (context, near) => Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            TileFace(tile: face, cell: _cell, playing: port.live.playing.contains(face.id)),
            if (near || sound['file'] == _file)
              Positioned.fill(
                left: -4,
                top: -4,
                right: -4,
                bottom: -4,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(26),
                    border: Border.all(
                      color: sound['file'] == _file
                          ? context.colors.accent
                          : context.colors.borderLight,
                      width: 2,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _all() => [
        const Caption('Semua suara'),
        Labeled(
          'Keluar di',
          child: FutureBuilder(
            future: _speakers,
            builder: (context, answer) {
              final data = answer.data is Map ? answer.data as Map : const {};
              return Choice(
                value: data['chosen'] as String? ?? '',
                options: {
                  '': 'Speaker bawaan Windows',
                  for (final s in data['speakers'] as List? ?? const []) s['id']: s['name'],
                },
                onChanged: (id) {
                  port.send({'t': 'use_speaker', 'id': id.isEmpty ? null : id});
                  setState(() => _speakers = port.ask('list_speakers'));
                },
              );
            },
          ),
        ),
        Amount(
          label: 'Volume',
          value: _loudness ?? (port.info['loudness'] as num? ?? 1) * 100,
          max: 100,
          unit: '%',
          onChanged: (v) => setState(() => _loudness = v.toDouble()),
          onDone: (v) => port.send({'t': 'set_loudness', 'volume': v / 100}),
        ),
      ];
}

class _SoundSettings extends StatefulWidget {
  const _SoundSettings({super.key, required this.sound, required this.draft, required this.port});

  final Json sound;
  final DeckDraft draft;
  final HostPort port;

  @override
  State<_SoundSettings> createState() => _SoundSettingsState();
}

class _SoundSettingsState extends State<_SoundSettings> {
  late Json _props = {...?(widget.sound['props'] as Map?)?.cast<String, dynamic>()};

  void _keep(String key, Object? value) =>
      setState(() => _props = {..._props, key: value}..removeWhere((_, v) => v == null || v == ''));

  void _set(String key, Object? value) {
    _keep(key, value);
    widget.port.send({'t': 'save_sound', 'file': widget.sound['file'], 'props': _props});
  }

  void _place() {
    final draft = widget.draft..cell = null;
    final placed = draft.add(soundTile({...widget.sound, 'props': _props}));
    say(
      context,
      placed
          ? 'Ditaruh di folder ${draft.folder['name']}.'
          : 'Folder ${draft.folder['name']} penuh. Perbesar grid atau pilih folder lain.',
    );
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(),
          const SizedBox(height: 13),
          Caption(widget.sound['label']),
          Amount(
            label: 'Volume suara ini',
            value: (_props['volume'] as num? ?? 100).toDouble(),
            max: 100,
            unit: '%',
            onChanged: (v) => _keep('volume', v),
            onDone: (v) => _set('volume', v == 100 ? null : v),
          ),
          Labeled(
            'Tulisan',
            child: TextBox(
              value: _props['label'] ?? '',
              hint: widget.sound['label'],
              onChanged: (text) => _set('label', text),
            ),
          ),
          Labeled(
            'Ikon',
            child: IconField(value: _props['icon'], onChanged: (icon) => _set('icon', icon)),
          ),
          Labeled(
            'Warna',
            child: ColorField(
              value: _props['color'],
              base: soundColor(widget.sound['file']),
              onChanged: (color) => _set('color', color),
            ),
          ),
          DashedButton(
            label: 'Taruh di folder ${widget.draft.folder['name']}',
            onTap: _place,
          ),
          // Suara dari folder Soundboard dikeluarkan dengan memindah berkasnya.
          if (widget.sound['kept'] == true)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: TextButton(
                onPressed: () =>
                    widget.port.send({'t': 'drop_sound', 'file': widget.sound['file']}),
                child: const Text('Keluarkan dari Soundboard'),
              ),
            ),
        ],
      );
}

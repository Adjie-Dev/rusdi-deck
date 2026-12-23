import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../lucide.dart';
import '../model/deck.dart';
import '../theme.dart';
import '../tiles/tile_grid.dart';
import '../tiles/tile_face.dart' show Wallpaper;
import 'board.dart';
import 'catalog.dart';
import 'clip.dart';
import 'draft.dart';
import 'fields.dart';
import 'file_drop.dart';
import 'folder_panel.dart';
import 'gallery.dart';
import 'host_port.dart';
import 'palette.dart';
import 'pickers.dart';
import 'presets.dart';
import 'share_profile.dart';
import 'tile_editor.dart';

/// Grid folder yang terbuka, atau halaman ubah widget kalau salah satunya dipilih.
class DeckView extends StatefulWidget {
  const DeckView({super.key, required this.draft, required this.port, required this.onSounds});

  final DeckDraft draft;
  final HostPort port;
  final VoidCallback onSounds;

  @override
  State<DeckView> createState() => _DeckViewState();
}

class _DeckViewState extends State<DeckView> {
  static const _largestCell = 190.0;

  final _keys = FocusNode();
  bool _folders = true;

  DeckDraft get draft => widget.draft;
  HostPort get port => widget.port;

  @override
  void dispose() {
    _keys.dispose();
    super.dispose();
  }

  /// Pintasan papan tidak berlaku selagi terkunci.
  VoidCallback _free(VoidCallback run) => () => draft.locked ? null : run();

  VoidCallback _nudge(int dx, int dy) => _free(() {
        if (draft.chosen.isNotEmpty) draft.shift(dx, dy);
      });

  /// Berkas dari Explorer jadi gambar, suara, atau tombol pembuka, tergantung jenisnya.
  Future<void> _drop(int x, int y, List<String> paths) async {
    if (draft.locked) return;
    final under = draft.tileAt(x, y);
    final only = paths.length == 1 ? kindOf(paths.single) : null;
    if (under != null && only == Dropped.picture) {
      final id = (await bringAssets(port, paths)).firstOrNull?['id'];
      if (id == null) return;
      draft.select(under['id']);
      return draft.setProp('image', id);
    }
    under == null ? draft.selectCell(x, y) : draft.select(null);
    for (final path in paths) {
      final tile = await _tileFor(path);
      if (!mounted) return;
      if (tile != null && !draft.add(tile)) return say(context, 'Folder ini penuh.');
    }
  }

  Future<Json?> _tileFor(String path) async {
    switch (kindOf(path)) {
      case Dropped.picture:
        final id = (await bringAssets(port, [path])).firstOrNull?['id'];
        return id == null
            ? null
            : {
                'props': {'image': id}
              };
      case Dropped.font:
        final font = (await bringAssets(port, [path])).firstOrNull;
        if (font != null && mounted) {
          say(context, 'Huruf ${font['name']} sudah bisa dipilih di Tipografi.');
        }
        return null;
      case Dropped.sound:
        final file = await port.ask('keep_path', {'path': path});
        return file is String
            ? soundTile({'file': file, 'label': nameOf(file).replaceAll('_', ' ').trim()})
            : null;
      case Dropped.profile:
        await openProfileFile(context, draft, port, path: path);
        return null;
      case Dropped.other:
        final icon = await port.ask('app_icon', {'path': path});
        return {
          'props': {'label': nameOf(path), 'icon': ?icon},
          'triggers': {
            'tap': [
              {
                'action': 'open',
                'args': {'target': path}
              }
            ]
          },
        };
    }
  }

  Future<void> _add(int x, int y) async {
    draft.selectCell(x, y);
    final pick = await showPresets(context, port);
    if (!mounted) return;
    if (pick == null) return draft.select(null);
    if (!draft.add(pick.tile, w: pick.w, h: pick.h)) {
      say(context, 'Folder ini penuh. Perbesar grid atau pilih folder lain.');
    } else if (pick.setup) {
      draft.edit(draft.tileId!);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (draft.editing && draft.tile != null) {
      return TileEditor(key: ValueKey(draft.tileId), draft: draft, port: port);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: _grid()),
        const VerticalDivider(),
        FolderPanel(
          draft: draft,
          onSounds: widget.onSounds,
          open: _folders,
          onToggle: () => setState(() => _folders = !_folders),
        ),
      ],
    );
  }

  Widget _grid() {
    final look = GridLook.fromProps(draft.gridProps);
    final many = draft.chosen.length;
    final step = _largestCell * (1 + look.gap / GridLook.reference);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.delete): _free(draft.removeChosen),
        const SingleActivator(LogicalKeyboardKey.keyD, control: true):
            _free(() => duplicateChosen(context, draft)),
        const SingleActivator(LogicalKeyboardKey.keyA, control: true): _free(draft.chooseAll),
        const SingleActivator(LogicalKeyboardKey.keyC, control: true):
            _free(() => copyChosen(draft)),
        const SingleActivator(LogicalKeyboardKey.keyX, control: true):
            _free(() => copyChosen(draft, cut: true)),
        const SingleActivator(LogicalKeyboardKey.keyV, control: true):
            _free(() => pasteClip(context, draft)),
        const SingleActivator(LogicalKeyboardKey.keyV, control: true, shift: true):
            _free(() => pasteStyle(context, draft)),
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true): draft.undo,
        const SingleActivator(LogicalKeyboardKey.escape): () => draft.select(null),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): _nudge(-1, 0),
        const SingleActivator(LogicalKeyboardKey.arrowRight): _nudge(1, 0),
        const SingleActivator(LogicalKeyboardKey.arrowUp): _nudge(0, -1),
        const SingleActivator(LogicalKeyboardKey.arrowDown): _nudge(0, 1),
      },
      child: Focus(
        focusNode: _keys,
        autofocus: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            _keys.requestFocus();
            draft.select(null);
          },
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(13, 8, 13, 6),
                child: PageHeader(
                  title: draft.folder['name'],
                  subtitle: many > 1
                      ? '$many widget dipilih'
                      : 'Grid ${draft.cols} × ${draft.rows}',
                  actions: [
                    if (many > 1 && !draft.locked) ...[
                      Builder(
                        builder: (context) => SquareButton(
                          icon: Lucide.palette,
                          tooltip: 'Warna latar semuanya',
                          onTap: () => openColors(
                            context,
                            colorOf(context, draft.chosenTiles.first['props']['color']) ??
                                context.colors.panel,
                            (color) => draft.paintChosen('color', color),
                          ),
                        ),
                      ),
                      SquareButton(
                        icon: Lucide.trash2,
                        tooltip: 'Hapus $many widget',
                        onTap: draft.removeChosen,
                      ),
                    ],
                    if (draft.locked)
                      OutlinedButton.icon(
                        onPressed: draft.toggleLock,
                        icon: const Icon(Lucide.lockOpen, size: 18),
                        label: const Text('Buka kunci'),
                      )
                    else ...[
                      Tooltip(
                        message: 'Terkunci: widget dijalankan saat diklik, bukan diubah',
                        child: FilledButton.icon(
                          onPressed: draft.toggleLock,
                          icon: const Icon(Lucide.lock, size: 18),
                          label: const Text('Kunci'),
                        ),
                      ),
                      Builder(
                        builder: (context) => SquareButton(
                          icon: Lucide.ellipsisVertical,
                          tooltip: 'Lainnya',
                          onTap: () => openMenu(context, [
                            MenuEntry('Atur grid', _showGrid, icon: Lucide.layoutGrid),
                            MenuEntry('Urungkan', draft.canUndo ? draft.undo : null,
                                icon: Lucide.undo2, detail: 'Ctrl+Z'),
                          ]),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: Wallpaper(
                  look: look,
                  assets: port.feeds.assets,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(32, 13, 32, 13),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: step * draft.cols,
                          maxHeight: step * draft.rows,
                        ),
                        child: ListenableBuilder(
                          listenable: port.live,
                          builder: (context, _) => draft.locked
                              ? FixedGrid(
                                  folder: folderOf(draft.folder, draft.colors),
                                  cols: draft.cols,
                                  rows: draft.rows,
                                  look: look,
                                  actions: port,
                                  vars: port.live.vars,
                                  playing: port.live.playing,
                                )
                              : Board(
                                  draft: draft,
                                  look: look,
                                  vars: port.live.vars,
                                  feeds: port.feeds,
                                  onAdd: _add,
                                  onDrop: _drop,
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showGrid() => showDialog<void>(
        context: context,
        // Tanpa penggelap, supaya perubahan grid langsung kelihatan.
        barrierColor: Colors.transparent,
        builder: (context) => Dialog(
          alignment: Alignment.topRight,
          insetPadding: EdgeInsets.fromLTRB(0, 106, _folders ? 221 : 57, 32),
          child: SizedBox(
            width: 300,
            child: ListenableBuilder(
              listenable: draft,
              builder: (context, _) => DeckScope(
                draft: draft,
                port: port,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(13),
                  child: _GridSettings(draft: draft),
                ),
              ),
            ),
          ),
        ),
      );
}

class _GridSettings extends StatelessWidget {
  const _GridSettings({required this.draft});

  final DeckDraft draft;

  @override
  Widget build(BuildContext context) {
    final props = (draft.profile['props'] as Map? ?? const {}).cast<String, dynamic>();
    final look = GridLook.fromProps(props);
    void resize(int cols, int rows) {
      final problem = draft.setGrid(cols, rows);
      if (problem != null) say(context, problem);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Caption('Grid profil ini'),
        Row(
          children: [
            Expanded(
              child: _Stepper(
                name: 'Kolom',
                value: draft.cols,
                onChanged: (n) => resize(n, draft.rows),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _Stepper(
                name: 'Baris',
                value: draft.rows,
                onChanged: (n) => resize(draft.cols, n),
              ),
            ),
          ],
        ),
        Amount(
          label: 'Jarak',
          value: look.gap,
          max: 40,
          onChanged: (v) => draft.setLook('gap', v == 12 ? null : v),
        ),
        Amount(
          label: 'Lengkung sudut',
          value: look.radius,
          max: 60,
          onChanged: (v) => draft.setLook('radius', v == 22 ? null : v),
        ),
        Labeled(
          'Latar di HP',
          child: ColorField(
            value: props['background'],
            base: context.colors.background,
            onChanged: (color) => draft.setLook('background', color),
          ),
        ),
        Labeled(
          'Gambar latar',
          child: ImageField(
            value: props['image'],
            onChanged: (id) => draft.setLook('image', id),
          ),
        ),
        if (props['image'] != null)
          Amount(
            label: 'Gelapkan gambar',
            value: look.dim * 100,
            max: 90,
            unit: '%',
            onChanged: (v) => draft.setLook('imageDim', v == 0 ? null : v),
          ),
        Row(
          children: [
            const Expanded(
              child: Text('Bayangan widget', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
            Toggle(
              label: 'Bayangan widget',
              value: look.shadow,
              onChanged: (on) => draft.setLook('shadow', on ? null : false),
            ),
          ],
        ),
      ],
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.name, required this.value, required this.onChanged});

  final String name;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Labeled(
      name,
      child: Container(
        height: controlHeight,
        padding: const EdgeInsets.symmetric(horizontal: 5),
        decoration: BoxDecoration(
          color: c.background,
          borderRadius: BorderRadius.circular(Corner.medium),
          border: Border.all(color: c.border),
        ),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Kurangi ${name.toLowerCase()}',
              onPressed: value > 1 ? () => onChanged(value - 1) : null,
              icon: const Icon(Lucide.minus),
            ),
            Expanded(
              child: Text('$value',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            IconButton(
              tooltip: 'Tambah ${name.toLowerCase()}',
              onPressed: value < DeckDraft.maxSide ? () => onChanged(value + 1) : null,
              icon: const Icon(Lucide.plus),
            ),
          ],
        ),
      ),
    );
  }
}

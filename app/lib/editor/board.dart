import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../lucide.dart';
import '../model/deck.dart';
import '../theme.dart';
import '../tiles/feeds.dart';
import '../tiles/tile_face.dart';
import 'clip.dart';
import 'draft.dart';
import 'fields.dart';
import 'file_drop.dart';

/// Sama dengan yang diterima HP: tahu suara mana yang diputar sebuah tombol.
Tile faceOf(Json tile, [Json colors = const {}]) {
  final steps = (tile['triggers'] as Map? ?? const {}).values.expand((s) => s as List);
  final sound = steps.where((s) => s['action'] == 'sound').firstOrNull?['args']?['file'];
  return Tile.fromJson({
    ...withColors(tile, colors),
    'sound': sound == null ? null : 'suara:$sound',
  });
}

Folder folderOf(Json folder, Json colors) => Folder.fromJson({...folder, 'tiles': const <dynamic>[]})
  ..tiles.addAll([for (final Json t in folder['tiles']) faceOf(t, colors)]);

/// Papan widget yang bisa diseret dan diubah ukurannya.
class Board extends StatefulWidget {
  const Board({
    super.key,
    required this.draft,
    required this.look,
    required this.vars,
    required this.feeds,
    required this.onAdd,
    required this.onDrop,
  });

  final DeckDraft draft;
  final GridLook look;
  final Map<String, dynamic> vars;
  final Feeds feeds;
  final void Function(int x, int y) onAdd;

  /// Berkas dari Explorer dilepas di kotak ini.
  final void Function(int x, int y, List<String> paths) onDrop;

  @override
  State<Board> createState() => _BoardState();
}

class _BoardState extends State<Board> {
  String? _dragged;
  bool _resizing = false;
  Offset _offset = Offset.zero;

  /// Letak berkas dari Explorer yang masih digenggam.
  Offset? _file;

  DeckDraft get draft => widget.draft;

  /// Beberapa widget yang dipilih diseret bersama.
  bool get _together => !_resizing && draft.chosen.length > 1;

  void _begin(String id, {required bool resizing}) {
    if (resizing || !draft.chosen.contains(id)) draft.select(id);
    setState(() {
      _dragged = id;
      _resizing = resizing;
      _offset = Offset.zero;
    });
  }

  void _end(double step) {
    final id = _dragged;
    if (id == null) return;
    final tile = draft.tiles.firstWhere((t) => t['id'] == id);
    final to = _target(tile, step);
    final together = _together;
    setState(() => _dragged = null);
    if (together) {
      draft.shift(to.x - (tile['x'] as int), to.y - (tile['y'] as int));
    } else if (_resizing) {
      draft.resize(id, to.w, to.h);
    } else {
      draft.move(id, to.x, to.y);
    }
  }

  ({int x, int y, int w, int h}) _target(Json tile, double step) {
    final dx = (_offset.dx / step).round();
    final dy = (_offset.dy / step).round();
    final int x = tile['x'], y = tile['y'], w = tile['w'], h = tile['h'];
    return _resizing
        ? (x: x, y: y, w: (w + dx).clamp(1, draft.cols - x), h: (h + dy).clamp(1, draft.rows - y))
        : (
            x: (x + dx).clamp(0, draft.cols - w),
            y: (y + dy).clamp(0, draft.rows - h),
            w: w,
            h: h,
          );
  }

  void _menu(Json tile, Offset at) {
    if (!draft.chosen.contains(tile['id'])) draft.select(tile['id']);
    final many = draft.chosen.length > 1;
    openMenu(context, at: at, [
      if (!many) MenuEntry('Ubah', () => draft.edit(tile['id']), icon: Lucide.pencil),
      MenuEntry('Duplikat', () => duplicateChosen(context, draft),
          icon: Lucide.copy, detail: 'Ctrl+D'),
      null,
      MenuEntry('Salin', () => copyChosen(draft), detail: 'Ctrl+C'),
      MenuEntry('Potong', () => copyChosen(draft, cut: true), detail: 'Ctrl+X'),
      MenuEntry('Tempel rupanya saja', () => pasteStyle(context, draft), detail: 'Ctrl+Shift+V'),
      null,
      MenuEntry(many ? 'Hapus ${draft.chosen.length} widget' : 'Hapus', draft.removeChosen,
          icon: Lucide.trash2, detail: 'Delete', danger: true),
    ]);
  }

  void _emptyMenu(int x, int y, Offset at) {
    draft.selectCell(x, y);
    openMenu(context, at: at, [
      MenuEntry('Tambah widget', () => widget.onAdd(x, y), icon: Lucide.plus),
      MenuEntry('Tempel', () => pasteClip(context, draft), detail: 'Ctrl+V'),
      null,
      MenuEntry('Pilih semua', draft.chooseAll, detail: 'Ctrl+A'),
    ]);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final cell = widget.look.cellFor(draft.cols, draft.rows, box.biggest);
          final gap = cell * widget.look.gap / GridLook.reference;
          final radius = BorderRadius.circular(cell * widget.look.radius / GridLook.reference);
          final step = cell + gap;
          Widget at(int x, int y, int w, int h,
                  {required Widget child, Offset by = Offset.zero, Key? key}) =>
              Positioned(
                key: key,
                left: x * step + by.dx,
                top: y * step + by.dy,
                width: w * step - gap,
                height: h * step - gap,
                child: child,
              );

          final dragged = draft.tiles.where((t) => t['id'] == _dragged).firstOrNull;
          final others = [for (final t in draft.tiles) if (t['id'] != _dragged) t];
          final moving = dragged != null && !_resizing;
          bool carried(Json tile) =>
              moving && (tile == dragged || (_together && draft.chosen.contains(tile['id'])));
          ({int x, int y}) cellAt(Offset at) => (
                x: (at.dx / step).floor().clamp(0, draft.cols - 1),
                y: (at.dy / step).floor().clamp(0, draft.rows - 1),
              );
          return Center(
            child: SizedBox(
              width: step * draft.cols - gap,
              height: step * draft.rows - gap,
              child: DropArea(
                onOver: (at) => setState(() => _file = at),
                onDrop: (at, paths) =>
                    widget.onDrop(cellAt(at).x, cellAt(at).y, paths),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    for (var y = 0; y < draft.rows; y++)
                      for (var x = 0; x < draft.cols; x++)
                        at(
                          x, y, 1, 1, //
                          child: _EmptyCell(
                            key: ValueKey('kosong $x $y'),
                            radius: radius,
                            selected: draft.cell == (x: x, y: y),
                            onTap: () => widget.onAdd(x, y),
                            onMenu: (at) => _emptyMenu(x, y, at),
                          ),
                        ),
                    for (final tile in [...others, ?dragged])
                      at(
                        tile['x'], tile['y'], tile['w'], tile['h'], //
                        key: ValueKey(tile['id']),
                        by: carried(tile) ? _offset : Offset.zero,
                        child: _BoardTile(
                          face: TileFace(
                            tile: faceOf(tile, draft.colors),
                            cell: cell,
                            look: widget.look,
                            vars: widget.vars,
                            feeds: widget.feeds,
                          ),
                          radius: radius,
                          selected: draft.chosen.contains(tile['id']),
                          single: draft.chosen.length < 2,
                          lifted: carried(tile),
                          onSelect: () => draft.select(tile['id']),
                          onToggle: () => draft.toggle(tile['id']),
                          onOpen: () => draft.edit(tile['id']),
                          onMenu: (position) => _menu(tile, position),
                          onStart: (resizing) => _begin(tile['id'], resizing: resizing),
                          onMove: (delta) => setState(() => _offset += delta),
                          onEnd: () => _end(step),
                          // Seretan yang putus di tengah jalan tidak memindahkan apa pun.
                          onCancel: () => setState(() => _dragged = null),
                        ),
                      ),
                    if (dragged != null)
                      for (final tile in _together ? draft.chosenTiles : [dragged])
                        _outline(context, tile, dragged, step, radius, at),
                    if (_file case final file?)
                      _frame(context, _under(cellAt(file)), radius, at, fits: true),
                  ],
                ),
              ),
            ),
          );
        },
      );

  /// Berkas yang dilepas di atas widget mengenai widget itu, bukan satu kotaknya.
  ({int x, int y, int w, int h}) _under(({int x, int y}) cell) {
    final tile = draft.tileAt(cell.x, cell.y);
    return tile == null
        ? (x: cell.x, y: cell.y, w: 1, h: 1)
        : (x: tile['x'], y: tile['y'], w: tile['w'], h: tile['h']);
  }

  /// Tempat [tile] akan mendarat kalau [dragged] dilepas sekarang.
  Widget _outline(BuildContext context, Json tile, Json dragged, double step,
      BorderRadius radius, Function at) {
    final to = _target(dragged, step);
    final int dx = to.x - (dragged['x'] as int), dy = to.y - (dragged['y'] as int);
    if (_together) {
      final spot = (
        x: (tile['x'] as int) + dx,
        y: (tile['y'] as int) + dy,
        w: tile['w'] as int,
        h: tile['h'] as int,
      );
      return _frame(context, spot, radius, at, fits: draft.canShift(dx, dy));
    }
    final fits = draft.free(to.x, to.y, to.w, to.h, except: tile['id']) ||
        (!_resizing && draft.swapTarget(tile['id'], to.x, to.y) != null);
    return _frame(context, to, radius, at, fits: fits);
  }

  Widget _frame(BuildContext context, ({int x, int y, int w, int h}) spot, BorderRadius radius,
      Function at, {required bool fits}) {
    return at(
      spot.x,
      spot.y,
      spot.w,
      spot.h,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
                color: fits ? context.colors.accent : context.colors.danger, width: 3),
          ),
        ),
      ),
    );
  }
}

class _EmptyCell extends StatelessWidget {
  const _EmptyCell({
    super.key,
    required this.radius,
    required this.selected,
    required this.onTap,
    required this.onMenu,
  });

  final BorderRadius radius;
  final bool selected;
  final VoidCallback onTap;
  final ValueChanged<Offset> onMenu;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Near(
      label: 'Tambah widget di kotak kosong',
      onTap: onTap,
      onMenu: onMenu,
      builder: (context, near) => DecoratedBox(
        decoration: BoxDecoration(
          color: c.text.withValues(alpha: near ? 0.05 : 0.02),
          borderRadius: radius,
          border: Border.all(color: selected ? c.accent : (near ? c.borderLight : c.border)),
        ),
        child: near || selected ? Icon(Lucide.plus, size: 24, color: c.muted) : null,
      ),
    );
  }
}

class _BoardTile extends StatefulWidget {
  const _BoardTile({
    required this.face,
    required this.radius,
    required this.selected,
    required this.single,
    required this.lifted,
    required this.onSelect,
    required this.onToggle,
    required this.onOpen,
    required this.onMenu,
    required this.onStart,
    required this.onMove,
    required this.onEnd,
    required this.onCancel,
  });

  final TileFace face;
  final BorderRadius radius;
  final bool selected;

  /// Ukurannya hanya bisa diubah kalau tidak ada widget lain yang ikut dipilih.
  final bool single;
  final bool lifted;
  final VoidCallback onSelect;
  final VoidCallback onToggle;
  final VoidCallback onOpen;
  final ValueChanged<Offset> onMenu;
  final ValueChanged<bool> onStart;
  final ValueChanged<Offset> onMove;
  final VoidCallback onEnd;
  final VoidCallback onCancel;

  @override
  State<_BoardTile> createState() => _BoardTileState();
}

class _BoardTileState extends State<_BoardTile> {
  bool _near = false;
  bool _focused = false;

  void _tap() =>
      HardwareKeyboard.instance.isControlPressed ? widget.onToggle() : widget.onOpen();

  Widget _drag({required bool resizing, required Widget child}) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _tap,
        onSecondaryTapUp: (d) => widget.onMenu(d.globalPosition),
        onPanStart: (_) => widget.onStart(resizing),
        onPanUpdate: (d) => widget.onMove(d.delta),
        onPanEnd: (_) => widget.onEnd(),
        onPanCancel: widget.onCancel,
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final marked = widget.selected || _focused;
    final label = widget.face.tile.label;
    return FocusableActionDetector(
      mouseCursor: SystemMouseCursors.click,
      onShowHoverHighlight: (near) => setState(() => _near = near),
      onShowFocusHighlight: (on) => setState(() => _focused = on),
      onFocusChange: (on) => on && !widget.selected ? widget.onSelect() : null,
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onOpen()),
      },
      child: Semantics(
        button: true,
        selected: widget.selected,
        label: 'Ubah ${label.isEmpty ? 'widget' : label}',
        onTap: widget.onOpen,
        child: Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            _drag(
              resizing: false,
              child: Opacity(
                opacity: widget.lifted ? 0.8 : 1,
                child: ExcludeSemantics(child: widget.face),
              ),
            ),
            if (_near && !widget.lifted && !marked)
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xB3000000),
                    borderRadius: widget.radius,
                    border: Border.all(color: c.accent, width: 2),
                  ),
                  child: const Center(
                    child: Text(
                      'Ubah',
                      style: TextStyle(
                          fontSize: TextSize.subtitle,
                          fontWeight: FontWeight.w600,
                          color: Colors.white),
                    ),
                  ),
                ),
              ),
            if (marked)
              Positioned.fill(
                left: -5,
                top: -5,
                right: -5,
                bottom: -5,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: widget.radius + BorderRadius.circular(5),
                      border: Border.all(color: c.accent, width: 3),
                    ),
                  ),
                ),
              ),
            if ((marked || _near) && widget.single && !widget.lifted)
              Positioned(
                right: 0,
                bottom: 0,
                width: 26,
                height: 26,
                child: Tooltip(
                  message: 'Seret untuk mengubah ukuran',
                  child: MouseRegion(
                    cursor: SystemMouseCursors.resizeUpLeftDownRight,
                    child: _drag(
                      resizing: true,
                      child: Container(
                        margin: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: c.accent,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 1.5),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

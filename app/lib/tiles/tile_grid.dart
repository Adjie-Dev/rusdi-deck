import 'dart:math';

import 'package:flutter/material.dart';

import '../model/deck.dart';
import '../theme.dart';
import 'tile_button.dart';

/// Widget pada posisi tetap, sesuai susunan yang dibuat di PC.
class FixedGrid extends StatelessWidget {
  const FixedGrid({
    super.key,
    required this.folder,
    required this.cols,
    required this.rows,
    required this.actions,
    this.look = const GridLook(),
    this.vars = const {},
    this.playing = const {},
  });

  final Folder folder;
  final int cols;
  final int rows;
  final TileActions actions;
  final GridLook look;
  final Map<String, dynamic> vars;
  final Set<String> playing;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final cell = look.cellFor(cols, rows, box.biggest);
          final gap = cell * look.gap / GridLook.reference;
          final step = cell + gap;
          final radius = BorderRadius.circular(cell * look.radius / GridLook.reference);
          final hollow = context.colors.text.withValues(alpha: 0.014);
          bool covered(int x, int y) => folder.tiles
              .any((t) => x >= t.x && x < t.x + t.w && y >= t.y && y < t.y + t.h);
          return Center(
            child: SizedBox(
              width: step * cols - gap,
              height: step * rows - gap,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  for (var y = 0; y < rows; y++)
                    for (var x = 0; x < cols; x++)
                      if (!covered(x, y))
                        Positioned(
                          left: x * step,
                          top: y * step,
                          width: cell,
                          height: cell,
                          child: DecoratedBox(
                            decoration: BoxDecoration(color: hollow, borderRadius: radius),
                          ),
                        ),
                  for (final tile in folder.tiles)
                    Positioned(
                      left: tile.x * step,
                      top: tile.y * step,
                      width: tile.w * step - gap,
                      height: tile.h * step - gap,
                      child: TileButton(
                        key: ValueKey(tile.id),
                        tile: tile,
                        cell: cell,
                        look: look,
                        actions: actions,
                        vars: vars,
                        playing: playing.contains(tile.sound),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      );
}

/// Widget yang ditata otomatis: sebesar mungkin selama semuanya muat, baru digulir kalau banyak.
class FlowGrid extends StatelessWidget {
  const FlowGrid({
    super.key,
    required this.tiles,
    required this.playing,
    required this.actions,
    this.look = const GridLook(),
  });

  final List<Tile> tiles;
  final Set<String> playing;
  final TileActions actions;
  final GridLook look;

  static const _smallest = 92.0;
  static const _largest = 220.0;

  static ({int cols, double cell, bool scrolls}) arrange(int count, Size box, double gapPart) {
    var best = (cols: 0, cell: 0.0, scrolls: false);
    for (var cols = 1; cols <= max(count, 1); cols++) {
      final rows = (count / cols).ceil();
      final cell = min(
        box.width / (cols + (cols - 1) * gapPart),
        box.height / (rows + (rows - 1) * gapPart),
      );
      if (cell >= _smallest && cell > best.cell) best = (cols: cols, cell: cell, scrolls: false);
    }
    if (best.cols > 0) return (cols: best.cols, cell: min(best.cell, _largest), scrolls: false);
    final cols = max(2, ((box.width / 112 + gapPart) / (1 + gapPart)).floor());
    return (cols: cols, cell: box.width / (cols + (cols - 1) * gapPart), scrolls: true);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final part = look.gap / GridLook.reference;
          final plan = arrange(tiles.length, box.biggest, part);
          final gap = plan.cell * part;
          return Center(
            child: SizedBox(
              width: plan.cols * plan.cell + (plan.cols - 1) * gap,
              child: GridView.builder(
                padding: EdgeInsets.zero,
                shrinkWrap: !plan.scrolls,
                clipBehavior: plan.scrolls ? Clip.hardEdge : Clip.none,
                physics: plan.scrolls ? null : const NeverScrollableScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: plan.cols,
                  mainAxisSpacing: gap,
                  crossAxisSpacing: gap,
                  mainAxisExtent: plan.cell,
                ),
                itemCount: tiles.length,
                itemBuilder: (context, i) => TileButton(
                  key: ValueKey(tiles[i].id),
                  tile: tiles[i],
                  cell: plan.cell,
                  look: look,
                  playing: playing.contains(tiles[i].id),
                  scrolls: plan.scrolls,
                  actions: actions,
                ),
              ),
            ),
          );
        },
      );
}

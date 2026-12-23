import 'package:flutter/material.dart';

import '../lucide.dart';
import '../theme.dart';
import 'draft.dart';
import 'fields.dart';
import 'pickers.dart';

/// Warna yang berganti saat nilainya melewati batas, misalnya kuning dari 70 dan merah dari 90.
class ZonesField extends StatelessWidget {
  const ZonesField({super.key, required this.props, required this.onChanged});

  static const _most = 6;

  final Json props;
  final void Function(Json changes, {String? merge}) onChanged;

  /// Susunan lama hanya mengenal satu batas merah.
  List<Json> _zones(Color danger) => switch (props) {
        {'zones': final List zones} => [for (final z in zones) (z as Map).cast()],
        {'warn': final num from} => [
            {'from': from, 'color': colorHex(danger)}
          ],
        _ => [],
      };

  void _save(List<Json> zones, {String? merge}) =>
      onChanged({'zones': zones.isEmpty ? null : zones, 'warn': null}, merge: merge);

  @override
  Widget build(BuildContext context) {
    final zones = _zones(context.colors.danger);
    return Labeled(
      'Ganti warna mulai dari',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, zone) in zones.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  SizedBox(
                    width: 64,
                    child: TextBox(
                      key: ValueKey('batas $i ${zones.length}'),
                      label: 'Batas ${i + 1}',
                      value: '${zone['from'] ?? ''}',
                      hint: '90',
                      onChanged: (text) => _save(
                        [...zones]..[i] = {...zone, 'from': num.tryParse(text)},
                        merge: 'batas $i',
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: ColorField(
                      value: zone['color'],
                      base: context.colors.accent,
                      onChanged: (color) => _save(
                        [...zones]..[i] = {...zone, 'color': color},
                        merge: 'warna batas $i',
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Hapus batas ${i + 1}',
                    onPressed: () => _save([...zones]..removeAt(i)),
                    icon: const Icon(Lucide.trash2),
                  ),
                ],
              ),
            ),
          DashedButton(
            label: 'Tambah batas',
            onTap: zones.length >= _most
                ? null
                : () => _save([
                      ...zones,
                      zones.isEmpty
                          ? {'from': 70, 'color': '#F59E0B'}
                          : {'from': 90, 'color': colorHex(context.colors.danger)},
                    ]),
          ),
        ],
      ),
    );
  }
}

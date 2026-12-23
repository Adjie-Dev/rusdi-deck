import 'package:flutter/material.dart';

import '../lucide.dart';
import '../theme.dart';
import '../tiles/gauges.dart';
import 'catalog.dart';
import 'draft.dart';
import 'fields.dart';
import 'host_port.dart';
import 'pickers.dart';
import 'steps_editor.dart';
import 'tile_editor.dart';
import 'zones_field.dart';

/// Daftar meter di satu widget. Tata letaknya menyesuaikan sendiri dengan jumlahnya.
class GaugeEditor extends StatelessWidget {
  const GaugeEditor({super.key, required this.draft, required this.port});

  final DeckDraft draft;
  final HostPort port;

  Json get _props => draft.tile!['props'];

  void _save(List<Json> gauges, {String? merge}) => draft.setProps({
        'gauges': gauges,
        // Susunan lama menyimpan satu meter langsung di widgetnya.
        if (_props['gauges'] == null) ...{'var': null, 'label': null, 'icon': null},
      }, merge: merge);

  @override
  Widget build(BuildContext context) {
    final gauges = gaugesOf(_props);
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(child: Caption('Meter')),
              SizedBox(
                width: 190,
                child: Segments(
                  value: _props['arc'] == true ? 'busur' : 'penuh',
                  options: const {'penuh': 'Lingkaran', 'busur': 'Busur'},
                  onChanged: (v) => draft.setProp('arc', v == 'busur' ? true : null),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (final (i, gauge) in gauges.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _GaugeCard(
                key: ValueKey('meter $i ${gauges.length}'),
                gauge: gauge,
                vars: {...varChoices(draft, port)}..removeWhere((name, _) => wordVars.contains(name)),
                onChanged: (next, {merge}) => _save([...gauges]..[i] = next,
                    merge: merge == null ? null : 'meter $i $merge'),
                onUp: i == 0
                    ? null
                    : () => _save([...gauges]..insert(i - 1, gauges[i])..removeAt(i + 1)),
                onRemove: gauges.length == 1 ? null : () => _save([...gauges]..removeAt(i)),
              ),
            ),
          DashedButton(
            label: 'Tambah meter',
            onTap: gauges.length >= 12
                ? null
                : () {
                    final used = {for (final g in gauges) g['var']};
                    final next = const ['cpu', 'ram', 'gpu', 'volume']
                        .firstWhere((name) => !used.contains(name), orElse: () => 'cpu');
                    _save([
                      ...gauges,
                      {'var': next, ...gaugeStarts[next]!},
                    ]);
                  },
          ),
        ],
      ),
    );
  }
}

class _GaugeCard extends StatelessWidget {
  const _GaugeCard({
    super.key,
    required this.gauge,
    required this.vars,
    required this.onChanged,
    required this.onUp,
    required this.onRemove,
  });

  final Json gauge;
  final Map<String, String> vars;
  final void Function(Json next, {String? merge}) onChanged;
  final VoidCallback? onUp;
  final VoidCallback? onRemove;

  void _set(String key, Object? value, {bool typing = false}) => onChanged(
        {...gauge, key: value}..removeWhere((_, v) => v == null || v == ''),
        merge: typing ? key : null,
      );

  @override
  Widget build(BuildContext context) => Panel(
        padding: const EdgeInsets.fromLTRB(13, 13, 13, 0),
        child: LayoutBuilder(
          builder: (context, box) {
            final columns = box.maxWidth > 560 ? 3 : 2;
            final width = (box.maxWidth - 10 * (columns - 1)) / columns;
            Widget field(String name, Widget child, {String? help}) =>
                SizedBox(width: width, child: Labeled(name, help: help, child: child));
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Choice(
                        value: gauge['var'],
                        options: vars,
                        onChanged: (name) => onChanged(switch (gaugeStarts[name]) {
                          // Satuan dan batas nilai lama belum tentu cocok dengan nilai yang baru.
                          final start? => {'var': name, 'fill': ?gauge['fill'], ...start},
                          _ => {...gauge, 'var': name},
                        }),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      tooltip: 'Naikkan urutan',
                      onPressed: onUp,
                      icon: const Icon(Lucide.chevronUp),
                    ),
                    IconButton(
                      tooltip: 'Hapus meter',
                      onPressed: onRemove,
                      icon: const Icon(Lucide.trash2),
                    ),
                  ],
                ),
                const SizedBox(height: 13),
                Wrap(
                  spacing: 10,
                  children: [
                    field(
                      'Nama',
                      TextBox(
                        value: gauge['label'] ?? '',
                        onChanged: (text) => _set('label', text, typing: true),
                      ),
                    ),
                    field(
                      'Ikon',
                      IconField(value: gauge['icon'], onChanged: (icon) => _set('icon', icon)),
                    ),
                    field(
                      'Warna',
                      ColorField(
                        value: gauge['fill'],
                        base: context.colors.accent,
                        onChanged: (color) => _set('fill', color, typing: true),
                      ),
                    ),
                    field(
                      'Satuan',
                      TextBox(
                        value: gauge['unit'] ?? '%',
                        // Kosong tetap disimpan, karena berarti tanpa satuan.
                        onChanged: (text) => onChanged({...gauge, 'unit': text}, merge: 'unit'),
                      ),
                    ),
                    field(
                      'Nilai penuh',
                      TextBox(
                        value: '${gauge['max'] ?? 100}',
                        onChanged: (text) => _set('max', num.tryParse(text), typing: true),
                      ),
                    ),
                  ],
                ),
                ZonesField(
                  props: gauge,
                  onChanged: (changes, {merge}) => onChanged(
                    {...gauge, ...changes}..removeWhere((_, v) => v == null || v == ''),
                    merge: merge,
                  ),
                ),
              ],
            );
          },
        ),
      );
}

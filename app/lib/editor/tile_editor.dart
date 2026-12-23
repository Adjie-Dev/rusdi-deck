import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../lucide.dart';
import '../theme.dart';
import '../tiles/tile_button.dart';
import 'appearance.dart';
import 'catalog.dart';
import 'draft.dart';
import 'fields.dart';
import 'gauge_editor.dart';
import 'host_port.dart';
import 'json_editor.dart';
import 'live_editors.dart';
import 'steps_editor.dart';

/// Halaman ubah widget: tampilan di kartu kiri, pemicu dan aksinya di kanan.
class TileEditor extends StatefulWidget {
  const TileEditor({super.key, required this.draft, required this.port});

  final DeckDraft draft;
  final HostPort port;

  @override
  State<TileEditor> createState() => _TileEditorState();
}

class _TileEditorState extends State<TileEditor> {
  String _mode = 'visual';
  late final _shown = [for (final t in triggerNames.keys) if (draft.steps(t).isNotEmpty) t];
  late String _trigger = _shown.firstOrNull ?? 'tap';

  DeckDraft get draft => widget.draft;
  HostPort get port => widget.port;
  Json get tile => draft.tile!;
  Json get props => tile['props'];
  String get kind => tile['kind'];

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): draft.closeTile},
        child: Focus(
          autofocus: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _topBar(context),
              const Divider(),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(13),
                  child: _mode == 'json'
                      ? JsonEditor(draft: draft)
                      : Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(width: 300, child: AppearanceCard(draft: draft, port: port)),
                            const SizedBox(width: 20),
                            Expanded(child: _behaviour()),
                          ],
                        ),
                ),
              ),
            ],
          ),
        ),
      );

  Widget _topBar(BuildContext context) => SizedBox(
        height: 41,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned(
              left: 13,
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Kembali (Esc)',
                    onPressed: draft.closeTile,
                    icon: const Icon(Lucide.arrowLeft),
                  ),
                  const SizedBox(width: 10),
                  Text(kindNames[kind] ?? 'Widget',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ],
              ),
            ),
            Segments(
              value: _mode,
              options: const {'visual': 'Visual', 'json': 'JSON'},
              stretch: false,
              onChanged: (mode) => setState(() => _mode = mode),
            ),
            Positioned(
              right: 13,
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Urungkan',
                    onPressed: draft.canUndo ? draft.undo : null,
                    icon: const Icon(Lucide.undo2),
                  ),
                  const SizedBox(width: 3),
                  IconButton(
                    tooltip: 'Duplikat widget',
                    onPressed: () {
                      if (!draft.duplicate(tile['id'])) return say(context, 'Folder ini penuh.');
                      draft.edit(draft.tileId!);
                    },
                    icon: const Icon(Lucide.copy),
                  ),
                  const SizedBox(width: 3),
                  IconButton(
                    tooltip: 'Hapus widget',
                    onPressed: () => draft.remove(tile['id']),
                    icon: Icon(Lucide.trash2, color: context.colors.danger),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _behaviour() => ListView(
        padding: const EdgeInsets.only(bottom: 26),
        children: [
          if (kind == 'gauge')
            GaugeEditor(draft: draft, port: port)
          else if (kind == 'limits')
            LimitsEditor(draft: draft)
          else if (kind == 'mixer')
            MixerEditor(draft: draft, port: port)
          else if (kind == 'agenda')
            AgendaEditor(draft: draft, port: port)
          else if (kind == 'music')
            MusicEditor(draft: draft)
          else if (kind == 'lyrics')
            LyricsEditor(draft: draft, port: port)
          else if (kind == 'discord')
            DiscordEditor(draft: draft, port: port)
          else if (kind == 'studio')
            StudioEditor(draft: draft)
          else if (kind == 'chat')
            ChatEditor(draft: draft, port: port)
          else if (kind == 'timer')
            TimerEditor(draft: draft, port: port)
          else if (kind == 'todo')
            TodoEditor(draft: draft, port: port)
          else if (kind == 'weather')
            WeatherEditor(draft: draft, port: port)
          else if (const {'slider', 'chart'}.contains(kind))
            _source(),
          if (kind != 'slider' && !ownTouch.contains(kind)) ...[
            _triggerBar(),
            const SizedBox(height: 10),
            Text(triggerHelp[_trigger]!,
                style: TextStyle(fontSize: TextSize.small, color: context.colors.faint)),
            const SizedBox(height: 13),
            StepsEditor(
              key: ValueKey(_trigger),
              steps: draft.steps(_trigger),
              port: port,
              draft: draft,
              onChanged: (next, {merge}) => draft.setSteps(_trigger, next, merge: merge),
            ),
          ],
        ],
      );

  /// Nilai yang ditampilkan grafik atau diatur slider.
  Widget _source() => Padding(
        padding: const EdgeInsets.only(bottom: 13),
        child: Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Caption(kind == 'slider' ? 'Yang diatur' : 'Yang ditampilkan'),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Labeled(
                      'Nilai',
                      help: kind == 'slider'
                          ? 'Slider langsung mengatur nilai ini, jadi tidak memakai pemicu.'
                          : null,
                      child: Choice(
                        value: props['var'],
                        options: {
                          for (final e in varChoices(draft, port).entries)
                            if (!wordVars.contains(e.key) &&
                                (kind != 'slider' || !readOnlyVars.contains(e.key)))
                              e.key: e.value,
                        },
                        onChanged: (name) => draft.setProp('var', name),
                      ),
                    ),
                  ),
                  if (kind == 'chart') ...[
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 110,
                      child: Labeled(
                        'Satuan',
                        child: TextBox(
                          value: props['unit'] ?? '%',
                          onChanged: (unit) => draft.setProps(
                              {'unit': unit == '%' ? null : unit}, merge: 'unit'),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      );

  Widget _triggerBar() {
    final c = context.colors;
    final used = [
      for (final t in triggerNames.keys)
        if (draft.steps(t).isNotEmpty || t == _trigger) t,
    ];
    final rest = [for (final t in triggerNames.keys) if (!used.contains(t)) t];
    final steps = draft.steps(_trigger);
    // Di jendela sempit kedua tombol pindah ke baris bawah.
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 10,
      runSpacing: 10,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: c.panel,
                borderRadius: BorderRadius.circular(Corner.large),
                border: Border.all(color: c.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (i, t) in used.indexed) ...[
                    if (i > 0) const SizedBox(width: 3),
                    _TriggerTab(
                      name: triggerNames[t]!,
                      count: draft.steps(t).length,
                      selected: t == _trigger,
                      onTap: () => setState(() => _trigger = t),
                      onClear: draft.steps(t).isEmpty ? null : () => draft.setSteps(t, const []),
                    ),
                  ],
                ],
              ),
            ),
            if (rest.isNotEmpty) ...[
              const SizedBox(width: 10),
              Builder(
                builder: (context) => SquareButton(
                  icon: Lucide.plus,
                  tooltip: 'Tambah pemicu',
                  filled: true,
                  onTap: () => openMenu(context, [
                    for (final t in rest)
                      MenuEntry(triggerNames[t]!, () => setState(() => _trigger = t)),
                  ]),
                ),
              ),
            ],
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SmallButton(
              label: 'Variabel',
              icon: Lucide.braces,
              onTap: () => showVars(context, draft, port),
            ),
            const SizedBox(width: 10),
            SmallButton(
              label: 'Jalankan',
              icon: Lucide.play,
              onTap: steps.isEmpty ? null : () => _test(steps),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _test(List<Json> steps) async {
    final off = _any(steps, 'power', (args) => args['do'] != 'lock');
    if (off || _any(steps, 'apps', (args) => args['others'] == true)) {
      final sure = await confirm(
        context,
        title: 'Jalankan sekarang?',
        text: '${off ? 'Aksi ini akan menidurkan, mematikan, atau memulai ulang PC.' : 'Aksi ini akan menutup program lain yang sedang terbuka.'} '
            'Simpan dulu pekerjaan yang sedang dibuka.',
        action: 'Tetap jalankan',
      );
      if (!sure) return;
    }
    port.send({'t': 'test', 'steps': steps});
  }

  /// Ada aksi [name] yang cocok, termasuk di dalam cabang dan pengulangan.
  static bool _any(Object? value, String name, bool Function(Map args) test) => switch (value) {
        {'action': final String action, 'args': final Map args} when action == name && test(args) =>
          true,
        final Map map => map.values.any((v) => _any(v, name, test)),
        final List list => list.any((v) => _any(v, name, test)),
        _ => false,
      };
}

/// Kartu polos dengan garis tepi.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(13)});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
        padding: padding,
        decoration: BoxDecoration(
          color: context.colors.panel,
          borderRadius: BorderRadius.circular(Corner.large),
          border: Border.all(color: context.colors.border),
        ),
        child: child,
      );
}

class _TriggerTab extends StatelessWidget {
  const _TriggerTab({
    required this.name,
    required this.count,
    required this.selected,
    required this.onTap,
    required this.onClear,
  });

  final String name;
  final int count;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Near(
      label: '$name, $count aksi',
      selected: selected,
      onTap: onTap,
      builder: (context, near) {
        final color = selected ? c.onAccent : (near ? c.text : c.muted);
        return Container(
          height: 30,
          padding: EdgeInsets.only(left: 11, right: onClear != null && selected ? 5 : 11),
          decoration: BoxDecoration(
            color: selected ? c.accent : (near ? c.hover : Colors.transparent),
            borderRadius: BorderRadius.circular(Corner.medium),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(name,
                  style: TextStyle(fontWeight: FontWeight.w600, height: 1.25, color: color)),
              if (count > 0) ...[
                const SizedBox(width: 6),
                Container(
                  constraints: const BoxConstraints(minWidth: 17),
                  height: 16,
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text('$count',
                      style: TextStyle(
                          fontSize: 11, fontWeight: FontWeight.w600, height: 1, color: color)),
                ),
              ],
              if (onClear != null && selected) ...[
                const SizedBox(width: 3),
                Tooltip(
                  message: 'Hapus semua aksi $name',
                  child: Near(
                    label: 'Hapus semua aksi $name',
                    onTap: onClear,
                    builder: (context, near) => SizedBox.square(
                      dimension: 18,
                      child: Icon(Lucide.x,
                          size: 13, color: color.withValues(alpha: near ? 1 : 0.7)),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

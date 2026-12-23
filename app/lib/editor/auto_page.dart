import 'package:flutter/material.dart';

import '../lucide.dart';
import '../theme.dart';
import 'catalog.dart';
import 'draft.dart';
import 'fields.dart';
import 'host_port.dart';
import 'pickers.dart';
import 'steps_editor.dart';
import 'tile_editor.dart';

const _kinds = {
  'time': 'Jam tertentu',
  'every': 'Setiap sekian menit',
  'app': 'Aplikasi atau game',
  'var': 'Nilai memenuhi syarat',
  'change': 'Nilai berubah',
  'event': 'Acara kalender akan mulai',
  'phone': 'HP tersambung atau terputus',
  'start': 'Rusdi Deck baru menyala',
};

const _starts = <String, Json>{
  'time': {'at': '08:00', 'days': <int>[]},
  'every': {'minutes': 30},
  'app': {'name': '', 'state': 'focus'},
  'var': {'var': 'cpu', 'is': 'above', 'value': '90'},
  'change': {'var': ''},
  'event': {'minutes': 5},
  'phone': {'on': true},
  'start': <String, dynamic>{},
};

const _appStates = {
  'focus': 'Sedang dipakai',
  'open': 'Baru dibuka',
  'close': 'Ditutup',
};

const _days = ['Sen', 'Sel', 'Rab', 'Kam', 'Jum', 'Sab', 'Min'];

/// Syarat sebuah automation dalam satu baris.
String describeWhen(Json when) => switch (when['kind']) {
      'time' => 'Jam ${when['at']}${_daysText(when['days'] as List? ?? const [])}',
      'every' => 'Setiap ${when['minutes']} menit',
      'app' when '${when['name'] ?? ''}'.isEmpty => 'Aplikasi belum dipilih',
      'app' => '${when['name']} ${_appStates[when['state']]?.toLowerCase() ?? ''}',
      'var' => '${when['var']} ${comparisons[when['is']] ?? ''} ${when['value']}',
      'change' when '${when['var'] ?? ''}'.isEmpty => 'Nilai belum dipilih',
      'change' => '${when['var']} berubah',
      'event' => '${when['minutes']} menit sebelum acara',
      'phone' => when['on'] == true ? 'HP tersambung' : 'HP terputus',
      'start' => 'Rusdi Deck baru menyala',
      _ => '',
    };

String _daysText(List days) =>
    days.isEmpty || days.length == 7 ? '' : ', ${[for (final int d in days) _days[d - 1]].join(' ')}';

/// Aksi yang jalan sendiri, dan rangkaian aksi yang dipakai banyak tombol.
class AutoPage extends StatefulWidget {
  const AutoPage({super.key, required this.draft, required this.port});

  final DeckDraft draft;
  final HostPort port;

  @override
  State<AutoPage> createState() => _AutoPageState();
}

class _AutoPageState extends State<AutoPage> {
  String? _id;

  DeckDraft get draft => widget.draft;
  HostPort get port => widget.port;

  Future<void> _create(String list) async {
    final script = list == 'scripts';
    final name = await askName(context, script ? 'Script baru' : 'Automation baru',
        hint: script ? 'Mulai kerja, tutup game' : 'Malam hari, mulai game');
    if (name == null) return;
    setState(() => _id = draft.addRoutine(list, {
          'name': name,
          if (!script) 'when': {'kind': 'time', ..._starts['time']!},
        }));
  }

  Future<void> _remove(String list, Json item) async {
    final sure = await confirm(
      context,
      title: 'Hapus ${item['name']}?',
      text: list == 'scripts'
          ? 'Tombol yang memakainya tidak menjalankan apa-apa lagi.'
          : 'Aksinya tidak akan jalan sendiri lagi.',
      action: 'Hapus',
    );
    if (sure) draft.removeRoutine(list, item['id']);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final all = [
      for (final list in const ['automations', 'scripts'])
        for (final item in draft.routines(list)) (list, item),
    ];
    final chosen = all.where((e) => e.$2['id'] == _id).firstOrNull ?? all.firstOrNull;
    Widget section(String list, String title, String about) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Caption(title, padding: EdgeInsets.zero)),
                IconButton(
                  tooltip: '$title baru',
                  onPressed: () => _create(list),
                  icon: const Icon(Lucide.plus, size: 16),
                ),
              ],
            ),
            const SizedBox(height: 3),
            if (draft.routines(list).isEmpty)
              Text(about, style: TextStyle(fontSize: TextSize.small, color: c.faint)),
            for (final item in draft.routines(list))
              _Row(
                item: item,
                about: list == 'automations' ? describeWhen(item['when']) : null,
                selected: item['id'] == chosen?.$2['id'],
                onTap: () => setState(() => _id = item['id']),
              ),
            const SizedBox(height: 20),
          ],
        );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          width: 260,
          color: c.panel,
          child: ListView(
            padding: const EdgeInsets.all(13),
            children: [
              const Text('Otomatis',
                  style: TextStyle(
                      fontSize: TextSize.title, fontWeight: FontWeight.w700, height: 1.25)),
              const SizedBox(height: 16),
              section('automations', 'Automation',
                  'Aksi yang jalan sendiri, misalnya bisu jam 10 malam.'),
              section('scripts', 'Script',
                  'Rangkaian aksi yang bisa dipakai banyak tombol sekaligus.'),
            ],
          ),
        ),
        const VerticalDivider(),
        Expanded(
          child: chosen == null
              ? Nothing(
                  icon: Lucide.zap,
                  title: 'Belum ada yang otomatis',
                  text: 'Buat aksi yang jalan sendiri menurut jam, aplikasi yang dibuka, '
                      'atau nilai tertentu.',
                  action: FilledButton.icon(
                    onPressed: () => _create('automations'),
                    icon: const Icon(Lucide.plus),
                    label: const Text('Automation baru'),
                  ),
                )
              : _editor(context, chosen.$1, chosen.$2),
        ),
      ],
    );
  }

  Widget _editor(BuildContext context, String list, Json item) {
    final c = context.colors;
    final id = item['id'] as String;
    final steps = (item['steps'] as List? ?? const []).cast<Json>();
    final off = item['off'] == true;
    return ListView(
      key: ValueKey(id),
      padding: const EdgeInsets.fromLTRB(20, 13, 20, 26),
      children: [
        Row(
          children: [
            Expanded(
              child: TextBox(
                label: 'Nama',
                value: item['name'],
                onChanged: (text) => draft.setRoutine(item, 'name', text, merge: 'nama'),
              ),
            ),
            const SizedBox(width: 13),
            if (list == 'automations') ...[
              Text(off ? 'Mati' : 'Nyala', style: TextStyle(color: c.muted)),
              const SizedBox(width: 6),
              Toggle(
                label: 'Nyalakan ${item['name']}',
                value: !off,
                onChanged: (on) => draft.setRoutine(item, 'off', on ? null : true),
              ),
              const SizedBox(width: 13),
            ],
            SmallButton(
              label: 'Jalankan sekarang',
              icon: Lucide.play,
              onTap: steps.isEmpty ? null : () => port.send({'t': 'test', 'steps': steps}),
            ),
            const SizedBox(width: 6),
            IconButton(
              tooltip: 'Hapus',
              onPressed: () => _remove(list, item),
              icon: Icon(Lucide.trash2, color: c.danger),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (list == 'automations') ...[
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Caption('Kapan jalan'),
                _WhenEditor(
                  when: item['when'],
                  draft: draft,
                  port: port,
                  onChanged: (next, {merge}) =>
                      draft.setRoutine(item, 'when', next, merge: merge),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        const Caption('Yang dijalankan'),
        StepsEditor(
          steps: steps,
          port: port,
          draft: draft,
          onChanged: (next, {merge}) => draft.setRoutine(item, 'steps', next, merge: merge),
        ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.item,
    required this.selected,
    required this.onTap,
    this.about,
  });

  final Json item;
  final String? about;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final off = item['off'] == true;
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Near(
        label: '${item['name']}. ${about ?? ''}${off ? ' Mati' : ''}',
        selected: selected,
        onTap: onTap,
        builder: (context, near) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? c.accentSoft : (near ? c.hover : null),
            borderRadius: BorderRadius.circular(Corner.medium),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(item['name'],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                      color: off ? c.faint : (selected ? c.accent : c.text))),
              if (about != null)
                Text(off ? 'Mati' : about!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: TextSize.small, height: 1.3, color: c.faint)),
            ],
          ),
        ),
      ),
    );
  }
}

class _WhenEditor extends StatelessWidget {
  const _WhenEditor({
    required this.when,
    required this.draft,
    required this.port,
    required this.onChanged,
  });

  final Json when;
  final DeckDraft draft;
  final HostPort port;
  final void Function(Json when, {String? merge}) onChanged;

  void _set(String key, Object? value, {bool typing = false}) =>
      onChanged({...when, key: value}, merge: typing ? 'kapan/$key' : null);

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Labeled(
            'Pemicu',
            child: Choice(
              value: when['kind'],
              options: _kinds,
              onChanged: (kind) => onChanged({'kind': kind, ..._starts[kind]!}),
            ),
          ),
          ...switch (when['kind']) {
            'time' => [_time(), _dayChips(context)],
            'every' => [_number('minutes', 'Berapa menit')],
            'event' => [_number('minutes', 'Berapa menit sebelum acara mulai')],
            'var' => [
                _variable(),
                Labeled(
                  'Perbandingan',
                  child: Choice(
                    value: when['is'],
                    options: comparisons,
                    onChanged: (v) => _set('is', v),
                  ),
                ),
                Labeled(
                  'Pembanding',
                  child: TextBox(
                    value: '${when['value'] ?? ''}',
                    onChanged: (text) => _set('value', text, typing: true),
                  ),
                ),
              ],
            'change' => [_variable()],
            'phone' => [
                Labeled(
                  'Keadaan',
                  child: Segments(
                    value: when['on'] == true ? 'on' : 'off',
                    options: const {'on': 'Tersambung', 'off': 'Terputus'},
                    onChanged: (v) => _set('on', v == 'on'),
                  ),
                ),
              ],
            'app' => [
                Labeled(
                  'Aplikasi',
                  child: TextBox(
                    value: when['name'] ?? '',
                    hint: 'Nama program tanpa .exe',
                    onChanged: (text) => _set('name', text.trim(), typing: true),
                    suffix: IconButton(
                      tooltip: 'Pilih yang sedang terbuka',
                      onPressed: () async {
                        final name = await pickOpenApp(context, port);
                        if (name != null) _set('name', name);
                      },
                      icon: const Icon(Lucide.appWindow, size: 14),
                    ),
                  ),
                ),
                Labeled(
                  'Saat',
                  child: Segments(
                    value: when['state'],
                    options: _appStates,
                    onChanged: (v) => _set('state', v),
                  ),
                ),
              ],
            _ => const [],
          },
        ],
      );

  Widget _variable() => Labeled(
        'Nilai',
        child: Choice(
          value: when['var'],
          options: varChoices(draft, port),
          hint: 'Pilih nilai',
          onChanged: (v) => _set('var', v),
        ),
      );

  Widget _number(String key, String label) => Labeled(
        label,
        child: TextBox(
          value: '${when[key]}',
          onChanged: (text) {
            final number = num.tryParse(text.trim().replaceFirst(',', '.'));
            if (number != null && number >= 0) {
              _set(key, key == 'minutes' && when['kind'] == 'event' ? number.round() : number,
                  typing: true);
            }
          },
        ),
      );

  Widget _time() {
    final parts = '${when['at']}'.split(':');
    return Row(
      children: [
        for (final (i, (label, count, step)) in const [('Jam', 24, 1), ('Menit', 60, 1)].indexed) ...[
          if (i > 0) const SizedBox(width: 10),
          Expanded(
            child: Labeled(
              label,
              child: Choice(
                value: parts[i],
                options: {
                  for (var n = 0; n < count; n += step)
                    n.toString().padLeft(2, '0'): n.toString().padLeft(2, '0'),
                },
                onChanged: (v) => _set('at', i == 0 ? '$v:${parts[1]}' : '${parts[0]}:$v'),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _dayChips(BuildContext context) {
    final c = context.colors;
    final days = {...(when['days'] as List? ?? const []).cast<int>()};
    return Labeled(
      days.isEmpty ? 'Hari (setiap hari)' : 'Hari',
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final (i, name) in _days.indexed)
            Near(
              label: name,
              selected: days.contains(i + 1),
              onTap: () {
                final next = {...days};
                next.remove(i + 1) || next.add(i + 1);
                _set('days', [...next]..sort());
              },
              builder: (context, near) {
                final on = days.contains(i + 1);
                return Container(
                  height: 33,
                  width: 52,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: on ? c.accentSoft : (near ? c.hover : c.background),
                    borderRadius: BorderRadius.circular(Corner.medium),
                    border: Border.all(color: on ? c.accent : c.border),
                  ),
                  child: Text(name,
                      style: TextStyle(
                          fontWeight: FontWeight.w600,
                          height: 1.25,
                          color: on ? c.accent : c.muted)),
                );
              },
            ),
        ],
      ),
    );
  }
}

/// Aplikasi yang membuat HP pindah sendiri ke profil ini.
Future<void> editProfileApps(BuildContext context, DeckDraft draft, HostPort port) => openSheet<void>(
      context,
      (context) => ListenableBuilder(
        listenable: draft,
        builder: (context, _) {
          final c = context.colors;
          final apps = (draft.profile['apps'] as List? ?? const []).cast<String>();
          return Sheet(
            title: 'Pindah otomatis ke ${draft.profile['name']}',
            width: 460,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'HP membuka profil ini selama salah satu aplikasi di bawah sedang dipakai, '
                  'lalu kembali ke tampilan sebelumnya.',
                  style: TextStyle(color: c.muted),
                ),
                const SizedBox(height: 13),
                for (final app in apps)
                  SizedBox(
                    height: 36,
                    child: Row(
                      children: [
                        Icon(Lucide.appWindow, size: 16, color: c.muted),
                        const SizedBox(width: 10),
                        Expanded(child: Text(app, overflow: TextOverflow.ellipsis)),
                        IconButton(
                          tooltip: 'Hapus $app',
                          onPressed: () => draft.setProfileApps([...apps]..remove(app)),
                          icon: const Icon(Lucide.x, size: 16),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: SmallButton(
                    label: 'Tambah aplikasi',
                    icon: Lucide.plus,
                    onTap: () async {
                      final name = await pickOpenApp(context, port);
                      if (name != null && !apps.contains(name)) {
                        draft.setProfileApps([...apps, name]);
                      }
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );

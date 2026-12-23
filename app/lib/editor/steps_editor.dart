import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../lucide.dart';
import '../theme.dart';
import '../tiles/mixer_face.dart';
import '../tiles/template.dart';
import 'action_picker.dart';
import 'catalog.dart';
import 'draft.dart';
import 'fields.dart';
import 'gallery.dart';
import 'hotkeys.dart';
import 'host_port.dart';
import 'live_editors.dart';
import 'pickers.dart';
import 'program_fields.dart';

/// Nilai yang bisa dipilih: bawaan PC, lalu buatan sendiri.
Map<String, String> varChoices(DeckDraft draft, HostPort port) => {
      ...builtInVars,
      for (final c in channelsOf(port.feeds['mixer']))
        if (c.group == 'apps' && c.id != 'app:sistem')
          'vol:${c.id.substring(4)}': 'Volume ${c.name} (%)',
      for (final name in {...port.ownVars.keys, ...draft.ownVars}) name: name,
    };

/// Jalur volume mixer yang bisa diatur sebuah aksi.
Map<String, String> channelChoices(HostPort port) => {
      'out': 'Speaker utama',
      'in': 'Mic utama',
      for (final c in channelsOf(port.feeds['mixer'])) c.id: c.fullName,
    };

Map<String, String> deviceChoices(HostPort port) => {
      for (final c in channelsOf(port.feeds['mixer']))
        if (c.group != 'apps') c.id: '${c.group == 'ins' ? 'Mic' : 'Speaker'}: ${c.fullName}',
    };

Map<String, String> scriptChoices(DeckDraft draft) =>
    {for (final s in draft.routines('scripts')) s['id']: s['name']};

/// Semua folder tujuan. Yang di profil lain diawali nama profilnya.
Map<String, String> folderChoices(DeckDraft draft) => {
      for (final profile in [
        draft.profile,
        ...draft.profiles.where((p) => p['id'] != draft.profile['id']),
      ])
        for (final Json f in profile['folders'])
          f['id']: profile['id'] == draft.profile['id']
              ? f['name']
              : '${profile['name']} / ${f['name']}',
      soundboardId: 'Soundboard',
    };

/// Daftar aksi yang jalan berurutan. Dipakai juga untuk isi "maka" dan "kalau tidak".
class StepsEditor extends StatefulWidget {
  const StepsEditor({
    super.key,
    required this.steps,
    required this.onChanged,
    required this.port,
    required this.draft,
  });

  final List<Json> steps;

  /// `merge` terisi saat yang berubah hanya ketikan di satu isian.
  final void Function(List<Json> steps, {String? merge}) onChanged;
  final HostPort port;
  final DeckDraft draft;

  @override
  State<StepsEditor> createState() => _StepsEditorState();
}

class _StepsEditorState extends State<StepsEditor> {
  late final _open = <int>{if (widget.steps.length == 1) 0};

  List<Json> get steps => widget.steps;

  void _move(int from, int to) {
    if (to > from) to--;
    if (from == to) return;
    final next = [...steps];
    final open = [for (var i = 0; i < next.length; i++) _open.contains(i)];
    next.insert(to, next.removeAt(from));
    open.insert(to, open.removeAt(from));
    _open
      ..clear()
      ..addAll([for (final (i, on) in open.indexed) if (on) i]);
    widget.onChanged(next);
  }

  void _remove(int at) {
    final open = {for (final i in _open) if (i != at) i > at ? i - 1 : i};
    _open
      ..clear()
      ..addAll(open);
    widget.onChanged([...steps]..removeAt(at));
  }

  void _add(String action) {
    _open.add(steps.length);
    widget.onChanged([...steps, newStep(action)]);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorder: _move,
          children: [
            for (final (i, step) in steps.indexed)
              _StepCard(
                key: ValueKey('$i ${step['action']}'),
                index: i,
                step: step,
                port: widget.port,
                draft: widget.draft,
                open: _open.contains(i),
                onToggle: () =>
                    setState(() => _open.contains(i) ? _open.remove(i) : _open.add(i)),
                onChanged: (next, {merge}) => widget.onChanged(
                  [...steps]..[i] = next,
                  merge: merge == null ? null : '$i/$merge',
                ),
                onRemove: () => _remove(i),
              ),
          ],
        ),
        const SizedBox(height: 10),
        FilledButton(
          onPressed: () async {
            final action = await pickAction(context);
            if (action != null) _add(action);
          },
          style: ButtonStyle(
            minimumSize: const WidgetStatePropertyAll(Size(0, 33)),
            padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 13)),
            textStyle: WidgetStatePropertyAll(TextStyle(
                fontFamily: systemFont,
                fontSize: TextSize.subtitle, fontWeight: FontWeight.w600, height: 1.25)),
          ),
          child: const Text('+ Tambah aksi'),
        ),
      ],
    );
  }
}

/// Isi aksi dalam satu baris pendek, untuk kartu yang terlipat.
String summaryOf(Json step, DeckDraft draft, HostPort port) {
  final args = (step['args'] as Map? ?? const {}).cast<String, dynamic>();
  if (const {'if', 'while'}.contains(step['action'])) {
    return '${args['var'] ?? '…'} ${comparisons[args['is']] ?? ''} ${args['value'] ?? '…'}';
  }
  if (step['action'] == 'volume') return _VolumeArgs.describe(args);
  if (step['action'] == 'mix') {
    final target = channelChoices(port)[args['target']] ?? '${args['target']}'.split(':').last;
    return '$target: ${_VolumeArgs.describe(args)}';
  }
  if (step['action'] == 'brightness') return _VolumeArgs.describe(args);
  if (step['action'] == 'apps') return appsSummary(args);
  final arg = actionCatalog[step['action']]?.args.firstOrNull;
  if (arg == null) return '';
  final value = args[arg.key];
  if (value == null || value == '') return 'Belum diisi';
  final text = '$value';
  return switch (arg.type) {
    ArgType.choice => arg.options[value] ?? text,
    ArgType.folder => folderChoices(draft)[value] ?? 'Folder sudah dihapus',
    ArgType.script => scriptChoices(draft)[value] ?? 'Script sudah dihapus',
    ArgType.device => deviceChoices(port)[value] ?? 'Perangkat tidak terpasang',
    ArgType.sound =>
      port.sounds.where((s) => s['file'] == value).firstOrNull?['label'] as String? ?? text,
    ArgType.voice => args['name'] as String? ?? text,
    ArgType.target when text.startsWith('steam://') => args['name'] as String? ?? 'Game Steam',
    ArgType.target => text.split(RegExp(r'[\\/]')).lastWhere((p) => p.isNotEmpty, orElse: () => text),
    _ when step['action'] == 'wait' => '$text ms',
    _ when step['action'] == 'repeat' => '$text kali',
    _ => text,
  };
}

class _StepCard extends StatelessWidget {
  const _StepCard({
    super.key,
    required this.index,
    required this.step,
    required this.port,
    required this.draft,
    required this.open,
    required this.onToggle,
    required this.onChanged,
    required this.onRemove,
  });

  final int index;
  final Json step;
  final HostPort port;
  final DeckDraft draft;
  final bool open;
  final VoidCallback onToggle;
  final void Function(Json step, {String? merge}) onChanged;
  final VoidCallback onRemove;

  Json get args => (step['args'] as Map? ?? const {}).cast<String, dynamic>();

  void _replace(Json next, {String? merge}) => onChanged({...step, 'args': next}, merge: merge);

  void _set(String key, Object? value, {bool typing = false}) => _replace(
        {...args, key: value}..removeWhere((_, v) => v == null || v == ''),
        merge: typing ? key : null,
      );

  void _mark(String key, Object? value, {String? merge}) => onChanged(
        {...step, key: value}..removeWhere((_, v) => v == null || v == ''),
        merge: merge,
      );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final info = actionCatalog[step['action']];
    final off = step['off'] == true;
    final note = step['note'] as String?;
    final name = info?.name ?? '${step['action']}';
    final summary = summaryOf(step, draft, port);
    final missing = summary == 'Belum diisi';
    final accent = off ? c.border : info?.group.color ?? c.warning;
    final fields = [
      for (final arg in info?.args ?? const <Arg>[])
        if (arg.shown(args)) Labeled(arg.label, child: _input(context, arg)),
      if (step['action'] == 'brightness') _VolumeArgs(args: args, mutes: false, onChanged: _replace),
      if (step['action'] == 'volume') _VolumeArgs(args: args, onChanged: _replace),
      if (step['action'] == 'mix')
        _VolumeArgs(
          args: args,
          onChanged: (next, {merge}) =>
              _replace({'target': args['target'], ...next}, merge: merge),
        ),
      if (note != null)
        Labeled(
          'Catatan',
          child: TextBox(
            value: note.trim(),
            hint: 'Untuk pengingat sendiri',
            // Spasi menjaga isiannya tetap ada selagi dikosongkan.
            onChanged: (text) => _mark('note', text.isEmpty ? ' ' : text, merge: 'note'),
          ),
        ),
    ];
    final shape = BorderRadius.circular(Corner.medium);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: CustomPaint(
        foregroundPainter: off ? DashedBorder(c.borderLight, Corner.medium) : null,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: c.panel,
            borderRadius: shape,
            border: Border.all(color: off ? Colors.transparent : c.border),
          ),
          child: Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Near(
                    label: '$name. $summary',
                    onTap: fields.isEmpty ? null : onToggle,
                    builder: (context, near) => Container(
                      height: 40,
                      color: near && fields.isNotEmpty ? c.hover : null,
                      padding: const EdgeInsets.only(left: 9, right: 8),
                      child: Row(
                        children: [
                          ReorderableDragStartListener(
                            index: index,
                            child: MouseRegion(
                              cursor: SystemMouseCursors.grab,
                              child: SizedBox(
                                width: 20,
                                height: 40,
                                child: Icon(Lucide.gripVertical, size: 14, color: c.faint),
                              ),
                            ),
                          ),
                          const SizedBox(width: 3),
                          Tooltip(
                            message: off ? 'Nyalakan aksi ini' : 'Matikan sementara',
                            child: Transform.scale(
                              scale: 0.8,
                              child: Toggle(
                                label: off ? 'Nyalakan aksi ini' : 'Matikan sementara',
                                value: !off,
                                onChanged: (on) => _mark('off', on ? null : true),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(info?.icon ?? Lucide.triangleAlert, size: 16, color: accent),
                          const SizedBox(width: 8),
                          Text(
                            name,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              height: 1.25,
                              color: off ? c.faint : c.text,
                              decoration: off ? TextDecoration.lineThrough : null,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              open ? '' : [summary, ?note?.trim()].where((t) => t.isNotEmpty).join('  ·  '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: TextSize.small,
                                  height: 1.25,
                                  color: missing ? c.warning : c.faint),
                            ),
                          ),
                          if (off)
                            Container(
                              margin: const EdgeInsets.only(left: 6),
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: c.card,
                                borderRadius: BorderRadius.circular(Corner.small),
                              ),
                              child: Text('MATI',
                                  style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      height: 1.25,
                                      color: c.muted)),
                            ),
                          if (missing && !off)
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 6),
                              child: Icon(Lucide.triangleAlert, size: 14, color: c.warning),
                            ),
                          const SizedBox(width: 6),
                          IconButton(
                            tooltip: note == null ? 'Tambah catatan' : 'Hapus catatan',
                            onPressed: () {
                              _mark('note', note == null ? ' ' : null);
                              if (note == null && !open) onToggle();
                            },
                            icon: Icon(Lucide.messageSquare,
                                size: 14, color: note == null ? null : c.accent),
                          ),
                          IconButton(
                            tooltip: 'Hapus aksi',
                            onPressed: onRemove,
                            icon: const Icon(Lucide.trash2, size: 14),
                          ),
                          SizedBox(
                            width: 20,
                            child: fields.isEmpty
                                ? null
                                : Icon(open ? Lucide.chevronDown : Lucide.chevronRight,
                                    size: 14, color: c.muted),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (open && fields.isNotEmpty) ...[
                    const Divider(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 13, 13, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: fields,
                      ),
                    ),
                  ],
                ],
              ),
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 3,
                child: ColoredBox(color: accent),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Tombol yang tampilannya belum diubah langsung memakai nama dan gambar aplikasinya.
  Future<void> _dress(Json app) async {
    final id = draft.tileId;
    Json? props() => draft.tileId == id && draft.tile?['kind'] == 'button' ? draft.tile!['props'] : null;
    if (!const {null, '', 'Baru', 'Aplikasi'}.contains(props()?['label'])) return;
    final art = app['art'] as String?;
    final picture = art == null ? null : (await bringAssets(port, [art])).firstOrNull?['id'];
    final icon = switch (app['from']) {
      _ when picture != null => null,
      null => await port.ask('app_icon', {'path': app['path']}),
      _ => 'gamepad-2',
    };
    if (props() == null) return;
    draft.setProps({
      'label': app['name'],
      if (picture != null) ...{'image': picture, 'imageDim': 25, 'pos': 'bottom', 'icon': null},
      'icon': ?icon,
    });
  }

  Widget _input(BuildContext context, Arg arg) {
    final value = args[arg.key];
    final text = value == null ? '' : '$value';
    void typed(String next) => _set(arg.key, next, typing: true);
    return switch (arg.type) {
      ArgType.text =>
        TextBox(value: text, hint: arg.hint, insert: varChoices(draft, port), onChanged: typed),
      ArgType.long => TextBox(
          value: text,
          hint: arg.hint,
          lines: 3,
          insert: varChoices(draft, port),
          onChanged: typed,
        ),
      ArgType.number => TextBox(
          value: text,
          hint: arg.hint,
          onChanged: (next) => _set(arg.key, num.tryParse(next.trim()) ?? next, typing: true),
        ),
      ArgType.choice => Choice(
          value: value as String?,
          options: arg.options,
          onChanged: (next) => _set(arg.key, next),
        ),
      ArgType.sound => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (port.sounds.isNotEmpty) ...[
              Choice(
                value: value as String?,
                options: {for (final s in port.sounds) s['file']: s['label']},
                onChanged: (next) => _set(arg.key, next),
              ),
              const SizedBox(height: 6),
            ],
            OutlinedButton(
              onPressed: () async {
                final file = await searchSounds(context, port, picking: true);
                if (file != null) _set(arg.key, file);
              },
              child: const Text('Cari suara di PC'),
            ),
          ],
        ),
      ArgType.script => scriptChoices(draft).isEmpty
          ? Text('Belum ada script. Buat dulu di halaman Otomatis.',
              style: TextStyle(color: context.colors.muted))
          : Choice(
              value: value as String?,
              options: scriptChoices(draft),
              onChanged: (next) => _set(arg.key, next),
            ),
      ArgType.steps => StepsEditor(
          steps: (value as List? ?? const []).cast<Json>(),
          port: port,
          draft: draft,
          onChanged: (steps, {merge}) => _replace(
            {...args, arg.key: steps},
            merge: merge == null ? null : '${arg.key}/$merge',
          ),
        ),
      ArgType.cases => _Cases(
          cases: (value as List? ?? const []).cast<Json>(),
          port: port,
          draft: draft,
          onChanged: (cases, {merge}) => _replace(
            {...args, arg.key: cases},
            merge: merge == null ? null : '${arg.key}/$merge',
          ),
        ),
      ArgType.channel => Choice(
          value: value as String?,
          options: channelChoices(port),
          onChanged: (next) => _set(arg.key, next),
        ),
      ArgType.device => Choice(
          value: value as String?,
          options: deviceChoices(port),
          onChanged: (next) => _set(arg.key, next),
        ),
      ArgType.studio => Row(
          children: [
            Expanded(child: TextBox(value: text, hint: arg.hint, onChanged: typed)),
            const SizedBox(width: 6),
            OutlinedButton(
              onPressed: () async {
                final name = await pickStudio(context, port, arg.list!, '${args[arg.of] ?? ''}');
                if (name != null) _set(arg.key, name);
              },
              child: const Text('Pilih'),
            ),
          ],
        ),
      ArgType.program => Row(
          children: [
            Expanded(child: TextBox(value: text, hint: arg.hint, onChanged: typed)),
            const SizedBox(width: 6),
            OutlinedButton(
              onPressed: () async {
                final name = await pickOpenApp(context, port);
                if (name != null) _set(arg.key, name);
              },
              child: const Text('Pilih'),
            ),
          ],
        ),
      ArgType.programs => ProgramList(
          names: (value as List? ?? const []).cast<String>(),
          port: port,
          onChanged: (names) => _set(arg.key, names.isEmpty ? null : names),
        ),
      ArgType.targets => TargetList(
          paths: (value as List? ?? const []).cast<String>(),
          names: (args['names'] as Map? ?? const {}).cast<String, dynamic>(),
          port: port,
          onChanged: (paths, names) => _replace({
            ...args,
            arg.key: paths,
            'names': names,
          }..removeWhere((key, v) => key == 'names' && (v as Map).isEmpty)),
        ),
      ArgType.others => Segments(
          value: '${value == true}',
          options: const {'false': 'Hanya yang dipilih', 'true': 'Semua yang lain'},
          onChanged: (v) => _set(arg.key, v == 'true' ? true : null),
        ),
      ArgType.project => Row(
          children: [
            Expanded(child: TextBox(value: text, hint: arg.hint, onChanged: typed)),
            const SizedBox(width: 6),
            OutlinedButton(
              onPressed: () async {
                final project = await pickProject(context, port);
                if (project != null) _set(arg.key, project['path']);
              },
              child: const Text('Pilih'),
            ),
          ],
        ),
      ArgType.point => PointField(
          x: args['x'] as num?,
          y: args['y'] as num?,
          port: port,
          onChanged: (x, y) => _replace({...args, 'x': x, 'y': y}, merge: 'letak'),
        ),
      ArgType.voice => OutlinedButton(
          onPressed: () async {
            final voice = await pickVoice(context, port);
            if (voice != null) _replace({...args, arg.key: voice['id'], 'name': voice['name']});
          },
          child: Text(text.isEmpty ? 'Pilih channel' : '${args['name'] ?? text}'),
        ),
      ArgType.folder => Choice(
          value: value as String?,
          options: folderChoices(draft),
          onChanged: (next) => _set(arg.key, next),
        ),
      ArgType.variable => _VariableBox(
          value: text,
          hint: arg.hint,
          names: {
            if (const {'if', 'while', 'switch'}.contains(step['action'])) ...builtInVars.keys,
            ...port.ownVars.keys,
            ...draft.ownVars,
          },
          onChanged: typed,
          onPicked: (name) => _set(arg.key, name),
        ),
      ArgType.hotkey => HotkeyBox(value: text, hint: arg.hint, onChanged: typed),
      ArgType.target => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextBox(value: text, hint: arg.hint, onChanged: typed),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final app = await pickApp(context, port);
                      if (app == null) return;
                      _replace({
                        ...args,
                        arg.key: app['path'],
                        'name': app['from'] == null ? null : app['name'],
                      }..removeWhere((_, v) => v == null));
                      await _dress(app);
                    },
                    child: const Text('Pilih aplikasi'),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final path = await port.ask('pick_file');
                      if (path is String) _set(arg.key, path);
                    },
                    child: const Text('Pilih berkas'),
                  ),
                ),
              ],
            ),
          ],
        ),
    };
  }
}

/// Isi tiap pilihan: nilai yang cocok dan aksinya.
class _Cases extends StatelessWidget {
  const _Cases({
    required this.cases,
    required this.port,
    required this.draft,
    required this.onChanged,
  });

  final List<Json> cases;
  final HostPort port;
  final DeckDraft draft;
  final void Function(List<Json> cases, {String? merge}) onChanged;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, item) in cases.indexed)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: context.colors.background,
                borderRadius: BorderRadius.circular(Corner.medium),
                border: Border.all(color: context.colors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Text('Kalau isinya'),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextBox(
                          label: 'Isi pilihan ${i + 1}',
                          value: '${item['value'] ?? ''}',
                          onChanged: (text) => onChanged(
                            [...cases]..[i] = {...item, 'value': text},
                            merge: '$i/nilai',
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Hapus pilihan ini',
                        onPressed: () => onChanged([...cases]..removeAt(i)),
                        icon: const Icon(Lucide.trash2, size: 14),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  StepsEditor(
                    steps: (item['steps'] as List? ?? const []).cast<Json>(),
                    port: port,
                    draft: draft,
                    onChanged: (steps, {merge}) => onChanged(
                      [...cases]..[i] = {...item, 'steps': steps},
                      merge: merge == null ? null : '$i/$merge',
                    ),
                  ),
                ],
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: SmallButton(
              label: 'Tambah pilihan',
              icon: Lucide.plus,
              onTap: () => onChanged([
                ...cases,
                {'value': '', 'steps': <dynamic>[]},
              ]),
            ),
          ),
        ],
      );
}

class _VariableBox extends StatelessWidget {
  const _VariableBox({
    required this.value,
    required this.hint,
    required this.names,
    required this.onChanged,
    required this.onPicked,
  });

  final String value;
  final String? hint;
  final Set<String> names;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onPicked;

  @override
  Widget build(BuildContext context) => TextBox(
        value: value,
        hint: hint,
        onChanged: onChanged,
        suffix: names.isEmpty
            ? null
            : Builder(
                builder: (context) => IconButton(
                  tooltip: 'Pilih nilai',
                  onPressed: () => openMenu(context, [
                    for (final name in names)
                      MenuEntry(name, () => onPicked(name), detail: builtInVars[name]),
                  ]),
                  icon: const Icon(Lucide.chevronDown, size: 14),
                ),
              ),
      );
}

class _VolumeArgs extends StatelessWidget {
  const _VolumeArgs({required this.args, required this.onChanged, this.mutes = true});

  final Json args;

  /// Kecerahan tidak punya keadaan bisu.
  final bool mutes;
  final void Function(Json args, {String? merge}) onChanged;

  static const _modes = {
    'up': 'Naikkan',
    'down': 'Turunkan',
    'set': 'Atur ke angka tertentu',
    'toggle': 'Bisukan atau nyalakan',
    'on': 'Bisukan',
    'off': 'Nyalakan suara',
  };

  static String _modeOf(Json args) => switch (args) {
        {'mute': final String how} => how,
        {'set': _} => 'set',
        {'change': final num by} when by < 0 => 'down',
        _ => 'up',
      };

  static String describe(Json args) => switch (_modeOf(args)) {
        'set' => 'Jadi ${args['set']}%',
        final mode when args['mute'] == null =>
          '${_modes[mode]} ${(args['change'] as num? ?? 5).abs()}%',
        final mode => _modes[mode] ?? '',
      };

  @override
  Widget build(BuildContext context) {
    final mode = _modeOf(args);
    final amount = (args['set'] ?? args['change']) as num? ?? 5;
    Json withAmount(String mode, num n) => switch (mode) {
          'up' => {'change': n.abs()},
          'down' => {'change': -n.abs()},
          'set' => {'set': n.abs()},
          _ => {'mute': mode},
        };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Labeled(
          'Perintah',
          child: Choice(
            value: mode,
            options: {
              for (final mode in _modes.entries)
                if (mutes || const {'up', 'down', 'set'}.contains(mode.key)) mode.key: mode.value,
            },
            onChanged: (next) => onChanged(withAmount(next, next == 'set' ? 50 : 5)),
          ),
        ),
        if (args['mute'] == null)
          Amount(
            label: 'Besarnya',
            value: amount.abs().toDouble(),
            min: 1,
            max: 100,
            unit: '%',
            onChanged: (v) => onChanged(withAmount(mode, v), merge: 'persen'),
          ),
      ],
    );
  }
}

/// Merekam kombinasi langsung dari keyboard.
class HotkeyBox extends StatefulWidget {
  const HotkeyBox({super.key, required this.value, required this.onChanged, this.hint});

  final String value;
  final String? hint;
  final ValueChanged<String> onChanged;

  @override
  State<HotkeyBox> createState() => _HotkeyBoxState();
}

class _HotkeyBoxState extends State<HotkeyBox> {
  final _focus = FocusNode();
  final _down = <PhysicalKeyboardKey>{};
  bool _recording = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus && _recording) setState(() => _recording = false);
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _record() {
    _down.clear();
    setState(() => _recording = true);
    _focus.requestFocus();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (!_recording) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      _down.add(event.physicalKey);
      final combo = comboOf(_down);
      if (combo.isNotEmpty) widget.onChanged(combo);
    } else if (event is KeyUpEvent && _down.isNotEmpty) {
      setState(() => _recording = false);
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextBox(value: widget.value, hint: widget.hint, onChanged: widget.onChanged),
          const SizedBox(height: 6),
          Focus(
            focusNode: _focus,
            onKeyEvent: _key,
            child: OutlinedButton(
              onPressed: _record,
              child: Text(_recording ? 'Tekan kombinasinya sekarang…' : 'Rekam dari keyboard'),
            ),
          ),
        ],
      );
}

/// Daftar semua variabel beserta nilainya. Yang diklik langsung disalin.
Future<void> showVars(BuildContext context, DeckDraft draft, HostPort port) async {
  final picked = await openSheet<String>(
    context,
    (context) => Sheet(
      title: 'Variabel',
      width: 480,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Klik untuk menyalin, lalu tempel di tulisan atau isian aksi mana pun.',
            style: TextStyle(color: context.colors.muted),
          ),
          const SizedBox(height: 10),
          for (final MapEntry(key: name, value: title) in varChoices(draft, port).entries)
            Near(
              label: name,
              onTap: () => Navigator.pop(context, name),
              builder: (context, near) => Container(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: near ? context.colors.card : null,
                  borderRadius: BorderRadius.circular(Corner.medium),
                ),
                child: Row(
                  children: [
                    Text('{{$name}}',
                        style: const TextStyle(
                            fontFamily: monoFont, fontWeight: FontWeight.w600)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(title == name ? '' : title,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: TextSize.small, color: context.colors.muted)),
                    ),
                    ListenableBuilder(
                      listenable: port.live,
                      builder: (context, _) => Text(plain(port.live.vars[name]),
                          style: const TextStyle(fontFamily: monoFont)),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    ),
  );
  if (picked == null) return;
  await Clipboard.setData(ClipboardData(text: '{{$picked}}'));
  if (context.mounted) say(context, '{{$picked}} disalin.');
}

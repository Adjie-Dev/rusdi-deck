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
import 'file_drop.dart';
import 'gallery.dart';
import 'host_port.dart';
import 'palette.dart';
import 'pickers.dart';
import 'steps_editor.dart';
import 'zones_field.dart';

/// Kartu kiri di halaman ubah widget: pratinjau, keadaan, lalu isi tampilannya.
class AppearanceCard extends StatefulWidget {
  const AppearanceCard({super.key, required this.draft, required this.port});

  final DeckDraft draft;
  final HostPort port;

  @override
  State<AppearanceCard> createState() => _AppearanceCardState();
}

class _AppearanceCardState extends State<AppearanceCard> {
  /// Keadaan yang sedang diubah, -1 untuk tampilan biasa.
  int _picked = -1;

  /// Tulisan yang sedang diubah, 0 untuk yang utama.
  int _label = 0;
  late String _tab = _live ? 'latar' : 'label';

  DeckDraft get draft => widget.draft;
  HostPort get port => widget.port;
  Json get tile => draft.tile!;
  Json get props => tile['props'];
  String get kind => tile['kind'];
  bool get _isKey => kind == 'button';

  /// Isinya dari PC, jadi tidak punya tulisan sendiri.
  bool get _live => liveKinds.contains(kind);

  List<Json> get _states => statesOf(props);
  int get _state => _picked < _states.length ? _picked : -1;

  /// Isian dari tampilan yang sedang diubah.
  Json get _look => _state < 0 ? props : _states[_state];

  /// Nilai yang berlaku, termasuk yang diwarisi dari tampilan biasa.
  Object? _now(String key) => _look[key] ?? props[key];

  void _set(String key, Object? value) {
    final next = value == '' ? null : value;
    if (_state < 0) return draft.setProps({key: next}, merge: key);
    final states = _states;
    states[_state] = {...states[_state], key: next}..removeWhere((_, v) => v == null);
    _saveStates(states, merge: 'keadaan $_state $key');
  }

  void _saveStates(List<Json> states, {String? merge}) =>
      draft.setProps({'when': null, 'states': states.isEmpty ? null : states}, merge: merge);

  List<Json> get _extras => [
        for (final extra in _now('labels') as List? ?? const [])
          (extra as Map).cast<String, dynamic>(),
      ];

  Json get _text {
    final extras = _extras;
    if (_label > extras.length) _label = 0;
    return _label == 0 ? {...props, ..._look} : extras[_label - 1];
  }

  void _setText(String key, Object? value) {
    if (_label == 0) return _set(key, value);
    final extras = _extras;
    extras[_label - 1] = {...extras[_label - 1], key: value}
      ..removeWhere((_, v) => v == null || v == '');
    _set('labels', extras);
  }

  Map<String, String> get _vars => varChoices(draft, port);

  @override
  Widget build(BuildContext context) => Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: context.colors.panel,
          borderRadius: BorderRadius.circular(Corner.large),
          border: Border.all(color: context.colors.border),
        ),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(21, 13, 21, 20),
          children: [
            _preview(),
            const SizedBox(height: 13),
            if (_isKey) ...[..._stateFields(), const SizedBox(height: 13)],
            const Caption('Tampilan'),
            Segments(
              value: _tab,
              options: {
                if (!_live) 'label': 'Tulisan',
                'latar': _isKey ? 'Ikon & latar' : 'Latar',
                'garis': 'Garis',
              },
              onChanged: (v) => setState(() => _tab = v),
            ),
            const SizedBox(height: 13),
            ...switch (_tab) {
              'latar' => _background(),
              'garis' => _border(),
              _ => _labelFields(),
            },
          ],
        ),
      );

  Widget _preview() {
    final look = GridLook.fromProps(draft.gridProps);
    final int w = tile['w'], h = tile['h'];
    final cell = look.cellFor(w, h, const Size(256, 150)).clamp(8.0, 100.0);
    double side(int n) => cell * (n + (n - 1) * look.gap / GridLook.reference);
    final shown = {...withState(props, _state < 0 ? const {} : _states[_state])}
      ..remove('when')
      ..remove('states');
    return Center(
      child: DropArea(
        onDrop: (_, paths) async {
          final added = await bringAssets(port, paths);
          final picture = added.where((a) => a['kind'] == 'image').firstOrNull;
          if (picture != null && mounted) _set('image', picture['id']);
        },
        child: SizedBox(
          width: side(w),
          height: side(h),
          child: ListenableBuilder(
            listenable: port.live,
            builder: (context, _) => TileFace(
              tile: faceOf({...tile, 'props': shown}, draft.colors),
              cell: cell,
              look: look,
              vars: port.live.vars,
              feeds: port.feeds,
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _stateFields() {
    final states = _states;
    return [
      const Caption('Keadaan'),
      Segments(
        value: states.isEmpty ? 'satu' : 'banyak',
        options: const {'satu': 'Satu keadaan', 'banyak': 'Bisa berubah'},
        onChanged: (v) {
          if ((v == 'banyak') == states.isNotEmpty) return;
          _saveStates([if (v == 'banyak') _newState()]);
          setState(() => _picked = v == 'banyak' ? 0 : -1);
        },
      ),
      if (states.isNotEmpty) ...[
        const SizedBox(height: 10),
        _StateRow(
          name: 'Biasa',
          detail: 'Saat tidak ada yang cocok',
          color: colorOf(context, props['color']),
          selected: _state < 0,
          onTap: () => setState(() => _picked = -1),
        ),
        for (final (i, state) in states.indexed)
          _StateRow(
            name: state['name'] as String? ?? 'Keadaan ${i + 1}',
            detail: _conditionText(state),
            color: colorOf(context, state['color'] ?? props['color']),
            selected: i == _state,
            onTap: () => setState(() => _picked = i),
            onRemove: () {
              _saveStates(states..removeAt(i));
              setState(() => _picked = -1);
            },
          ),
        const SizedBox(height: 3),
        DashedButton(
          label: 'Tambah keadaan',
          onTap: () {
            _saveStates([...states, _newState()]);
            setState(() => _picked = states.length);
          },
        ),
        if (_state >= 0) ...[const SizedBox(height: 13), _condition()],
      ],
    ];
  }

  static Json _newState() =>
      {'var': 'bisu', 'is': 'equal', 'value': 'true', 'color': '#EF4444'};

  String _conditionText(Json state) {
    if (state['var'] == 'bisu') return state['value'] == 'false' ? 'PC tidak bisu' : 'PC bisu';
    return '${state['var']} ${comparisons[state['is'] ?? 'equal']} ${state['value'] ?? '…'}';
  }

  Widget _condition() {
    final state = _states[_state];
    void set(Json changes) => _saveStates(
          _states..[_state] = ({...state, ...changes}..removeWhere((_, v) => v == null || v == '')),
          merge: 'keadaan $_state ${changes.keys.first}',
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Labeled(
          'Nama keadaan',
          child: TextBox(
            value: state['name'] ?? '',
            hint: 'Keadaan ${_state + 1}',
            onChanged: (name) => set({'name': name}),
          ),
        ),
        Labeled(
          'Berlaku kalau',
          child: Choice(
            value: state['var'],
            options: _vars,
            onChanged: (v) => set({
              'var': v,
              if (v == 'bisu') ...{'is': 'equal', 'value': 'true'},
            }),
          ),
        ),
        if (state['var'] == 'bisu')
          Segments(
            value: '${state['value'] ?? 'true'}',
            options: const {'true': 'Ya', 'false': 'Tidak'},
            onChanged: (v) => set({'value': v, 'is': 'equal'}),
          )
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Choice(
                  value: state['is'] ?? 'equal',
                  options: comparisons,
                  onChanged: (v) => set({'is': v}),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 96,
                child: TextBox(
                  value: '${state['value'] ?? ''}',
                  hint: '90',
                  onChanged: (v) => set({'value': v}),
                ),
              ),
            ],
          ),
      ],
    );
  }

  List<Widget> _labelFields() {
    if (!_isKey) return _infoLabel();
    final extras = _extras;
    final text = _text;
    final hasIcon = (_now('icon') as String? ?? '').isNotEmpty;
    final spot = text['pos'] as String? ?? (hasIcon && _label == 0 ? '' : 'center');
    return [
      Row(
        children: [
          Expanded(
            child: DropBox(
              text: 'Tulisan ${_label + 1}',
              entries: () => [
                for (var i = 0; i <= extras.length; i++)
                  MenuEntry('Tulisan ${i + 1}', () => setState(() => _label = i),
                      checked: i == _label,
                      detail: i == 0 ? _now('label') as String? : extras[i - 1]['label']),
              ],
            ),
          ),
          const SizedBox(width: 6),
          SquareButton(
            icon: Lucide.plus,
            tooltip: 'Tambah tulisan',
            onTap: extras.length >= 8
                ? null
                : () {
                    _set('labels', [
                      ...extras,
                      {'label': 'Teks', 'pos': 'bottom', 'size': 70},
                    ]);
                    setState(() => _label = extras.length + 1);
                  },
          ),
          const SizedBox(width: 6),
          Builder(
            builder: (context) => SquareButton(
              icon: Lucide.ellipsisVertical,
              tooltip: 'Lainnya',
              onTap: () => openMenu(context, [
                MenuEntry(
                  'Hapus tulisan ini',
                  _label == 0
                      ? null
                      : () {
                          final rest = [...extras]..removeAt(_label - 1);
                          _set('labels', rest.isEmpty ? null : rest);
                          setState(() => _label = 0);
                        },
                  icon: Lucide.trash2,
                  danger: true,
                ),
              ]),
            ),
          ),
        ],
      ),
      const SizedBox(height: 13),
      Fold('Teks', children: [
        Labeled(
          'Tulisan',
          child: TextBox(
            key: ValueKey('tulisan $_state $_label'),
            value: _label == 0 ? _look['label'] as String? ?? '' : text['label'] ?? '',
            hint: _state >= 0 && _label == 0 ? 'Kosong berarti tetap' : 'Contoh: CPU {{cpu}}%',
            lines: 3,
            insert: _vars,
            onChanged: (v) => _setText('label', v),
          ),
        ),
      ]),
      Fold('Tipografi', children: [
        Labeled(
          'Huruf',
          child: Row(
            children: [
              Expanded(
                child: Choice(
                  value: text['font'] as String? ?? '',
                  options: {
                    ...fontChoices,
                    for (final font in port.fonts) font['id']: font['name'],
                  },
                  onChanged: (v) => _setText('font', v),
                ),
              ),
              const SizedBox(width: 6),
              SquareButton(
                icon: Lucide.plus,
                tooltip: 'Tambah huruf dari PC (TTF atau OTF)',
                onTap: () async {
                  final added = await bringAssets(port);
                  final font = added.where((a) => a['kind'] == 'font').firstOrNull;
                  if (font != null && mounted) _setText('font', font['id']);
                },
              ),
            ],
          ),
        ),
        Row(
          children: [
            Expanded(
              child: _Check('Tebal', text['bold'] != false, (on) => _setText('bold', on)),
            ),
            Expanded(
              child: _Check('Miring', text['italic'] == true, (on) => _setText('italic', on)),
            ),
          ],
        ),
        const SizedBox(height: 13),
        Amount(
          label: 'Ukuran paling besar',
          value: (text['size'] as num? ?? 100).toDouble(),
          min: 40,
          max: 400,
          unit: '%',
          onChanged: (v) => _setText('size', v),
        ),
        Labeled(
          'Warna tulisan',
          child: ColorField(
            value: _label == 0 ? _look['textColor'] : text['textColor'],
            base: Colors.white,
            onChanged: (color) => _setText('textColor', color),
          ),
        ),
      ]),
      Fold('Posisi', children: [
        if (hasIcon && _label == 0) ...[
          _Check('Otomatis di bawah ikon', spot.isEmpty,
              (on) => _setText('pos', on ? null : 'bottom')),
          const SizedBox(height: 13),
        ],
        if (spot.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 13),
            child: SpotPicker(value: spot, onChanged: (v) => _setText('pos', v)),
          ),
      ]),
    ];
  }

  /// Tulisan untuk widget selain tombol.
  List<Widget> _infoLabel() => [
        Labeled(
          kind == 'gauge' || kind == 'clock' ? 'Judul' : 'Tulisan',
          child: TextBox(
            value: props['label'] ?? '',
            hint: kind == 'clock' || kind == 'gauge' ? 'Boleh kosong' : 'Volume',
            insert: _vars,
            onChanged: (text) => _set('label', text),
          ),
        ),
        if (kind == 'slider')
          Labeled(
            'Ikon',
            child: IconField(value: props['icon'], onChanged: (icon) => _set('icon', icon)),
          ),
        if (kind == 'clock') ...[
          Labeled(
            'Bentuk',
            child: Segments(
              value: props['style'] ?? 'digital',
              options: const {'digital': 'Digital', 'analog': 'Jarum'},
              onChanged: (v) => _set('style', v == 'digital' ? null : v),
            ),
          ),
          if (props['style'] != 'analog') ...[
            Labeled(
              'Format',
              child: Segments(
                value: '${props['hours'] ?? 24}',
                options: const {'24': '24 jam', '12': '12 jam'},
                onChanged: (v) => _set('hours', v == '12' ? 12 : null),
              ),
            ),
            _Check('Tampilkan detik', props['seconds'] == true,
                (on) => _set('seconds', on ? true : null)),
            const SizedBox(height: 10),
            _Check('Tampilkan tanggal', props['date'] != false,
                (on) => _set('date', on ? null : false)),
            const SizedBox(height: 13),
          ],
        ],
        Labeled(
          'Warna tulisan',
          child: ColorField(
            value: props['textColor'],
            base: context.colors.text,
            onChanged: (color) => _set('textColor', color),
          ),
        ),
      ];

  List<Widget> _background() => [
        if (_isKey) ...[
          Labeled(
            'Ikon',
            child: IconField(
              value: _now('icon') as String?,
              onChanged: (icon) => _set('icon', icon),
            ),
          ),
          if ((_now('icon') as String? ?? '').isNotEmpty) ...[
            Amount(
              label: 'Ukuran ikon',
              value: (_now('iconSize') as num? ?? 100).toDouble(),
              min: 40,
              max: 160,
              unit: '%',
              onChanged: (v) => _set('iconSize', v),
            ),
            Labeled(
              'Warna ikon',
              child: ColorField(
                value: _look['iconColor'],
                base: colorOf(context, _now('textColor')) ?? Colors.white,
                onChanged: (color) => _set('iconColor', color),
              ),
            ),
          ],
        ],
        Labeled(
          'Warna latar',
          child: ColorField(
            value: _look['color'],
            base: colorOf(context, props['color']) ?? context.colors.panel,
            onChanged: (color) => _set('color', color),
          ),
        ),
        Labeled(
          'Gambar latar',
          child: ImageField(
            value: _now('image') as String?,
            onChanged: (id) => _set('image', id),
          ),
        ),
        if (_now('image') != null)
          Amount(
            label: 'Gelapkan gambar',
            value: (_now('imageDim') as num? ?? 0).toDouble(),
            max: 90,
            unit: '%',
            onChanged: (v) => _set('imageDim', v),
          ),
        if (!_isKey)
          Labeled(
            kind == 'clock' ? 'Warna jarum detik' : 'Warna isi',
            child: ColorField(
              value: props['fill'],
              base: context.colors.accent,
              onChanged: (color) => _set('fill', color),
            ),
          ),
        if (const {'slider', 'chart'}.contains(kind))
          ZonesField(
            props: props,
            onChanged: (changes, {merge}) => draft.setProps(changes, merge: merge),
          ),
        if (_live)
          Labeled(
            'Warna tulisan',
            child: ColorField(
              value: props['textColor'],
              base: context.colors.text,
              onChanged: (color) => _set('textColor', color),
            ),
          ),
      ];

  List<Widget> _border() => [
        Labeled(
          'Warna garis',
          help: _now('border') == null ? 'Pilih warna untuk menampilkan garis tepi.' : null,
          child: ColorField(
            value: _look['border'],
            base: colorOf(context, props['border']),
            onChanged: (color) => _set('border', color),
          ),
        ),
        if (_now('border') != null)
          Amount(
            label: 'Tebal',
            value: (_now('borderWidth') as num? ?? 3).toDouble(),
            min: 1,
            max: 16,
            onChanged: (v) => _set('borderWidth', v),
          ),
      ];
}

class _Check extends StatelessWidget {
  const _Check(this.name, this.value, this.onChanged);

  final String name;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Toggle(label: name, value: value, onChanged: onChanged),
          const SizedBox(width: 8),
          Expanded(
            child: GestureDetector(
              onTap: () => onChanged(!value),
              child: Text(name, overflow: TextOverflow.ellipsis),
            ),
          ),
        ],
      );
}

class _StateRow extends StatelessWidget {
  const _StateRow({
    required this.name,
    required this.detail,
    required this.color,
    required this.selected,
    required this.onTap,
    this.onRemove,
  });

  final String name;
  final String detail;
  final Color? color;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Near(
        label: '$name, $detail',
        selected: selected,
        onTap: onTap,
        builder: (context, near) => Container(
          height: 44,
          padding: const EdgeInsets.only(left: 10, right: 6),
          decoration: BoxDecoration(
            color: selected ? c.accentSoft : (near ? c.hover : c.background),
            borderRadius: BorderRadius.circular(Corner.medium),
            border: Border.all(color: selected ? c.accent : c.border),
          ),
          child: Row(
            children: [
              ColorChip(color ?? c.panel),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600, height: 1.25)),
                    Text(detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            TextStyle(fontSize: TextSize.small, height: 1.25, color: c.muted)),
                  ],
                ),
              ),
              if (onRemove != null)
                IconButton(
                  tooltip: 'Hapus $name',
                  onPressed: onRemove,
                  icon: const Icon(Lucide.trash2, size: 14),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Sembilan posisi tulisan di dalam kotak.
class SpotPicker extends StatelessWidget {
  const SpotPicker({super.key, required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  static const _names = {
    'top-left': 'Kiri atas',
    'top': 'Atas',
    'top-right': 'Kanan atas',
    'left': 'Kiri',
    'center': 'Tengah',
    'right': 'Kanan',
    'bottom-left': 'Kiri bawah',
    'bottom': 'Bawah',
    'bottom-right': 'Kanan bawah',
  };

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Container(
        width: 126,
        height: 96,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: c.background,
          borderRadius: BorderRadius.circular(Corner.medium),
          border: Border.all(color: c.border),
        ),
        child: GridView.count(
          crossAxisCount: 3,
          mainAxisSpacing: 3,
          crossAxisSpacing: 3,
          childAspectRatio: 38 / 27.4,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (final MapEntry(:key, value: name) in _names.entries)
              Tooltip(
                message: name,
                child: Near(
                  label: name,
                  selected: key == value,
                  onTap: () => onChanged(key),
                  builder: (context, near) => Container(
                    alignment: labelSpots[key],
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: key == value ? c.accent : (near ? c.card : null),
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: Container(
                      width: 10,
                      height: 3,
                      color: key == value ? c.onAccent : c.faint,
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

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../lucide.dart';
import '../theme.dart';
import '../tiles/assets.dart';
import '../tiles/icon_catalog.dart';
import 'draft.dart';
import 'fields.dart';
import 'gallery.dart';
import 'host_port.dart';
import 'palette.dart';
import 'presets.dart';

/// Hasil `''` berarti tanpa ikon, `null` berarti batal.
Future<String?> pickIcon(BuildContext context, {String? current}) => openSheet<String>(
      context,
      (_) => DeckScope.carry(context, _IconSheet(current: current)),
    );

class _IconSheet extends StatefulWidget {
  const _IconSheet({required this.current});

  final String? current;

  @override
  State<_IconSheet> createState() => _IconSheetState();
}

class _IconSheetState extends State<_IconSheet> {
  late bool _own = Assets.isImage(widget.current);
  String _query = '';

  void _pick(String name) => Navigator.pop(context, name);

  @override
  Widget build(BuildContext context) => Sheet(
        title: 'Pilih ikon',
        width: 560,
        height: 520,
        actions: [
          if (widget.current != null)
            OutlinedButton(onPressed: () => _pick(''), child: const Text('Tanpa ikon')),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (DeckScope.of(context) != null) ...[
              Segments(
                value: _own ? 'gambar' : 'ikon',
                options: const {'ikon': 'Ikon bawaan', 'gambar': 'Gambar sendiri'},
                onChanged: (v) => setState(() {
                  _own = v == 'gambar';
                  _query = '';
                }),
              ),
              const SizedBox(height: 10),
            ],
            Expanded(
              child: _own ? Gallery(current: widget.current, onPick: _pick) : _icons(),
            ),
          ],
        ),
      );

  Widget _icons() {
    final found = findIcons(_query);
    return Column(
      children: [
        SearchBox(
          hint: 'Cari, misalnya musik atau hati',
          onChanged: (q) => setState(() => _query = q),
        ),
        const SizedBox(height: 13),
        Expanded(
          child: found.isEmpty
              ? const Nothing(icon: Lucide.search, title: 'Tidak ada ikon yang cocok')
              : GridView.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 48,
                    mainAxisSpacing: 3,
                    crossAxisSpacing: 3,
                  ),
                  itemCount: found.length,
                  itemBuilder: (context, i) => _IconCell(
                    name: found[i],
                    selected: found[i] == widget.current,
                    onTap: () => _pick(found[i]),
                  ),
                ),
        ),
      ],
    );
  }
}

class _IconCell extends StatelessWidget {
  const _IconCell({required this.name, required this.selected, required this.onTap});

  final String name;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Near(
      label: commonIcons[name]?.$2 ?? name,
      selected: selected,
      onTap: onTap,
      builder: (context, near) => Container(
        decoration: BoxDecoration(
          color: selected ? c.accentSoft : (near ? c.card : null),
          borderRadius: BorderRadius.circular(Corner.medium),
        ),
        child: Icon(iconNamed(name), size: 22, color: selected ? c.accent : c.text),
      ),
    );
  }
}

/// Mengembalikan `{name, path}` aplikasi di Start Menu, atau game Steam dengan `{from, art}`.
Future<Json?> pickApp(BuildContext context, HostPort port) => _pickNamed(
      context,
      port.ask('list_apps'),
      title: 'Pilih aplikasi atau game',
      hint: 'Cari nama aplikasi atau game',
      none: 'Tidak ada aplikasi yang cocok',
      detail: 'from',
    );

/// Mengembalikan voice channel Discord: `{id, name, server}`.
Future<Json?> pickVoice(BuildContext context, HostPort port) => _pickNamed(
      context,
      port.ask('discord_channels'),
      title: 'Pilih voice channel',
      hint: 'Cari nama channel atau server',
      none: 'Tidak ada channel yang cocok',
      detail: 'server',
    );

/// Mengembalikan nama scene, sumber, atau lainnya dari OBS yang sedang terbuka.
Future<String?> pickStudio(BuildContext context, HostPort port, String what, String of) async {
  final names = port.ask('studio_list', {'what': what, 'of': of});
  final picked = await _pickNamed(
    context,
    names.then((all) => [for (final name in all as List? ?? const []) <String, dynamic>{'name': name}]),
    title: 'Pilih dari OBS',
    hint: 'Cari nama',
    none: 'Tidak ada yang bisa dipilih. Pastikan OBS terbuka.',
    detail: 'from',
  );
  return picked?['name'];
}

/// Mengembalikan folder yang pernah dibuka di VS Code: `{name, path}`.
Future<Json?> pickProject(BuildContext context, HostPort port) => _pickNamed(
      context,
      port.ask('list_projects'),
      title: 'Pilih folder VS Code',
      hint: 'Cari nama folder',
      none: 'Tidak ada folder yang cocok',
      detail: 'path',
    );

/// Program yang jendelanya sedang terbuka di PC. Jawabannya nama programnya.
Future<String?> pickOpenApp(BuildContext context, HostPort port) {
  final windows = port.ask('list_windows');
  return openSheet<String>(
    context,
    (context) => Sheet(
      title: 'Yang sedang terbuka',
      width: 480,
      height: 460,
      child: FutureBuilder(
        future: windows,
        builder: (context, answer) {
          if (answer.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final found = (answer.data as List? ?? const []).cast<Json>();
          if (found.isEmpty) {
            return const Nothing(icon: Lucide.appWindow, title: 'Tidak ada jendela yang terbuka');
          }
          return ListView(
            children: [
              for (final window in found)
                Near(
                  label: '${window['name']}',
                  onTap: () => Navigator.pop(context, window['name'] as String),
                  builder: (context, near) => Container(
                    height: 46,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: near ? context.colors.card : null,
                      borderRadius: BorderRadius.circular(Corner.medium),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${window['name']}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600, height: 1.25)),
                        Text('${window['title']}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: TextSize.small,
                                height: 1.3,
                                color: context.colors.faint)),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );
}

/// Daftar bernama yang bisa dicari. [detail] adalah keterangan redup di kanannya.
Future<Json?> _pickNamed(
  BuildContext context,
  Future<dynamic> items, {
  required String title,
  required String hint,
  required String none,
  required String detail,
}) {
  return openSheet<Json>(
    context,
    (context) => _SearchSheet(
      title: title,
      hint: hint,
      body: (query) => FutureBuilder(
        future: items,
        builder: (context, answer) {
          if (answer.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final found = [
            for (final Json item in answer.data as List? ?? const [])
              if ('${item['name']} ${item[detail] ?? ''}'.toLowerCase().contains(query)) item,
          ];
          if (found.isEmpty) {
            return Nothing(icon: Lucide.search, title: none);
          }
          return ListView.builder(
            itemExtent: 34,
            itemCount: found.length,
            itemBuilder: (context, i) => Near(
              label: found[i]['name'],
              onTap: () => Navigator.pop(context, found[i]),
              builder: (context, near) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                alignment: Alignment.centerLeft,
                decoration: BoxDecoration(
                  color: near ? context.colors.card : null,
                  borderRadius: BorderRadius.circular(Corner.medium),
                ),
                child: Row(
                  children: [
                    Expanded(child: Text(found[i]['name'], overflow: TextOverflow.ellipsis)),
                    if (found[i][detail] case final String more)
                      Padding(
                        padding: const EdgeInsets.only(left: 10),
                        child: Text(more,
                            style: TextStyle(fontSize: TextSize.small, color: context.colors.faint)),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

/// Mengembalikan kota pilihan: `{id, name, lat, lon}`.
Future<Json?> pickPlace(BuildContext context, HostPort port) => openSheet<Json>(
      context,
      (context) => _SearchSheet(
        title: 'Pilih kota',
        hint: 'Nama kota atau kecamatan',
        body: (query) => _Places(port: port, query: query.trim()),
      ),
    );

class _Places extends StatefulWidget {
  const _Places({required this.port, required this.query});

  final HostPort port;
  final String query;

  @override
  State<_Places> createState() => _PlacesState();
}

class _PlacesState extends State<_Places> {
  static const _typing = Duration(milliseconds: 350);

  Timer? _wait;
  List<Json>? _found;
  bool _failed = false;

  @override
  void didUpdateWidget(_Places old) {
    super.didUpdateWidget(old);
    if (old.query == widget.query) return;
    _wait?.cancel();
    if (widget.query.length > 1) _wait = Timer(_typing, _look);
  }

  Future<void> _look() async {
    final query = widget.query;
    final found = await widget.port.ask('find_place', {'words': query});
    // Jawaban untuk ketikan yang sudah berubah tidak dipakai.
    if (!mounted || query != widget.query) return;
    setState(() {
      _failed = found is! List;
      _found = found is List ? found.cast<Json>() : null;
    });
  }

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.query.length < 2) {
      return const Nothing(icon: Lucide.mapPin, title: 'Ketik nama kotanya');
    }
    if (_failed) {
      return const Nothing(
        icon: Lucide.wifiOff,
        title: 'Pencarian gagal',
        text: 'Periksa sambungan internet PC, lalu ketik lagi.',
      );
    }
    final found = _found;
    if (found == null) return const Center(child: CircularProgressIndicator());
    if (found.isEmpty) return const Nothing(icon: Lucide.search, title: 'Kota tidak ditemukan');
    return ListView.builder(
      itemExtent: 48,
      itemCount: found.length,
      itemBuilder: (context, i) => Near(
        label: '${found[i]['name']}, ${found[i]['region']}',
        onTap: () => Navigator.pop(context, {...found[i]}..remove('region')),
        builder: (context, near) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(
            color: near ? context.colors.card : null,
            borderRadius: BorderRadius.circular(Corner.medium),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${found[i]['name']}', overflow: TextOverflow.ellipsis),
              Text('${found[i]['region']}',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: TextSize.small, color: context.colors.muted)),
            ],
          ),
        ),
      ),
    );
  }
}

class _SearchSheet extends StatefulWidget {
  const _SearchSheet({
    required this.title,
    required this.hint,
    required this.body,
  });

  final String title;
  final String hint;
  final Widget Function(String query) body;

  @override
  State<_SearchSheet> createState() => _SearchSheetState();
}

class _SearchSheetState extends State<_SearchSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) => Sheet(
        title: widget.title,
        width: 460,
        height: 520,
        child: Column(
          children: [
            SearchBox(hint: widget.hint, onChanged: (q) => setState(() => _query = q)),
            const SizedBox(height: 13),
            Expanded(child: widget.body(_query)),
          ],
        ),
      );
}

/// Kotak berisi warna yang dipakai. Diklik untuk membuka pilihan warna dan campuran bebas.
class ColorField extends StatelessWidget {
  const ColorField({super.key, required this.value, required this.onChanged, this.base});

  final String? value;

  /// Warna yang dipakai selama belum diganti.
  final Color? base;

  /// Teks kosong berarti kembali ke warna bawaan.
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final own = colorOf(context, value);
    final shown = own ?? base;
    return Builder(
      builder: (context) => Row(
        children: [
          Expanded(
            child: Near(
              label: 'Pilih warna, sekarang ${own == null ? 'bawaan' : colorName(value) ?? value}',
              onTap: () => _open(context),
              builder: (context, near) => Container(
                height: controlHeight,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: c.background,
                  borderRadius: BorderRadius.circular(Corner.medium),
                  border: Border.all(color: near ? c.borderLight : c.border),
                ),
                child: Row(
                  children: [
                    ColorChip(shown ?? c.panel),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(own == null ? 'Bawaan' : colorName(value) ?? colorHex(own),
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(height: 1.25, color: own == null ? c.muted : c.text)),
                    ),
                    Icon(Lucide.chevronDown, size: 14, color: c.faint),
                  ],
                ),
              ),
            ),
          ),
          if (own != null) ...[
            const SizedBox(width: 6),
            SquareButton(
              icon: Lucide.rotateCcw,
              tooltip: 'Warna bawaan',
              onTap: () => onChanged(''),
            ),
          ],
        ],
      ),
    );
  }

  void _open(BuildContext context) => openColors(
        context,
        colorOf(context, value) ?? base ?? context.colors.panel,
        onChanged,
        name: colorName(value),
      );
}

class ColorChip extends StatelessWidget {
  const ColorChip(this.color, {super.key, this.size = 18});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(Corner.small),
          border: Border.all(color: context.colors.text.withValues(alpha: 0.18)),
        ),
      );
}

/// Pilihan warna di dekat isian yang diklik. Hasilnya langsung terlihat.
void openColors(
  BuildContext context,
  Color start,
  ValueChanged<String> onChanged, {
  String? name,
}) {
  final box = context.findRenderObject()! as RenderBox;
  final screen = Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
  final at = box.localToGlobal(Offset(0, box.size.height + 4), ancestor: screen);
  final palette = context.getInheritedWidgetOfExactType<DeckScope>() != null;
  final width = 256.0, height = palette ? 450.0 : 308.0;
  final top = at.dy.clamp(8, max(8, screen.size.height - height - 8)).toDouble();
  showDialog<void>(
    context: context,
    barrierColor: Colors.transparent,
    animationStyle: AnimationStyle.noAnimation,
    builder: (dialog) => DeckScope.carry(
      context,
      Stack(
        children: [
          Positioned(
            left: at.dx.clamp(8, screen.size.width - width - 8),
            top: top,
            width: width,
            child: Material(
              color: context.colors.elevated,
              elevation: 8,
              shadowColor: const Color(0x66000000),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(Corner.large),
                side: BorderSide(color: context.colors.borderLight),
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: screen.size.height - top - 8),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(13),
                  child: ColorMixer(color: start, name: name, onChanged: onChanged),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class ColorMixer extends StatefulWidget {
  const ColorMixer({super.key, required this.color, required this.onChanged, this.name});

  final Color color;

  /// Warna deck yang sedang dipakai isian ini.
  final String? name;
  final ValueChanged<String> onChanged;

  @override
  State<ColorMixer> createState() => _ColorMixerState();
}

class _ColorMixerState extends State<ColorMixer> {
  // Disimpan sebagai HSV supaya geseran tidak hilang saat warnanya hitam atau abu-abu.
  late var _hsv = HSVColor.fromColor(widget.color);

  late String? _name = widget.name;

  /// Warna bernama diubah di sumbernya, jadi semua yang memakainya ikut berganti.
  void _set(HSVColor next) {
    setState(() => _hsv = next);
    final hex = colorHex(next.toColor());
    final scope = DeckScope.of(context);
    _name == null || scope == null ? widget.onChanged(hex) : scope.draft.setColor(_name!, hex);
  }

  void _use(String name, Color color) {
    setState(() {
      _name = name;
      _hsv = HSVColor.fromColor(color);
    });
    widget.onChanged('\$$name');
  }

  void _detach() {
    setState(() => _name = null);
    widget.onChanged(colorHex(_hsv.toColor()));
  }

  Future<void> _keep(DeckDraft draft) async {
    final name = await askName(context, 'Nama warna deck', hint: 'Utama');
    if (name == null || !mounted) return;
    final color = _hsv.toColor();
    draft.setColor(name, colorHex(color));
    _use(name, color);
  }

  List<Widget> _palette(DeckDraft draft) {
    final c = context.colors;
    return [
      const SizedBox(height: 13),
      const Caption('Warna deck', padding: EdgeInsets.only(bottom: 6)),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final MapEntry(key: name, value: hex) in draft.colors.entries)
            if (parseColor(hex) case final color?)
              Near(
                label: 'Warna deck $name',
                selected: name == _name,
                onTap: () => _use(name, color),
                builder: (context, near) => Container(
                  height: 26,
                  constraints: const BoxConstraints(maxWidth: 230),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  decoration: BoxDecoration(
                    color: name == _name ? c.accentSoft : (near ? c.card : c.background),
                    borderRadius: BorderRadius.circular(Corner.small),
                    border: Border.all(color: name == _name ? c.accent : c.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ColorChip(color, size: 14),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(name,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: TextSize.small, height: 1.25)),
                      ),
                    ],
                  ),
                ),
              ),
          if (_name == null)
            SmallButton(label: 'Simpan warna ini', icon: Lucide.plus, onTap: () => _keep(draft)),
        ],
      ),
      if (_name case final name?) ...[
        const SizedBox(height: 8),
        Text('Mengubahnya berlaku untuk semua yang memakai $name.',
            style: TextStyle(fontSize: TextSize.small, color: c.muted)),
        const SizedBox(height: 6),
        Row(
          children: [
            SmallButton(label: 'Lepas', onTap: _detach),
            const SizedBox(width: 6),
            SmallButton(
              label: 'Hapus warna',
              onTap: () {
                _detach();
                draft.removeColor(name);
              },
            ),
          ],
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = _hsv.toColor();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 120,
          child: _Pad(
            label: 'Kepekatan dan terang',
            onAt: (at) => _set(_hsv.withSaturation(at.dx).withValue(1 - at.dy)),
            painter: _Shades(_hsv, c.borderLight),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 14,
          child: _Pad(
            label: 'Warna',
            onAt: (at) => _set(_hsv.withHue(at.dx * 359)),
            painter: _Hues(_hsv.hue),
          ),
        ),
        const SizedBox(height: 13),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final swatch in swatches)
              Near(
                label: 'Warna ${colorHex(swatch)}',
                selected: swatch == color,
                onTap: () => _set(HSVColor.fromColor(swatch)),
                builder: (context, near) => Container(
                  width: 33,
                  height: 26,
                  decoration: BoxDecoration(
                    color: swatch,
                    borderRadius: BorderRadius.circular(Corner.small),
                    border: Border.all(
                        color: near ? c.text : c.text.withValues(alpha: 0.18)),
                  ),
                  child: swatch == color
                      ? Icon(Lucide.check, size: 14, color: inkOn(swatch))
                      : null,
                ),
              ),
          ],
        ),
        const SizedBox(height: 13),
        TextBox(
          label: 'Kode warna',
          value: colorHex(color),
          hint: '#2196F3',
          mono: true,
          onChanged: (text) {
            final parsed = parseColor(text.trim());
            if (parsed != null) _set(HSVColor.fromColor(parsed));
          },
        ),
        if (DeckScope.of(context) case final scope?) ..._palette(scope.draft),
      ],
    );
  }
}

/// Bidang yang diseret. Letaknya dilaporkan 0 sampai 1.
class _Pad extends StatelessWidget {
  const _Pad({required this.label, required this.onAt, required this.painter});

  final String label;
  final ValueChanged<Offset> onAt;
  final CustomPainter painter;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          void at(Offset point) => onAt(Offset(
                (point.dx / box.maxWidth).clamp(0, 1),
                (point.dy / box.maxHeight).clamp(0, 1),
              ));
          return Semantics(
            label: label,
            child: MouseRegion(
              cursor: SystemMouseCursors.precise,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanDown: (d) => at(d.localPosition),
                onPanUpdate: (d) => at(d.localPosition),
                child: CustomPaint(size: Size.infinite, painter: painter),
              ),
            ),
          );
        },
      );
}

void _knob(Canvas canvas, Offset at, Color color) => canvas
  ..drawCircle(at, 7, Paint()..color = const Color(0x59000000))
  ..drawCircle(at, 6, Paint()..color = Colors.white)
  ..drawCircle(at, 4, Paint()..color = color);

class _Shades extends CustomPainter {
  _Shades(this.hsv, this.edge);

  final HSVColor hsv;
  final Color edge;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    final shape = RRect.fromRectAndRadius(box, const Radius.circular(Corner.medium));
    final pure = HSVColor.fromAHSV(1, hsv.hue, 1, 1).toColor();
    canvas
      ..drawRRect(
          shape,
          Paint()
            ..shader = LinearGradient(colors: [Colors.white, pure]).createShader(box))
      ..drawRRect(
          shape,
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x00000000), Colors.black],
            ).createShader(box));
    _knob(canvas, Offset(hsv.saturation * size.width, (1 - hsv.value) * size.height),
        hsv.toColor());
  }

  @override
  bool shouldRepaint(_Shades old) => old.hsv != hsv;
}

class _Hues extends CustomPainter {
  _Hues(this.hue);

  final double hue;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    canvas.drawRRect(
        RRect.fromRectAndRadius(box, Radius.circular(size.height / 2)),
        Paint()
          ..shader = LinearGradient(colors: [
            for (var h = 0; h <= 360; h += 60) HSVColor.fromAHSV(1, h % 360, 1, 1).toColor(),
          ]).createShader(box));
    _knob(canvas, Offset((hue / 359 * size.width).clamp(7, size.width - 7), size.height / 2),
        HSVColor.fromAHSV(1, hue, 1, 1).toColor());
  }

  @override
  bool shouldRepaint(_Hues old) => old.hue != hue;
}

class IconField extends StatelessWidget {
  const IconField({super.key, required this.value, required this.onChanged});

  final String? value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final icon = iconNamed(value);
    final own = Assets.isImage(value);
    final empty = icon == null && !own;
    return Near(
      label: empty ? 'Pilih ikon' : 'Ganti ikon',
      onTap: () async {
        final picked = await pickIcon(context, current: empty ? null : value);
        if (picked != null) onChanged(picked);
      },
      builder: (context, near) => Container(
        height: controlHeight,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: c.background,
          borderRadius: BorderRadius.circular(Corner.medium),
          border: Border.all(color: near ? c.borderLight : c.border),
        ),
        child: Row(
          children: [
            if (own)
              Picture(value, size: 22)
            else
              Icon(icon ?? Lucide.plus, size: 18, color: empty ? c.faint : c.text),
            const SizedBox(width: 8),
            Expanded(
              child: Text(empty ? 'Pilih ikon' : 'Ganti ikon',
                  style: TextStyle(height: 1.25, color: empty ? c.faint : c.text)),
            ),
            Icon(Lucide.chevronDown, size: 14, color: c.faint),
          ],
        ),
      ),
    );
  }
}

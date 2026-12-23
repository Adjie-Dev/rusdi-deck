import 'package:flutter/material.dart';

import '../lucide.dart';
import '../theme.dart';

/// Nama isian di atas isinya.
class Labeled extends StatelessWidget {
  const Labeled(this.label, {super.key, required this.child, this.help, this.trailing});

  final String label;
  final Widget child;
  final String? help;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600, height: 1.25)),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 6),
            child,
            if (help != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(help!,
                    style: TextStyle(fontSize: TextSize.small, color: context.colors.faint)),
              ),
          ],
        ),
      );
}

/// Judul bagian yang kecil dan kapital.
class Caption extends StatelessWidget {
  const Caption(this.text, {super.key, this.padding = const EdgeInsets.only(bottom: 10)});

  final String text;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Padding(
        padding: padding,
        child: Text(
          text.toUpperCase(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: TextSize.small,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.6,
            height: 1.25,
            color: context.colors.faint,
          ),
        ),
      );
}

/// Bagian yang bisa dilipat, dengan garis di atasnya.
class Fold extends StatefulWidget {
  const Fold(this.title, {super.key, required this.children, this.open = true});

  final String title;
  final List<Widget> children;
  final bool open;

  @override
  State<Fold> createState() => _FoldState();
}

class _FoldState extends State<Fold> {
  late bool _open = widget.open;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        Near(
          label: widget.title,
          onTap: () => setState(() => _open = !_open),
          builder: (context, near) => SizedBox(
            height: 40,
            child: Row(
              children: [
                Icon(_open ? Lucide.chevronDown : Lucide.chevronRight,
                    size: 14, color: near ? c.text : c.muted),
                const SizedBox(width: 6),
                Text(
                  widget.title.toUpperCase(),
                  style: TextStyle(
                    fontSize: TextSize.small,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.6,
                    color: near ? c.text : c.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_open) ...widget.children,
      ],
    );
  }
}

/// Judul halaman di kiri dan tombol-tombolnya di kanan.
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: TextSize.title, fontWeight: FontWeight.w700, height: 1.25)),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: TextSize.subtitle, color: context.colors.faint)),
                ],
              ],
            ),
          ),
          for (final action in actions)
            Padding(padding: const EdgeInsets.only(left: 10, top: 7), child: action),
        ],
      );
}

/// Dasar semua yang bisa diklik: tahu saat kursor atau fokus keyboard ada di atasnya.
class Near extends StatefulWidget {
  const Near({
    super.key,
    required this.builder,
    this.onTap,
    this.onMenu,
    this.label,
    this.selected,
  });

  final Widget Function(BuildContext context, bool near) builder;
  final VoidCallback? onTap;

  /// Klik kanan, beserta letaknya.
  final ValueChanged<Offset>? onMenu;
  final String? label;
  final bool? selected;

  @override
  State<Near> createState() => _NearState();
}

class _NearState extends State<Near> {
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        enabled: widget.onTap != null,
        selected: widget.selected,
        label: widget.label,
        excludeSemantics: widget.label != null,
        onTap: widget.onTap,
        child: FocusableActionDetector(
          enabled: widget.onTap != null,
          mouseCursor: widget.onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
          onShowHoverHighlight: (on) => setState(() => _hover = on),
          onShowFocusHighlight: (on) => setState(() => _focus = on),
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap?.call()),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            onSecondaryTapUp:
                widget.onMenu == null ? null : (d) => widget.onMenu!(d.globalPosition),
            child: widget.builder(context, _hover || _focus),
          ),
        ),
      );
}

/// Tombol ikon bergaris 38x38.
class SquareButton extends StatelessWidget {
  const SquareButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.size = controlHeight,
    this.filled = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final double size;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tooltip(
      message: tooltip,
      child: Near(
        label: tooltip,
        onTap: onTap,
        builder: (context, near) => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: near ? c.elevated : (filled ? c.card : c.background),
            borderRadius: BorderRadius.circular(Corner.medium),
            border: Border.all(color: near ? c.borderLight : c.border),
          ),
          child: Icon(icon,
              size: 16, color: onTap == null ? c.border : (near ? c.text : c.muted)),
        ),
      ),
    );
  }
}

/// Tombol kecil bergaris dengan ikon dan tulisan.
class SmallButton extends StatelessWidget {
  const SmallButton({super.key, required this.label, required this.onTap, this.icon});

  final String label;
  final IconData? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => OutlinedButton(
        onPressed: onTap,
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(0, 30)),
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10)),
          textStyle: WidgetStatePropertyAll(TextStyle(
              fontFamily: systemFont,
              fontSize: TextSize.small,
              fontWeight: FontWeight.w600,
              height: 1.25)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[Icon(icon, size: 14), const SizedBox(width: 6)],
            Text(label),
          ],
        ),
      );
}

/// Tambahan di akhir daftar, bergaris putus-putus.
class DashedButton extends StatelessWidget {
  const DashedButton({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Near(
      label: label,
      onTap: onTap,
      builder: (context, near) {
        final color = near ? c.text : c.muted;
        return CustomPaint(
          painter: DashedBorder(near ? c.borderLight : c.border, Corner.medium),
          child: SizedBox(
            height: controlHeight,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Lucide.plus, size: 16, color: color),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w600, color: color)),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class DashedBorder extends CustomPainter {
  const DashedBorder(this.color, this.radius);

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(0.5), Radius.circular(radius)));
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke;
    for (final part in path.computeMetrics()) {
      for (var at = 0.0; at < part.length; at += 7) {
        canvas.drawPath(part.extractPath(at, at + 4), line);
      }
    }
  }

  @override
  bool shouldRepaint(DashedBorder old) => old.color != color || old.radius != radius;
}

/// Beberapa pilihan bersebelahan dengan satu yang aktif.
class Segments extends StatelessWidget {
  const Segments({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.icons = const {},
    this.stretch = true,
  });

  final String value;
  final Map<String, String> options;
  final Map<String, IconData> icons;
  final ValueChanged<String> onChanged;

  /// Memenuhi lebar yang ada, atau selebar isinya.
  final bool stretch;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget option(String key, String name) => Near(
          label: name,
          selected: key == value,
          onTap: () => onChanged(key),
          builder: (context, near) {
            final color = key == value ? c.onAccent : (near ? c.text : c.muted);
            return Container(
              height: 27,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: key == value ? c.accent : (near ? c.hover : Colors.transparent),
                borderRadius: BorderRadius.circular(Corner.small),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icons[key] case final icon?) ...[
                    Icon(icon, size: 16, color: color),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w600, height: 1.25, color: color),
                    ),
                  ),
                ],
              ),
            );
          },
        );
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.panel,
        borderRadius: BorderRadius.circular(Corner.medium),
        border: Border.all(color: c.border),
      ),
      child: Row(
        mainAxisSize: stretch ? MainAxisSize.max : MainAxisSize.min,
        children: [
          for (final (i, e) in options.entries.indexed) ...[
            if (i > 0) const SizedBox(width: 3),
            if (stretch)
              // Tulisan panjang mendapat ruang lebih, seperti pada tab biasa.
              Expanded(flex: 6 + e.value.length, child: option(e.key, e.value))
            else
              option(e.key, e.value),
          ],
        ],
      ),
    );
  }
}

/// Sakelar 32x18.
class Toggle extends StatelessWidget {
  const Toggle({super.key, required this.value, required this.onChanged, required this.label});

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      toggled: value,
      child: Near(
        label: label,
        onTap: onChanged == null ? null : () => onChanged!(!value),
        builder: (context, near) => AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 32,
          height: 18,
          padding: const EdgeInsets.all(2),
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          decoration: BoxDecoration(
            color: value ? c.accent : c.card,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: value ? c.accent : (near ? c.borderLight : c.border)),
          ),
          child: Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: value ? c.onAccent : c.muted,
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
    );
  }
}

/// Isian teks yang mengikuti nilai dari luar tanpa mengganggu yang sedang diketik.
class TextBox extends StatefulWidget {
  const TextBox({
    super.key,
    required this.value,
    required this.onChanged,
    this.hint,
    this.lines = 1,
    this.suffix,
    this.label,
    this.mono = false,
    this.hidden = false,
    this.insert = const {},
  });

  final String value;
  final ValueChanged<String> onChanged;
  final String? hint;
  final int lines;
  final Widget? suffix;
  final bool mono;

  /// Untuk kunci rahasia: isinya tampil sebagai titik.
  final bool hidden;

  /// Variabel yang bisa disisipkan lewat tombol di pojok: nama dan keterangannya.
  final Map<String, String> insert;

  /// Nama untuk pembaca layar kalau tidak ada tulisan di sampingnya.
  final String? label;

  @override
  State<TextBox> createState() => _TextBoxState();
}

class _TextBoxState extends State<TextBox> {
  late final _text = TextEditingController(text: widget.value);

  @override
  void didUpdateWidget(TextBox old) {
    super.didUpdateWidget(old);
    if (widget.value != old.value && widget.value != _text.text) _text.text = widget.value;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _insert(String name) {
    final at = _text.selection.isValid
        ? _text.selection
        : TextSelection.collapsed(offset: _text.text.length);
    final next = _text.text.replaceRange(at.start, at.end, '{{$name}}');
    _text.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: at.start + name.length + 4),
    );
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final field = Semantics(
      label: widget.label,
      child: TextField(
        controller: _text,
        onChanged: widget.onChanged,
        obscureText: widget.hidden,
        minLines: widget.lines,
        maxLines: widget.lines == 1 ? 1 : widget.lines + 6,
        style: TextStyle(height: 1.25, fontFamily: widget.mono ? monoFont : null),
        decoration: InputDecoration(
          hintText: widget.hint,
          suffixIcon: widget.suffix ??
              (widget.insert.isNotEmpty && widget.lines == 1 ? _picker() : null),
          suffixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        ),
      ),
    );
    if (widget.insert.isEmpty || widget.lines == 1) return field;
    return Stack(children: [field, Positioned(right: 3, bottom: 3, child: _picker())]);
  }

  Widget _picker() => Builder(
        builder: (context) => Tooltip(
          message: 'Sisipkan variabel',
          child: Near(
            label: 'Sisipkan variabel',
            onTap: () => openMenu(context, [
              for (final MapEntry(key: name, value: about) in widget.insert.entries)
                MenuEntry('{{$name}}', () => _insert(name), detail: about == name ? null : about),
            ]),
            builder: (context, near) => Padding(
              padding: const EdgeInsets.all(6),
              child: Text(
                '{{ }}',
                style: TextStyle(
                  fontFamily: monoFont,
                  fontSize: TextSize.small,
                  color: near ? context.colors.text : context.colors.faint,
                ),
              ),
            ),
          ),
        ),
      );
}

/// Kotak isian yang membuka daftar pilihan.
class Choice extends StatelessWidget {
  const Choice({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.hint,
  });

  final String? value;
  final Map<String, String> options;
  final ValueChanged<String> onChanged;
  final String? hint;

  @override
  Widget build(BuildContext context) => DropBox(
        // Pilihan yang sudah hilang (berkas dihapus, misalnya) tetap ditampilkan apa adanya.
        text: value == null || value == '' && !options.containsKey('')
            ? null
            : options[value] ?? value,
        hint: hint ?? 'Pilih',
        entries: () => [
          for (final MapEntry(:key, value: name) in options.entries)
            MenuEntry(name, () => onChanged(key), checked: key == value),
        ],
      );
}

/// Kotak pilihan dengan isi menu bebas.
class DropBox extends StatelessWidget {
  const DropBox({
    super.key,
    required this.text,
    required this.entries,
    this.hint = '',
    this.leading,
    this.semantics,
  });

  final String? text;
  final String hint;
  final Widget? leading;
  final String? semantics;
  final List<MenuEntry?> Function() entries;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Near(
      label: semantics ?? text ?? hint,
      onTap: () => openMenu(context, entries(), stretch: true),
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
            if (leading != null) ...[leading!, const SizedBox(width: 6)],
            Expanded(
              child: Text(
                text ?? hint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(height: 1.25, color: text == null ? c.faint : c.text),
              ),
            ),
            const SizedBox(width: 6),
            Icon(Lucide.chevronDown, size: 14, color: c.faint),
          ],
        ),
      ),
    );
  }
}

class Amount extends StatelessWidget {
  const Amount({
    super.key,
    required this.label,
    required this.value,
    required this.max,
    required this.onChanged,
    this.min = 0,
    this.unit = '',
    this.onDone,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final String unit;
  final ValueChanged<int> onChanged;
  final ValueChanged<int>? onDone;

  @override
  Widget build(BuildContext context) => Labeled(
        label,
        trailing: Text(
          '${value.round()}$unit',
          style: TextStyle(
            fontSize: TextSize.small,
            height: 1.25,
            color: context.colors.muted,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        child: SizedBox(
          height: 20,
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            padding: EdgeInsets.zero,
            onChanged: (v) => onChanged(v.round()),
            onChangeEnd: (v) => onDone?.call(v.round()),
          ),
        ),
      );
}

/// Satu baris di menu. `null` di daftar berarti garis pemisah.
class MenuEntry {
  const MenuEntry(
    this.name,
    this.run, {
    this.icon,
    this.detail,
    this.checked = false,
    this.danger = false,
  });

  final String name;
  final VoidCallback? run;
  final IconData? icon;

  /// Keterangan redup di kanan, misalnya pintasan keyboard.
  final String? detail;
  final bool checked;
  final bool danger;
}

/// Menu yang keluar dari [context], atau dari titik [at] untuk klik kanan.
Future<void> openMenu(
  BuildContext context,
  List<MenuEntry?> entries, {
  Offset? at,
  bool stretch = false,
}) async {
  final c = context.colors;
  final screen = Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
  final box = context.findRenderObject()! as RenderBox;
  final from = at == null
      ? box.localToGlobal(Offset(0, box.size.height + 4), ancestor: screen) &
          Size(box.size.width, 0)
      : screen.globalToLocal(at) & Size.zero;
  final picked = await showMenu<MenuEntry>(
    context: context,
    position: RelativeRect.fromRect(from, Offset.zero & screen.size),
    popUpAnimationStyle: const AnimationStyle(
      duration: Duration(milliseconds: 100),
      reverseDuration: Duration(milliseconds: 60),
    ),
    color: c.elevated,
    surfaceTintColor: Colors.transparent,
    elevation: 8,
    shadowColor: const Color(0x66000000),
    menuPadding: const EdgeInsets.all(3),
    constraints: stretch
        ? BoxConstraints.tightFor(width: box.size.width).copyWith(maxHeight: 420)
        : const BoxConstraints(minWidth: 180, maxWidth: 360, maxHeight: 460),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(Corner.medium),
      side: BorderSide(color: c.borderLight),
    ),
    items: [
      for (final entry in entries)
        if (entry == null)
          const PopupMenuDivider(height: 7)
        else
          PopupMenuItem(
            value: entry,
            enabled: entry.run != null,
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: _MenuRow(entry),
          ),
    ],
  );
  picked?.run?.call();
}

class _MenuRow extends StatelessWidget {
  const _MenuRow(this.entry);

  final MenuEntry entry;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = entry.run == null
        ? c.faint
        : entry.danger
            ? c.danger
            : c.text;
    return Row(
      children: [
        if (entry.icon != null) ...[
          Icon(entry.icon, size: 16, color: entry.danger || entry.run == null ? color : c.muted),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Text(entry.name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: TextSize.base, height: 1.25, color: color)),
        ),
        if (entry.detail != null) ...[
          const SizedBox(width: 13),
          Flexible(
            child: Text(entry.detail!,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: TextSize.small, height: 1.25, color: c.faint)),
          ),
        ],
        if (entry.checked) ...[
          const SizedBox(width: 10),
          Icon(Lucide.check, size: 14, color: c.accent),
        ],
      ],
    );
  }
}

/// Jendela di tengah layar: kepala, isi, lalu tombol di kanan bawah.
class Sheet extends StatelessWidget {
  const Sheet({
    super.key,
    required this.title,
    required this.child,
    this.width = 420,
    this.height,
    this.actions = const [],
    this.padding = const EdgeInsets.fromLTRB(20, 13, 20, 20),
  });

  final String title;
  final Widget child;
  final double width;
  final double? height;
  final List<Widget> actions;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Dialog(
        child: SizedBox(
          width: width,
          height: height,
          child: Column(
            mainAxisSize: height == null ? MainAxisSize.min : MainAxisSize.max,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 13, 13, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(title,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).dialogTheme.titleTextStyle),
                    ),
                    IconButton(
                      tooltip: 'Tutup',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Lucide.x),
                    ),
                  ],
                ),
              ),
              if (height == null)
                Flexible(child: SingleChildScrollView(padding: padding, child: child))
              else
                Expanded(child: Padding(padding: padding, child: child)),
              if (actions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      for (final (i, action) in actions.indexed) ...[
                        if (i > 0) const SizedBox(width: 10),
                        action,
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
}

Future<T?> openSheet<T>(BuildContext context, WidgetBuilder builder) => showDialog<T>(
      context: context,
      barrierColor: const Color(0xA6000000),
      animationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 120),
        reverseDuration: Duration(milliseconds: 80),
      ),
      builder: builder,
    );

Future<String?> askName(
  BuildContext context,
  String title, {
  String start = '',
  String hint = 'Nama',
}) {
  var name = start;
  return openSheet<String>(context, (context) {
    void done() => name.trim().isEmpty ? null : Navigator.pop(context, name.trim());
    return Sheet(
      title: title,
      width: 380,
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
        FilledButton(onPressed: done, child: const Text('Simpan')),
      ],
      child: TextFormField(
        autofocus: true,
        initialValue: start,
        onChanged: (text) => name = text,
        onFieldSubmitted: (_) => done(),
        decoration: InputDecoration(hintText: hint),
      ),
    );
  });
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
}) async =>
    await openSheet<bool>(
      context,
      (context) => Sheet(
        title: title,
        width: 400,
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
          FilledButton(
            autofocus: true,
            style: ButtonStyle(backgroundColor: WidgetStatePropertyAll(context.colors.danger)),
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
        child: Text(text, style: TextStyle(color: context.colors.muted)),
      ),
    ) ==
    true;

void say(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..clearSnackBars()
  ..showSnackBar(SnackBar(content: Text(text)));

/// Pesan untuk halaman atau daftar yang masih kosong.
class Nothing extends StatelessWidget {
  const Nothing({super.key, required this.icon, required this.title, this.text, this.action});

  final IconData icon;
  final String title;
  final String? text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(26),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 32, color: c.faint),
              const SizedBox(height: 13),
              Text(title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: TextSize.heading, fontWeight: FontWeight.w600, height: 1.25)),
              if (text != null) ...[
                const SizedBox(height: 6),
                Text(text!, textAlign: TextAlign.center, style: TextStyle(color: c.muted)),
              ],
              if (action != null) ...[const SizedBox(height: 20), action!],
            ],
          ),
        ),
      ),
    );
  }
}

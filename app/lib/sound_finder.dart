import 'dart:async';

import 'package:flutter/material.dart';

import 'lucide.dart';
import 'net/screen_link.dart';
import 'theme.dart';

/// Mencari suara di seluruh PC dari nama berkas atau nama foldernya. Dipakai HP dan jendela PC.
class SoundFinder extends StatefulWidget {
  const SoundFinder({
    super.key,
    required this.link,
    required this.playing,
    this.onKept,
    this.keepLabel = 'Tambah',
    this.touch = false,
    this.before,
    this.after,
  });

  final ScreenLink link;

  /// Memberi tahu saat daftar suara yang sedang berbunyi berubah.
  final (Listenable, Set<String> Function()) playing;

  /// Dipanggil setelah sebuah suara masuk ke Soundboard, dengan nama untuk aksi putar suara.
  final void Function(String file, String name)? onKept;
  final String keepLabel;

  /// Baris lebih tinggi untuk jari.
  final bool touch;

  /// Tombol di kiri dan kanan kolom ketik.
  final Widget? before;
  final Widget? after;

  @override
  State<SoundFinder> createState() => _SoundFinderState();
}

class _SoundFinderState extends State<SoundFinder> {
  static const _typing = Duration(milliseconds: 160);
  static const _again = Duration(seconds: 4);

  final _words = TextEditingController();
  Timer? _wait;
  List<Map<String, dynamic>>? _items;
  final _kept = <String>{};
  bool _noting = false;
  bool _all = false;
  bool _lost = false;
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    _find();
  }

  @override
  void dispose() {
    _wait?.cancel();
    _words.dispose();
    super.dispose();
  }

  void _later() {
    _wait?.cancel();
    _wait = Timer(_typing, _find);
  }

  Future<void> _find() async {
    final turn = ++_asked;
    final answer = await widget.link.findSounds(_words.text, all: _all);
    // Jawaban untuk ketikan yang lebih lama bisa datang belakangan.
    if (!mounted || turn != _asked) return;
    setState(() {
      _lost = answer == null;
      _items = [
        for (final item in answer?['items'] as List? ?? const [])
          (item as Map).cast<String, dynamic>(),
      ];
      _noting = answer?['noting'] == true;
    });
    if (_noting) {
      _wait?.cancel();
      _wait = Timer(_again, _find);
    }
  }

  Future<void> _keep(Map<String, dynamic> item) async {
    final file = await widget.link.keepSound(item['id']);
    if (!mounted || file == null) return;
    setState(() => _kept.add(item['id']));
    widget.onKept?.call(file, item['name']);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final items = _items;
    final small = TextStyle(fontSize: widget.touch ? 13 : TextSize.small, color: c.muted);
    final field = TextField(
      controller: _words,
      autofocus: true,
      onChanged: (_) => _later(),
      textInputAction: TextInputAction.search,
      style: TextStyle(height: 1.25, fontSize: widget.touch ? 16 : null),
      decoration: InputDecoration(
        hintText: 'Nama suara atau nama folder',
        prefixIcon: Icon(Lucide.search, size: widget.touch ? 18 : 16),
        prefixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 36),
      ),
    );
    final filter = Row(
      children: [
        Expanded(
          child: Text(
            _noting
                ? 'Drive lain masih dicatat, hasil bisa bertambah.'
                : _words.text.trim().isEmpty
                    ? 'Terbaru di PC'
                    : '${items?.length ?? 0} hasil',
            maxLines: 2,
            style: small,
          ),
        ),
        const SizedBox(width: 10),
        Tooltip(
          message: 'Tampilkan juga suara bawaan aplikasi dan game',
          child: TextButton.icon(
            onPressed: () {
              setState(() => _all = !_all);
              _find();
            },
            icon: Icon(_all ? Lucide.check : Lucide.square, size: 14),
            label: Text('Suara aplikasi',
                semanticsLabel: 'Suara aplikasi ${_all ? 'ikut' : 'tidak ikut'}'),
          ),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        // HP yang tidur hanya menyisakan sedikit tempat di atas keyboard.
        final tight = widget.touch && box.maxHeight < 220;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (widget.before != null) ...[widget.before!, const SizedBox(width: 6)],
                Expanded(child: field),
                if (widget.after != null) ...[const SizedBox(width: 6), widget.after!],
              ],
            ),
            SizedBox(height: tight ? 4 : 8),
            if (!tight) ...[filter, const SizedBox(height: 6)],
            Expanded(child: _results(context, items, tight)),
          ],
        );
      },
    );
  }

  Widget _results(BuildContext context, List<Map<String, dynamic>>? items, bool tight) {
    final c = context.colors;
    if (items == null) return const Center(child: CircularProgressIndicator());
    if (items.isEmpty) {
      return Center(
        child: Text(
          _lost
              ? 'PC belum tersambung.'
              : 'Tidak ada suara yang cocok. Coba potongan nama yang lebih pendek.',
          textAlign: TextAlign.center,
          style: TextStyle(color: c.muted),
        ),
      );
    }
    return ListenableBuilder(
      listenable: widget.playing.$1,
      builder: (context, _) => ListView.builder(
        scrollDirection: tight ? Axis.horizontal : Axis.vertical,
        itemExtent: tight
            ? 270
            : widget.touch
                ? 60
                : 46,
        itemCount: items.length,
        itemBuilder: (context, i) => tight
            ? Padding(
                padding: const EdgeInsets.only(right: 8, bottom: 4),
                child: Material(
                  color: c.panel,
                  borderRadius: BorderRadius.circular(Corner.medium),
                  child: _row(context, items[i]),
                ),
              )
            : _row(context, items[i]),
      ),
    );
  }

  Widget _row(BuildContext context, Map<String, dynamic> item) {
    final c = context.colors;
    final kept = item['kept'] == true || _kept.contains(item['id']);
    final on = widget.playing.$2().contains('cari:${item['id']}');
    return InkWell(
      onTap: () => widget.link.trySound(item['id']),
      borderRadius: BorderRadius.circular(Corner.medium),
      hoverColor: c.hover,
      splashFactory: NoSplash.splashFactory,
      child: Padding(
        padding: const EdgeInsets.only(left: 10),
        child: Row(
          children: [
            Icon(on ? Lucide.audioLines : Lucide.play, size: 18, color: on ? c.accent : c.muted),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item['name'],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: widget.touch ? 16 : TextSize.base,
                        fontWeight: FontWeight.w600,
                        height: 1.25,
                      )),
                  Text('${item['place']}  ·  ${_size(item['size'] as int)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: widget.touch ? 13 : TextSize.small,
                        height: 1.3,
                        color: c.muted,
                      )),
                ],
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: widget.touch ? 56 : 104,
              child: _keepButton(context, item, kept),
            ),
          ],
        ),
      ),
    );
  }

  Widget _keepButton(BuildContext context, Map<String, dynamic> item, bool kept) {
    // Di PC tetap bisa ditekan setelah masuk Soundboard kalau tujuannya memilih suara.
    final picks = widget.keepLabel != 'Tambah';
    final done = kept && !picks;
    if (widget.touch) {
      return IconButton(
        tooltip: done ? 'Sudah di Soundboard' : 'Tambah ke Soundboard',
        onPressed: done ? null : () => _keep(item),
        icon: Icon(done ? Lucide.check : Lucide.plus, size: 22),
      );
    }
    return TextButton(
      onPressed: done ? null : () => _keep(item),
      child: Text(done ? 'Ditambah' : widget.keepLabel),
    );
  }

  static String _size(int bytes) => bytes < 1024 * 1024
      ? '${(bytes / 1024).ceil()} KB'
      : '${(bytes / 1024 / 1024).toStringAsFixed(1).replaceFirst('.', ',')} MB';
}

/// Halaman pencarian di HP. Baris yang disentuh langsung bunyi di PC.
class SoundFinderPage extends StatelessWidget {
  const SoundFinderPage({super.key, required this.link, required this.playing});

  final ScreenLink link;
  final Set<String> Function() playing;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: SoundFinder(
              link: link,
              playing: (link, playing),
              touch: true,
              before: IconButton(
                tooltip: 'Kembali',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Lucide.arrowLeft),
              ),
              after: ListenableBuilder(
                listenable: link,
                builder: (context, _) => IconButton(
                  tooltip: 'Hentikan semua suara',
                  onPressed: playing().isEmpty ? null : link.stopSounds,
                  color: context.colors.danger,
                  icon: const Icon(Lucide.circleStop),
                ),
              ),
            ),
          ),
        ),
      );
}

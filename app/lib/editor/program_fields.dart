import 'dart:async';

import 'package:flutter/material.dart';

import '../lucide.dart';
import '../theme.dart';
import 'draft.dart';
import 'fields.dart';
import 'host_port.dart';
import 'pickers.dart';

/// Isi aksi ganti kumpulan program dalam satu baris.
String appsSummary(Json args) {
  final open = (args['open'] as List? ?? const []).length;
  final close = (args['close'] as List? ?? const []).length;
  final parts = [
    if (open > 0) 'buka $open',
    if (args['others'] == true) 'tutup yang lain' else if (close > 0) 'tutup $close',
  ];
  if (parts.isEmpty) return 'Belum diisi';
  final text = parts.join(', ');
  return '${text[0].toUpperCase()}${text.substring(1)}';
}

/// Nama yang enak dibaca dari alamat berkas atau situs.
String targetName(String path, Map<String, dynamic> names) {
  if (names[path] case final String name) return name;
  if (path.startsWith('steam://')) return 'Game Steam';
  if (path.contains('://')) return path.replaceFirst(RegExp(r'^https?://(www\.)?'), '');
  final last = path.split(RegExp(r'[\\/]')).lastWhere((p) => p.isNotEmpty, orElse: () => path);
  return last.replaceFirst(RegExp(r'\.(lnk|exe)$', caseSensitive: false), '');
}

class _Item extends StatelessWidget {
  const _Item({required this.name, required this.onRemove, this.detail});

  final String name;
  final String? detail;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Container(
        height: 34,
        margin: const EdgeInsets.only(bottom: 4),
        padding: const EdgeInsets.only(left: 10, right: 3),
        decoration: BoxDecoration(
          color: context.colors.background,
          borderRadius: BorderRadius.circular(Corner.medium),
          border: Border.all(color: context.colors.border),
        ),
        child: Row(
          children: [
            Expanded(
              child: Tooltip(
                message: detail ?? '',
                child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ),
            IconButton(
              tooltip: 'Hapus $name',
              onPressed: onRemove,
              icon: const Icon(Lucide.x, size: 14),
            ),
          ],
        ),
      );
}

/// Beberapa aplikasi, berkas, dan situs yang dibuka bersamaan.
class TargetList extends StatelessWidget {
  const TargetList({
    super.key,
    required this.paths,
    required this.names,
    required this.port,
    required this.onChanged,
  });

  final List<String> paths;

  /// Nama untuk alamat yang tidak bisa dibaca orang, misalnya game Steam.
  final Map<String, dynamic> names;
  final HostPort port;
  final void Function(List<String> paths, Map<String, dynamic> names) onChanged;

  void _add(String path, [String? name]) {
    if (path.isEmpty || paths.contains(path)) return;
    onChanged([...paths, path], {...names, path: ?name});
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final path in paths)
            _Item(
              name: targetName(path, names),
              detail: path,
              onRemove: () => onChanged([...paths]..remove(path), {...names}..remove(path)),
            ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              SmallButton(
                label: 'Aplikasi',
                icon: Lucide.plus,
                onTap: () async {
                  final app = await pickApp(context, port);
                  if (app != null) _add(app['path'], app['from'] == null ? null : app['name']);
                },
              ),
              SmallButton(
                label: 'Berkas',
                icon: Lucide.plus,
                onTap: () async {
                  final path = await port.ask('pick_file');
                  if (path is String) _add(path);
                },
              ),
              SmallButton(
                label: 'Situs atau folder',
                icon: Lucide.plus,
                onTap: () async {
                  final path = await askName(context, 'Tambah situs atau folder', hint: 'https:// atau lokasi folder');
                  if (path != null) _add(path.trim());
                },
              ),
            ],
          ),
        ],
      );
}

/// Nama program yang dipilih dari jendela yang sedang terbuka.
class ProgramList extends StatelessWidget {
  const ProgramList({super.key, required this.names, required this.port, required this.onChanged});

  final List<String> names;
  final HostPort port;
  final ValueChanged<List<String>> onChanged;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final name in names)
            _Item(name: name, onRemove: () => onChanged([...names]..remove(name))),
          Align(
            alignment: Alignment.centerLeft,
            child: SmallButton(
              label: 'Pilih yang sedang terbuka',
              icon: Lucide.plus,
              onTap: () async {
                final name = await pickOpenApp(context, port);
                if (name != null && !names.contains(name)) onChanged([...names, name]);
              },
            ),
          ),
        ],
      );
}

/// Titik di layar, diketik atau diambil dari letak mouse.
class PointField extends StatefulWidget {
  const PointField({super.key, required this.x, required this.y, required this.port, required this.onChanged});

  final num? x;
  final num? y;
  final HostPort port;
  final void Function(num x, num y) onChanged;

  @override
  State<PointField> createState() => _PointFieldState();
}

class _PointFieldState extends State<PointField> {
  static const _wait = 3;

  Timer? _timer;
  int _left = 0;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _take() {
    setState(() => _left = _wait);
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      setState(() => _left--);
      if (_left > 0) return;
      timer.cancel();
      final at = await widget.port.ask('mouse_place');
      if (mounted && at is Map) widget.onChanged(at['x'], at['y']);
    });
  }

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(
            child: TextBox(
              label: 'Dari kiri',
              value: '${widget.x ?? ''}',
              hint: 'Dari kiri',
              onChanged: (text) => widget.onChanged(num.tryParse(text) ?? 0, widget.y ?? 0),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: TextBox(
              label: 'Dari atas',
              value: '${widget.y ?? ''}',
              hint: 'Dari atas',
              onChanged: (text) => widget.onChanged(widget.x ?? 0, num.tryParse(text) ?? 0),
            ),
          ),
          const SizedBox(width: 6),
          OutlinedButton(
            onPressed: _left > 0 ? null : _take,
            child: Text(_left > 0 ? 'Arahkan mouse, $_left…' : 'Ambil letak mouse'),
          ),
        ],
      );
}

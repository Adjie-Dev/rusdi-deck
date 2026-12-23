import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../lucide.dart';
import '../theme.dart';
import 'face_touch.dart';
import 'feeds.dart';
import 'tile_button.dart';
import 'tile_face.dart';

/// Nama daftar kalau belum diganti. Sama dengan yang dipakai PC.
const usualList = 'Tugas';

/// Isi satu daftar, yang belum selesai lebih dulu.
List<Map<String, dynamic>> tasksOf(Map<String, dynamic>? data, String list) {
  final all = [
    for (final task in (data?['lists'] as Map?)?[list] as List? ?? const [])
      (task as Map).cast<String, dynamic>(),
  ];
  return [...all.where((t) => t['done'] != true), ...all.where((t) => t['done'] == true)];
}

/// Daftar tugas. Disentuh untuk mencentang, ditambah dari HP atau PC.
class TodoFace extends StatelessWidget {
  const TodoFace(this.paint, {super.key, this.feeds, this.actions});

  final FacePaint paint;
  final Feeds? feeds;

  /// Kosong berarti hanya pratinjau.
  final TileActions? actions;

  String get _list => switch (paint.props['list']) {
        final String name when name.trim().isNotEmpty => name.trim(),
        _ => usualList,
      };

  @override
  Widget build(BuildContext context) => IgnorePointer(
        ignoring: actions == null,
        child: ListenableBuilder(
          listenable: Listenable.merge([feeds]),
          builder: (context, _) => Padding(
            padding: EdgeInsets.all(paint.inset),
            child: LayoutBuilder(
              builder: (context, box) => box.maxWidth < 160 && box.maxHeight < 160
                  ? _square(context)
                  : _Tasks(paint, list: _list, feeds: feeds, actions: actions),
            ),
          ),
        ),
      );

  Widget _square(BuildContext context) {
    final left = tasksOf(feeds?['todo'], _list).where((t) => t['done'] != true).length;
    return FaceTouch(
      label: '$_list, $left belum selesai',
      onTap: () => _open(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(left == 0 ? Lucide.circleCheck : Lucide.listChecks, size: 24, color: paint.ink),
          const Spacer(),
          faceText('$left', faceStyle(paint.ink, 26, FontWeight.w700)),
          faceText(_list, faceStyle(paint.soft, 11, FontWeight.w500)),
        ],
      ),
    );
  }

  /// Satu kotak terlalu kecil untuk daftarnya, jadi dibuka di atas deck.
  void _open(BuildContext context) => showDialog<void>(
        context: context,
        builder: (context) {
          final c = context.colors;
          final plain = FacePaint(
              props: const {}, vars: const {}, ink: c.text, fill: c.accent, colors: c, inset: 16);
          return Dialog(
            child: SizedBox(
              width: 380,
              height: 420,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: ListenableBuilder(
                  listenable: Listenable.merge([feeds]),
                  builder: (context, _) =>
                      _Tasks(plain, list: _list, feeds: feeds, actions: actions, rowHeight: 44),
                ),
              ),
            ),
          );
        },
      );
}

class _Tasks extends StatelessWidget {
  const _Tasks(this.paint, {required this.list, this.feeds, this.actions, this.rowHeight = 34});

  final FacePaint paint;
  final String list;
  final Feeds? feeds;
  final TileActions? actions;
  final double rowHeight;

  void _do(String what, [Map<String, dynamic> more = const {}]) {
    if (vibrates) HapticFeedback.lightImpact();
    actions?.todo(list, what, more);
  }

  Future<void> _add(BuildContext context) async {
    final text = await showDialog<String>(context: context, builder: (_) => const _NewTask());
    if (text != null && text.trim().isNotEmpty) _do('add', {'text': text.trim()});
  }

  @override
  Widget build(BuildContext context) {
    final tasks = tasksOf(feeds?['todo'], list);
    final done = tasks.where((t) => t['done'] == true).length;
    final left = tasks.length - done;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 32,
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(child: faceText(list, faceStyle(paint.ink, 15, FontWeight.w600))),
                    const SizedBox(width: 8),
                    if (left > 0) faceText('$left', faceStyle(paint.soft, 13, FontWeight.w600)),
                  ],
                ),
              ),
              SizedBox(
                width: 44,
                child: FaceKey(paint,
                    label: 'Tambah tugas', icon: Lucide.plus, onTap: () => _add(context)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: tasks.isEmpty
              ? Center(child: faceText('Belum ada tugas', faceStyle(paint.soft, 12, FontWeight.w500)))
              : ListView(
                  padding: EdgeInsets.zero,
                  children: [
                    for (final task in tasks) _row(task),
                    if (done > 0)
                      FaceTouch(
                        label: 'Buang $done yang selesai',
                        onTap: () => _do('tidy'),
                        child: SizedBox(
                          height: rowHeight,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: faceText('Buang $done yang selesai',
                                faceStyle(paint.soft, 12, FontWeight.w600)),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _row(Map<String, dynamic> task) {
    final done = task['done'] == true;
    return FaceTouch(
      label: '${task['text']}, ${done ? 'selesai' : 'belum selesai'}',
      onTap: () => _do('toggle', {'id': task['id']}),
      child: SizedBox(
        height: rowHeight,
        child: Row(
          children: [
            Icon(done ? Lucide.circleCheck : Lucide.circle,
                size: 19, color: done ? paint.faint : paint.soft),
            const SizedBox(width: 9),
            Expanded(
              child: faceText(
                '${task['text']}',
                faceStyle(done ? paint.faint : paint.ink, 13.5, FontWeight.w500).copyWith(
                  decoration: done ? TextDecoration.lineThrough : null,
                  decorationColor: paint.faint,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NewTask extends StatefulWidget {
  const _NewTask();

  @override
  State<_NewTask> createState() => _NewTaskState();
}

class _NewTaskState extends State<_NewTask> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() => Navigator.pop(context, _text.text);

  /// Cukup satu baris, karena di HP yang mendatar keyboard menyisakan sedikit tempat.
  @override
  Widget build(BuildContext context) => Dialog(
        insetPadding: const EdgeInsets.all(12),
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _text,
                  autofocus: true,
                  maxLength: 300,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(hintText: 'Tugas baru', counterText: ''),
                  onSubmitted: (_) => _done(),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton(onPressed: _done, child: const Text('Tambah')),
            ],
          ),
        ),
      );
}

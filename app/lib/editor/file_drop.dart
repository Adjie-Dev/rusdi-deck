import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Tempat yang menerima berkas dari Explorer.
class DropArea extends StatefulWidget {
  const DropArea({super.key, required this.onDrop, this.onOver, required this.child});

  /// Letaknya dihitung dari sudut kiri atas tempat ini.
  final void Function(Offset at, List<String> paths) onDrop;

  /// Selama berkasnya masih digenggam di atas tempat ini. `null` kalau sudah pergi.
  final ValueChanged<Offset?>? onOver;
  final Widget child;

  @override
  State<DropArea> createState() => _DropAreaState();
}

class _DropAreaState extends State<DropArea> {
  static const _channel = MethodChannel('rusdi/window');
  static final _areas = <_DropAreaState>[];
  static _DropAreaState? _under;

  @override
  void initState() {
    super.initState();
    _areas.add(this);
    _channel.setMethodCallHandler(_take);
  }

  @override
  void dispose() {
    _areas.remove(this);
    if (_under == this) _under = null;
    super.dispose();
  }

  static Future<void> _take(MethodCall call) async {
    if (call.method == 'drag_left') return _point(null, null);
    final Map args = call.arguments;
    final at = Offset((args['x'] as num).toDouble(), (args['y'] as num).toDouble());
    // Yang terakhir dipasang ada paling depan, misalnya jendela pilih gambar.
    final area = _areas.reversed.where((a) => a._local(at) != null).firstOrNull;
    if (call.method == 'drag_over') return _point(area, at);
    _point(null, null);
    if (area == null) return;
    area.widget.onDrop(area._local(at)!, (args['paths'] as List).cast<String>());
  }

  static void _point(_DropAreaState? area, Offset? at) {
    if (_under != area) _under?.widget.onOver?.call(null);
    _under = area;
    if (at != null) area?.widget.onOver?.call(area._local(at));
  }

  /// Dari titik layar ke letak di dalam tempat ini, `null` kalau di luarnya.
  Offset? _local(Offset pixels) {
    if (ModalRoute.of(context)?.isCurrent == false) return null;
    final box = context.findRenderObject()! as RenderBox;
    final at = box.globalToLocal(pixels / View.of(context).devicePixelRatio);
    return (Offset.zero & box.size).contains(at) ? at : null;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

const _pictures = {'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'};
const _fonts = {'ttf', 'otf'};
const _sounds = {'mp3', 'wav', 'flac', 'ogg', 'm4a', 'aac', 'opus'};

enum Dropped { picture, font, sound, profile, other }

Dropped kindOf(String path) {
  final ext = path.split('.').last.toLowerCase();
  if (_pictures.contains(ext)) return Dropped.picture;
  if (_fonts.contains(ext)) return Dropped.font;
  if (_sounds.contains(ext)) return Dropped.sound;
  return ext == 'rusdi' ? Dropped.profile : Dropped.other;
}

/// Nama berkas atau folder tanpa akhirannya.
String nameOf(String path) =>
    path.split(RegExp(r'[\\/]')).last.replaceFirst(RegExp(r'\.[^.]+$'), '');

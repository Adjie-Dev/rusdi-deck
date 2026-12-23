import 'dart:async';

import 'package:flutter/material.dart';

import 'tile_face.dart';

/// Bagian widget yang bisa disentuh. Meredup selama ditekan.
class FaceTouch extends StatefulWidget {
  const FaceTouch({super.key, required this.label, required this.onTap, this.onHold, required this.child});

  final String label;
  final VoidCallback? onTap;

  /// Untuk yang tidak boleh terpencet tanpa sengaja.
  final VoidCallback? onHold;
  final Widget child;

  @override
  State<FaceTouch> createState() => _FaceTouchState();
}

class _FaceTouchState extends State<FaceTouch> {
  bool _down = false;

  void _set(bool down) => setState(() => _down = down);

  @override
  Widget build(BuildContext context) => Semantics(
        // Tanpa ini labelnya bercampur dengan tulisan di sebelahnya.
        container: true,
        button: true,
        enabled: widget.onTap != null,
        label: widget.label,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onLongPress: widget.onHold,
          onLongPressEnd: widget.onHold == null ? null : (_) => _set(false),
          onTapDown: widget.onTap == null ? null : (_) => _set(true),
          onTapUp: (_) => _set(false),
          onTapCancel: () => _set(false),
          child: Opacity(opacity: _down ? 0.5 : 1, child: widget.child),
        ),
      );
}

/// Tombol ikon di dalam widget. [alert] untuk keadaan yang perlu diperhatikan.
class FaceKey extends StatelessWidget {
  const FaceKey(
    this.paint, {
    super.key,
    required this.label,
    this.icon,
    this.text,
    required this.onTap,
    this.onHold,
    this.alert = false,
  });

  final FacePaint paint;
  final String label;
  final IconData? icon;

  /// Dipakai kalau tidak ada ikon yang jelas artinya.
  final String? text;
  final VoidCallback onTap;
  final VoidCallback? onHold;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    final danger = paint.colors.danger;
    final color = !alert
        ? paint.ink
        : paint.plain
            ? danger
            : Colors.white;
    return FaceTouch(
      label: label,
      onTap: onTap,
      onHold: onHold,
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: !alert
              ? paint.track
              : paint.plain
                  ? danger.withValues(alpha: 0.18)
                  : danger,
          borderRadius: BorderRadius.circular(10),
        ),
        child: switch (text) {
          final text? => faceText(text, faceStyle(color, 13, FontWeight.w600)),
          null => Icon(icon, size: 20, color: color),
        },
      ),
    );
  }
}

/// Bilah volume di dalam widget. Nilainya 0 sampai [most].
class FaceBar extends StatefulWidget {
  const FaceBar(
    this.paint, {
    super.key,
    required this.value,
    required this.onSet,
    this.most = 100,
    this.off = false,
  });

  final FacePaint paint;
  final double value;
  final double most;
  final bool off;
  final ValueChanged<double> onSet;

  @override
  State<FaceBar> createState() => _FaceBarState();
}

class _FaceBarState extends State<FaceBar> {
  static const _every = Duration(milliseconds: 60);
  static const _settle = Duration(milliseconds: 900);

  /// Nilai yang sedang digeser jari.
  double? _dragged;
  Timer? _sending;
  Timer? _done;

  @override
  void dispose() {
    _sending?.cancel();
    _done?.cancel();
    super.dispose();
  }

  void _slide(double value) {
    _done?.cancel();
    setState(() => _dragged = value);
    _sending ??= Timer(_every, () {
      _sending = null;
      if (_dragged case final value?) widget.onSet(value.roundToDouble());
    });
  }

  void _let() {
    _sending?.cancel();
    _sending = null;
    if (_dragged case final value?) widget.onSet(value.roundToDouble());
    // Angka lama masih bisa datang sesaat, jadi tempat jari dipertahankan dulu.
    _done?.cancel();
    _done = Timer(_settle, () => setState(() => _dragged = null));
  }

  @override
  Widget build(BuildContext context) {
    final paint = widget.paint;
    final value = _dragged ?? widget.value;
    return Row(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              void to(Offset at) => _slide((at.dx / box.maxWidth).clamp(0.0, 1.0) * widget.most);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => to(d.localPosition),
                onTapUp: (_) => _let(),
                onHorizontalDragStart: (d) => to(d.localPosition),
                onHorizontalDragUpdate: (d) => to(d.localPosition),
                onHorizontalDragEnd: (_) => _let(),
                child: Center(
                  child: Container(
                    height: 8,
                    alignment: Alignment.centerLeft,
                    decoration: BoxDecoration(color: paint.track, borderRadius: BorderRadius.circular(4)),
                    child: FractionallySizedBox(
                      widthFactor: (value / widget.most).clamp(0.0, 1.0),
                      child: Container(
                        decoration: BoxDecoration(
                          color: widget.off ? paint.faint : paint.fill,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        SizedBox(
          width: 42,
          child: faceText('${value.round()}%', faceStyle(paint.soft, 11.5, FontWeight.w600),
              align: TextAlign.right),
        ),
      ],
    );
  }
}

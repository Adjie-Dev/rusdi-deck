import 'package:flutter/material.dart';

/// Teks sebesar mungkin yang masih muat, tanpa memotong kata di tengah.
class FitText extends StatelessWidget {
  const FitText(this.text, {super.key, required this.style, this.max = 40, this.min = 11, this.align = Alignment.center});

  final String text;
  final TextStyle style;
  final double max;
  final double min;
  final Alignment align;

  static double sizeFor(String text, TextStyle style, Size box, double max, double min) {
    final words = text.split(RegExp(r'\s+'));
    for (var size = max; size > min; size -= 1) {
      final sized = style.copyWith(fontSize: size);
      final whole = _measure(text, sized, box.width);
      if (whole.height > box.height) continue;
      if (words.every((word) => _measure(word, sized, double.infinity).width <= box.width)) {
        return size;
      }
    }
    return min;
  }

  static Size _measure(String text, TextStyle style, double width) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout(maxWidth: width);
    final size = painter.size;
    painter.dispose();
    return size;
  }

  @override
  Widget build(BuildContext context) {
    // Diukur dengan gaya yang benar-benar dipakai, termasuk jarak huruf dari tema.
    final full = DefaultTextStyle.of(context).style.merge(style);
    return LayoutBuilder(
      builder: (context, box) => Align(
        alignment: align,
        child: Text(
          text,
          textAlign: TextAlign.center,
          overflow: TextOverflow.fade,
          textScaler: TextScaler.noScaling,
          style: full.copyWith(fontSize: sizeFor(text, full, box.biggest, max, min)),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rusdi_deck/theme.dart';
import 'package:rusdi_deck/tiles/fit_text.dart';

void main() {
  testWidgets('kata tidak terpotong di ukuran tombol apa pun', (tester) async {
    for (final text in ['tepuk tangan', 'HALAH NYOCOT', 'Kalkulator']) {
      for (var width = 80.0; width <= 240; width += 7) {
        await tester.pumpWidget(MaterialApp(
          theme: appTheme(AppColors.night),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                height: width * 0.8,
                child: FitText(text, max: width * 0.34, min: 6, style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            ),
          ),
        ));
        final drawn = tester.renderObject<RenderParagraph>(find.text(text));
        var start = 0;
        for (final word in text.split(' ')) {
          final boxes = drawn.getBoxesForSelection(
            TextSelection(baseOffset: start, extentOffset: start + word.length),
          );
          expect(boxes, hasLength(1), reason: '"$word" pecah di lebar $width');
          start += word.length + 1;
        }
        expect(drawn.didExceedMaxLines, isFalse);
        expect(drawn.textSize.height, lessThanOrEqualTo(width * 0.8), reason: '$text di $width');
      }
    }
  });
}

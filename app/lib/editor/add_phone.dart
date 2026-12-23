import 'package:flutter/material.dart';
import 'package:qr/qr.dart';

import '../theme.dart';
import 'fields.dart';
import 'host_port.dart';

/// Memandu pemasangan aplikasi dan penyambungan HP baru.
Future<void> showAddPhone(BuildContext context, HostPort port) async {
  port.send({'t': 'add_phone'});
  final address = await port.ask('share_app');
  if (!context.mounted) return;
  await openSheet<void>(
    context,
    (context) => Sheet(
      title: 'Tambah HP',
      width: 520,
      child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (address is String) ...[_Qr(address), const SizedBox(width: 20)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (address is String)
                    _Step(1, 'Pindai kode ini dengan kamera HP, atau buka $address di browser HP, '
                        'lalu pasang aplikasinya.')
                  else
                    const _Step(1, 'Pasang rusdi-deck.apk di HP.'),
                  const _Step(2, 'Buka Rusdi Deck di HP dan pilih PC ini.'),
                  const _Step(3, 'Kalau kode di HP dan PC sama, klik Yes di PC.'),
                  Text(
                    'HP harus di WiFi yang sama. Berlaku 2 menit untuk menyambung dan 10 menit '
                    'untuk mengunduh.',
                    style: TextStyle(fontSize: TextSize.small, color: context.colors.faint),
                  ),
                ],
              ),
            ),
          ],
        ),
    ),
  );
}

class _Step extends StatelessWidget {
  const _Step(this.number, this.text);

  final int number;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 22,
              child: Text('$number',
                  style: TextStyle(color: context.colors.accent, fontWeight: FontWeight.w700)),
            ),
            Expanded(child: SelectableText(text)),
          ],
        ),
      );
}

class _Qr extends StatelessWidget {
  const _Qr(this.data);

  final String data;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Kode QR untuk $data',
        child: Container(
          width: 176,
          height: 176,
          padding: const EdgeInsets.all(14),
          decoration:
              BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
          child: CustomPaint(
            painter: _QrPainter(
              QrImage(QrCode(
                payload: QrPayload.fromString(data),
                errorCorrectLevel: QrErrorCorrectLevel.medium,
              )),
            ),
          ),
        ),
      );
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.image);

  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    final cell = size.width / image.moduleCount;
    final ink = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (var row = 0; row < image.moduleCount; row++) {
      for (var col = 0; col < image.moduleCount; col++) {
        if (image.isDark(row, col)) {
          canvas.drawRect(Rect.fromLTWH(col * cell, row * cell, cell, cell), ink);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.image != image;
}

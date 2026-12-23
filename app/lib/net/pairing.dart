import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Kode yang harus sama di HP dan PC. Bahannya sama persis dengan `pairing_code` di PC.
String pairingCode(List<int> fingerprint, List<int> phone, List<int> host) {
  final hash = sha256.convert([...fingerprint, ...phone, ...host]).bytes;
  final number = ByteData.sublistView(Uint8List.fromList(hash)).getUint32(0) % 1000000;
  return number.toString().padLeft(6, '0');
}

Uint8List randomBytes(int length) {
  final random = Random.secure();
  return Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));
}

String toHex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

Uint8List fromHex(String text) => Uint8List.fromList([
      for (var i = 0; i + 1 < text.length; i += 2) int.parse(text.substring(i, i + 2), radix: 16),
    ]);

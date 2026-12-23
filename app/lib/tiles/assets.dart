import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

/// Gambar dan huruf milik pengguna, diambil dari PC saat pertama kali dipakai.
class Assets extends ChangeNotifier {
  /// Meminta isi berkas ke PC dalam base64. Jawabannya `null` kalau tidak ada.
  Future<dynamic> Function(String id)? source;

  /// Salinan di HP. Nama berkasnya memuat sidik isi, jadi tidak pernah basi.
  Directory? kept;

  final _images = <String, ImageProvider>{};
  final _fonts = <String>{};
  final _asked = <String>{};

  /// Sampul lagu berganti terus, jadi hanya yang terakhir yang disimpan dan hanya di memori.
  static bool _passing(String id) => id.startsWith('lagu-');

  static bool isFont(Object? id) => id is String && (id.endsWith('.ttf') || id.endsWith('.otf'));

  /// Nama ikon bawaan tidak memakai titik, sedangkan berkas selalu punya akhiran.
  static bool isImage(Object? id) => id is String && id.contains('.') && !isFont(id);

  /// Gambar yang siap dipakai, dibaca seukuran tempatnya supaya hemat memori.
  ImageProvider? image(Object? id, {double? side}) {
    if (!isImage(id)) return null;
    final whole = _images[id];
    if (whole == null) _want(id! as String);
    if (whole == null || side == null) return whole;
    final pixels = (side / 120).ceil() * 120;
    return ResizeImage(whole, width: pixels, height: pixels, policy: ResizeImagePolicy.fit);
  }

  /// Nama huruf yang siap dipakai, `null` selama belum terbaca.
  String? font(Object? id) {
    if (!isFont(id)) return null;
    if (_fonts.contains(id)) return id! as String;
    _want(id! as String);
    return null;
  }

  /// Yang belum berhasil diambil dicoba lagi, misalnya setelah tersambung ulang.
  void retry() {
    _asked.removeWhere((id) => !_images.containsKey(id) && !_fonts.contains(id));
    notifyListeners();
  }

  void _want(String id) {
    if (_asked.add(id)) unawaited(_load(id));
  }

  Future<void> _load(String id) async {
    final file = kept == null || _passing(id) ? null : File('${kept!.path}/$id');
    var data = file != null && await file.exists() ? await file.readAsBytes() : null;
    if (data == null) {
      final text = await source?.call(id);
      if (text is! String) return;
      data = base64Decode(text);
      await file?.parent.create(recursive: true);
      await file?.writeAsBytes(data);
    }
    if (isFont(id)) {
      await (FontLoader(id)..addFont(Future.value(ByteData.sublistView(data)))).load();
      _fonts.add(id);
    } else {
      if (_passing(id)) {
        _images.removeWhere((old, _) => _passing(old));
        _asked.removeWhere((old) => _passing(old) && old != id);
      }
      _images[id] = MemoryImage(data);
    }
    notifyListeners();
  }
}

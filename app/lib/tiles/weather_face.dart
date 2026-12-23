import 'dart:math';

import 'package:flutter/material.dart';

import '../lucide.dart';
import 'agenda_face.dart';
import 'icon_catalog.dart';
import 'tile_face.dart';

/// Ikon dan nama untuk kode cuaca WMO.
(String, String) skyOf(num? code, {bool day = true}) => switch (code?.toInt()) {
      0 => (day ? 'sun' : 'moon', 'Cerah'),
      1 => (day ? 'sun' : 'moon', 'Cerah berawan'),
      2 => (day ? 'cloud-sun' : 'cloud-moon', 'Berawan'),
      3 => ('cloudy', 'Mendung'),
      45 || 48 => ('cloud-fog', 'Berkabut'),
      51 || 53 || 55 || 56 || 57 => ('cloud-drizzle', 'Gerimis'),
      61 => ('cloud-rain', 'Hujan ringan'),
      63 || 66 || 80 || 81 => ('cloud-rain', 'Hujan'),
      65 || 67 || 82 => ('cloud-rain-wind', 'Hujan lebat'),
      71 || 73 || 75 || 77 || 85 || 86 => ('cloud-snow', 'Salju'),
      95 || 96 || 99 => ('cloud-lightning', 'Hujan petir'),
      _ => ('cloud', ''),
    };

String _degrees(Object? value) => value is num ? '${value.round()}°' : '';

/// Cuaca sebuah kota: sekarang, per jam, dan per hari. Diketuk berarti minta data baru.
class WeatherFace extends StatelessWidget {
  const WeatherFace(this.paint, {super.key, this.data});

  final FacePaint paint;
  final Map<String, dynamic>? data;

  @override
  Widget build(BuildContext context) {
    final feed = data;
    if (feed == null) return faceMessage(paint, 'Mengambil cuaca…');
    final place = (paint.props['place'] ?? feed['main']) as Map?;
    if (place == null) return faceMessage(paint, 'Pilih widget ini di PC, lalu tentukan kotanya');
    final found = (feed['places'] as Map?)?[place['id']] as Map?;
    if (found?['now'] == null) {
      return faceMessage(paint, '${found?['problem'] ?? 'Mengambil cuaca…'}');
    }
    final weather = _Weather('${place['name']}', found!);
    return Padding(
      padding: EdgeInsets.all(paint.inset),
      child: LayoutBuilder(
        builder: (context, box) {
          final size = box.biggest;
          return switch (paint.props['style']) {
            'now' => _now(weather, size),
            'hours' => _hours(weather, size),
            'days' => _days(weather, size),
            _ => _all(weather, size),
          };
        },
      ),
    );
  }

  Color _tint(String icon) => !paint.plain
      ? paint.ink
      : switch (icon) {
          'sun' || 'cloud-sun' => paint.colors.warning,
          'moon' || 'cloud-moon' || 'cloudy' || 'cloud-fog' || 'cloud' => paint.soft,
          _ => paint.fill,
        };

  Widget _icon(num? code, bool day, double size) {
    final (name, _) = skyOf(code, day: day);
    return Icon(iconNamed(name), size: size, color: _tint(name));
  }

  Widget _rain(Object? chance, double text) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Lucide.droplets, size: text * 1.1, color: paint.soft),
          SizedBox(width: text * 0.25),
          faceText('${(chance as num? ?? 0).round()}%', faceStyle(paint.soft, text, FontWeight.w600)),
        ],
      );

  /// Bagian yang muat ditampilkan, dari yang paling penting.
  Widget _all(_Weather w, Size size) {
    if (size.height < 150) return _now(w, size);
    final rows = ((size.height - 86 - 78) / 27).floor();
    return Column(
      children: [
        SizedBox(height: 82, child: _now(w, Size(size.width, 82))),
        const SizedBox(height: 4),
        if (rows < 1)
          Expanded(child: _hours(w, Size(size.width, size.height - 86)))
        else ...[
          SizedBox(height: 74, child: _hours(w, Size(size.width, 74))),
          const SizedBox(height: 4),
          Expanded(child: _days(w, Size(size.width, size.height - 164))),
        ],
      ],
    );
  }

  Widget _now(_Weather w, Size size) {
    final code = w.now['code'] as num?;
    final day = w.now['day'] == true;
    final (_, sky) = skyOf(code, day: day);
    final today = w.days.firstOrNull;
    final name = faceText(w.name, faceStyle(paint.soft, 11.5, FontWeight.w600));
    final temp = faceText(_degrees(w.now['temp']), faceStyle(paint.ink, 34, FontWeight.w700));
    if (size.width < 170) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          name,
          const Spacer(),
          FittedBox(
            child: Row(children: [_icon(code, day, 34), const SizedBox(width: 6), temp]),
          ),
          const Spacer(),
          faceText(sky, faceStyle(paint.ink, 12, FontWeight.w600)),
        ],
      );
    }
    return Row(
      children: [
        _icon(code, day, min(54, size.height * 0.62)),
        const SizedBox(width: 10),
        temp,
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              name,
              const SizedBox(height: 2),
              faceText(sky, faceStyle(paint.ink, 12.5, FontWeight.w600)),
              const SizedBox(height: 2),
              faceText(
                today == null
                    ? 'Terasa ${_degrees(w.now['feels'])}'
                    : '${_degrees(today['min'])} sampai ${_degrees(today['max'])}',
                faceStyle(paint.soft, 11.5, FontWeight.w500),
              ),
              if (size.height > 76) ...[
                const SizedBox(height: 3),
                _rain(w.hours.firstOrNull?['rain'], 11),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _hours(_Weather w, Size size) {
    final count = min(w.hours.length, max(3, size.width ~/ 44));
    // Di tempat sempit lompatannya dua jam, supaya tetap terlihat sampai nanti sore.
    final step = count < 7 && w.hours.length >= count * 2 ? 2 : 1;
    final rain = size.height >= 88;
    return Row(
      children: [
        for (var i = 0; i < count; i++)
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                faceText(i == 0 ? 'Kini' : '${w.at(w.hours[i * step]['at']).hour}'.padLeft(2, '0'),
                    faceStyle(paint.soft, 11, FontWeight.w600)),
                const SizedBox(height: 5),
                _icon(w.hours[i * step]['code'], w.hours[i * step]['day'] == true, 22),
                const SizedBox(height: 5),
                faceText(_degrees(w.hours[i * step]['temp']), faceStyle(paint.ink, 12.5, FontWeight.w700)),
                if (rain) ...[
                  const SizedBox(height: 4),
                  faceText('${(w.hours[i * step]['rain'] as num? ?? 0).round()}%',
                      faceStyle(paint.faint, 10.5, FontWeight.w600)),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _days(_Weather w, Size size) {
    final count = min(w.days.length, max(1, size.height ~/ 26));
    final wide = size.width >= 200;
    final narrow = size.width < 150;
    String name(int i, Map<dynamic, dynamic> day) {
      if (i == 0 && !narrow) return 'Hari ini';
      final name = dayNames[w.at(day['at']).weekday - 1];
      return narrow ? name.substring(0, 3) : name;
    }

    return Column(
      children: [
        for (final (i, day) in w.days.take(count).indexed)
          Expanded(
            child: Row(
              children: [
                SizedBox(
                  width: narrow ? 30 : 54,
                  child: faceText(name(i, day), faceStyle(paint.ink, 12, FontWeight.w600)),
                ),
                _icon(day['code'], true, 18),
                const SizedBox(width: 6),
                if (wide) _rain(day['rain'], 11),
                const Spacer(),
                if (!narrow) ...[
                  faceText(_degrees(day['min']), faceStyle(paint.soft, 12, FontWeight.w600)),
                  const SizedBox(width: 8),
                ],
                SizedBox(
                  width: 26,
                  child: faceText(_degrees(day['max']), faceStyle(paint.ink, 12, FontWeight.w700),
                      align: TextAlign.right),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Weather {
  _Weather(this.name, Map<dynamic, dynamic> found)
      : now = found['now'] as Map,
        hours = [for (final hour in found['hours'] as List? ?? const []) hour as Map],
        days = [for (final day in found['days'] as List? ?? const []) day as Map],
        _offset = (found['offset'] as num? ?? 0).toInt();

  final String name;
  final Map<dynamic, dynamic> now;
  final List<Map<dynamic, dynamic>> hours;
  final List<Map<dynamic, dynamic>> days;
  final int _offset;

  /// Jam di kota itu, yang bisa beda dari jam HP.
  DateTime at(Object? seconds) =>
      DateTime.fromMillisecondsSinceEpoch(((seconds as num).toInt() + _offset) * 1000, isUtc: true);
}

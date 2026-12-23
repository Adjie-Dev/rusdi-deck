import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../lucide.dart';
import '../theme.dart';
import 'feeds.dart';
import 'tile_button.dart';
import 'tile_face.dart';

const dayNames = ['Senin', 'Selasa', 'Rabu', 'Kamis', 'Jumat', 'Sabtu', 'Minggu'];
const monthNames = [
  'Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni', 'Juli', //
  'Agustus', 'September', 'Oktober', 'November', 'Desember',
];

DateTime _dayOf(DateTime at) => DateTime(at.year, at.month, at.day);
DateTime _after(DateTime day, int days) => DateTime(day.year, day.month, day.day + days);

String _hour(DateTime at) =>
    '${at.hour.toString().padLeft(2, '0')}.${at.minute.toString().padLeft(2, '0')}';

/// Satu acara. Yang seharian dihitung dari nama harinya, bukan jamnya.
class Event {
  Event(Map<String, dynamic> json)
      : id = json['id'],
        calendar = json['calendar'],
        title = json['title'],
        allDay = json['day'] != null,
        start = json['day'] != null ? DateTime.parse(json['day']) : _clock(json['start']),
        end = json['day'] != null ? DateTime.parse(json['last']) : _clock(json['end']),
        place = json['place'],
        note = json['note'],
        join = json['join'] == true;

  final String id;
  final String calendar;
  final String title;
  final bool allDay;
  final DateTime start;

  /// Tepat setelah acara selesai.
  final DateTime end;
  final String? place;
  final String? note;
  final bool join;

  static DateTime _clock(num seconds) =>
      DateTime.fromMillisecondsSinceEpoch((seconds * 1000).round());

  bool on(DateTime day) =>
      start.isBefore(_after(day, 1)) && (end.isAfter(day) || _dayOf(start) == day);

  String get hours => allDay ? 'Seharian' : '${_hour(start)} sampai ${_hour(end)}';
}

/// Acara dari kalender yang tidak disembunyikan, terurut dari yang paling awal.
List<Event> eventsOf(Map<String, dynamic>? data, {Set<Object?> hidden = const {}}) => [
      for (final json in data?['events'] as List? ?? const [])
        Event((json as Map).cast<String, dynamic>()),
    ]..removeWhere((e) => hidden.contains(e.calendar));

Map<String, Color> _colorsOf(Map<String, dynamic>? data) => {
      for (final c in data?['calendars'] as List? ?? const [])
        (c as Map)['id'] as String: ?parseColor(c['color']),
    };

/// `Hari ini`, `Besok`, lalu `Jumat, 25 Des`.
String dayTitle(DateTime day, DateTime now) {
  final today = _dayOf(now);
  if (day == today) return 'Hari ini';
  if (day == _after(today, 1)) return 'Besok';
  return '${dayNames[day.weekday - 1]}, ${day.day} ${monthNames[day.month - 1].substring(0, 3)}';
}

/// `25 mnt lagi`, `2 jam 5 mnt lagi`, atau `sedang berlangsung`.
String countdown(Event event, DateTime now) {
  if (!event.start.isAfter(now)) return 'sedang berlangsung';
  final minutes = (event.start.difference(now).inSeconds / 60).ceil();
  if (minutes < 60) return '$minutes mnt lagi';
  final hours = minutes ~/ 60;
  if (hours < 24) return '$hours jam${minutes % 60 == 0 ? '' : ' ${minutes % 60} mnt'} lagi';
  final days = _dayOf(event.start).difference(_dayOf(now)).inHours / 24;
  return '${days.round()} hari lagi';
}

/// Google Calendar dalam tiga bentuk: daftar, acara berikutnya, dan sebulan.
class AgendaFace extends StatefulWidget {
  const AgendaFace(this.paint, {super.key, this.feeds, this.actions, this.now});

  final FacePaint paint;
  final Feeds? feeds;

  /// Kosong berarti hanya pratinjau.
  final TileActions? actions;

  /// Waktu tetap untuk pengujian.
  final DateTime? now;

  @override
  State<AgendaFace> createState() => _AgendaFaceState();
}

class _AgendaFaceState extends State<AgendaFace> {
  late Timer _timer;

  FacePaint get paint => widget.paint;
  DateTime get _now => widget.now ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _wait();
  }

  /// Hitung mundur dan garis hari ini cukup diperbarui tiap menit.
  void _wait() {
    final left = 60000 - DateTime.now().second * 1000 - DateTime.now().millisecond;
    _timer = Timer(Duration(milliseconds: left + 5), () {
      setState(() {});
      _wait();
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final feeds = widget.feeds;
    if (feeds == null) return const SizedBox();
    return IgnorePointer(
      ignoring: widget.actions == null,
      child: ListenableBuilder(
        listenable: feeds,
        builder: (context, _) {
          final data = feeds['agenda'];
          if (data == null) return _message('Mengambil acara…');
          if (data['login'] == true) {
            return _message('Sambungkan Google Calendar di Pengaturan PC');
          }
          if (data['events'] == null) return _message('${data['problem'] ?? 'Mengambil acara…'}');
          final events = eventsOf(data, hidden: {...?(paint.props['hide'] as List?)});
          final colors = _colorsOf(data);
          return switch (paint.props['style']) {
            'next' => _next(context, events, colors),
            'month' => _month(context, events, colors),
            _ => _list(context, events, colors),
          };
        },
      ),
    );
  }

  Widget _message(String text) => faceMessage(paint, text);

  Color _tint(Event event, Map<String, Color> colors) => colors[event.calendar] ?? paint.fill;

  void _open(Event event) => showEvents(context, [event], widget.actions);

  Widget _list(BuildContext context, List<Event> events, Map<String, Color> colors) {
    final now = _now;
    final today = _dayOf(now);
    final rows = <Widget>[];
    for (var i = 0; i < 60 && rows.length < 60; i++) {
      final day = _after(today, i);
      final found = [
        for (final e in events)
          // Acara beberapa hari cukup ditulis sekali, di hari pertamanya yang terlihat.
          if (e.on(day) && (i == 0 || _dayOf(e.start) == day) && (e.allDay || e.end.isAfter(now))) e,
      ];
      if (found.isEmpty) continue;
      rows.add(Padding(
        padding: EdgeInsets.only(top: rows.isEmpty ? 0 : 8, bottom: 3),
        child: faceText(dayTitle(day, now), faceStyle(paint.soft, 11, FontWeight.w700)),
      ));
      for (final event in found) {
        rows.add(_row(event, _tint(event, colors), now));
      }
    }
    if (rows.isEmpty) return _message('Tidak ada acara dua bulan ke depan');
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(
        scrollbars: false,
        dragDevices: PointerDeviceKind.values.toSet(),
      ),
      child: ListView(padding: EdgeInsets.all(paint.inset), children: rows),
    );
  }

  Widget _row(Event event, Color tint, DateTime now) {
    final going = !event.allDay && !event.start.isAfter(now);
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _open(event),
        child: SizedBox(
          height: 26,
          child: Row(
            children: [
              Container(
                width: 3,
                height: 18,
                decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(2)),
              ),
              const SizedBox(width: 7),
              SizedBox(
                width: 37,
                child: faceText(event.allDay ? 'hari' : _hour(event.start),
                    faceStyle(going && paint.plain ? paint.fill : paint.soft, 11.5, FontWeight.w600)),
              ),
              Expanded(
                child: faceText(event.title, faceStyle(paint.ink, 12.5, FontWeight.w500)),
              ),
              if (event.join) Icon(Lucide.video, size: 13, color: paint.soft),
            ],
          ),
        ),
      ),
    );
  }

  Widget _next(BuildContext context, List<Event> events, Map<String, Color> colors) {
    final now = _now;
    final event = events.where((e) => !e.allDay && e.end.isAfter(now)).firstOrNull;
    if (event == null) return _message('Tidak ada acara berikutnya');
    final soon = event.start.difference(now).inMinutes < 15;
    final day = _dayOf(event.start);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _open(event),
      child: Padding(
        padding: EdgeInsets.all(paint.inset),
        child: LayoutBuilder(
          builder: (context, box) {
            final k = min(box.maxWidth / 130, box.maxHeight / 96).clamp(0.7, 1.7);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                faceText(countdown(event, now),
                    faceStyle(
                        !paint.plain
                            ? paint.ink
                            : soon
                                ? paint.colors.warning
                                : paint.fill,
                        12 * k,
                        FontWeight.w700)),
                SizedBox(height: 3 * k),
                Expanded(
                  child: Text(
                    event.title,
                    maxLines: max(1, (box.maxHeight / k - 34) ~/ 17),
                    overflow: TextOverflow.ellipsis,
                    textScaler: TextScaler.noScaling,
                    style: faceStyle(paint.ink, 14 * k, FontWeight.w700, height: 1.2),
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: faceText(
                        day == _dayOf(now)
                            ? event.hours
                            : '${dayTitle(day, now)} ${_hour(event.start)}',
                        faceStyle(paint.soft, 10.5 * k, FontWeight.w500),
                      ),
                    ),
                    if (event.join) Icon(Lucide.video, size: 14 * k, color: paint.soft),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _month(BuildContext context, List<Event> events, Map<String, Color> colors) {
    final today = _dayOf(_now);
    final first = DateTime(today.year, today.month);
    final from = _after(first, 1 - first.weekday);
    final weeks = ((first.weekday - 1 + DateTime(today.year, today.month + 1, 0).day) / 7).ceil();
    return Padding(
      padding: EdgeInsets.all(paint.inset),
      child: LayoutBuilder(
        builder: (context, box) {
          final size = min(box.maxWidth / 7, box.maxHeight / (weeks + 1.7));
          final text = size * 0.42;
          return Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: size,
                child: faceText('${monthNames[today.month - 1]} ${today.year}',
                    faceStyle(paint.ink, text * 1.15, FontWeight.w700)),
              ),
              SizedBox(
                height: size * 0.7,
                child: Row(
                  children: [
                    for (final (i, name) in dayNames.indexed)
                      Expanded(
                        child: Center(
                          child: faceText(
                              name.substring(0, 1),
                              faceStyle(i == 6 ? paint.colors.danger : paint.faint, text * 0.85,
                                  FontWeight.w600)),
                        ),
                      ),
                  ],
                ),
              ),
              for (var week = 0; week < weeks; week++)
                SizedBox(
                  height: min(size * 1.35, (box.maxHeight - size * 1.7) / weeks),
                  child: Row(
                    children: [
                      for (var i = 0; i < 7; i++)
                        Expanded(
                          child: _day(context, _after(from, week * 7 + i), today, events, colors, text),
                        ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _day(BuildContext context, DateTime day, DateTime today, List<Event> events,
      Map<String, Color> colors, double text) {
    final found = [for (final e in events) if (e.on(day)) e];
    final here = day == today;
    final ink = here
        ? inkOn(paint.fill)
        : day.month != today.month
            ? paint.faint.withValues(alpha: 0.5)
            : paint.ink;
    return Semantics(
      button: found.isNotEmpty,
      label: '${day.day} ${monthNames[day.month - 1]}, ${found.length} acara',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: found.isEmpty ? null : () => showEvents(context, found, widget.actions, day: day),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: text * 1.9,
              height: text * 1.6,
              alignment: Alignment.center,
              decoration: here
                  ? BoxDecoration(color: paint.fill, borderRadius: BorderRadius.circular(text))
                  : null,
              child: faceText(
                  '${day.day}', faceStyle(ink, text, here ? FontWeight.w700 : FontWeight.w500)),
            ),
            SizedBox(
              height: text * 0.38,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final event in found.take(3))
                    Container(
                      width: text * 0.32,
                      height: text * 0.32,
                      margin: EdgeInsets.symmetric(horizontal: text * 0.06),
                      decoration:
                          BoxDecoration(color: _tint(event, colors), shape: BoxShape.circle),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Rincian satu acara, atau semua acara di satu hari.
Future<void> showEvents(
  BuildContext context,
  List<Event> events,
  TileActions? actions, {
  DateTime? day,
}) =>
    showDialog<void>(
      context: context,
      builder: (context) {
        final c = context.colors;
        final now = DateTime.now();
        return Dialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (day != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(dayTitle(day, now), style: TextStyle(color: c.muted)),
                    ),
                  for (final event in events) ...[
                    Text(event.title,
                        style: const TextStyle(
                            fontSize: TextSize.heading, fontWeight: FontWeight.w600, height: 1.3)),
                    const SizedBox(height: 4),
                    Text(
                      day == null ? '${dayTitle(_dayOf(event.start), now)}, ${event.hours}' : event.hours,
                      style: TextStyle(color: c.muted),
                    ),
                    if (event.place != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Lucide.mapPin, size: 16, color: c.muted),
                            const SizedBox(width: 8),
                            Expanded(child: Text(event.place!)),
                          ],
                        ),
                      ),
                    if (event.note?.isNotEmpty ?? false)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(event.note!, maxLines: day == null ? 14 : 3, overflow: TextOverflow.ellipsis),
                      ),
                    if (event.join)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: FilledButton.icon(
                          onPressed: () {
                            actions?.joinEvent(event.id);
                            Navigator.pop(context);
                          },
                          icon: const Icon(Lucide.video),
                          label: const Text('Gabung di PC'),
                        ),
                      ),
                    const SizedBox(height: 16),
                  ],
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Tutup'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

import 'package:flutter/material.dart';

import '../lucide.dart';
import '../theme.dart';
import 'feeds.dart';
import 'tile_face.dart';

/// Tempat live yang dikenal: nama, singkatan, dan warna mereknya.
const livePlatforms = {
  'twitch': ('Twitch', 'TW', Color(0xFF9146FF)),
  'youtube': ('YouTube', 'YT', Color(0xFFE62117)),
  'kick': ('Kick', 'KC', Color(0xFF2FA30E)),
  'rumble': ('Rumble', 'RB', Color(0xFF5C8F22)),
};

/// Chat semua platform jadi satu, beserta jumlah penontonnya.
class ChatFace extends StatelessWidget {
  const ChatFace(this.paint, {super.key, this.feeds});

  final FacePaint paint;
  final Feeds? feeds;

  @override
  Widget build(BuildContext context) {
    final feeds = this.feeds;
    if (feeds == null) return const SizedBox();
    return ListenableBuilder(
      listenable: feeds,
      builder: (context, _) {
        final chat = feeds['chat'];
        if (chat == null) return faceMessage(paint, 'Menghubungi…');
        if (chat['empty'] == true) {
          return faceMessage(paint, 'Belum ada channel. Isi di Pengaturan, Live streaming, di PC.');
        }
        final hidden = {...?(paint.props['hide'] as List?)};
        final channels = {
          for (final MapEntry(:key, :value) in (chat['channels'] as Map? ?? const {}).entries)
            if (!hidden.contains(key)) key as String: (value as Map).cast<String, dynamic>(),
        };
        final messages = [
          for (final Map message in chat['messages'] as List? ?? const [])
            if (!hidden.contains(message['from'])) message.cast<String, dynamic>(),
        ];
        return LayoutBuilder(builder: (context, box) {
          final small = box.maxWidth < 180 || box.maxHeight < 180;
          return Padding(
            padding: EdgeInsets.all(paint.inset),
            child: paint.props['style'] == 'viewers' || small && box.maxWidth < 180
                ? _viewers(channels, box.biggest)
                : _chat(channels, messages, small: small),
          );
        });
      },
    );
  }

  static int? _sum(Map<String, Map<String, dynamic>> channels, String of) {
    final all = [for (final c in channels.values) ?(c[of] as num?)?.toInt()];
    return all.isEmpty ? null : all.reduce((a, b) => a + b);
  }

  static String _short(int n) => n < 10000
      ? '$n'
      : n < 1000000
          ? '${(n / 1000).toStringAsFixed(n < 100000 ? 1 : 0).replaceAll('.', ',')} rb'
          : '${(n / 1000000).toStringAsFixed(1).replaceAll('.', ',')} jt';

  Widget _viewers(Map<String, Map<String, dynamic>> channels, Size size) {
    final live = channels.values.any((c) => c['live'] == true);
    final viewers = _sum(channels, 'viewers');
    final wide = size.width >= 180;
    final total = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(live ? Lucide.radio : Lucide.eye, size: 22, color: live ? paint.alert : paint.soft),
        const Spacer(),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: faceText(viewers == null ? '–' : _short(viewers), faceStyle(paint.ink, 30, FontWeight.w700)),
        ),
        faceText(live ? 'penonton' : 'tidak live', faceStyle(paint.soft, 12, FontWeight.w500, height: 1.3)),
      ],
    );
    if (!wide) return total;
    return Row(
      children: [
        Expanded(flex: 2, child: total),
        const SizedBox(width: 10),
        Expanded(
          flex: 3,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              for (final MapEntry(:key, value: channel) in channels.entries.take(size.height ~/ 26))
                SizedBox(
                  height: 24,
                  child: Row(
                    children: [
                      _tag(key),
                      const SizedBox(width: 7),
                      Expanded(
                        child: faceText(
                          channel['problem'] as String? ??
                              (channel['live'] == true
                                  ? switch (channel['viewers']) {
                                      final num n => _short(n.toInt()),
                                      _ => 'Live',
                                    }
                                  : 'Tidak live'),
                          faceStyle(
                              channel['problem'] != null
                                  ? paint.warn
                                  : channel['live'] == true
                                      ? paint.ink
                                      : paint.faint,
                              12.5,
                              FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tag(String from) {
    final (name, short, color) = livePlatforms[from] ?? (from, '?', paint.colors.accent);
    return Semantics(
      label: name,
      excludeSemantics: true,
      child: Container(
        width: 24,
        height: 15,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(4)),
        child: faceText(short, faceStyle(Colors.white, 9.5, FontWeight.w700, height: 1)),
      ),
    );
  }

  Widget _chat(Map<String, Map<String, dynamic>> channels, List<Map<String, dynamic>> messages,
      {required bool small}) {
    final live = channels.values.any((c) => c['live'] == true);
    final viewers = _sum(channels, 'viewers');
    final problem = channels.entries.where((c) => c.value['problem'] != null).firstOrNull;
    final several = channels.length > 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!small && paint.props['head'] != false) ...[
          SizedBox(
            height: 18,
            child: Row(
              children: [
                Icon(Lucide.eye, size: 15, color: live ? paint.alert : paint.faint),
                const SizedBox(width: 6),
                faceText(viewers == null ? '–' : _short(viewers), faceStyle(paint.ink, 14, FontWeight.w700)),
                const SizedBox(width: 10),
                Expanded(
                  child: problem == null
                      ? faceText(
                          channels.values.map((c) => c['title']).whereType<String>().firstOrNull ?? '',
                          faceStyle(paint.soft, 12, FontWeight.w500))
                      : faceText('${livePlatforms[problem.key]?.$1}: ${problem.value['problem']}',
                          faceStyle(paint.warn, 12, FontWeight.w600)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
        ],
        Expanded(
          child: messages.isEmpty
              ? Center(child: faceText('Belum ada chat', faceStyle(paint.faint, 12, FontWeight.w500)))
              // Dibalik supaya yang terbaru selalu menempel di bawah.
              : ListView.builder(
                  reverse: true,
                  padding: EdgeInsets.zero,
                  itemCount: messages.length,
                  itemBuilder: (context, i) => _message(messages[messages.length - 1 - i], several),
                ),
        ),
      ],
    );
  }

  Widget _message(Map<String, dynamic> message, bool several) {
    final size = switch (paint.props['size']) { 'small' => 11.5, 'large' => 16.0, _ => 13.0 };
    final kind = message['kind'];
    final name = '${message['name']}';
    final text = '${message['text'] ?? ''}';
    final special = kind != 'chat';
    final badge = switch (message['badge']) {
      'owner' => Lucide.crown,
      'mod' => Lucide.shield,
      'vip' => Lucide.gem,
      'member' => Lucide.star,
      _ => null,
    };
    // Pemberitahuan langganan sudah menyebut namanya sendiri.
    final named = kind == 'chat' || kind == 'money' || !text.toLowerCase().startsWith(name.toLowerCase());
    final body = Text.rich(
      TextSpan(
        children: [
          if (several)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(padding: const EdgeInsets.only(right: 5), child: _tag('${message['from']}')),
            ),
          if (badge != null)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Icon(badge, size: size, color: paint.soft),
              ),
            ),
          if (named)
            TextSpan(
              text: '$name ',
              style: TextStyle(fontWeight: FontWeight.w700, color: _nameColor(message['color'], name)),
            ),
          if (message['amount'] case final String amount)
            TextSpan(text: '$amount ', style: const TextStyle(fontWeight: FontWeight.w700)),
          TextSpan(text: text),
        ],
      ),
      textScaler: TextScaler.noScaling,
      style: faceStyle(paint.ink, size, FontWeight.w400, height: 1.32),
    );
    if (!special) return Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: body);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(color: paint.track, borderRadius: BorderRadius.circular(8)),
      child: body,
    );
  }

  /// Warna pilihan penonton, digeser terangnya supaya tetap terbaca.
  Color _nameColor(Object? raw, String name) {
    final color = parseColor(raw) ?? soundColor(name);
    if (!paint.plain) return paint.ink;
    final hsl = HSLColor.fromColor(color);
    final dark = paint.colors.panel.computeLuminance() < 0.5;
    return hsl
        .withLightness(dark ? hsl.lightness.clamp(0.62, 0.9) : hsl.lightness.clamp(0.1, 0.38))
        .toColor();
  }
}

import 'package:flutter/services.dart';

/// Bagian Android yang tidak disediakan Flutter.
abstract final class Device {
  static const _channel = MethodChannel('rusdi/device');
  static const _discovery = EventChannel('rusdi/discovery');
  static const _battery = EventChannel('rusdi/battery');

  static Future<String> name() async => await _channel.invokeMethod<String>('name') ?? 'HP';
  static Future<String?> load() => _channel.invokeMethod<String>('load');
  static Future<void> save(String? value) => _channel.invokeMethod('save', value);
  static Future<void> keepAwake(bool on) => _channel.invokeMethod('awake', on);

  /// Kecerahan layar selama aplikasi ini terbuka, dalam persen. Kosong mengikuti setelan HP.
  static Future<void> brightness(int? percent) => _channel.invokeMethod('brightness', percent);

  /// `tap`, `once`, `twice`, atau `long`.
  static Future<void> vibrate(String pattern) => _channel.invokeMethod('vibrate', pattern);

  /// Tombol yang bisa dipakai widget di layar utama HP.
  static Future<void> saveButtons(String folders) => _channel.invokeMethod('buttons', folders);

  /// Menawarkan widget suara ke layar utama HP. `false` kalau tidak didukung.
  static Future<bool> pinWidget() async => await _channel.invokeMethod<bool>('pin') ?? false;

  static Stream<({int level, bool charging})> battery() =>
      _battery.receiveBroadcastStream().map((event) {
        final map = event as Map;
        return (level: map['level'] as int, charging: map['charging'] as bool);
      });

  /// Folder untuk salinan yang boleh dihapus Android kapan saja.
  static Future<String?> cache() => _channel.invokeMethod<String>('cache');

  static Stream<FoundHost> discover() => _discovery.receiveBroadcastStream().map((event) {
        final map = event as Map;
        return FoundHost(map['id'], map['name'], map['address'], map['port']);
      });
}

class FoundHost {
  const FoundHost(this.id, this.name, this.address, this.port);

  final String id;
  final String name;
  final String address;
  final int port;
}

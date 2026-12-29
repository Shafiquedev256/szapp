import 'package:flutter/services.dart';

/// The only door to the native layer (service, storage, network).
class Bridge {
  static const _channel = MethodChannel('sz/native');
  static const _prices = EventChannel('sz/prices');

  /// Every tick of one symbol as [bid, time in milliseconds].
  static Stream<dynamic> ticks(String symbol) => _prices.receiveBroadcastStream(symbol);

  static Future<T?> call<T>(String method, [Map<String, Object?>? args]) =>
      _channel.invokeMethod<T>(method, args);

  static Future<Map<String, dynamic>> map(String method) async =>
      (await _channel.invokeMapMethod<String, dynamic>(method)) ?? {};
}

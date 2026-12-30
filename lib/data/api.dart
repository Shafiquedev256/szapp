import 'dart:convert';

import 'bridge.dart';
import 'models.dart';

class Api {
  static Future<Json> _send(String method, String path, [Object? body]) async {
    final raw = await Bridge.call<String>('request', {
      'method': method,
      'path': path,
      'body': body == null ? null : jsonEncode(body),
    });
    return raw == null || raw.isEmpty ? {} : jsonDecode(raw) as Json;
  }

  static Future<List<Json>> alerts({Map<String, String> filters = const {}, int limit = 500}) async {
    final since = DateTime.now().toUtc().subtract(const Duration(days: 30)).toIso8601String();
    final query = Uri(queryParameters: {'since': since, 'limit': '$limit', ...filters}).query;
    return jsonList((await _send('GET', '/api/alerts?$query'))['alerts']);
  }

  static Future<void> markRead(List<String> ids) => _send('PATCH', '/api/alerts', {'ids': ids, 'read': true});

  static Future<void> markAllRead() => _send('PATCH', '/api/alerts', {'all': true});

  static Future<List<Json>> pairs() async => jsonList((await _send('GET', '/api/pairs'))['pairs']);

  static Future<Json> pair(String id) => _send('GET', '/api/pairs/${Uri.encodeComponent(id)}');

  /// The EA's lines and labels for one pair and timeframe.
  static Future<Json> drawings(String id, String tf) =>
      _send('GET', '/api/pairs/${Uri.encodeComponent(id)}/drawings?tf=$tf');

  static Future<List<Json>> zones(Map<String, String> filters) async {
    final query = Uri(queryParameters: filters).query;
    return jsonList((await _send('GET', '/api/zones?$query'))['zones']);
  }

  static Future<void> addZone(Json zone) => _send('POST', '/api/zones', zone);

  static Future<void> updateZone(String id, Json changes) =>
      _send('PATCH', '/api/zones/${Uri.encodeComponent(id)}', changes);

  static Future<void> deleteZone(String id) => _send('DELETE', '/api/zones/${Uri.encodeComponent(id)}');
}

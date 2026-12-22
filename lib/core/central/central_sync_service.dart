import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../db/app_database.dart';
import '../settings/restaurant_info.dart';
import 'central_sync_config.dart';

class CentralSyncResult {
  const CentralSyncResult({
    required this.ok,
    this.message = 'ok',
    this.counts = const <String, int>{},
    this.duplicate = false,
  });

  final bool ok;
  final String message;
  final Map<String, int> counts;
  final bool duplicate;
}

class CentralSyncService {
  CentralSyncService(this._db);

  final AppDatabase _db;

  static const _tables = <String>[
    'settings',
    'users',
    'devices',
    'dining_tables',
    'categories',
    'menu_items',
    'orders',
    'order_items',
    'payments',
    'refunds',
    'shifts',
    'cash_drops',
    'expenses',
    'ingredients',
    'recipe_items',
    'audit_logs',
    'modifier_groups',
    'modifier_options',
    'menu_item_modifier_groups',
    'order_item_modifiers',
  ];

  static const _redacted = <String, Set<String>>{
    'users': {'pin_hash', 'pin_salt'},
    'devices': {'token'},
  };

  Future<CentralSyncResult> sync(
    CentralSyncConfig config, {
    String? token,
  }) async {
    final authToken = token ?? await CentralSyncConfig.readToken();
    if (authToken == null || authToken.isEmpty) {
      return const CentralSyncResult(ok: false, message: 'missing_token');
    }
    final payload = await buildPayload(config);
    final uri = Uri.parse(
      '${CentralSyncConfig.normalizeUrl(config.baseUrl)}/api/sync',
    );
    try {
      final response = await http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'Authorization': 'Bearer $authToken',
            },
            body: jsonEncode(payload),
            encoding: utf8,
          )
          .timeout(const Duration(seconds: 30));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['ok'] == true) {
          final counts = <String, int>{};
          final raw = decoded['counts'];
          if (raw is Map) {
            raw.forEach((key, value) {
              if (value is num) counts[key.toString()] = value.toInt();
            });
          }
          return CentralSyncResult(
            ok: true,
            duplicate: decoded['duplicate'] == true,
            counts: counts,
          );
        }
        return CentralSyncResult(ok: false, message: _error(response.body));
      }
      if (response.statusCode == 401) {
        return const CentralSyncResult(ok: false, message: 'invalid_token');
      }
      return CentralSyncResult(
        ok: false,
        message: _error(response.body, statusCode: response.statusCode),
      );
    } on Exception catch (error) {
      return CentralSyncResult(ok: false, message: error.toString());
    }
  }

  Future<Map<String, dynamic>> buildPayload(
    CentralSyncConfig config,
  ) async {
    final tables = <String, List<Map<String, dynamic>>>{};
    for (final table in _tables) {
      final rows = await _db.customSelect('SELECT * FROM "$table"').get();
      tables[table] = rows.map((row) => _sanitize(row.data, table)).toList();
    }
    final info = await RestaurantInfo.load(_db);
    return {
      'app': 'restaurant_pos',
      'appVersion': '1.0.0+1',
      'schemaVersion': 7,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'branch': {
        'code': config.branchCode,
        'name': config.branchName,
        'restaurantName': info.name,
        'address': info.address,
        'phone': info.phone,
        'taxNumber': info.taxNumber,
        'receiptFooter': info.receiptFooter,
        'currency': info.currency,
      },
      'tables': tables,
    };
  }

  Map<String, dynamic> _sanitize(
    Map<String, dynamic> data,
    String table,
  ) {
    final redacted = _redacted[table] ?? const <String>{};
    return <String, dynamic>{
      for (final entry in data.entries)
        if (!redacted.contains(entry.key)) entry.key: _jsonable(entry.value),
    };
  }

  dynamic _jsonable(dynamic value) {
    if (value is DateTime) return value.toUtc().toIso8601String();
    if (value is Uint8List) return base64Encode(value);
    if (value is bool || value is num || value is String || value == null) {
      return value;
    }
    if (value is List) return value.map(_jsonable).toList();
    if (value is Map) {
      return <String, dynamic>{
        for (final entry in value.entries)
          entry.key.toString(): _jsonable(entry.value),
      };
    }
    return value.toString();
  }

  String _error(String body, {int? statusCode}) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        for (final key in const ['error', 'detail', 'message']) {
          final value = decoded[key];
          if (value is String && value.isNotEmpty) return value;
        }
      }
    } on Exception catch (_) {}
    if (body.length > 300) body = body.substring(0, 300);
    return statusCode == null ? body : 'HTTP $statusCode';
  }
}

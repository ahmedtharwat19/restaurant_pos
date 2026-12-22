import 'dart:async';
import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/central/central_sync_config.dart';
import '../../core/central/central_sync_service.dart';
import '../../core/db/app_database.dart';
import '../../core/widgets/app_brand.dart';

class CentralSyncScreen extends ConsumerStatefulWidget {
  const CentralSyncScreen({super.key});

  @override
  ConsumerState<CentralSyncScreen> createState() => _CentralSyncScreenState();
}

class _CentralSyncScreenState extends ConsumerState<CentralSyncScreen> {
  late final CentralSyncService _service;
  final _url = TextEditingController();
  final _code = TextEditingController();
  final _name = TextEditingController();
  final _token = TextEditingController();

  CentralSyncConfig _config = const CentralSyncConfig();
  bool _loading = true;
  bool _syncing = false;
  bool _autoSync = false;
  bool _tokenVisible = false;
  int _interval = 5;
  String _lastStatus = 'never';
  String _lastMessage = '';
  String? _lastSyncAt;
  Map<String, int> _counts = const <String, int>{};
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _service = CentralSyncService(ref.read(databaseProvider));
    _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final controller in [_url, _code, _name, _token]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final config = await CentralSyncConfig.load();
    final token = await CentralSyncConfig.readToken();
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _config = config;
      _url.text = config.baseUrl;
      _code.text = config.branchCode;
      _name.text = config.branchName;
      _token.text = token ?? '';
      _autoSync = config.autoSync;
      _interval = config.intervalMinutes;
      _lastStatus = prefs.getString('central_last_status') ?? 'never';
      _lastMessage = prefs.getString('central_last_message') ?? '';
      _lastSyncAt = prefs.getString('central_last_sync_at');
      final rawCounts = prefs.getString('central_last_counts');
      if (rawCounts != null) {
        try {
          _counts = Map<String, int>.from(jsonDecode(rawCounts) as Map);
        } catch (_) {
          _counts = const <String, int>{};
        }
      }
      _loading = false;
    });
    _restartTimer();
  }

  void _restartTimer() {
    _timer?.cancel();
    if (_autoSync &&
        _config.baseUrl.isNotEmpty &&
        _config.branchCode.isNotEmpty) {
      _timer = Timer.periodic(
        Duration(minutes: _interval),
        (_) => _syncNow(silent: true),
      );
    }
  }

  Future<bool> _save({bool silent = false}) async {
    final baseUrl = CentralSyncConfig.normalizeUrl(_url.text);
    if (baseUrl.isEmpty ||
        (!baseUrl.startsWith('http://') && !baseUrl.startsWith('https://'))) {
      if (!silent) _show('central.invalid_url');
      return false;
    }
    final code = _code.text.trim();
    if (code.isEmpty) {
      if (!silent) _show('central.branch_code_required');
      return false;
    }
    final name = _name.text.trim();
    final token = _token.text.trim();
    if (token.isEmpty) {
      final existing = await CentralSyncConfig.readToken();
      if (existing == null || existing.isEmpty) {
        if (!silent) _show('central.missing_token');
        return false;
      }
    } else {
      await CentralSyncConfig.writeToken(token);
    }
    final config = _config.copyWith(
      baseUrl: baseUrl,
      branchCode: code,
      branchName: name.isEmpty ? code : name,
      autoSync: _autoSync,
      intervalMinutes: _interval,
    );
    await config.save();
    if (!mounted) return false;
    setState(() => _config = config);
    _restartTimer();
    if (!silent) _show('central.saved');
    return true;
  }

  Future<void> _syncNow({bool silent = false}) async {
    if (_syncing) return;
    final saved = await _save(silent: true);
    if (!saved) {
      if (!silent) _show('central.invalid_config');
      return;
    }
    setState(() => _syncing = true);
    try {
      final result = await _service.sync(
        _config,
        token: _token.text.trim().isEmpty ? null : _token.text.trim(),
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'central_last_status',
        result.ok ? 'ok' : 'error',
      );
      await prefs.setString('central_last_message', result.message);
      await prefs.setString(
        'central_last_sync_at',
        DateTime.now().toUtc().toIso8601String(),
      );
      await prefs.setString('central_last_counts', jsonEncode(result.counts));
      if (!mounted) return;
      setState(() {
        _lastStatus = result.ok ? 'ok' : 'error';
        _lastMessage = result.message;
        _lastSyncAt = DateTime.now().toUtc().toIso8601String();
        _counts = result.counts;
      });
      if (!silent) {
        _show(
          result.ok
              ? (result.duplicate ? 'central.duplicate_ok' : 'central.success')
              : 'central.failure',
          result.ok ? null : _messageFor(result.message),
        );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  String _messageFor(String code) {
    return switch (code) {
      'missing_token' => 'central.missing_token',
      'invalid_token' => 'central.invalid_token',
      _ => code,
    };
  }

  void _show(String key, [String? detail]) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(detail ?? key.tr())),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final connected = _lastStatus == 'ok';
    return Scaffold(
      appBar: AppBar(title: Text('central.title'.tr())),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'central.subtitle'.tr(),
                  style: TextStyle(color: Colors.grey.shade700),
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.cloud_sync_outlined,
                                color: AppBrand.primary),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'central.status_title'.tr(),
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: connected
                                    ? const Color(0xFFE6F4EC)
                                    : (_lastStatus == 'error'
                                        ? const Color(0xFFFDECEA)
                                        : const Color(0xFFEEF1F3)),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                connected
                                    ? 'central.connected'.tr()
                                    : (_lastStatus == 'error'
                                        ? 'central.error'.tr()
                                        : 'central.never'.tr()),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: connected
                                      ? const Color(0xFF1D6A45)
                                      : (_lastStatus == 'error'
                                          ? const Color(0xFF8C1D18)
                                          : Colors.grey.shade700),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          _lastSyncAt == null
                              ? 'central.never_synced'.tr()
                              : '${'central.last_sync'.tr()}: '
                                  '${DateTime.parse(_lastSyncAt!).toLocal()}',
                          style: TextStyle(color: Colors.grey.shade700),
                        ),
                        if (_lastMessage.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            _lastMessage,
                            style: TextStyle(
                              color: _lastStatus == 'error'
                                  ? const Color(0xFF8C1D18)
                                  : Colors.grey.shade700,
                            ),
                          ),
                        ],
                        if (_counts.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Text(
                            'central.last_counts'.tr(),
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              for (final entry in _counts.entries.take(12))
                                Chip(
                                  label: Text(
                                    '${entry.key}: ${entry.value}',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'central.connection_title'.tr(),
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          controller: _url,
                          keyboardType: TextInputType.url,
                          autocorrect: false,
                          decoration: InputDecoration(
                            labelText: 'central.base_url'.tr(),
                            hintText: 'https://center.example.com',
                            prefixIcon: const Icon(Icons.link_outlined),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          controller: _code,
                          autocorrect: false,
                          decoration: InputDecoration(
                            labelText: 'central.branch_code'.tr(),
                            hintText: 'FR-001',
                            prefixIcon: const Icon(Icons.tag_outlined),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          controller: _name,
                          decoration: InputDecoration(
                            labelText: 'central.branch_name'.tr(),
                            prefixIcon: const Icon(Icons.storefront_outlined),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          controller: _token,
                          obscureText: !_tokenVisible,
                          autocorrect: false,
                          decoration: InputDecoration(
                            labelText: 'central.token'.tr(),
                            helperText: 'central.token_hint'.tr(),
                            prefixIcon: const Icon(Icons.key_outlined),
                            border: const OutlineInputBorder(),
                            suffixIcon: IconButton(
                              tooltip: _tokenVisible
                                  ? 'central.hide_token'.tr()
                                  : 'central.show_token'.tr(),
                              icon: Icon(
                                _tokenVisible
                                    ? Icons.visibility_off
                                    : Icons.visibility,
                              ),
                              onPressed: () => setState(
                                  () => _tokenVisible = !_tokenVisible),
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _autoSync,
                          onChanged: (value) =>
                              setState(() => _autoSync = value),
                          title: Text('central.auto_sync'.tr()),
                          subtitle: Text('central.auto_sync_hint'.tr()),
                        ),
                        if (_autoSync)
                          Row(
                            children: [
                              SizedBox(
                                width: 110,
                                child: DropdownButtonFormField<int>(
                                  initialValue: _interval,
                                  decoration: InputDecoration(
                                    labelText: 'central.interval'.tr(),
                                    border: OutlineInputBorder(),
                                  ),
                                  items: const [
                                    DropdownMenuItem(
                                        value: 5, child: Text('5')),
                                    DropdownMenuItem(
                                        value: 10, child: Text('10')),
                                    DropdownMenuItem(
                                        value: 15, child: Text('15')),
                                    DropdownMenuItem(
                                        value: 30, child: Text('30')),
                                    DropdownMenuItem(
                                        value: 60, child: Text('60')),
                                  ],
                                  onChanged: (value) {
                                    if (value == null) return;
                                    setState(() => _interval = value);
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text('central.interval_hint'.tr()),
                            ],
                          ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: () => _save(),
                                icon: const Icon(Icons.save_outlined),
                                label: Text('central.save'.tr()),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _syncing ? null : () => _syncNow(),
                                icon: _syncing
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.send_outlined),
                                label: Text('central.sync_now'.tr()),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'central.privacy_title'.tr(),
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text('central.privacy_body'.tr(),
                            style: TextStyle(color: Colors.grey.shade800)),
                        const SizedBox(height: 10),
                        Text(
                          '• ${'central.privacy_pin'.tr()}',
                          style: TextStyle(color: Colors.grey.shade800),
                        ),
                        Text(
                          '• ${'central.privacy_license'.tr()}',
                          style: TextStyle(color: Colors.grey.shade800),
                        ),
                        Text(
                          '• ${'central.privacy_internal'.tr()}',
                          style: TextStyle(color: Colors.grey.shade800),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'central.privacy_https'.tr(),
                          style: TextStyle(color: Colors.grey.shade700),
                        ),
                        const SizedBox(height: 12),
                        const BrandFooter(),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

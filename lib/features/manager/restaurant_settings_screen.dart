import 'dart:async';
import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/network/protocol.dart';
import '../../core/network/snapshot.dart';
import '../../core/network/ui_command.dart';
import '../../core/session.dart';
import '../../core/widgets/app_brand.dart';
import '../../core/widgets/language_button.dart';
import '../../core/localization/l10n.dart';
import '../../core/widgets/manager_nav_bar.dart';
import '../../core/widgets/session_actions.dart';
import '../../core/utils/toast.dart';

/// Full restaurant settings hub. Pure web-safe: reads live snapshot and saves
/// through host commands (`UPDATE_SETTINGS`, `UPSERT_PRINTER`, `TEST_PRINTER`).
class RestaurantSettingsScreen extends ConsumerStatefulWidget {
  const RestaurantSettingsScreen({super.key});
  @override
  ConsumerState<RestaurantSettingsScreen> createState() => _State();
}

class _State extends ConsumerState<RestaurantSettingsScreen> {
  static const _brand = Color(0xFF1F4E5F);

  final _name = TextEditingController();
  final _address = TextEditingController();
  final _phone = TextEditingController();
  final _taxNumber = TextEditingController();
  final _footer = TextEditingController();
  final _currency = TextEditingController();
  final _taxRatePct = TextEditingController();
  final _servicePct = TextEditingController();

  bool _serviceTaxable = true;
  bool _busy = false;
  bool _loadedOnce = false;

  SnapshotData _snap = SnapshotData();
  ValueNotifier<Map<String, dynamic>?>? _live;
  StreamSubscription<Map<String, dynamic>>? _testSub;
  Timer? _testTimer;
  bool _testPending = false;

  String? _cashierPrinterId;
  String? _kitchenPrinterId;
  String _thermalEncoding = 'CP1256';

  @override
  void initState() {
    super.initState();
    final client = ref.read(wsClientProvider);
    _live = liveSnapshot(client);
    _live?.addListener(_onLive);
    _testSub = testPrintEvents(client)?.listen(_onTestPrintEvent);
    _load();
  }

  void _onTestPrintEvent(Map<String, dynamic> e) {
    if (!mounted || e['testPrint'] != true) return;
    _testTimer?.cancel();
    _testPending = false;
    if (e['ok'] == true) {
      AppToast.success(context, 'settings.test_print_ok'.tr());
    } else {
      AppToast.error(
        context,
        'settings.test_print_failed'.tr(
          namedArgs: {'error': '${e['error'] ?? ''}'},
        ),
      );
    }
  }

  @override
  void dispose() {
    _testSub?.cancel();
    _testTimer?.cancel();
    _live?.removeListener(_onLive);
    for (final c in [
      _name,
      _address,
      _phone,
      _taxNumber,
      _footer,
      _currency,
      _taxRatePct,
      _servicePct,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _onLive() {
    final v = _live?.value;
    if (!mounted || v == null) return;
    final next = SnapshotData.fromJson(v);
    setState(() {
      _snap = next;
      if (!_loadedOnce) _applyToControllers(next);
    });
  }

  Future<void> _load() async {
    final snap = await loadSnapshot(ref);
    if (!mounted) return;
    setState(() {
      _snap = snap;
      if (!_loadedOnce || snap.settings.isNotEmpty) {
        _applyToControllers(snap);
      }
    });
  }

  static String _fmtPct(num bp) {
    final v = bp / 100;
    if (v == v.roundToDouble()) return v.toStringAsFixed(0);
    return v.toStringAsFixed(2).replaceAll(RegExp(r'0$'), '');
  }

  void _applyToControllers(SnapshotData snap) {
    final s = snap.settings;
    String str(String k, [String fallback = '']) =>
        s[k] == null ? fallback : '${s[k]}';
    _name.text = str('restaurantName');
    _address.text = str('restaurantAddress');
    _phone.text = str('restaurantPhone');
    _taxNumber.text = str('taxNumber');
    _footer.text = str('receiptFooter');
    _currency.text = str('currency', 'EGP');
    _taxRatePct.text = _fmtPct((s['defaultTaxRate'] as num?) ?? 1400);
    _servicePct.text = _fmtPct((s['servicePct'] as num?) ?? 0);
    _serviceTaxable =
        s['serviceTaxable'] is bool ? s['serviceTaxable'] as bool : true;
    _cashierPrinterId = s['cashierPrinterId']?.toString();
    _kitchenPrinterId = s['kitchenPrinterId']?.toString();
    final enc = s['thermalArabicCodePage'];
    if (enc == 'CP1256' || enc == 'utf8') _thermalEncoding = enc as String;
    _loadedOnce = true;
  }

  List<Map<String, dynamic>> get _printers => _snap.printers;

  List<Map<String, dynamic>> get _activePrinters => [
        for (final p in _printers)
          if (p['isActive'] != false) p,
      ];

  bool get _canEdit => ref.read(currentUserRoleProvider) == 'manager';

  Future<bool> _run(Future<Map<String, dynamic>> Function() action,
      {bool toastSaved = true}) async {
    if (_busy) return false;
    setState(() => _busy = true);
    try {
      final res = await action();
      if (!mounted) return false;
      if (res['error'] != null) {
        AppToast.error(context, uiErrorText(res['error']));
        return false;
      }
      await _load();
      if (!mounted) return true;
      if (toastSaved) AppToast.success(context, 'settings.saved'.tr());
      return true;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveRestaurant() async {
    if (!_canEdit) return;
    final entries = <Map<String, dynamic>>[
      {'key': 'restaurantName', 'value': _name.text.trim()},
      {'key': 'restaurantAddress', 'value': _address.text.trim()},
      {'key': 'restaurantPhone', 'value': _phone.text.trim()},
      {'key': 'taxNumber', 'value': _taxNumber.text.trim()},
      {'key': 'receiptFooter', 'value': _footer.text.trim()},
      {
        'key': 'currency',
        'value': _currency.text.trim().isEmpty ? 'EGP' : _currency.text.trim(),
      },
    ];
    await _run(() => sendUiCommand(ref, Cmd.updateSettings, {
          'entries': [
            for (final e in entries)
              {'key': e['key'], 'valueJson': jsonEncode(e['value'])},
          ],
        }));
  }

  Future<void> _saveTaxService() async {
    if (!_canEdit) return;
    final taxPct = double.tryParse(_taxRatePct.text.trim());
    final svcPct = double.tryParse(_servicePct.text.trim());
    if (taxPct == null || taxPct < 0 || taxPct > 100) {
      AppToast.error(context, 'menu_mgmt.error_tax'.tr());
      return;
    }
    if (svcPct == null || svcPct < 0 || svcPct > 100) {
      AppToast.error(context, 'menu_mgmt.error_tax'.tr());
      return;
    }
    final entries = [
      {'key': 'defaultTaxRate', 'valueJson': '${(taxPct * 100).round()}'},
      {'key': 'servicePct', 'valueJson': '${(svcPct * 100).round()}'},
      {'key': 'serviceTaxable', 'valueJson': jsonEncode(_serviceTaxable)},
    ];
    await _run(
        () => sendUiCommand(ref, Cmd.updateSettings, {'entries': entries}));
  }

  Future<void> _saveDefaultPrinters() async {
    if (!_canEdit) return;
    final entries = <Map<String, String>>[];
    if (_cashierPrinterId != null) {
      entries.add({
        'key': 'cashierPrinterId',
        'valueJson': jsonEncode(_cashierPrinterId),
      });
    }
    if (_kitchenPrinterId != null) {
      entries.add({
        'key': 'kitchenPrinterId',
        'valueJson': jsonEncode(_kitchenPrinterId),
      });
    }
    entries.add({
      'key': 'thermalArabicCodePage',
      'valueJson': jsonEncode(_thermalEncoding),
    });
    await _run(() => sendUiCommand(ref, Cmd.updateSettings, {
          'entries': entries,
        }));
  }

  Future<void> _togglePrinterActive(Map<String, dynamic> p) async {
    if (!_canEdit) return;
    await _run(
      () => sendUiCommand(ref, Cmd.upsertPrinter, {
        'id': p['id'],
        'name': p['name'],
        'type': p['type'],
        'address': p['address'],
        'isActive': !(p['isActive'] == true),
      }),
      toastSaved: false,
    );
  }

  Future<void> _testPrinter(Map<String, dynamic> p) async {
    final res = await sendUiCommand(ref, Cmd.testPrinter, {'id': p['id']});
    if (!mounted) return;
    if (res['error'] != null) {
      AppToast.error(context, uiErrorText(res['error']));
      return;
    }
    _testPending = true;
    AppToast.show(context, message: 'settings.test_print_sent'.tr());
    _testTimer?.cancel();
    _testTimer = Timer(const Duration(seconds: 8), () {
      if (!mounted || !_testPending) return;
      _testPending = false;
      AppToast.warning(context, 'settings.test_print_timeout'.tr());
    });
  }

  Future<void> _openPrinterDialog([Map<String, dynamic>? existing]) async {
    if (!_canEdit) return;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _PrinterFormDialog(
        existing: existing,
        brand: _brand,
      ),
    );
    if (result == null) return;
    await _run(
      () => sendUiCommand(ref, Cmd.upsertPrinter, {
        if (existing?['id'] != null) 'id': existing!['id'],
        'name': result['name'],
        'type': result['type'],
        'address': result['address'],
        'isActive': result['isActive'],
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canEdit = ref.watch(currentUserRoleProvider) == 'manager';
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Row(children: [
            const AppLogo(size: 32),
            const SizedBox(width: 10),
            Expanded(
              child:
                  Text('settings.title'.tr(), overflow: TextOverflow.ellipsis),
            ),
          ]),
          actions: [
            IconButton(
              tooltip: 'common.refresh'.tr(),
              icon: const Icon(Icons.refresh),
              onPressed: _busy ? null : _load,
            ),
            const LanguageMenuButton(),
            const SessionActions(),
          ],
          bottom: TabBar(
            tabs: [
              Tab(text: 'settings.tab_restaurant'.tr()),
              Tab(text: 'settings.printers_section'.tr()),
              Tab(text: 'language.title'.tr()),
            ],
          ),
        ),
        body: Column(
          children: [
            ManagerNavBar(current: 'settings'),
            if (!canEdit)
              Container(
                width: double.infinity,
                color: const Color(0xFFFFF4E5),
                padding: const EdgeInsets.all(12),
                child: Text('settings.manager_only_note'.tr()),
              ),
            Expanded(
              child: TabBarView(
                children: [
                  _buildRestaurantTab(canEdit),
                  _buildPrintersTab(canEdit),
                  _buildLanguageTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _page(List<Widget> children) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [...children, const BrandFooter()],
          ),
        ),
      );

  InputDecoration _dec(String label, IconData icon, [String? hint]) =>
      InputDecoration(
        labelText: label,
        hintText: hint,
        prefixIcon: Icon(icon),
        border: const OutlineInputBorder(),
      );

  Widget _buildRestaurantTab(bool canEdit) => _page([
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('settings.restaurant_section'.tr(),
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('settings.restaurant_section_hint'.tr(),
                    style: TextStyle(color: Colors.grey.shade700)),
                const SizedBox(height: 16),
                TextField(
                    controller: _name,
                    decoration: _dec('settings.restaurant_name'.tr(),
                        Icons.storefront_outlined)),
                const SizedBox(height: 12),
                TextField(
                    controller: _address,
                    decoration: _dec(
                        'settings.address'.tr(), Icons.location_on_outlined)),
                const SizedBox(height: 12),
                TextField(
                    controller: _phone,
                    decoration:
                        _dec('settings.phone'.tr(), Icons.phone_outlined)),
                const SizedBox(height: 12),
                TextField(
                    controller: _taxNumber,
                    decoration: _dec('settings.tax_number'.tr(),
                        Icons.receipt_long_outlined)),
                const SizedBox(height: 12),
                TextField(
                    controller: _footer,
                    decoration: _dec(
                        'settings.receipt_footer'.tr(), Icons.notes_outlined)),
                const SizedBox(height: 12),
                TextField(
                    controller: _currency,
                    decoration: _dec('settings.currency_label'.tr(),
                        Icons.payments_outlined, 'EGP')),
                const SizedBox(height: 16),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FilledButton.icon(
                    onPressed: _busy || !canEdit ? null : _saveRestaurant,
                    icon: const Icon(Icons.save_outlined),
                    label: Text('common.save'.tr()),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('settings.tax_service_section'.tr(),
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('settings.tax_service_hint'.tr(),
                    style: TextStyle(color: Colors.grey.shade700)),
                const SizedBox(height: 16),
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _taxRatePct,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: _dec(
                          'settings.default_tax_rate_pct'.tr(), Icons.percent),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _servicePct,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration:
                          _dec('settings.service_pct'.tr(), Icons.room_service),
                    ),
                  ),
                ]),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('settings.service_taxable'.tr()),
                  value: _serviceTaxable,
                  onChanged: canEdit
                      ? (v) => setState(() => _serviceTaxable = v)
                      : null,
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FilledButton.icon(
                    onPressed: _busy || !canEdit ? null : _saveTaxService,
                    icon: const Icon(Icons.save_outlined),
                    label: Text('common.save'.tr()),
                  ),
                ),
              ],
            ),
          ),
        ),
      ]);

  String? _validPrinterValue(String? id) {
    if (id == null) return null;
    return _printers.any((p) => p['id']?.toString() == id) ? id : null;
  }

  Widget _buildPrintersTab(bool canEdit) => _page([
        Card(
          color: const Color(0xFFF2F7F8),
          elevation: 0,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              const Icon(Icons.info_outline, color: _brand),
              const SizedBox(width: 10),
              Expanded(child: Text('settings.printers_hint'.tr())),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('settings.default_printers_title'.tr(),
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w700)),
                const SizedBox(height: 14),
                DropdownButtonFormField<String>(
                  key: ValueKey('cp_${_validPrinterValue(_cashierPrinterId)}'),
                  initialValue: _validPrinterValue(_cashierPrinterId),
                  isExpanded: true,
                  decoration: _dec(
                      'settings.cashier_printer'.tr(), Icons.receipt_outlined),
                  items: [
                    for (final p in _activePrinters)
                      DropdownMenuItem<String>(
                        value: p['id']?.toString(),
                        child: Text('${p['name']}',
                            overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: canEdit
                      ? (v) => setState(() => _cashierPrinterId = v)
                      : null,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: ValueKey('kp_${_validPrinterValue(_kitchenPrinterId)}'),
                  initialValue: _validPrinterValue(_kitchenPrinterId),
                  isExpanded: true,
                  decoration: _dec('settings.kitchen_printer'.tr(),
                      Icons.soup_kitchen_outlined),
                  items: [
                    for (final p in _activePrinters)
                      DropdownMenuItem<String>(
                        value: p['id']?.toString(),
                        child: Text('${p['name']}',
                            overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: canEdit
                      ? (v) => setState(() => _kitchenPrinterId = v)
                      : null,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: ValueKey('enc_$_thermalEncoding'),
                  initialValue: _thermalEncoding,
                  isExpanded: true,
                  decoration: _dec('settings.thermal_encoding'.tr(),
                      Icons.text_fields_outlined),
                  items: [
                    DropdownMenuItem(
                        value: 'CP1256',
                        child: Text('settings.thermal_cp1256'.tr())),
                    DropdownMenuItem(
                        value: 'utf8',
                        child: Text('settings.thermal_utf8'.tr())),
                  ],
                  onChanged: canEdit
                      ? (v) =>
                          setState(() => _thermalEncoding = v ?? 'CP1256')
                      : null,
                ),
                const SizedBox(height: 14),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FilledButton.tonalIcon(
                    onPressed: _busy || !canEdit ? null : _saveDefaultPrinters,
                    icon: const Icon(Icons.save_outlined),
                    label: Text('common.save'.tr()),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: Text('settings.printers_section'.tr(),
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          ),
          FilledButton.icon(
            onPressed: canEdit ? () => _openPrinterDialog() : null,
            icon: const Icon(Icons.add),
            label: Text('settings.add_printer'.tr()),
          ),
        ]),
        const SizedBox(height: 10),
        if (_printers.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Center(child: Text('settings.no_printers'.tr())),
            ),
          )
        else
          for (final p in _printers) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                child: Column(
                  children: [
                    Row(children: [
                      CircleAvatar(
                        backgroundColor: const Color(0xFFE6F1F4),
                        child: Icon(
                            p['type'] == 'network'
                                ? Icons.print
                                : Icons.usb_outlined,
                            color: _brand),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${p['name']}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800, fontSize: 16)),
                            const SizedBox(height: 2),
                            Text(
                              '${p['type']}  •  ${(p['address'] ?? '').toString().isEmpty ? '-' : p['address']}',
                              style: TextStyle(
                                  color: Colors.grey.shade700, fontSize: 12.5),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: p['isActive'] == true,
                        onChanged:
                            canEdit ? (_) => _togglePrinterActive(p) : null,
                      ),
                    ]),
                    Row(children: [
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          alignment: WrapAlignment.end,
                          children: [
                            TextButton.icon(
                              onPressed: _busy ? null : () => _testPrinter(p),
                              icon: const Icon(Icons.print_outlined, size: 18),
                              label: Text('settings.test_print'.tr()),
                            ),
                            TextButton.icon(
                              onPressed:
                                  canEdit ? () => _openPrinterDialog(p) : null,
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              label: Text('common.edit'.tr()),
                            ),
                          ],
                        ),
                      ),
                    ]),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
      ]);

  Widget _buildLanguageTab() {
    final current = context.locale.languageCode;
    return _page([
      Text('language.title'.tr(),
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      Text('settings.language_hint'.tr(),
          style: TextStyle(color: Colors.grey.shade700)),
      const SizedBox(height: 16),
      for (final entry in [
        (code: 'ar', label: 'language.arabic'.tr()),
        (code: 'en', label: 'language.english'.tr()),
      ]) ...[
        Card(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(
              color: current == entry.code ? _brand : const Color(0xFFE3E8EE),
              width: current == entry.code ? 2 : 1,
            ),
          ),
          child: ListTile(
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            leading: Icon(Icons.language, color: _brand),
            title: Text(entry.label,
                style:
                    const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
            trailing: current == entry.code
                ? const Icon(Icons.check_circle, color: Color(0xFF2E7D5B))
                : null,
            onTap: () => L10n.applyUserLocale(context, Locale(entry.code)),
          ),
        ),
        const SizedBox(height: 10),
      ],
    ]);
  }
}

class _PrinterFormDialog extends StatefulWidget {
  const _PrinterFormDialog({required this.existing, required this.brand});

  final Map<String, dynamic>? existing;
  final Color brand;

  @override
  State<_PrinterFormDialog> createState() => _PrinterFormDialogState();
}

class _PrinterFormDialogState extends State<_PrinterFormDialog> {
  late final TextEditingController _name;
  late final TextEditingController _address;
  late String _type;
  late bool _isActive;
  String? _error;

  @override
  void initState() {
    super.initState();
    _name =
        TextEditingController(text: widget.existing?['name']?.toString() ?? '');
    _address = TextEditingController(
        text: widget.existing?['address']?.toString() ?? '');
    _type = widget.existing?['type']?.toString() ?? 'network';
    _isActive = widget.existing?['isActive'] != false;
  }

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    super.dispose();
  }

  String? _normalizeAddress() {
    final raw = _address.text.trim();
    if (_type != 'network') return raw.isEmpty ? null : raw;
    if (raw.isEmpty) return null;
    final parts = raw.split(':');
    final host = parts.first.trim();
    if (host.isEmpty || host.contains(' ') || parts.length > 2) return null;
    final portStr = parts.length > 1 ? parts[1].trim() : '9100';
    final port = int.tryParse(portStr);
    if (port == null || port < 1 || port > 65535) return null;
    return '$host:$port';
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'settings.error_printer_name'.tr());
      return;
    }
    final addr = _normalizeAddress();
    if (_type == 'network' && addr == null) {
      setState(() => _error = 'settings.error_printer_address'.tr());
      return;
    }
    Navigator.pop(context, {
      'name': name,
      'type': _type,
      'address': addr,
      'isActive': _isActive,
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null
          ? 'settings.add_printer'.tr()
          : 'settings.edit_printer'.tr()),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _name,
                decoration: InputDecoration(
                  labelText: 'settings.printer_name'.tr(),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _type,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: 'settings.printer_type'.tr(),
                  border: const OutlineInputBorder(),
                ),
                items: [
                  DropdownMenuItem(
                      value: 'network',
                      child: Text('settings.type_network'.tr())),
                  DropdownMenuItem(
                      value: 'usb', child: Text('settings.type_usb'.tr())),
                  DropdownMenuItem(
                      value: 'bluetooth',
                      child: Text('settings.type_bluetooth'.tr())),
                ],
                onChanged: (v) => setState(() => _type = v ?? 'network'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _address,
                decoration: InputDecoration(
                  labelText: 'settings.printer_address'.tr(),
                  hintText: '192.168.1.50:9100',
                  helperText: 'settings.printer_address_hint'.tr(),
                  helperMaxLines: 2,
                  border: const OutlineInputBorder(),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('settings.printer_active'.tr()),
                value: _isActive,
                onChanged: (v) => setState(() => _isActive = v),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child:
                      Text(_error!, style: const TextStyle(color: Colors.red)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('common.cancel'.tr()),
        ),
        FilledButton.icon(
          onPressed: _submit,
          icon: const Icon(Icons.check),
          label: Text('common.save'.tr()),
        ),
      ],
    );
  }
}

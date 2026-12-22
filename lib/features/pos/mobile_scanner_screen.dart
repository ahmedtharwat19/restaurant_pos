import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../bootstrap.dart';
import '../../core/network/protocol.dart';
import '../../core/utils/money.dart';

/// شاشة مسح الباركود: تُستخدم للبحث عن صنف أو إضافته لطلب مفتوح عبر الماسح الضوئي.
class MobileScannerScreen extends ConsumerStatefulWidget {
  const MobileScannerScreen({super.key});

  @override
  ConsumerState<MobileScannerScreen> createState() =>
      _MobileScannerScreenState();
}

class _MobileScannerScreenState extends ConsumerState<MobileScannerScreen> {
  bool _busy = false;
  String? _lastBarcode;
  Map<String, dynamic>? _lookupResult;
  String? _error;
  String? _activeOrderId;

  void _onBarcode(BarcodeCapture capture) async {
    if (_busy) return;
    final barcode = capture.barcodes.first.rawValue;
    if (barcode == null || barcode == _lastBarcode) return;
    _lastBarcode = barcode;
    setState(() {
      _busy = true;
      _error = null;
      _lookupResult = null;
    });
    try {
      final ws = ref.read(wsClientProvider);
      final userId = ref.read(currentUserIdProvider);
      if (ws == null || userId == null) {
        setState(() {
          _error = 'mobile_scanner.server_error'.tr();
          _busy = false;
        });
        return;
      }
      final reqId = const Uuid().v4();
      final res = await ws.sendCommand(
        jsonEncode({
          'kind': 'command',
          'requestId': reqId,
          'userId': userId,
          'type': Cmd.lookupBarcode,
          'payload': {'barcode': barcode},
        }),
        reqId,
      );
      if (!mounted) return;
      if (res is Map && res['error'] != null) {
        setState(() {
          _error = '${res['error']}';
          _busy = false;
        });
        return;
      }
      setState(() {
        _lookupResult = Map<String, dynamic>.from(res as Map);
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _busy = false;
      });
    }
  }

  Future<void> _addToOrder(String orderId) async {
    if (_lookupResult == null) return;
    final ws = ref.read(wsClientProvider);
    final userId = ref.read(currentUserIdProvider);
    if (ws == null || userId == null) return;
    setState(() => _busy = true);
    try {
      final reqId = const Uuid().v4();
      final res = await ws.sendCommand(
        jsonEncode({
          'kind': 'command',
          'requestId': reqId,
          'userId': userId,
          'type': Cmd.scanAddItem,
          'payload': {
            'orderId': orderId,
            'barcode': _lookupResult!['barcode'],
            'qty': 1,
          },
        }),
        reqId,
      );
      if (!mounted) return;
      if (res is Map && res['error'] != null) {
        setState(() => _error = '${res['error']}');
      } else {
        _showSnack('mobile_scanner.item_added'.tr());
        Navigator.pop(context);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('mobile_scanner.title'.tr()),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            flex: 7,
            child: MobileScanner(
              onDetect: _onBarcode,
            ),
          ),
          Expanded(
            flex: 3,
            child: _busy
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Container(
                        color: const Color(0xFFFFECEC),
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            const Icon(Icons.error_outline,
                                color: Color(0xFFB3261E)),
                            const SizedBox(width: 8),
                            Expanded(child: Text(_error!)),
                          ],
                        ),
                      )
                    : _lookupResult == null
                        ? Center(child: Text('mobile_scanner.scan_hint'.tr()))
                        : Column(
                            children: [
                              Container(
                                width: double.infinity,
                                color: const Color(0xFFEAF6EE),
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${_lookupResult!['name']}',
                                      style: const TextStyle(
                                          fontSize: 18,
                                          fontWeight: FontWeight.w700),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'mobile_scanner.price'.tr(args: [
                                        Money.format(
                                            _lookupResult!['price'] as int)
                                      ]),
                                      style: const TextStyle(fontSize: 14),
                                    ),
                                    if (_lookupResult!['barcode'] != null)
                                      Text(
                                        'mobile_scanner.barcode'.tr(
                                            args: [_lookupResult!['barcode']]),
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      icon: const Icon(Icons.search),
                                      label: Text(
                                          'mobile_scanner.scan_another'.tr()),
                                      onPressed: () {
                                        setState(() {
                                          _lastBarcode = null;
                                          _lookupResult = null;
                                          _error = null;
                                        });
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  if (_activeOrderId != null)
                                    Expanded(
                                      child: FilledButton.icon(
                                        icon:
                                            const Icon(Icons.add_shopping_cart),
                                        label: Text(
                                            'mobile_scanner.add_to_order'.tr()),
                                        onPressed: () =>
                                            _addToOrder(_activeOrderId!),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
          ),
        ],
      ),
    );
  }
}

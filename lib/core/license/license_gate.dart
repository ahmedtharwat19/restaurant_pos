// lib/core/license/license_gate.dart
import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart' as ez;
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'license_service.dart';

/// غلّف أي شاشة بيه (عادةً الشاشة الرئيسية أو شاشة الإعداد) - هيتأكد إن
/// الترخيص شغال والجهاز مُفعّل قبل ما يسمح بالدخول للتطبيق.
///
///   home: const LicenseGate(child: MyHomePage()),
class LicenseGate extends StatefulWidget {
  final Widget child;
  const LicenseGate({super.key, required this.child});

  @override
  State<LicenseGate> createState() => _LicenseGateState();
}

class _LicenseGateState extends State<LicenseGate> {
  /// فحص دوري عشان التطبيق ينقفل فور انتهاء الترخيص حتى لو كان فاتح من قبل.
  static const _checkInterval = Duration(minutes: 1);

  bool _loading = true;
  bool _isValid = false;
  bool _checking = false;
  String? _expiredMessageKey;
  Timer? _checkTimer;

  @override
  void initState() {
    super.initState();
    _check();
    _checkTimer = Timer.periodic(_checkInterval, (_) => _check());
  }

  @override
  void dispose() {
    _checkTimer?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    if (_checking) return;
    _checking = true;
    final firstLoad = _loading;
    final wasValid = _isValid;
    try {
      final result = await LicenseService.instance.validate();
      if (!mounted) return;
      // ما نعملش rebuild لكل دقيقة لو مفيش تغيير في الحالة.
      if (!firstLoad && result.isValid && wasValid) return;
      setState(() {
        _loading = false;
        _isValid = result.isValid;
        if (result.isValid) {
          _expiredMessageKey = null;
        } else if (wasValid) {
          _expiredMessageKey = result.messageKey;
        }
      });
    } finally {
      _checking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isRtl = context.locale.languageCode == 'ar';
    if (_loading) {
      return Directionality(
        textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
        child: const Scaffold(
          body: Center(child: CircularProgressIndicator()),
        ),
      );
    }
    if (_isValid) return widget.child;
    return Directionality(
      textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: _ActivationScreen(
        onActivated: _check,
        initialErrorKey: _expiredMessageKey,
      ),
    );
  }
}

class _ActivationScreen extends StatefulWidget {
  final VoidCallback onActivated;
  final String? initialErrorKey;
  const _ActivationScreen({
    required this.onActivated,
    this.initialErrorKey,
  });

  @override
  State<_ActivationScreen> createState() => _ActivationScreenState();
}

class _ActivationScreenState extends State<_ActivationScreen> {
  final _codeCtrl = TextEditingController();
  String? _fingerprint;
  bool _loading = false;
  String? _errorKey;
  String? _pickedFileName;
  bool _showAdvancedPaste = false;
  bool _demoAvailable = false;

  @override
  void initState() {
    super.initState();
    _errorKey = widget.initialErrorKey;
    LicenseService.instance.currentDeviceFingerprint().then((fp) {
      if (mounted) setState(() => _fingerprint = fp);
    });
    LicenseService.instance.isDemoAvailable().then((available) {
      if (mounted) setState(() => _demoAvailable = available);
    });
  }

  void _changeLocale(Locale locale) {
    context.setLocale(locale);
  }

  Future<void> _startLocalDemo() async {
    setState(() {
      _loading = true;
      _errorKey = null;
    });

    final result = await LicenseService.instance.activateLocalDemo();

    setState(() => _loading = false);

    if (result == 'ok') {
      widget.onActivated();
    } else {
      setState(() {
        _errorKey = result;
        _demoAvailable = false;
      });
    }
  }

  Future<void> _pickAndActivate() async {
    final List<PlatformFile> result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['lic'],
    );
    if (result.isEmpty) return;

    final PlatformFile first = result.first;
    final Uint8List bytes;
    try {
      bytes = await first.readAsBytes();
    } catch (_) {
      setState(() => _errorKey = 'license_error_invalid_code');
      return;
    }

    if (!mounted) return;
    setState(() {
      _pickedFileName = first.name;
      _loading = true;
      _errorKey = null;
    });

    final activationResult =
        await LicenseService.instance.activateFromBytes(bytes);

    if (!mounted) return;
    setState(() => _loading = false);

    if (activationResult == 'ok') {
      widget.onActivated();
    } else {
      setState(() => _errorKey = activationResult);
    }
  }

  Future<void> _submitPastedCode() async {
    setState(() {
      _loading = true;
      _errorKey = null;
    });

    final result = await LicenseService.instance.activate(
      _codeCtrl.text.trim(),
    );

    setState(() => _loading = false);

    if (result == 'ok') {
      widget.onActivated();
    } else {
      setState(() => _errorKey = result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isRtl = context.locale.languageCode == 'ar';
    return Directionality(
        textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
        child: Scaffold(
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Icon(Icons.vpn_key_outlined, size: 48),
                      const SizedBox(height: 16),
                      Text(
                        'license_activation_title'.tr(),
                        style: Theme.of(context).textTheme.titleLarge,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 20),

                      // بصمة الجهاز لازم تتبعت للمُصدر الأول قبل ما يولّدلك الملف
                      if (_fingerprint != null) ...[
                        Text(
                          'device_fingerprint_label'.tr(),
                          style: Theme.of(context).textTheme.labelMedium,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: SelectableText(
                                _fingerprint!,
                                style: const TextStyle(
                                    fontFamily: 'monospace', fontSize: 14),
                                textAlign: TextAlign.center,
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.copy, size: 20),
                              onPressed: () {
                                Clipboard.setData(
                                    ClipboardData(text: _fingerprint!));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                      content:
                                          Text('copied_to_clipboard'.tr())),
                                );
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),
                      ],

                      // ---- اختيار اللغة ----
                      Wrap(
                        alignment: WrapAlignment.center,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          Text('language_label'.tr()),
                          OutlinedButton.icon(
                            onPressed: () => _changeLocale(const Locale('ar')),
                            icon: const Text('AR'),
                            label: Text('language.arabic'.tr()),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _changeLocale(const Locale('en')),
                            icon: const Text('EN'),
                            label: Text('language.english'.tr()),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),

                      // ---- ديمو محلي مجاني (شهر واحد) - مباشرة من غير ملف ----
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: _loading || !_demoAvailable
                              ? null
                              : _startLocalDemo,
                          icon: const Icon(Icons.rocket_launch_outlined),
                          label: Text('license_start_demo_button'.tr()),
                        ),
                      ),
                      if (!_demoAvailable) ...[
                        const SizedBox(height: 6),
                        Text(
                          'license_error_demo_already_used'.tr(),
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Expanded(child: Divider()),
                          Padding(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 8),
                            child: Text(
                              'license_or_divider'.tr(),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                          const Expanded(child: Divider()),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // ---- الطريقة الأساسية للتفعيل الرسمي: استيراد ملف .lic ----
                      OutlinedButton.icon(
                        onPressed: _loading ? null : _pickAndActivate,
                        icon: const Icon(Icons.upload_file),
                        label: Text('license_pick_file_button'.tr()),
                      ),
                      if (_pickedFileName != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _pickedFileName!,
                          style: Theme.of(context).textTheme.bodySmall,
                          textAlign: TextAlign.center,
                        ),
                      ],

                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: () => setState(
                            () => _showAdvancedPaste = !_showAdvancedPaste),
                        child: Text('license_advanced_paste_toggle'.tr()),
                      ),

                      if (_showAdvancedPaste) ...[
                        const SizedBox(height: 8),
                        TextField(
                          controller: _codeCtrl,
                          minLines: 2,
                          maxLines: 4,
                          decoration: InputDecoration(
                            labelText: 'license_code_label'.tr(),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.tonal(
                            onPressed: _loading ? null : _submitPastedCode,
                            child: Text('license_activate_button'.tr()),
                          ),
                        ),
                      ],

                      if (_errorKey != null) ...[
                        const SizedBox(height: 16),
                        Text(
                          _errorKey!.tr(),
                          style: const TextStyle(color: Colors.red),
                          textAlign: TextAlign.center,
                        ),
                      ],

                      if (_loading) ...[
                        const SizedBox(height: 20),
                        const Center(
                          child: SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      ],

                      const SizedBox(height: 24),
                      TextButton.icon(
                        onPressed: _loading
                            ? null
                            : () async {
                                if (Platform.isWindows) {
                                  await LicenseService.instance.close();
                                  exit(0);
                                }
                                SystemNavigator.pop();
                              },
                        icon: const Icon(Icons.exit_to_app, size: 18),
                        label: Text('exit_app'.tr()),
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.red,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ));
  }
}

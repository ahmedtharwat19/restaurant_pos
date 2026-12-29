import 'dart:async';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/network/ws_client.dart';
import '../../core/widgets/app_brand.dart';
import '../auth/pin_screen.dart';

class PairingScreen extends StatefulWidget {
  const PairingScreen({super.key, required this.client, this.targetRole});
  final WsClient client;
  final String? targetRole;
  @override
  State<PairingScreen> createState() => _State();
}

class _State extends State<PairingScreen> {
  StreamSubscription<Map<String, dynamic>>? _sub;
  Timer? _tick;
  Duration _left = Duration.zero;
  @override
  void initState() {
    super.initState();
    if (widget.client.authenticated.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          Navigator.pushReplacement(
              context,
              MaterialPageRoute(
                  builder: (_) =>
                      PinScreen(targetRole: widget.targetRole)));
        }
      });
      return;
    }
    _sub = widget.client.events.listen((m) {
      if (m['kind'] == 'welcome' && mounted) {
        Navigator.pushReplacement(
            context,
            MaterialPageRoute(
                builder: (_) => PinScreen(targetRole: widget.targetRole)));
      }
    });
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      final exp = widget.client.pairingExpiry.value;
      if (mounted) {
        setState(() => _left =
            exp == null ? Duration.zero : exp.difference(DateTime.now()));
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          const AppLogo(size: 32),
          const SizedBox(width: 10),
          Text('pairing.title'.tr()),
        ]),
      ),
      body: Center(
        child: ValueListenableBuilder<bool>(
          valueListenable: widget.client.tokenRejected,
          builder: (_, rejected, __) {
            if (rejected) {
              return Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text('web.token_rejected'.tr(), textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: widget.client.repairPairing,
                    child: Text('web.repair_pairing'.tr()),
                  ),
                ]),
              );
            }
            return ValueListenableBuilder<String?>(
              valueListenable: widget.client.pairingCode,
              builder: (_, code, __) =>
                  Column(mainAxisSize: MainAxisSize.min, children: [
                Text('pairing.hint'.tr()),
                const SizedBox(height: 16),
                Text(code ?? 'pairing.connecting'.tr(),
                    style: const TextStyle(
                        fontSize: 48,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 6)),
                const SizedBox(height: 8),
                Text(code == null
                    ? ''
                    : _left.isNegative
                        ? 'pairing.expired'.tr()
                        : '${'pairing.expires_in'.tr()} ${_left.inMinutes}:'
                            '${(_left.inSeconds % 60).toString().padLeft(2, '0')}'),
              ]),
            );
          },
        ),
      ),
    );
  }
}

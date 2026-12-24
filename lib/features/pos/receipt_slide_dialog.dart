import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';

/// Torn/zigzag lower edge for a thermal receipt paper strip.
class ZigzagBottomClipper extends CustomClipper<Path> {
  const ZigzagBottomClipper({this.toothWidth = 14, this.toothDepth = 7});

  final double toothWidth;
  final double toothDepth;

  @override
  Path getClip(Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width, size.height - toothDepth);

    final steps = math.max(2, (size.width / toothWidth).round());
    final step = size.width / steps;
    for (var i = 0; i < steps; i++) {
      final x = size.width - (i + 0.5) * step;
      path.lineTo(x, size.height);
      path.lineTo(size.width - (i + 1) * step, size.height - toothDepth);
    }
    return path..close();
  }

  @override
  bool shouldReclip(covariant ZigzagBottomClipper oldClipper) =>
      oldClipper.toothWidth != toothWidth ||
      oldClipper.toothDepth != toothDepth;
}

/// Payment-success dialog where the receipt slides out of a printer slot
/// with a torn thermal-paper edge (inspired by Flutter motion demos).
class ReceiptSlideDialog extends StatefulWidget {
  const ReceiptSlideDialog({
    super.key,
    required this.total,
    required this.paid,
    required this.change,
    this.orderId,
  });

  final String total;
  final String paid;
  final String change;
  final String? orderId;

  static Future<void> show(
    BuildContext context, {
    required String total,
    required String paid,
    required String change,
    String? orderId,
  }) {
    return showDialog<void>(
      context: context,
      barrierColor: const Color(0xB30F2638),
      builder: (_) => ReceiptSlideDialog(
        total: total,
        paid: paid,
        change: change,
        orderId: orderId,
      ),
    );
  }

  @override
  State<ReceiptSlideDialog> createState() => _ReceiptSlideDialogState();
}

class _ReceiptSlideDialogState extends State<ReceiptSlideDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<Offset> _slide;
  late final Animation<double> _fade;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1150),
    );
    final curve = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
    _slide = Tween<Offset>(
      begin: const Offset(0, -1.1),
      end: Offset.zero,
    ).animate(curve);
    _fade = Tween<double>(begin: 0.4, end: 1).animate(curve);
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = 'pos.payment_content'.tr(namedArgs: {
      'total': widget.total,
      'paid': widget.paid,
      'change': widget.change,
    });

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.check_circle,
                    color: Color(0xFF7BE0B0), size: 22),
                const SizedBox(width: 8),
                Text(
                  'pos.payment_success'.tr(),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            // Printer body + slot that the paper emerges from.
            Container(
              decoration: BoxDecoration(
                color: const Color(0xFF163247),
                borderRadius: BorderRadius.circular(14),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.25),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  // Receipt paper, clipped so it appears to come out of the slot.
                  ClipRect(
                    child: SlideTransition(
                      position: _slide,
                      child: FadeTransition(
                        opacity: _fade,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 40, 16, 0),
                          child: ClipPath(
                            clipper: const ZigzagBottomClipper(),
                            child: Container(
                              width: double.infinity,
                              color: const Color(0xFFFFFDF7),
                              padding:
                                  const EdgeInsets.fromLTRB(18, 20, 18, 28),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text(
                                    'PureSip',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: Color(0xFF163247),
                                      fontSize: 20,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 1.5,
                                    ),
                                  ),
                                  if (widget.orderId != null) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      widget.orderId!,
                                      style: const TextStyle(
                                        color: Color(0xFF5C6B75),
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                  const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 12),
                                    child: Divider(
                                      height: 1,
                                      color: Color(0xFFD8DEE2),
                                    ),
                                  ),
                                  Text(
                                    content,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Color(0xFF23333D),
                                      fontSize: 14,
                                      height: 1.7,
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  const Text(
                                    'PureSip POS Solutions',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: Color(0xFF8A9AA4),
                                      fontSize: 10,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Printer top lip with status LED.
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: Container(
                      height: 40,
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      decoration: const BoxDecoration(
                        color: Color(0xFF0F2638),
                        borderRadius:
                            BorderRadius.vertical(top: Radius.circular(14)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              color: Color(0xFF7BE0B0),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'print_queue.title'.tr(),
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Container(
                            height: 5,
                            width: 110,
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.5),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.pop(context),
                child: Text('common.done'.tr()),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

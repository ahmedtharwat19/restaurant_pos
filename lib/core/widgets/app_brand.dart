import 'package:flutter/material.dart';

/// PureSip brand constants and small reusable brand widgets.
class AppBrand {
  static const companyName = 'PureSip';
  static const companyNameAr = 'بيور سيب';
  /// Official vector logo (declared in pubspec.yaml under assets/logo/).
  static const logoAsset = 'assets/logo/puresip_logo.svg';
  static const legalNotice = '© PureSip. All rights reserved.';
  static const legalNoticeAr = '© PureSip - جميع الحقوق محفوظة';

  static const primary = Color(0xFF1F4E5F);
  static const accent = Color(0xFF2E8B8B);
  static const surface = Color(0xFFF4F6F8);
}

class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 40, this.showWordmark = false, this.light = false});

  final double size;
  final bool showWordmark;
  final bool light;

  @override
  Widget build(BuildContext context) {
    final mark = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppBrand.primary, AppBrand.accent],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(size * 0.28),
        boxShadow: [
          BoxShadow(
            color: AppBrand.primary.withValues(alpha: 0.25),
            blurRadius: size * 0.25,
            offset: Offset(0, size * 0.08),
          ),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(Icons.local_cafe_rounded, color: Colors.white.withValues(alpha: 0.22), size: size * 0.72),
          Padding(
            padding: EdgeInsets.only(top: size * 0.06),
            child: Text(
              'PS',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
                fontSize: size * 0.34,
                letterSpacing: 0.5,
                height: 1,
              ),
            ),
          ),
        ],
      ),
    );

    if (!showWordmark) return mark;

    final textColor = light ? Colors.white : const Color(0xFF1A2B3C);
    final subColor = light ? Colors.white70 : const Color(0xFF6B7C8D);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        mark,
        SizedBox(width: size * 0.28),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppBrand.companyName,
              style: TextStyle(
                color: textColor,
                fontWeight: FontWeight.w800,
                fontSize: size * 0.42,
                letterSpacing: 0.4,
                height: 1.1,
              ),
            ),
            Text(
              'POS Solutions',
              style: TextStyle(
                color: subColor,
                fontWeight: FontWeight.w500,
                fontSize: size * 0.24,
                letterSpacing: 0.2,
                height: 1.2,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class BrandFooter extends StatelessWidget {
  const BrandFooter({super.key, this.light = false, this.padding});
  final bool light;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final color = light ? Colors.white70 : Colors.grey.shade600;
    return Padding(
      padding: padding ?? const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.verified_outlined, size: 14, color: color),
          const SizedBox(width: 6),
          Text(
            AppBrand.legalNoticeAr,
            style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );
  }
}

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// PureSip brand constants and shared logo/footer widgets.
class AppBrand {
  const AppBrand._();

  static const companyName = 'PureSip';
  static String get companyNameAr => 'brand.company_name_ar'.tr();
  static const logoAsset = 'assets/logo/puresip_logo.svg';
  static String get legalNotice => 'brand.legal_notice'.tr();
  static String get legalNoticeAr => 'brand.legal_notice'.tr();

  static const primary = Color(0xFF1F4E5F);
  static const accent = Color(0xFF2E8B8B);
  static const surface = Color(0xFFF4F6F8);
}

class AppLogo extends StatelessWidget {
  const AppLogo(
      {super.key,
      this.size = 40,
      this.showWordmark = false,
      this.light = false});

  final double size;
  final bool showWordmark;
  final bool light;

  @override
  Widget build(BuildContext context) {
    final mark = SvgPicture.asset(
      AppBrand.logoAsset,
      width: size,
      height: size,
      placeholderBuilder: (_) => Icon(Icons.restaurant, size: size),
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
                height: 1.1,
              ),
            ),
            Text(
              'brand.tagline'.tr(),
              style: TextStyle(
                color: subColor,
                fontWeight: FontWeight.w500,
                fontSize: size * 0.24,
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
      padding:
          padding ?? const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          AppLogo(size: 28),
          const SizedBox(width: 8),
          Text('brand.product'.tr(),
              style: TextStyle(fontWeight: FontWeight.w600, color: color)),
        ],
      ),
    );
  }
}

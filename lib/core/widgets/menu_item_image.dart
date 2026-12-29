import 'package:material_ui/material_ui.dart';

import '../utils/image_helper.dart';

/// Renders a menu item image regardless of how it is stored:
/// - `data:image/...;base64,...` (picked & compressed locally — works on web+native)
/// - `https://...` / `http://...` network URLs
/// - bundled `assets/...` paths
/// Falls back to a clean brand placeholder on missing/broken images.
class MenuItemImage extends StatelessWidget {
  const MenuItemImage({
    super.key,
    required this.imageUrl,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.borderRadius = const BorderRadius.all(Radius.circular(10)),
    this.iconSize = 28,
  });

  final String? imageUrl;
  final double? width;
  final double? height;
  final BoxFit fit;
  final BorderRadius borderRadius;
  final double iconSize;

  static const _brand = Color(0xFF1F4E5F);

  Widget _placeholder() => Container(
        width: width,
        height: height,
        color: const Color(0xFFE6F1F4),
        alignment: Alignment.center,
        child: Icon(Icons.restaurant_menu, color: _brand, size: iconSize),
      );

  @override
  Widget build(BuildContext context) {
    final src = imageUrl?.trim() ?? '';
    Widget child;
    if (src.isEmpty) {
      child = _placeholder();
    } else if (src.startsWith('data:image')) {
      final bytes = decodeDataUri(src);
      if (bytes == null || bytes.isEmpty) {
        child = _placeholder();
      } else {
        child = Image.memory(
          bytes,
          width: width,
          height: height,
          fit: fit,
          errorBuilder: (_, __, ___) => _placeholder(),
        );
      }
    } else if (src.startsWith('http://') || src.startsWith('https://')) {
      child = Image.network(
        src,
        width: width,
        height: height,
        fit: fit,
        errorBuilder: (_, __, ___) => _placeholder(),
      );
    } else if (src.startsWith('assets/')) {
      child = Image.asset(
        src,
        width: width,
        height: height,
        fit: fit,
        errorBuilder: (_, __, ___) => _placeholder(),
      );
    } else {
      child = _placeholder();
    }

    if (width != null || height != null) {
      child = SizedBox(width: width, height: height, child: child);
    }
    return ClipRRect(borderRadius: borderRadius, child: child);
  }
}

# توليد أيقونات PNG من SVG

الملف SVG الرسمي موجود في: `assets/logo/puresip_logo.svg`
يُستخدم مباشرة عبر حزمة `flutter_svg` في شاشات التطبيق.

لإنشاء ملفات PNG للأحجام المختلفة (عند الحاجة للأيقونات الأصلية للنظام):

```bash
# باستخدام ImageMagick
magick convert assets/logo/puresip_logo.svg -resize 48x48 assets/logo/puresip_logo_48.png
magick convert assets/logo/puresip_logo.svg -resize 72x72 assets/logo/puresip_logo_72.png
magick convert assets/logo/puresip_logo.svg -resize 144x144 assets/logo/puresip_logo_144.png
magick convert assets/logo/puresip_logo.svg -resize 192x192 assets/logo/puresip_logo_192.png
magick convert assets/logo/puresip_logo.svg -resize 512x512 assets/logo/puresip_logo_512.png
```

الأحجام المقترحة:
- 48×48  - شريط المهام / أيقونة صغيرة
- 72×72  - أيقونة launcher متوسطة
- 144×144 - أيقونة launcher عالية الدقة
- 192×192 - أيقونة PWA / Android adaptive
- 512×512 - أيقونة متجر التطبيقات / متجر Windows

بعد إنشاء الملفات، أضفهم إلى `pubspec.yaml` تحت `flutter.assets` إذا لزم الأمر.

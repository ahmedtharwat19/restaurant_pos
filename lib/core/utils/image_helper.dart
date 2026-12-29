import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';

/// Decodes a `data:image/...;base64,...` URI into raw bytes.
/// Returns null for non-data URIs or invalid base64.
Uint8List? decodeDataUri(String? src) {
  if (src == null) return null;
  final trimmed = src.trim();
  if (!trimmed.startsWith('data:image')) return null;
  final comma = trimmed.indexOf(',');
  if (comma < 0 || comma >= trimmed.length - 1) return null;
  try {
    return base64Decode(trimmed.substring(comma + 1));
  } catch (_) {
    return null;
  }
}

/// Encodes raw PNG bytes as a data URI.
String encodePngDataUri(Uint8List pngBytes) =>
    'data:image/png;base64,${base64Encode(pngBytes)}';

/// Re-encodes image bytes into a compact square-bounded PNG so storing it in
/// `menu_items.image_url` and pushing it in snapshots stays lightweight.
Future<Uint8List?> compressImageBytes(Uint8List source) async {
  ui.Codec? codec;
  ui.FrameInfo? frame;
  try {
    codec = await ui.instantiateImageCodec(source);
    frame = await codec.getNextFrame();
    final srcW = frame.image.width;
    final srcH = frame.image.height;
    frame.image.dispose();
    frame = null;
    codec.dispose();
    codec = null;

    for (final targetMax in const [256, 192, 144]) {
      final maxSide = srcW > srcH ? srcW : srcH;
      final scale = maxSide > targetMax ? targetMax / maxSide : 1.0;
      final tw = (srcW * scale).round().clamp(1, targetMax);
      final th = (srcH * scale).round().clamp(1, targetMax);
      final c = await ui.instantiateImageCodec(
        source,
        targetWidth: tw,
        targetHeight: th,
      );
      codec = c;
      final f = await c.getNextFrame();
      frame = f;
      final bd = await f.image.toByteData(format: ui.ImageByteFormat.png);
      f.image.dispose();
      frame = null;
      c.dispose();
      codec = null;
      if (bd == null) continue;
      final out = bd.buffer.asUint8List();
      // ~260 KB ceiling keeps item snapshots fast on LAN tabs.
      if (out.length <= 260 * 1024 || targetMax == 144) return out;
    }
    return null;
  } catch (_) {
    return null;
  } finally {
    frame?.image.dispose();
    codec?.dispose();
  }
}

/// Opens the platform image picker (Windows dialog on native, file input on web)
/// and returns a compressed `data:image/png;base64,...` string, or null if
/// cancelled/unreadable.
Future<String?> pickImageAsDataUri() async {
  final files = await FilePicker.pickFiles(
    type: FileType.image,
  );
  if (files.isEmpty) return null;
  final raw = await files.first.readAsBytes();
  if (raw.isEmpty) return null;
  final compressed = await compressImageBytes(raw);
  if (compressed != null && compressed.isNotEmpty) {
    return encodePngDataUri(compressed);
  }
  // Fallback: keep small original images even if codec re-encode was skipped.
  if (raw.lengthInBytes <= 200 * 1024) {
    return 'data:image/png;base64,${base64Encode(raw)}';
  }
  return null;
}

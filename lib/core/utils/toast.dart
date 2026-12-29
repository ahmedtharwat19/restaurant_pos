import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';

class AppToast {
  static void show(BuildContext context,
      {required String message,
      ToastificationType type = ToastificationType.info,
      Duration duration = const Duration(seconds: 3)}) {
    try {
      toastification.show(
        context: context,
        title: Text(message),
        autoCloseDuration: duration,
        type: type,
        alignment: Alignment.bottomCenter,
        showProgressBar: false,
      );
    } catch (_) {
      final m = ScaffoldMessenger.maybeOf(context);
      m?.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  static void success(BuildContext context, String message,
      {Duration duration = const Duration(seconds: 3)}) {
    show(context,
        message: message, type: ToastificationType.success, duration: duration);
  }

  static void error(BuildContext context, String message,
      {Duration duration = const Duration(seconds: 4)}) {
    show(context,
        message: message, type: ToastificationType.error, duration: duration);
  }

  static void warning(BuildContext context, String message,
      {Duration duration = const Duration(seconds: 3)}) {
    show(context,
        message: message, type: ToastificationType.warning, duration: duration);
  }
}

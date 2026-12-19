import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/pin_screen.dart';
import 'connect_host_screen.dart';

/// First run on Host = Bootstrap (restaurant name + first Admin + PIN).
/// NO default user / PIN ever.
class SetupScreen extends StatelessWidget {
  const SetupScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('إعداد الجهاز')),
        body: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const Text(
              'اختر دور هذا الجهاز',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
            for (final r in [
              'كاشير / مضيف Windows',
              'شاشة شيف KDS',
              'ويتر',
              'مدير',
              'محاسب',
            ])
              Card(
                child: ListTile(
                  title: Text(r),
                  trailing: const Icon(Icons.arrow_forward_ios),
                  onTap: () async {
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setString('device_role', r);
                    if (context.mounted) {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => r.contains('مضيف')
                              ? const PinScreen()
                              : const ConnectHostScreen(),
                        ),
                      );
                    }
                  },
                ),
              ),
            const SizedBox(height: 16),
            const Text('الجهاز الجديد يظهر Pending على الكاشير ولا يعمل قبل الموافقة.'),
          ],
        ),
      );
}

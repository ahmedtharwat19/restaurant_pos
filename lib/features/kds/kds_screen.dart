import 'package:flutter/material.dart';

import '../../core/widgets/app_brand.dart';

class KdsScreen extends StatelessWidget {
  const KdsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final columns = [
      ('جديد', Icons.fiber_new_outlined, const Color(0xFF1F4E5F)),
      ('قيد التحضير', Icons.outdoor_grill_outlined, const Color(0xFFB26A00)),
      ('جاهز', Icons.check_circle_outline, const Color(0xFF2E7D5B)),
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            AppLogo(size: 32),
            SizedBox(width: 10),
            Text('شاشة المطبخ (KDS)'),
          ],
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            for (final c in columns)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFE6E9EE)),
                    ),
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: const BoxDecoration(
                            border: Border(bottom: BorderSide(color: Color(0xFFECEFF3))),
                          ),
                          child: Row(
                            children: [
                              Icon(c.$2, color: c.$3),
                              const SizedBox(width: 8),
                              Text(c.$1, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Center(
                            child: Text(
                              'لا توجد تذاكر حالياً',
                              style: TextStyle(color: Colors.grey.shade600),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

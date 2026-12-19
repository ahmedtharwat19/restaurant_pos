import 'package:flutter/material.dart';

class KdsScreen extends StatelessWidget {
  const KdsScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('الشيف KDS')),
        body: Row(
          children: [
            for (final c in ['🔴 جديد', '🟠 قيد التحضير', '🟢 جاهز'])
              Expanded(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        c,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const Expanded(child: Center(child: Text('بطاقات الطلبات'))),
                  ],
                ),
              ),
          ],
        ),
      );
}

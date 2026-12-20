import 'package:flutter/material.dart';

import '../../core/widgets/app_brand.dart';

class WaiterScreen extends StatelessWidget {
  const WaiterScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Row(
            children: [
              AppLogo(size: 32),
              SizedBox(width: 10),
              Text('شاشة الويتر'),
            ],
          ),
        ),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.room_service_outlined, size: 56, color: Color(0xFF8A97A5)),
                SizedBox(height: 12),
                Text('واجهة الويتر قيد التجهيز', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                SizedBox(height: 6),
                Text(
                  'ستتضمن اختيار الطاولة، إنشاء الطلب، وإرسال الأصناف للمطبخ.',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      );
}

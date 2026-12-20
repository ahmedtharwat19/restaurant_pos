import 'package:flutter/material.dart';

import '../../core/widgets/app_brand.dart';

class AccountantScreen extends StatelessWidget {
  const AccountantScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Row(
            children: [
              AppLogo(size: 32),
              SizedBox(width: 10),
              Text('لوحة المحاسب'),
            ],
          ),
        ),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.calculate_outlined, size: 56, color: Color(0xFF8A97A5)),
                SizedBox(height: 12),
                Text('لوحة المحاسب قيد التجهيز', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                SizedBox(height: 6),
                Text(
                  'ستتضمن المصروفات، الإقفال اليومي، ملخص النقد، والتقارير.',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      );
}

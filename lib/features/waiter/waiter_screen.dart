import 'package:flutter/material.dart';

class WaiterScreen extends StatelessWidget {
  const WaiterScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('الويتر')),
        body: const Center(child: Text('خريطة طاولات + إنشاء طلب + إشعار جاهز')),
      );
}

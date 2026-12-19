import 'package:flutter/material.dart';

import '../manager/pending_devices_screen.dart';

class PosScreen extends StatelessWidget {
  const PosScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('الكاشير POS'),
          actions: [
            IconButton(
              icon: const Icon(Icons.devices),
              tooltip: 'أجهزة في الانتظار',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const PendingDevicesScreen()),
              ),
            ),
          ],
        ),
        body: const Center(
          child: Text('أصناف + سلة + طاولات + تيك أواي + دفع مختلط + طباعة'),
        ),
      );
}

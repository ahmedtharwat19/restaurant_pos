import 'package:flutter/material.dart';

import '../pos/shift_screen.dart';
import 'pending_devices_screen.dart';
import 'restaurant_settings_screen.dart';

class ManagerScreen extends StatelessWidget {
  const ManagerScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('المدير')),
        body: ListView(
          children: [
            ListTile(
              title: const Text('بيانات المطعم'),
              trailing: const Icon(Icons.chevron_left),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const RestaurantSettingsScreen(),
                ),
              ),
            ),
            ListTile(
              title: const Text('الورديات'),
              trailing: const Icon(Icons.chevron_left),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ShiftScreen()),
              ),
            ),
            ListTile(
              title: const Text('أجهزة في الانتظار'),
              trailing: const Icon(Icons.chevron_left),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const PendingDevicesScreen()),
              ),
            ),
            const ListTile(title: Text('KPIs + مبيعات + منيو + نسخ احتياطي')),
          ],
        ),
      );
}

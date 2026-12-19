import 'package:flutter/material.dart';

class AccountantScreen extends StatelessWidget {
  const AccountantScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('المحاسب')),
        body: const Center(
          child: Text('وردية + فواتير + مصروفات + تسوية صندوق + ضريبة'),
        ),
      );
}

import 'package:drift/drift.dart' hide Column;
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bootstrap.dart';
import '../../core/utils/toast.dart';

/// شاشة قائمة الطباعة: عرض مهام الطباعة المعلقة والفاشلة ومُعاد المحاولة.
class PrintQueueScreen extends ConsumerStatefulWidget {
  const PrintQueueScreen({super.key});

  @override
  ConsumerState<PrintQueueScreen> createState() => _PrintQueueScreenState();
}

class _PrintQueueScreenState extends ConsumerState<PrintQueueScreen> {
  bool _loading = true;
  List<Map<String, dynamic>> _jobs = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = ref.read(databaseProvider);
    final rows = await (db.select(db.printQueue)
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .get();
    if (!mounted) return;
    setState(() {
      _jobs = [
        for (final r in rows)
          {
            'id': r.id,
            'orderId': r.orderId,
            'printerId': r.printerId,
            'kind': r.kind,
            'payload': r.payload,
            'status': r.status,
            'retries': r.retries,
            'createdAt': r.createdAt,
          }
      ];
      _loading = false;
    });
  }

  String _fmt(DateTime d) {
    final local = d.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} '
        '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _retry(String jobId) async {
    final db = ref.read(databaseProvider);
    await (db.update(db.printQueue)..where((t) => t.id.equals(jobId))).write(
      PrintQueueCompanion(status: Value('pending'), retries: Value(0)),
    );
    _showSnack('print_queue.retry_snack'.tr());
    await _load();
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    AppToast.show(context, message: msg);
  }

  @override
  Widget build(BuildContext context) {
    // ignore: avoid_print
    print('[PRINT_QUEUE] build');
    return Scaffold(
      appBar: AppBar(
        title: Text('print_queue.title'.tr()),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _jobs.isEmpty
              ? Center(child: Text('print_queue.no_jobs'.tr()))
              : ListView.builder(
                  itemCount: _jobs.length,
                  itemBuilder: (context, i) {
                    final j = _jobs[i];
                    final failed = j['status'] == 'failed';
                    return Card(
                      margin: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 4),
                      child: ListTile(
                        title: Text('${j['kind']} • ${j['printerId']}'),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'print_queue.status'
                                  .tr(namedArgs: {
                                    '0': j['status'],
                                    '1': j['retries'],
                                  }),
                            ),
                            if (j['orderId'] != null)
                              Text(
                                'print_queue.order'.tr(namedArgs: {
                                  'orderId': '${j['orderId']}',
                                }),
                                style: const TextStyle(fontSize: 11),
                              ),
                          ],
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_fmt(j['createdAt']),
                                style: const TextStyle(
                                    fontSize: 11, color: Colors.grey)),
                            if (failed)
                              IconButton(
                                icon: const Icon(Icons.refresh,
                                    color: Color(0xFF2E7D5B)),
                                onPressed: () => _retry(j['id'] as String),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}

import 'package:drift/drift.dart' as drift;
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bootstrap.dart';

/// شاشة سجل التدقيق: عرض جميع عمليات التدقيق مع المستخدم والوقت والقيم القديمة والجديدة.
class AuditLogScreen extends ConsumerStatefulWidget {
  const AuditLogScreen({super.key});

  @override
  ConsumerState<AuditLogScreen> createState() => _AuditLogScreenState();
}

class _AuditLogScreenState extends ConsumerState<AuditLogScreen> {
  bool _loading = true;
  List<Map<String, dynamic>> _logs = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = ref.read(databaseProvider);
    final rows = await (db.select(db.auditLogs)
          ..orderBy([(t) => drift.OrderingTerm.desc(t.createdAt)]))
        .get();
    if (!mounted) return;
    setState(() {
      _logs = [
        for (final r in rows)
          {
            'id': r.id,
            'action': r.action,
            'entityType': r.entityType,
            'entityId': r.entityId,
            'userId': r.userId,
            'userName': r.userName,
            'oldValues': r.oldValues,
            'newValues': r.newValues,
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

  @override
  Widget build(BuildContext context) {
    // ignore: avoid_print
    print('[AUDIT_LOG] build');
    return Scaffold(
      appBar: AppBar(
        title: Text('audit_log.title'.tr()),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _logs.isEmpty
              ? Center(child: Text('audit_log.no_logs'.tr()))
              : ListView.builder(
                  itemCount: _logs.length,
                  itemBuilder: (context, i) {
                    final l = _logs[i];
                    return Card(
                      margin: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 4),
                      child: ListTile(
                        title: Text('${l['action']}'),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                                '${l['userName'] ?? l['userId']} • ${_fmt(l['createdAt'])}'),
                            if (l['entityType'] != null &&
                                l['entityId'] != null)
                              Text('${l['entityType']} • ${l['entityId']}',
                                  style: const TextStyle(fontSize: 11)),
                          ],
                        ),
                        trailing: Text(_fmt(l['createdAt']),
                            style: const TextStyle(
                                fontSize: 11, color: Colors.grey)),
                      ),
                    );
                  },
                ),
    );
  }
}

import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:path_provider/path_provider.dart';
import 'package:file_picker/file_picker.dart';

import '../../bootstrap.dart';
import '../../core/db/app_database.dart';
import '../../core/utils/toast.dart';

class BackupRestoreScreen extends ConsumerStatefulWidget {
  const BackupRestoreScreen({super.key});

  @override
  ConsumerState<BackupRestoreScreen> createState() =>
      _BackupRestoreScreenState();
}

class _BackupRestoreScreenState extends ConsumerState<BackupRestoreScreen> {
  List<FileSystemEntity> _backups = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadBackups();
  }

  Future<void> _loadBackups() async {
    final dir = await getApplicationDocumentsDirectory();
    final backupDir = Directory('${dir.path}/backups');
    if (!await backupDir.exists()) {
      if (!mounted) return;
      setState(() {
        _backups = [];
        _loading = false;
      });
      return;
    }
    final files = backupDir
        .listSync()
        .where((f) => f is File && f.path.endsWith('.sqlite.bak'))
        .toList()
      ..sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
    if (!mounted) return;
    setState(() {
      _backups = files;
      _loading = false;
    });
  }

  Future<void> _createBackup() async {
    final db = ref.read(databaseProvider);
    final dir = await getApplicationDocumentsDirectory();
    final backupDir = Directory('${dir.path}/backups');
    if (!await backupDir.exists()) {
      await backupDir.create(recursive: true);
    }
    final now = DateTime.now();
    final fileName =
        'pos_backup_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}.sqlite.bak';
    final target = File('${backupDir.path}/$fileName');
    await db.backupTo(target.path);
    if (!mounted) return;
    AppToast.success(context, 'backup.created'.tr());
    _loadBackups();
  }

  Future<void> _restoreBackup(File file) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('backup.confirm_restore'.tr()),
        content: Text('backup.restore_warning'.tr()),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text('common.cancel'.tr())),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text('common.ok'.tr())),
        ],
      ),
    );
    if (confirmed != true) return;

    final db = ref.read(databaseProvider);
    await db.restoreFrom(file.path);
    if (!mounted) return;
    AppToast.success(context, 'backup.restored'.tr());
    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('backup.restart_required'.tr()),
        content: Text('backup.restart_message'.tr()),
        actions: [
          FilledButton(
              onPressed: () => Navigator.pop(context),
              child: Text('common.ok'.tr())),
        ],
      ),
    );
  }

  Future<void> _pickAndRestore() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['bak'],
    );
    final path = result.single.path;
    if (path == null || !path.endsWith('.sqlite.bak')) return;
    await _restoreBackup(File(path));
  }

  @override
  Widget build(BuildContext context) {
    // ignore: avoid_print
    print('[BACKUP_RESTORE] build');
    return Scaffold(
      appBar: AppBar(title: Text('manager.backup_restore_title'.tr())),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          icon: const Icon(Icons.save),
                          label: Text('backup.create_new'.tr()),
                          onPressed: _createBackup,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.folder_open),
                          label: Text('backup.restore_from_file'.tr()),
                          onPressed: _pickAndRestore,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text('backup.existing_backups'.tr(),
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700)),
                  ),
                ),
                Expanded(
                  child: _backups.isEmpty
                      ? Center(child: Text('backup.no_backups'.tr()))
                      : ListView.builder(
                          itemCount: _backups.length,
                          itemBuilder: (context, i) {
                            final file = _backups[i] as File;
                            final stat = file.statSync();
                            final size = (stat.size / 1024).toStringAsFixed(1);
                            final date = stat.modified.toString();
                            return ListTile(
                              leading: const Icon(Icons.backup,
                                  color: Color(0xFF1F4E5F)),
                              title: Text(file.path.split('/').last),
                              subtitle: Text('$size KB • $date'),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: Icon(Icons.restore,
                                        color: Color(0xFF2E7D5B)),
                                    onPressed: () => _restoreBackup(file),
                                  ),
                                  IconButton(
                                    icon: Icon(Icons.delete_outline,
                                        color: Color(0xFFB3261E)),
                                    onPressed: () async {
                                      final ok = await showDialog<bool>(
                                        context: context,
                                        builder: (_) => AlertDialog(
                                          title: Text(
                                              'backup.delete_confirm'.tr()),
                                          actions: [
                                            TextButton(
                                                onPressed: () => Navigator.pop(
                                                    context, false),
                                                child:
                                                    Text('common.cancel'.tr())),
                                            FilledButton(
                                                onPressed: () => Navigator.pop(
                                                    context, true),
                                                child: Text('common.ok'.tr())),
                                          ],
                                        ),
                                      );
                                      if (ok == true) {
                                        await file.delete();
                                        _loadBackups();
                                      }
                                    },
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }
}

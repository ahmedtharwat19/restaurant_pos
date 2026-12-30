import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/network/protocol.dart';
import '../../core/network/snapshot.dart';
import '../../core/network/ui_command.dart';
import '../../core/session.dart';
import '../../core/utils/money.dart';
import '../../core/utils/toast.dart';
import '../../core/widgets/app_brand.dart';
import '../../core/widgets/language_button.dart';
import '../../core/widgets/manager_nav_bar.dart';
import '../../core/widgets/session_actions.dart';

/// Modifier Groups management UI: create/edit/delete modifier groups and their
/// options, and link/unlink groups to menu items. Works identically on native
/// host and web browser because it only reads snapshots and sends host commands.
class ModifierGroupsScreen extends ConsumerStatefulWidget {
  const ModifierGroupsScreen({super.key});

  @override
  ConsumerState<ModifierGroupsScreen> createState() => _ModifierGroupsScreenState();
}

class _ModifierGroupsScreenState extends ConsumerState<ModifierGroupsScreen> {
  SnapshotData _snap = SnapshotData();
  ValueNotifier<Map<String, dynamic>?>? _live;
  bool _busy = false;
  String? _selectedGroupId;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _live = liveSnapshot(ref.read(wsClientProvider));
    _live?.addListener(_onLive);
    _load();
  }

  @override
  void dispose() {
    _live?.removeListener(_onLive);
    super.dispose();
  }

  void _onLive() {
    final v = _live?.value;
    if (!mounted || v == null) return;
    setState(() => _snap = SnapshotData.fromJson(v));
  }

  Future<void> _load() async {
    final snap = await loadSnapshot(ref);
    if (!mounted) return;
    setState(() => _snap = snap);
  }

  bool get _canEdit => ref.read(currentUserRoleProvider) == 'manager';

  List<Map<String, dynamic>> get _groups {
    final q = _search.trim().toLowerCase();
    final out = List<Map<String, dynamic>>.from(_snap.modifierGroups);
    if (q.isNotEmpty) {
      out.retainWhere((g) => '${g['name'] ?? ''}'.toLowerCase().contains(q));
    }
    out.sort((a, b) => '${a['name'] ?? ''}'.compareTo('${b['name'] ?? ''}'));
    return out;
  }

  List<Map<String, dynamic>> get _optionsForSelected {
    if (_selectedGroupId == null) return const [];
    final out = List<Map<String, dynamic>>.from(_snap.modifierOptions)
        .where((o) => o['groupId']?.toString() == _selectedGroupId)
        .toList();
    out.sort((a, b) => ((a['sortOrder'] as num?) ?? 0)
        .compareTo((b['sortOrder'] as num?) ?? 0));
    return out;
  }

  List<Map<String, dynamic>> get _linkedItems {
    if (_selectedGroupId == null) return const [];
    return _snap.menuItemModifierGroups
        .where((l) => l['modifierGroupId']?.toString() == _selectedGroupId)
        .map((l) {
          final item = _snap.menuItems.firstWhere(
            (i) => i['id']?.toString() == l['menuItemId'],
            orElse: () => <String, dynamic>{},
          );
          return {
            'menuItemId': l['menuItemId'],
            'modifierGroupId': l['modifierGroupId'],
            'itemName': item['name'] ?? l['menuItemId'],
          };
        })
        .toList();
  }

  Future<bool> _send(String type, Map<String, dynamic> payload,
      {String? successMessage}) async {
    if (_busy) return false;
    setState(() => _busy = true);
    try {
      final res = await sendUiCommand(ref, type, payload);
      if (!mounted) return false;
      if (res['error'] != null) {
        AppToast.error(context, uiErrorText(res['error']));
        return false;
      }
      await _load();
      if (mounted && successMessage != null) {
        AppToast.success(context, successMessage);
      }
      return true;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openGroupDialog([Map<String, dynamic>? existing]) async {
    if (!_canEdit) return;
    final res = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _GroupFormDialog(existing: existing),
    );
    if (res == null || !mounted) return;
    final ok = await _send(
      existing == null ? Cmd.createModifierGroup : Cmd.updateModifierGroup,
      {
        if (existing != null) 'id': existing['id'],
        'name': res['name'],
        'minSelection': res['minSelection'],
        'maxSelection': res['maxSelection'],
        'isRequired': res['isRequired'],
        'isActive': res['isActive'],
      },
      successMessage: 'modifier.group_saved'.tr(),
    );
    if (ok) {
      setState(() {
        if (_selectedGroupId == existing?['id']) {
          _selectedGroupId = res['id']?.toString();
        }
      });
    }
  }

  Future<void> _openOptionDialog([Map<String, dynamic>? existing]) async {
    if (!_canEdit || _selectedGroupId == null) return;
    final res = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _OptionFormDialog(
        existing: existing,
        groupId: _selectedGroupId!,
      ),
    );
    if (res == null || !mounted) return;
    final ok = await _send(
      existing == null ? Cmd.createModifierOption : Cmd.updateModifierOption,
      {
        if (existing != null) 'id': existing['id'],
        'groupId': _selectedGroupId,
        'name': res['name'],
        'priceAdjustment': res['priceAdjustment'],
        'isDefault': res['isDefault'],
        'isActive': res['isActive'],
        'sortOrder': res['sortOrder'],
      },
      successMessage: 'modifier.option_saved'.tr(),
    );
    if (ok && existing != null) setState(() {});
  }

  Future<void> _deleteGroup(Map<String, dynamic> group) async {
    if (!_canEdit) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('modifier.delete_group_title'.tr()),
        content: Text(
          'modifier.delete_group_confirm'.tr(namedArgs: {'name': group['name']}),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('common.cancel'.tr())),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFB3261E)),
            child: Text('common.delete'.tr()),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await _send(Cmd.deleteModifierGroup, {'id': group['id']},
        successMessage: 'modifier.group_deleted'.tr());
    if (_selectedGroupId == group['id']) {
      setState(() => _selectedGroupId = null);
    }
  }

  Future<void> _deleteOption(Map<String, dynamic> option) async {
    if (!_canEdit) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('modifier.delete_option_title'.tr()),
        content: Text(
          'modifier.delete_option_confirm'.tr(namedArgs: {'name': option['name']}),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('common.cancel'.tr())),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFB3261E)),
            child: Text('common.delete'.tr()),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await _send(Cmd.deleteModifierOption, {'id': option['id']},
        successMessage: 'modifier.option_deleted'.tr());
  }

  Future<void> _linkToMenuItem() async {
    if (!_canEdit || _selectedGroupId == null) return;
    final items = List<Map<String, dynamic>>.from(_snap.menuItems)
      ..sort((a, b) => '${a['name'] ?? ''}'.compareTo('${b['name'] ?? ''}'));
    final alreadyLinked =
        _linkedItems.map((l) => l['menuItemId']).toSet();
    final available = items.where((i) => !alreadyLinked.contains(i['id'])).toList();
    if (available.isEmpty) {
      AppToast.show(context, message: 'modifier.all_items_linked'.tr());
      return;
    }
    final picked = await showDialog<Map<String, dynamic>?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('modifier.link_item_title'.tr()),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('modifier.select_item'.tr()),
              const SizedBox(height: 12),
              ...available.map((item) => ListTile(
                    title: Text('${item['name']}'),
                    subtitle: Text('modifier.item_id'.tr(namedArgs: {'id': item['id'] ?? ''})),
                    onTap: () => Navigator.pop(ctx, item),
                  )),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('common.cancel'.tr())),
        ],
      ),
    );
    if (picked == null) return;
    await _send(Cmd.linkModifierGroup, {
      'menuItemId': picked['id'],
      'modifierGroupId': _selectedGroupId,
    }, successMessage: 'modifier.item_linked'.tr());
  }

  Future<void> _unlinkFromMenuItem(String menuItemId) async {
    if (!_canEdit || _selectedGroupId == null) return;
    await _send(Cmd.unlinkModifierGroup, {
      'menuItemId': menuItemId,
      'modifierGroupId': _selectedGroupId,
    }, successMessage: 'modifier.item_unlinked'.tr());
  }

  @override
  Widget build(BuildContext context) {
    final canEdit = ref.watch(currentUserRoleProvider) == 'manager';
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          const AppLogo(size: 32),
          const SizedBox(width: 10),
          Expanded(
            child: Text('modifier.title'.tr(), overflow: TextOverflow.ellipsis),
          ),
        ]),
        actions: [
          IconButton(
            tooltip: 'common.refresh'.tr(),
            icon: const Icon(Icons.refresh),
            onPressed: _busy ? null : _load,
          ),
          if (canEdit)
            IconButton(
              tooltip: 'modifier.add_group'.tr(),
              icon: const Icon(Icons.add_box_outlined),
              onPressed: _busy ? null : () => _openGroupDialog(),
            ),
          const LanguageMenuButton(),
          const SessionActions(),
        ],
      ),
      floatingActionButton: canEdit
          ? FloatingActionButton.extended(
              onPressed: _busy ? null : () => _openGroupDialog(),
              icon: const Icon(Icons.add),
              label: Text('modifier.add_group'.tr()),
            )
          : null,
      body: Column(
        children: [
          const ManagerNavBar(current: 'menu'),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Row(children: [
              Expanded(
                child: TextField(
                  onChanged: (v) => setState(() => _search = v),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: 'modifier.search_hint'.tr(),
                    prefixIcon: const Icon(Icons.search),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
            ]),
          ),
          Expanded(
            child: _groups.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.tune, size: 56, color: Colors.grey),
                        const SizedBox(height: 12),
                        Text('modifier.empty'.tr(),
                            style: const TextStyle(fontSize: 16)),
                        if (canEdit) ...[
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: _busy ? null : () => _openGroupDialog(),
                            icon: const Icon(Icons.add),
                            label: Text('modifier.add_first_group'.tr()),
                          ),
                        ],
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: _groups.length,
                    itemBuilder: (context, i) {
                      final g = _groups[i];
                      final isSelected = _selectedGroupId == g['id']?.toString();
                      final optCount = _optionsForSelected.length;
                      final linkedCount = _linkedItems.length;
                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => setState(() => _selectedGroupId =
                              _selectedGroupId == g['id']?.toString()
                                  ? null
                                  : g['id']?.toString()),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              ListTile(
                                leading: Icon(
                                  Icons.tune,
                                  color: isSelected
                                      ? const Color(0xFF1F4E5F)
                                      : Colors.grey.shade600,
                                ),
                                title: Text(
                                  '${g['name']}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: isSelected
                                        ? const Color(0xFF1F4E5F)
                                        : null,
                                  ),
                                ),
                                subtitle: Text(
                                  '${g['minSelection']}–${g['maxSelection']} ${g['isRequired'] == true ? 'modifier.required'.tr() : 'modifier.optional'.tr()} • ${'modifier.options_count'.tr(namedArgs: {'count': '$optCount'})} • ${'modifier.items_count'.tr(namedArgs: {'count': '$linkedCount'})}',
                                  style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (canEdit)
                                      IconButton(
                                        icon: const Icon(Icons.edit, size: 20),
                                        tooltip: 'common.edit'.tr(),
                                        onPressed: () => _openGroupDialog(g),
                                      ),
                                    if (canEdit)
                                      IconButton(
                                        icon: const Icon(Icons.delete, size: 20, color: Colors.red),
                                        tooltip: 'common.delete'.tr(),
                                        onPressed: () => _deleteGroup(g),
                                      ),
                                  ],
                                ),
                              ),
                              if (isSelected) ...[
                                Divider(height: 1),
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(
                                            'modifier.options'.tr(),
                                            style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                                fontSize: 14),
                                          ),
                                          if (canEdit)
                                            TextButton.icon(
                                              onPressed: _busy
                                                  ? null
                                                  : () => _openOptionDialog(),
                                              icon: const Icon(Icons.add, size: 18),
                                              label: Text('modifier.add_option'.tr()),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      if (_optionsForSelected.isEmpty)
                                        Text(
                                          'modifier.no_options'.tr(),
                                          style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                                        )
                                      else
                                        ..._optionsForSelected.map((o) => ListTile(
                                              leading: Icon(
                                                o['isDefault'] == true ? Icons.star : Icons.star_border,
                                                color: o['isDefault'] == true ? Colors.amber : null,
                                                size: 20,
                                              ),
                                              title: Text('${o['name']}'),
                                              subtitle: Text(
                                                '${o['priceAdjustment'] >= 0 ? '+' : ''}${Money.format((o['priceAdjustment'] as num?)?.toInt() ?? 0)}',
                                                style: TextStyle(fontSize: 12),
                                              ),
                                              trailing: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  if (canEdit)
                                                    IconButton(
                                                      icon: const Icon(Icons.edit, size: 18),
                                                      tooltip: 'common.edit'.tr(),
                                                      onPressed: () => _openOptionDialog(o),
                                                    ),
                                                  if (canEdit)
                                                    IconButton(
                                                      icon: const Icon(Icons.delete, size: 18, color: Colors.red),
                                                      tooltip: 'common.delete'.tr(),
                                                      onPressed: () => _deleteOption(o),
                                                    ),
                                                ],
                                              ),
                                            )),
                                      const SizedBox(height: 16),
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(
                                            'modifier.linked_items'.tr(),
                                            style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                                fontSize: 14),
                                          ),
                                          if (canEdit)
                                            TextButton.icon(
                                              onPressed: _busy ? null : _linkToMenuItem,
                                              icon: const Icon(Icons.link, size: 18),
                                              label: Text('modifier.link_item'.tr()),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      if (_linkedItems.isEmpty)
                                        Text(
                                          'modifier.no_linked_items'.tr(),
                                          style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                                        )
                                      else
                                        ..._linkedItems.map((l) => ListTile(
                                              leading: const Icon(Icons.restaurant_menu, size: 20, color: Colors.grey),
                                              title: Text('${l['itemName']}'),
                                              trailing: canEdit
                                                  ? IconButton(
                                                       icon: const Icon(Icons.link_off, size: 18, color: Colors.red),
                                                      tooltip: 'modifier.unlink'.tr(),
                                                      onPressed: () => _unlinkFromMenuItem(l['menuItemId']),
                                                    )
                                                  : null,
                                            )),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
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

class _GroupFormDialog extends StatefulWidget {
  const _GroupFormDialog({required this.existing});

  final Map<String, dynamic>? existing;

  @override
  State<_GroupFormDialog> createState() => _GroupFormDialogState();
}

class _GroupFormDialogState extends State<_GroupFormDialog> {
  late final TextEditingController _name;
  late final TextEditingController _minSelection;
  late final TextEditingController _maxSelection;
  bool _isRequired = false;
  bool _isActive = true;
  String? _err;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.existing?['name']?.toString() ?? '');
    _minSelection = TextEditingController(text: '${widget.existing?['minSelection'] ?? 0}');
    _maxSelection = TextEditingController(text: '${widget.existing?['maxSelection'] ?? 0}');
    _isRequired = widget.existing?['isRequired'] == true;
    _isActive = widget.existing?['isActive'] != false;
  }

  @override
  void dispose() {
    _name.dispose();
    _minSelection.dispose();
    _maxSelection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null
          ? 'modifier.add_group'.tr()
          : 'modifier.edit_group'.tr()),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _name,
                decoration: InputDecoration(
                  labelText: 'modifier.group_name'.tr(),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _minSelection,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: 'modifier.min_selection'.tr(),
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _maxSelection,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: 'modifier.max_selection'.tr(),
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
              ]),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('modifier.is_required'.tr()),
                value: _isRequired,
                onChanged: (v) => setState(() => _isRequired = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('modifier.is_active'.tr()),
                value: _isActive,
                onChanged: (v) => setState(() => _isActive = v),
              ),
              if (_err != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_err!, style: const TextStyle(color: Colors.red)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('common.cancel'.tr()),
        ),
        FilledButton.icon(
          onPressed: () {
            final name = _name.text.trim();
            if (name.isEmpty) {
              setState(() => _err = 'modifier.name_required'.tr());
              return;
            }
            final min = int.tryParse(_minSelection.text.trim()) ?? 0;
            final max = int.tryParse(_maxSelection.text.trim()) ?? 0;
            if (min < 0 || max < 0 || max < min) {
              setState(() => _err = 'modifier.invalid_selection_range'.tr());
              return;
            }
            Navigator.pop(context, {
              'name': name,
              'minSelection': min,
              'maxSelection': max,
              'isRequired': _isRequired,
              'isActive': _isActive,
            });
          },
          icon: const Icon(Icons.check),
          label: Text('common.save'.tr()),
        ),
      ],
    );
  }
}

class _OptionFormDialog extends StatefulWidget {
  const _OptionFormDialog({required this.existing, required this.groupId});

  final Map<String, dynamic>? existing;
  final String groupId;

  @override
  State<_OptionFormDialog> createState() => _OptionFormDialogState();
}

class _OptionFormDialogState extends State<_OptionFormDialog> {
  late final TextEditingController _name;
  late final TextEditingController _priceAdjustment;
  late final TextEditingController _sortOrder;
  bool _isDefault = false;
  bool _isActive = true;
  String? _err;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.existing?['name']?.toString() ?? '');
    _priceAdjustment = TextEditingController(
        text: '${widget.existing?['priceAdjustment'] ?? 0}');
    _sortOrder = TextEditingController(text: '${widget.existing?['sortOrder'] ?? 0}');
    _isDefault = widget.existing?['isDefault'] == true;
    _isActive = widget.existing?['isActive'] != false;
  }

  @override
  void dispose() {
    _name.dispose();
    _priceAdjustment.dispose();
    _sortOrder.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null
          ? 'modifier.add_option'.tr()
          : 'modifier.edit_option'.tr()),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _name,
                decoration: InputDecoration(
                  labelText: 'modifier.option_name'.tr(),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _priceAdjustment,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'modifier.price_adjustment'.tr(),
                  hintText: '0.00',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _sortOrder,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'modifier.sort_order'.tr(),
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('modifier.is_default'.tr()),
                value: _isDefault,
                onChanged: (v) => setState(() => _isDefault = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('modifier.is_active'.tr()),
                value: _isActive,
                onChanged: (v) => setState(() => _isActive = v),
              ),
              if (_err != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_err!, style: const TextStyle(color: Colors.red)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('common.cancel'.tr()),
        ),
        FilledButton.icon(
          onPressed: () {
            final name = _name.text.trim();
            if (name.isEmpty) {
              setState(() => _err = 'modifier.name_required'.tr());
              return;
            }
            final priceAdj = Money.parseOrNull(_priceAdjustment.text.trim().isEmpty ? '0' : _priceAdjustment.text);
            if (priceAdj == null) {
              setState(() => _err = 'modifier.invalid_price'.tr());
              return;
            }
            final sort = int.tryParse(_sortOrder.text.trim()) ?? 0;
            Navigator.pop(context, {
              'name': name,
              'priceAdjustment': priceAdj,
              'isDefault': _isDefault,
              'isActive': _isActive,
              'sortOrder': sort,
            });
          },
          icon: const Icon(Icons.check),
          label: Text('common.save'.tr()),
        ),
      ],
    );
  }
}

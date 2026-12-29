import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/localization/entity_names.dart';
import '../../core/network/protocol.dart';
import '../../core/network/snapshot.dart';
import '../../core/network/ui_command.dart';
import '../../core/session.dart';
import '../../core/utils/image_helper.dart';
import '../../core/utils/money.dart';
import '../../core/utils/toast.dart';
import '../../core/widgets/app_brand.dart';
import '../../core/widgets/language_button.dart';
import '../../core/widgets/manager_nav_bar.dart';
import '../../core/widgets/menu_item_image.dart';
import '../../core/widgets/session_actions.dart';

/// Full menu & category management (items, photos, prices, tax, barcode,
/// category kitchen printer). Works identically on native host and web browser
/// because it only reads snapshots and sends host commands.
class MenuItemsScreen extends ConsumerStatefulWidget {
  const MenuItemsScreen({super.key});

  @override
  ConsumerState<MenuItemsScreen> createState() => _MenuItemsScreenState();
}

class _MenuItemsScreenState extends ConsumerState<MenuItemsScreen> {
  static const _brand = Color(0xFF1F4E5F);

  SnapshotData _snap = SnapshotData();
  ValueNotifier<Map<String, dynamic>?>? _live;
  String? _selectedCategoryId;
  String _search = '';
  bool _busy = false;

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

  List<Map<String, dynamic>> get _categories {
    final list = List<Map<String, dynamic>>.from(_snap.categories);
    list.sort((a, b) => ((a['sortOrder'] as num?) ?? 0)
        .compareTo((b['sortOrder'] as num?) ?? 0));
    return list;
  }

  List<Map<String, dynamic>> get _visibleItems {
    final lang = context.locale.languageCode;
    final q = _search.trim().toLowerCase();
    final out = <Map<String, dynamic>>[];
    for (final m in _snap.menuItems) {
      if (_selectedCategoryId != null &&
          m['categoryId']?.toString() != _selectedCategoryId) {
        continue;
      }
      if (q.isNotEmpty) {
        final name = '${m['name'] ?? ''}'.toLowerCase();
        final localized =
            itemDisplayName('${m['id'] ?? ''}', '${m['name'] ?? ''}', lang)
                .toLowerCase();
        final bc = '${m['barcode'] ?? ''}'.toLowerCase();
        if (!name.contains(q) && !localized.contains(q) && !bc.contains(q)) {
          continue;
        }
      }
      out.add(m);
    }
    out.sort((a, b) => itemDisplayName(
            '${a['id'] ?? ''}', '${a['name'] ?? ''}', lang)
        .compareTo(
            itemDisplayName('${b['id'] ?? ''}', '${b['name'] ?? ''}', lang)));
    return out;
  }

  String _catName(String? id) {
    final lang = context.locale.languageCode;
    for (final c in _categories) {
      if (c['id']?.toString() == id) {
        return categoryDisplayName(id ?? '', '${c['name']}', lang);
      }
    }
    return id == null ? '' : categoryDisplayName(id, id, lang);
  }

  String get _currency =>
      '${_snap.settings['currency'] ?? 'EGP'}'.trim().isEmpty
          ? 'EGP'
          : '${_snap.settings['currency']}'.trim();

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

  Future<void> _toggleAvailable(Map<String, dynamic> item, bool value) async {
    if (!_canEdit) return;
    await _send(Cmd.updateMenuItem, {
      'id': item['id'],
      'isAvailable': value,
    });
  }

  Future<void> _quickPickImage(Map<String, dynamic> item) async {
    if (!_canEdit || _busy) return;
    try {
      final uri = await pickImageAsDataUri();
      if (uri == null || !mounted) return;
      await _send(
        Cmd.updateMenuItem,
        {'id': item['id'], 'imageUrl': uri},
        successMessage: 'menu_mgmt.image_updated'.tr(),
      );
    } catch (_) {
      if (mounted) AppToast.error(context, 'menu_mgmt.image_error'.tr());
    }
  }

  Future<void> _openCategoryDialog([Map<String, dynamic>? existing]) async {
    if (!_canEdit) return;
    final res = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _CategoryFormDialog(
        existing: existing,
        printers: _snap.printers,
      ),
    );
    if (res == null || !mounted) return;
    final ok = await _send(
      existing == null ? Cmd.createCategory : Cmd.updateCategory,
      {
        if (existing != null) 'id': existing['id'],
        'name': res['name'],
        if (existing == null && res['sortOrder'] != null)
          'sortOrder': res['sortOrder'],
        'printerId': res['printerId'],
        'prepStation': res['prepStation'],
      },
      successMessage: 'menu_mgmt.category_saved'.tr(),
    );
    if (ok && existing != null && _selectedCategoryId == existing['id']) {
      setState(() {});
    }
  }

  Future<void> _openItemDialog([Map<String, dynamic>? existing]) async {
    if (!_canEdit) return;
    if (_categories.isEmpty && existing == null) {
      // No category yet: let the dialog create the first category inline.
    }
    final res = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _ItemFormDialog(
        existing: existing,
        categories: _categories,
        initialCategoryId: _selectedCategoryId,
      ),
    );
    if (res == null || !mounted) return;

    setState(() => _busy = true);
    try {
      var categoryId = res['categoryId'] as String?;
      if (categoryId == null || categoryId.isEmpty) {
        final catRes = await sendUiCommand(ref, Cmd.createCategory, {
          'name': res['newCategoryName'],
          if (res['prepStation'] != 'inherit')
            'prepStation': res['prepStation'],
        });
        if (!mounted) return;
        if (catRes['error'] != null || catRes['id'] == null) {
          AppToast.error(context,
              uiErrorText(catRes['error'] ?? 'menu_mgmt.category_missing'));
          return;
        }
        categoryId = catRes['id'].toString();
        _selectedCategoryId = categoryId;
      }

      final payload = <String, dynamic>{
        'categoryId': categoryId,
        'name': res['name'],
        'price': res['price'],
        'cost': res['cost'],
        'taxRate': res['taxRate'],
        'barcode': res['barcode'],
        'imageUrl': res['imageUrl'],
        'isAvailable': res['isAvailable'],
        'prepStation': res['prepStation'],
      };
      if (existing != null) payload['id'] = existing['id'];

      final saved = await sendUiCommand(
        ref,
        existing == null ? Cmd.createMenuItem : Cmd.updateMenuItem,
        payload,
      );
      if (!mounted) return;
      if (saved['error'] != null) {
        AppToast.error(context, uiErrorText(saved['error']));
        return;
      }
      await _load();
      if (!mounted) return;
      AppToast.success(context, 'menu_mgmt.item_saved'.tr());
    } catch (_) {
      if (mounted) AppToast.error(context, 'common.failed'.tr());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canEdit = ref.watch(currentUserRoleProvider) == 'manager';
    final items = _visibleItems;
    final cats = _categories;
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          const AppLogo(size: 32),
          const SizedBox(width: 10),
          Expanded(
            child:
                Text('menu_mgmt.title'.tr(), overflow: TextOverflow.ellipsis),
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
              tooltip: 'menu_mgmt.add_item'.tr(),
              icon: const Icon(Icons.add_box_outlined),
              onPressed: _busy ? null : () => _openItemDialog(),
            ),
          const LanguageMenuButton(),
          const SessionActions(),
        ],
      ),
      floatingActionButton: canEdit
          ? FloatingActionButton.extended(
              onPressed: _busy ? null : () => _openItemDialog(),
              icon: const Icon(Icons.add),
              label: Text('menu_mgmt.add_item'.tr()),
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
                    hintText: 'menu_mgmt.search_hint'.tr(),
                    prefixIcon: const Icon(Icons.search),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              if (canEdit) ...[
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _openCategoryDialog(),
                  icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                  label: Text('menu_mgmt.add_category'.tr()),
                ),
              ],
            ]),
          ),
          SizedBox(
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              children: [
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 6),
                  child: ChoiceChip(
                    label: Text('menu_mgmt.all_categories'.tr()),
                    selected: _selectedCategoryId == null,
                    onSelected: (_) =>
                        setState(() => _selectedCategoryId = null),
                  ),
                ),
                for (final c in cats)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 6),
                    child: ChoiceChip(
                      avatar: canEdit && _selectedCategoryId == c['id']
                          ? GestureDetector(
                              onTap: () => _openCategoryDialog(c),
                              child: const Icon(Icons.edit, size: 16),
                            )
                          : null,
                      label: Text(categoryDisplayName(
                        c['id']?.toString() ?? '',
                        '${c['name']}',
                        context.locale.languageCode,
                      )),
                      selected: _selectedCategoryId == c['id'],
                      onSelected: (_) => setState(() => _selectedCategoryId =
                          _selectedCategoryId == c['id']
                              ? null
                              : c['id']?.toString()),
                    ),
                  ),
              ],
            ),
          ),
          if (canEdit && _selectedCategoryId != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: _busy
                      ? null
                      : () {
                          for (final c in cats) {
                            if (c['id'] == _selectedCategoryId) {
                              _openCategoryDialog(c);
                              break;
                            }
                          }
                        },
                  icon: const Icon(Icons.tune, size: 18),
                  label: Text('menu_mgmt.edit_category_printer'.tr()),
                ),
              ),
            ),
          Expanded(
            child: items.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.restaurant_menu,
                            size: 56, color: Colors.grey),
                        const SizedBox(height: 12),
                        Text('menu_mgmt.empty'.tr(),
                            style: const TextStyle(fontSize: 16)),
                        if (canEdit) ...[
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: _busy ? null : () => _openItemDialog(),
                            icon: const Icon(Icons.add),
                            label: Text('menu_mgmt.add_first_item'.tr()),
                          ),
                        ],
                      ],
                    ),
                  )
                : LayoutBuilder(builder: (context, c) {
                    final cross = c.maxWidth > 1200
                        ? 5
                        : (c.maxWidth > 900 ? 4 : (c.maxWidth > 600 ? 3 : 2));
                    return GridView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 90),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cross,
                        crossAxisSpacing: 10,
                        mainAxisSpacing: 10,
                        childAspectRatio: c.maxWidth < 600 ? 0.78 : 0.86,
                      ),
                      itemCount: items.length,
                      itemBuilder: (context, i) =>
                          _buildCard(items[i], canEdit),
                    );
                  }),
          ),
        ],
      ),
    );
  }

  Widget _buildCard(Map<String, dynamic> item, bool canEdit) {
    final available = item['isAvailable'] != false;
    final price = (item['price'] as num?)?.toInt() ?? 0;
    final catLabel = _catName(item['categoryId']?.toString());
    return Card(
      clipBehavior: Clip.antiAlias,
      elevation: 1.5,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: available ? const Color(0xFFE3E8EE) : Colors.orange.shade200,
        ),
      ),
      child: InkWell(
        onTap: canEdit ? () => _openItemDialog(item) : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MenuItemImage(
                    imageUrl: item['imageUrl']?.toString(),
                    borderRadius: BorderRadius.zero,
                    iconSize: 38,
                  ),
                  if (canEdit)
                    PositionedDirectional(
                      top: 4,
                      end: 4,
                      child: Material(
                        color: Colors.white.withValues(alpha: 0.92),
                        shape: const CircleBorder(),
                        child: IconButton(
                          tooltip: 'menu_mgmt.change_image'.tr(),
                          iconSize: 20,
                          constraints:
                              const BoxConstraints(minWidth: 34, minHeight: 34),
                          icon: const Icon(Icons.photo_camera_outlined,
                              color: _brand),
                          onPressed: _busy ? null : () => _quickPickImage(item),
                        ),
                      ),
                    ),
                  if (!available)
                    PositionedDirectional(
                      bottom: 4,
                      start: 4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.red.shade600,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text('menu_mgmt.unavailable'.tr(),
                            style: const TextStyle(
                                color: Colors.white, fontSize: 10)),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                      itemDisplayName(
                        '${item['id'] ?? ''}',
                        '${item['name']}',
                        context.locale.languageCode,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 14)),
                  const SizedBox(height: 2),
                  Row(children: [
                    Expanded(
                      child: Text(
                        '${Money.format(price)} $_currency',
                        style: const TextStyle(
                            color: _brand,
                            fontWeight: FontWeight.w800,
                            fontSize: 14),
                      ),
                    ),
                    if (catLabel.isNotEmpty)
                      Flexible(
                        child: Text(catLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 10, color: Colors.grey.shade600)),
                      ),
                  ]),
                  Row(children: [
                    Expanded(
                      child: Text(
                        item['barcode'] != null &&
                                '${item['barcode']}'.isNotEmpty
                            ? '${item['barcode']}'
                            : (canEdit
                                ? 'menu_mgmt.tap_to_edit'.tr()
                                : (available
                                    ? 'menu_mgmt.available'.tr()
                                    : 'menu_mgmt.unavailable'.tr())),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 10.5, color: Colors.grey.shade600),
                      ),
                    ),
                    if (canEdit)
                      SizedBox(
                        height: 26,
                        width: 40,
                        child: FittedBox(
                          child: Switch(
                            value: available,
                            onChanged:
                                _busy ? null : (v) => _toggleAvailable(item, v),
                          ),
                        ),
                      ),
                  ]),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CategoryFormDialog extends StatefulWidget {
  const _CategoryFormDialog({required this.existing, required this.printers});

  final Map<String, dynamic>? existing;
  final List<Map<String, dynamic>> printers;

  @override
  State<_CategoryFormDialog> createState() => _CategoryFormDialogState();
}

class _CategoryFormDialogState extends State<_CategoryFormDialog> {
  late final TextEditingController _name;
  late final TextEditingController _sort;
  String? _printerId;
  String _prepStation = 'kitchen';
  String? _err;

  @override
  void initState() {
    super.initState();
    _name =
        TextEditingController(text: widget.existing?['name']?.toString() ?? '');
    _sort =
        TextEditingController(text: '${widget.existing?['sortOrder'] ?? 0}');
    _printerId = widget.existing?['printerId']?.toString();
    final ps = widget.existing?['prepStation']?.toString();
    if (ps == 'kitchen' || ps == 'drinks' || ps == 'direct') {
      _prepStation = ps!;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _sort.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final validPrinter =
        widget.printers.any((p) => p['id']?.toString() == _printerId)
            ? _printerId
            : null;
    return AlertDialog(
      title: Text(widget.existing == null
          ? 'menu_mgmt.add_category'.tr()
          : 'menu_mgmt.edit_category'.tr()),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _name,
                decoration: InputDecoration(
                  labelText: 'menu_mgmt.category_name'.tr(),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _sort,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'menu_mgmt.sort_order'.tr(),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _prepStation,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: 'menu_mgmt.prep_station'.tr(),
                  helperText: 'menu_mgmt.prep_station_hint'.tr(),
                  helperMaxLines: 3,
                  border: const OutlineInputBorder(),
                ),
                items: [
                  DropdownMenuItem<String>(
                    value: 'kitchen',
                    child: Text('menu_mgmt.prep_kitchen'.tr(),
                        overflow: TextOverflow.ellipsis),
                  ),
                  DropdownMenuItem<String>(
                    value: 'drinks',
                    child: Text('menu_mgmt.prep_drinks'.tr(),
                        overflow: TextOverflow.ellipsis),
                  ),
                  DropdownMenuItem<String>(
                    value: 'direct',
                    child: Text('menu_mgmt.prep_direct'.tr(),
                        overflow: TextOverflow.ellipsis),
                  ),
                ],
                onChanged: (v) => setState(() => _prepStation = v ?? 'kitchen'),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: validPrinter,
                enabled: _prepStation != 'direct',
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: 'menu_mgmt.category_printer'.tr(),
                  helperText: 'menu_mgmt.category_printer_hint'.tr(),
                  helperMaxLines: 2,
                  border: const OutlineInputBorder(),
                ),
                items: [
                  DropdownMenuItem<String>(
                    value: null,
                    child: Text('menu_mgmt.default_kitchen_printer'.tr()),
                  ),
                  for (final p in widget.printers)
                    if (p['isActive'] != false)
                      DropdownMenuItem<String>(
                        value: p['id']?.toString(),
                        child: Text('${p['name']}',
                            overflow: TextOverflow.ellipsis),
                      ),
                ],
                onChanged: (v) => setState(() => _printerId = v),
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
              setState(() => _err = 'menu_mgmt.category_name_required'.tr());
              return;
            }
            Navigator.pop(context, {
              'name': name,
              'sortOrder': int.tryParse(_sort.text.trim()) ?? 0,
              'printerId': _prepStation == 'direct' ? null : validPrinter,
              'prepStation': _prepStation,
            });
          },
          icon: const Icon(Icons.check),
          label: Text('common.save'.tr()),
        ),
      ],
    );
  }
}

class _ItemFormDialog extends StatefulWidget {
  const _ItemFormDialog({
    required this.existing,
    required this.categories,
    this.initialCategoryId,
  });

  final Map<String, dynamic>? existing;
  final List<Map<String, dynamic>> categories;
  final String? initialCategoryId;

  @override
  State<_ItemFormDialog> createState() => _ItemFormDialogState();
}

class _ItemFormDialogState extends State<_ItemFormDialog> {
  static const _newCatValue = '__new_category__';
  late final TextEditingController _name;
  late final TextEditingController _price;
  late final TextEditingController _cost;
  late final TextEditingController _taxPct;
  late final TextEditingController _barcode;
  late final TextEditingController _newCatName;
  late final TextEditingController _url;
  String? _imageUrl;
  String? _categoryId;
  String _prepStation = 'inherit';
  late bool _isAvailable;
  bool _picking = false;
  String? _err;

  static String _fmtTax(int bp) {
    final v = bp / 100.0;
    if (v == v.roundToDouble()) return v.toStringAsFixed(0);
    return v.toStringAsFixed(2);
  }

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?['name']?.toString() ?? '');
    final price = (e?['price'] as num?)?.toInt() ?? 0;
    _price = TextEditingController(text: price > 0 ? Money.format(price) : '');
    _cost = TextEditingController(
        text: Money.format((e?['cost'] as num?)?.toInt() ?? 0));
    _taxPct = TextEditingController(
        text: _fmtTax((e?['taxRate'] as num?)?.toInt() ?? 1400));
    _barcode = TextEditingController(text: e?['barcode']?.toString() ?? '');
    _newCatName = TextEditingController();
    final img = e?['imageUrl']?.toString();
    _imageUrl = img;
    _url = TextEditingController(
        text: img != null && !img.startsWith('data:') ? img : '');

    final ids = widget.categories.map((c) => c['id']?.toString()).toSet();
    final candidate = e?['categoryId']?.toString() ?? widget.initialCategoryId;
    if (candidate != null && ids.contains(candidate)) {
      _categoryId = candidate;
    } else if (widget.categories.isNotEmpty) {
      _categoryId = widget.categories.first['id']?.toString();
    } else {
      _categoryId = _newCatValue;
    }
    _isAvailable = e?['isAvailable'] != false;
    final ps = e?['prepStation']?.toString();
    if (ps == 'kitchen' || ps == 'drinks' || ps == 'direct') {
      _prepStation = ps!;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    _cost.dispose();
    _taxPct.dispose();
    _barcode.dispose();
    _newCatName.dispose();
    _url.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final uri = await pickImageAsDataUri();
      if (!mounted) return;
      if (uri != null) {
        setState(() {
          _imageUrl = uri;
          _url.clear();
          _err = null;
        });
      } else {
        AppToast.error(context, 'menu_mgmt.image_error'.tr());
      }
    } catch (_) {
      if (mounted) AppToast.error(context, 'menu_mgmt.image_error'.tr());
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  InputDecoration _dec(String label, {String? hint}) => InputDecoration(
        labelText: label,
        hintText: hint,
        border: const OutlineInputBorder(),
        isDense: true,
      );

  @override
  Widget build(BuildContext context) {
    final lang = context.locale.languageCode;
    final validCat = _categoryId == _newCatValue ||
            widget.categories.any((c) => c['id']?.toString() == _categoryId)
        ? _categoryId
        : null;
    return AlertDialog(
      title: Text(widget.existing == null
          ? 'menu_mgmt.add_item'.tr()
          : 'menu_mgmt.edit_item'.tr()),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                MenuItemImage(
                  imageUrl: _imageUrl,
                  width: 96,
                  height: 96,
                  iconSize: 34,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: _picking ? null : _pickImage,
                        icon: _picking
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.upload_file),
                        label: Text('menu_mgmt.pick_image'.tr()),
                      ),
                      const SizedBox(height: 6),
                      OutlinedButton.icon(
                        onPressed: _imageUrl == null
                            ? null
                            : () => setState(() {
                                  _imageUrl = null;
                                  _url.clear();
                                }),
                        icon: const Icon(Icons.delete_outline, size: 18),
                        label: Text('menu_mgmt.remove_image'.tr()),
                      ),
                    ],
                  ),
                ),
              ]),
              const SizedBox(height: 10),
              TextField(
                controller: _url,
                decoration: _dec('menu_mgmt.image_url_label',
                    hint: 'https://... / assets/...'),
                onChanged: (v) => setState(() {
                  final t = v.trim();
                  _imageUrl = t.isEmpty ? null : t;
                }),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _name,
                decoration: _dec('menu_mgmt.item_name'.tr()),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: validCat,
                isExpanded: true,
                decoration: _dec('menu_mgmt.category'.tr()),
                items: [
                  for (final c in widget.categories)
                    DropdownMenuItem<String>(
                      value: c['id']?.toString(),
                      child: Text(
                        categoryDisplayName(
                            c['id']?.toString() ?? '', '${c['name']}', lang),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  DropdownMenuItem<String>(
                    value: _newCatValue,
                    child: Text('+ ${'menu_mgmt.add_category'.tr()}'),
                  ),
                ],
                onChanged: (v) => setState(() => _categoryId = v),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _prepStation,
                isExpanded: true,
                decoration: _dec('menu_mgmt.prep_station'.tr()),
                items: [
                  DropdownMenuItem<String>(
                    value: 'inherit',
                    child: Text('menu_mgmt.prep_inherit'.tr(),
                        overflow: TextOverflow.ellipsis),
                  ),
                  DropdownMenuItem<String>(
                    value: 'kitchen',
                    child: Text('menu_mgmt.prep_kitchen'.tr(),
                        overflow: TextOverflow.ellipsis),
                  ),
                  DropdownMenuItem<String>(
                    value: 'drinks',
                    child: Text('menu_mgmt.prep_drinks'.tr(),
                        overflow: TextOverflow.ellipsis),
                  ),
                  DropdownMenuItem<String>(
                    value: 'direct',
                    child: Text('menu_mgmt.prep_direct'.tr(),
                        overflow: TextOverflow.ellipsis),
                  ),
                ],
                onChanged: (v) => setState(() => _prepStation = v ?? 'inherit'),
              ),
              if (_categoryId == _newCatValue) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _newCatName,
                  decoration: _dec('menu_mgmt.new_category_name'.tr()),
                ),
              ],
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _price,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: _dec('menu_mgmt.price'.tr(), hint: '50.00'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _cost,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: _dec('menu_mgmt.cost'.tr(), hint: '0.00'),
                  ),
                ),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _taxPct,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: _dec('menu_mgmt.tax_pct'.tr(), hint: '14'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _barcode,
                    decoration: _dec('menu_mgmt.barcode'.tr()),
                  ),
                ),
              ]),
              const SizedBox(height: 6),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('menu_mgmt.is_available'.tr()),
                value: _isAvailable,
                onChanged: (v) => setState(() => _isAvailable = v),
              ),
              if (_err != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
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
              setState(() => _err = 'menu_mgmt.name_required'.tr());
              return;
            }
            if (_categoryId == _newCatValue &&
                _newCatName.text.trim().isEmpty) {
              setState(() => _err = 'menu_mgmt.category_name_required'.tr());
              return;
            }
            final price = Money.parseOrNull(_price.text);
            if (price == null) {
              setState(() => _err = 'menu_mgmt.error_price'.tr());
              return;
            }
            final cost =
                Money.parseOrNull(_cost.text.trim().isEmpty ? '0' : _cost.text);
            if (cost == null) {
              setState(() => _err = 'menu_mgmt.error_cost'.tr());
              return;
            }
            final rawTax = _taxPct.text.trim();
            final buf = StringBuffer();
            for (final rune in rawTax.runes) {
              if (rune >= 0x0660 && rune <= 0x0669) {
                buf.writeCharCode(0x30 + (rune - 0x0660));
              } else if (rune == 0x066B) {
                buf.write('.');
              } else {
                buf.writeCharCode(rune);
              }
            }
            final taxStr = buf.toString().replaceAll(',', '.');
            final taxPct = double.tryParse(taxStr);
            if (taxPct == null || taxPct < 0 || taxPct > 100) {
              setState(() => _err = 'menu_mgmt.error_tax'.tr());
              return;
            }
            Navigator.pop(context, {
              'categoryId': _categoryId == _newCatValue ? null : _categoryId,
              'newCategoryName': _newCatName.text.trim(),
              'name': name,
              'price': price,
              'cost': cost,
              'taxRate': (taxPct * 100).round(),
              'barcode':
                  _barcode.text.trim().isEmpty ? null : _barcode.text.trim(),
              'imageUrl': _imageUrl,
              'isAvailable': _isAvailable,
              'prepStation': _prepStation,
            });
          },
          icon: const Icon(Icons.check),
          label: Text('common.save'.tr()),
        ),
      ],
    );
  }
}

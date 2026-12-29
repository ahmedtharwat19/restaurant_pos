import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../bootstrap.dart';
import '../../core/utils/money.dart';
import '../../core/utils/toast.dart';
import '../../core/widgets/app_brand.dart';

/// إدارة المكونات الخام ووصفات الأصناف (Recipe / BOM).
/// كل صنف يمكن أن يتكون من عدة مكونات، وتُحسب تكلفة الصنف من مجموع
/// تكلفة مكونات وصفته.
class RecipeScreen extends ConsumerStatefulWidget {
  const RecipeScreen({super.key});

  @override
  ConsumerState<RecipeScreen> createState() => _RecipeScreenState();
}

class _RecipeScreenState extends ConsumerState<RecipeScreen> {
  int _tab = 0; // 0 = المكونات, 1 = الوصفات
  bool _loading = true;
  List<Ingredient> _ingredients = [];
  List<MenuItem> _menuItems = [];
  List<RecipeItem> _recipeItems = [];
  String? _selectedMenuItemId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = ref.read(databaseProvider);
    final futures = <Future<List<dynamic>>>[
      (db.select(db.ingredients)..orderBy([(t) => OrderingTerm.asc(t.name)]))
          .get(),
      (db.select(db.menuItems)..orderBy([(t) => OrderingTerm.asc(t.name)]))
          .get(),
      (db.select(db.recipeItems)).get(),
    ];
    final results = await Future.wait(futures);
    if (mounted) {
      setState(() {
        _ingredients = results[0].cast<Ingredient>();
        _menuItems = results[1].cast<MenuItem>();
        _recipeItems = results[2].cast<RecipeItem>();
        _loading = false;
      });
    }
  }

  int _ingredientCostForMenuItem(String menuItemId) {
    return _recipeItems.where((r) => r.menuItemId == menuItemId).fold<int>(0,
        (sum, r) {
      final ing = _ingredients.firstWhere(
        (i) => i.id == r.ingredientId,
        orElse: () => Ingredient(
          id: '',
          name: 'recipe.unknown'.tr(),
          unit: '',
          costPerUnit: 0,
          currentStock: 0,
          minStock: 0,
          isActive: true,
          updatedAt: DateTime.now(),
        ),
      );
      return sum + (ing.costPerUnit * r.qty);
    });
  }

  Future<void> _addIngredient() async {
    final nameCtrl = TextEditingController();
    final unitCtrl = TextEditingController(text: 'recipe.unit'.tr());
    final costCtrl = TextEditingController();
    final stockCtrl = TextEditingController();
    final minStockCtrl = TextEditingController(text: '0');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('recipe.new_ingredient'.tr()),
        content: SizedBox(
          width: 400,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: nameCtrl,
              decoration:
                  InputDecoration(labelText: 'recipe.ingredient_name'.tr()),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: unitCtrl,
              decoration: InputDecoration(labelText: 'recipe.unit_label'.tr()),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: costCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'recipe.cost_per_unit'.tr(),
                helperText: 'recipe.cost_per_unit_hint'.tr(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: stockCtrl,
              keyboardType: TextInputType.number,
              decoration:
                  InputDecoration(labelText: 'recipe.current_stock'.tr()),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: minStockCtrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'recipe.min_stock'.tr(),
                helperText: 'recipe.min_stock_example'.tr(),
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('common.cancel'.tr())),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('common.save'.tr())),
        ],
      ),
    );
    if (ok != true) return;
    final cost = Money.parseOrNull(costCtrl.text.trim());
    if (cost == null) {
      _snack('recipe.invalid_cost'.tr());
      return;
    }
    final stock = int.tryParse(stockCtrl.text.trim()) ?? 0;
    final minStock = int.tryParse(minStockCtrl.text.trim()) ?? 0;
    if (nameCtrl.text.trim().isEmpty) {
      _snack('recipe.enter_ingredient_name'.tr());
      return;
    }
    final db = ref.read(databaseProvider);
    await db.into(db.ingredients).insert(IngredientsCompanion(
          id: Value(const Uuid().v4()),
          name: Value(nameCtrl.text.trim()),
          unit: Value(unitCtrl.text.trim().isEmpty
              ? 'recipe.unit'.tr()
              : unitCtrl.text.trim()),
          costPerUnit: Value(cost),
          currentStock: Value(stock),
          minStock: Value(minStock),
          isActive: Value(true),
          updatedAt: Value(DateTime.now()),
        ));
    _snack('recipe.ingredient_added'.tr());
    await _load();
  }

  Future<void> _editIngredient(Ingredient ing) async {
    final nameCtrl = TextEditingController(text: ing.name);
    final unitCtrl = TextEditingController(text: ing.unit);
    final costCtrl = TextEditingController(text: Money.format(ing.costPerUnit));
    final stockCtrl = TextEditingController(text: '${ing.currentStock}');
    final minStockCtrl = TextEditingController(text: '${ing.minStock}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('recipe.edit_ingredient'.tr()),
        content: SizedBox(
          width: 400,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: nameCtrl,
                decoration:
                    InputDecoration(labelText: 'recipe.ingredient_name'.tr())),
            const SizedBox(height: 10),
            TextField(
                controller: unitCtrl,
                decoration:
                    InputDecoration(labelText: 'recipe.unit_short'.tr())),
            const SizedBox(height: 10),
            TextField(
              controller: costCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'recipe.cost_per_unit'.tr(),
                helperText: 'recipe.cost_per_unit_hint'.tr(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
                controller: stockCtrl,
                keyboardType: TextInputType.number,
                decoration:
                    InputDecoration(labelText: 'recipe.current_stock'.tr())),
            const SizedBox(height: 10),
            TextField(
                controller: minStockCtrl,
                keyboardType: TextInputType.number,
                decoration:
                    InputDecoration(labelText: 'recipe.min_stock_short'.tr())),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('common.cancel'.tr())),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('common.save'.tr())),
        ],
      ),
    );
    if (ok != true) return;
    final cost = Money.parseOrNull(costCtrl.text.trim());
    if (cost == null) {
      _snack('recipe.invalid_cost'.tr());
      return;
    }
    final stock = int.tryParse(stockCtrl.text.trim()) ?? 0;
    final minStock = int.tryParse(minStockCtrl.text.trim()) ?? 0;
    final db = ref.read(databaseProvider);
    await (db.update(db.ingredients)..where((t) => t.id.equals(ing.id))).write(
      IngredientsCompanion(
        name: Value(nameCtrl.text.trim()),
        unit: Value(unitCtrl.text.trim().isEmpty
            ? 'recipe.unit'.tr()
            : unitCtrl.text.trim()),
        costPerUnit: Value(cost),
        currentStock: Value(stock),
        minStock: Value(minStock),
        updatedAt: Value(DateTime.now()),
      ),
    );
    _snack('recipe.ingredient_updated'.tr());
    await _load();
  }

  Future<void> _addRecipeItem() async {
    if (_selectedMenuItemId == null) {
      _snack('recipe.select_item_first'.tr());
      return;
    }
    final ingredientCtrl = TextEditingController();
    final qtyCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('recipe.add_ingredient_recipe'.tr()),
        content: SizedBox(
          width: 400,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              decoration:
                  InputDecoration(labelText: 'recipe.ingredient_field'.tr()),
              items: _ingredients
                  .where((i) => i.isActive)
                  .map((i) => DropdownMenuItem<String>(
                        value: i.id,
                        child: Text(i.name),
                      ))
                  .toList(),
              onChanged: (v) => ingredientCtrl.text = v ?? '',
              initialValue: '',
            ),
            const SizedBox(height: 10),
            TextField(
              controller: qtyCtrl,
              keyboardType: TextInputType.number,
              decoration:
                  InputDecoration(labelText: 'recipe.required_qty'.tr()),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: notesCtrl,
              decoration:
                  InputDecoration(labelText: 'recipe.notes_optional'.tr()),
            ),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('common.cancel'.tr())),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('common.save'.tr())),
        ],
      ),
    );
    if (ok != true) return;
    final ingId = ingredientCtrl.text.trim();
    final qty = int.tryParse(qtyCtrl.text.trim()) ?? 0;
    if (ingId.isEmpty || qty <= 0) {
      _snack('recipe.select_ingredient_and_qty'.tr());
      return;
    }
    final db = ref.read(databaseProvider);
    await db.into(db.recipeItems).insert(RecipeItemsCompanion(
          id: Value(const Uuid().v4()),
          menuItemId: Value(_selectedMenuItemId!),
          ingredientId: Value(ingId),
          qty: Value(qty),
          notes: Value(
              notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim()),
        ));
    _snack('recipe.recipe_item_added'.tr());
    await _load();
  }

  Future<void> _deleteRecipeItem(RecipeItem r) async {
    final db = ref.read(databaseProvider);
    await (db.delete(db.recipeItems)..where((t) => t.id.equals(r.id))).go();
    _snack('recipe.recipe_item_deleted'.tr());
    await _load();
  }

  void _snack(String msg) {
    if (!mounted) return;
    AppToast.show(context, message: msg);
  }

  @override
  Widget build(BuildContext context) {
    // ignore: avoid_print
    print('[RECIPE_SCREEN] build');
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          const AppLogo(size: 32),
          const SizedBox(width: 10),
          Text('recipe.title'.tr()),
        ]),
        actions: [
          SegmentedButton<int>(
            segments: [
              ButtonSegment(
                  value: 0, label: Text('recipe.ingredients_tab'.tr())),
              ButtonSegment(value: 1, label: Text('recipe.recipes_tab'.tr())),
            ],
            selected: {_tab},
            onSelectionChanged: (s) => setState(() => _tab = s.first),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _tab == 0
              ? _buildIngredientsTab()
              : _buildRecipesTab(),
      floatingActionButton: _tab == 0
          ? FloatingActionButton(
              onPressed: _addIngredient,
              child: const Icon(Icons.add),
            )
          : null,
    );
  }

  Widget _buildIngredientsTab() {
    final lowStockCount = _ingredients
        .where(
            (i) => i.isActive && i.currentStock <= i.minStock && i.minStock > 0)
        .length;
    return Column(
      children: [
        if (lowStockCount > 0)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            color: const Color(0xFFFDECEA),
            child: Row(
              children: [
                const Icon(Icons.warning, color: Color(0xFFB3261E), size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'recipe.low_stock_banner'
                        .tr(namedArgs: {'count': '$lowStockCount'}),
                    style: const TextStyle(
                        color: Color(0xFFB3261E), fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: _ingredients.isEmpty
              ? Center(child: Text('recipe.no_ingredients'.tr()))
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: _ingredients.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final ing = _ingredients[i];
                    return ListTile(
                      leading: CircleAvatar(
                        child: Text(
                            '${ing.currentStock}${ing.unit.isNotEmpty ? ing.unit.substring(0, 1) : ''}'),
                      ),
                      title: Text(ing.name,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(
                        '${'recipe.unit_cost_label'.tr(namedArgs: {
                              'cost': Money.format(ing.costPerUnit)
                            })} • ${'stock.current_stock'.tr(namedArgs: {
                              'currentStock': '${ing.currentStock}',
                              'unit': ing.unit
                            })}${ing.minStock > 0 && ing.currentStock <= ing.minStock ? ' • ${'recipe.below_min'.tr()}' : ''}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (ing.minStock > 0 &&
                              ing.currentStock <= ing.minStock)
                            const Icon(Icons.warning,
                                color: Color(0xFFB3261E), size: 18),
                          IconButton(
                            icon: const Icon(Icons.edit,
                                color: Color(0xFF1F4E5F)),
                            onPressed: () => _editIngredient(ing),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete,
                                color: Color(0xFFB3261E)),
                            onPressed: () {
                              final db = ref.read(databaseProvider);
                              (db.delete(db.ingredients)
                                    ..where((t) => t.id.equals(ing.id)))
                                  .go();
                              _snack('recipe.ingredient_deleted'.tr());
                              _load();
                            },
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
        const BrandFooter(),
      ],
    );
  }

  Widget _buildRecipesTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: DropdownButtonFormField<String?>(
            decoration:
                InputDecoration(labelText: 'recipe.select_item_label'.tr()),
            items: [
              DropdownMenuItem<String?>(
                  value: null, child: Text('recipe.select_placeholder'.tr())),
              for (final m in _menuItems)
                DropdownMenuItem<String?>(value: m.id, child: Text(m.name)),
            ],
            initialValue: _selectedMenuItemId,
            onChanged: (v) => setState(() => _selectedMenuItemId = v),
          ),
        ),
        Expanded(
          child: _selectedMenuItemId == null
              ? Center(child: Text('recipe.select_item'.tr()))
              : _buildRecipeDetail(),
        ),
        const BrandFooter(),
      ],
    );
  }

  Widget _buildRecipeDetail() {
    final menuItemId = _selectedMenuItemId!;
    final menuItem = _menuItems.firstWhere((m) => m.id == menuItemId);
    final recipeForItem =
        _recipeItems.where((r) => r.menuItemId == menuItemId).toList();
    final totalCost = _ingredientCostForMenuItem(menuItemId);

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          color: const Color(0xFFF4F6F8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(menuItem.name,
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Row(
                children: [
                  _StatBox(
                      'recipe.sale_price'.tr(), Money.format(menuItem.price)),
                  _StatBox(
                      'recipe.ingredients_cost'.tr(), Money.format(totalCost)),
                  _StatBox('recipe.expected_profit'.tr(),
                      Money.format(menuItem.price - totalCost),
                      color: totalCost <= menuItem.price
                          ? const Color(0xFF2E7D5B)
                          : const Color(0xFFB3261E)),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: recipeForItem.isEmpty
              ? Center(child: Text('recipe.no_recipe'.tr()))
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: recipeForItem.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final r = recipeForItem[i];
                    final ing = _ingredients.firstWhere(
                      (x) => x.id == r.ingredientId,
                      orElse: () => Ingredient(
                        id: '',
                        name: 'recipe.deleted'.tr(),
                        unit: '',
                        costPerUnit: 0,
                        currentStock: 0,
                        minStock: 0,
                        isActive: true,
                        updatedAt: DateTime.now(),
                      ),
                    );
                    final lineCost = ing.costPerUnit * r.qty;
                    return ListTile(
                      leading: CircleAvatar(
                        child: Text('${r.qty}'),
                      ),
                      title: Text(ing.name),
                      subtitle: Text(
                        '${r.qty} ${ing.unit} • ${'recipe.branch_cost'.tr(namedArgs: {
                              'cost': Money.format(lineCost)
                            })}',
                      ),
                      trailing: IconButton(
                        icon:
                            const Icon(Icons.delete, color: Color(0xFFB3261E)),
                        onPressed: () => _deleteRecipeItem(r),
                      ),
                    );
                  },
                ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: recipeForItem.isNotEmpty ? null : _addRecipeItem,
                  icon: const Icon(Icons.add),
                  label: Text('recipe.add_first_ingredient'.tr()),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _addRecipeItem,
                  icon: const Icon(Icons.add),
                  label: Text('recipe.add_ingredient'.tr()),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatBox extends StatelessWidget {
  final String label;
  final String value;
  final Color? color;
  const _StatBox(this.label, this.value, {this.color});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFE6E9EE)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label,
                style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
            const SizedBox(height: 4),
            Text(value,
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: color ?? const Color(0xFF1F4E5F))),
          ],
        ),
      ),
    );
  }
}

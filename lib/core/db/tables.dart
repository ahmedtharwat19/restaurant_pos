import 'package:drift/drift.dart';

// Schema v1.4 - money = int piasters, tax inclusive

class Settings extends Table {
  TextColumn get key => text()();
  TextColumn get valueJson => text()();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get updatedBy => text().nullable()();

  @override
  Set<Column> get primaryKey => {key};
}

class Users extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get role => text()();
  TextColumn get pinHash => text()();
  BoolColumn get canDiscount => boolean().withDefault(const Constant(false))();
  BoolColumn get canVoid => boolean().withDefault(const Constant(false))();
  BoolColumn get canOpenDrawer =>
      boolean().withDefault(const Constant(false))();
  TextColumn get pinSalt => text().withDefault(const Constant(''))();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  IntColumn get failedAttempts => integer().withDefault(const Constant(0))();
  DateTimeColumn get lockedUntil => dateTime().nullable()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class Devices extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get role => text()();
  TextColumn get token => text().nullable()();
  TextColumn get status => text()();
  DateTimeColumn get lastSeenAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class DiningTables extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get area => text().nullable()();
  IntColumn get capacity => integer().withDefault(const Constant(4))();
  TextColumn get status => text().withDefault(const Constant('available'))();

  @override
  Set<Column> get primaryKey => {id};
}

class Categories extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get printerId => text().nullable()();

  /// Where items of this category are prepared: kitchen | drinks | direct.
  TextColumn get prepStation => text().withDefault(const Constant('kitchen'))();

  @override
  Set<Column> get primaryKey => {id};
}

class MenuItems extends Table {
  TextColumn get id => text()();
  TextColumn get categoryId => text()();
  TextColumn get name => text()();
  TextColumn get barcode => text().nullable()(); // باركود للماسح الضوئي
  TextColumn get imageUrl => text().nullable()(); // رابط/مسار صورة الصنف
  IntColumn get price => integer()();
  IntColumn get cost => integer().withDefault(const Constant(0))();
  IntColumn get taxRate => integer().withDefault(const Constant(1400))(); // bp
  BoolColumn get isAvailable => boolean().withDefault(const Constant(true))();

  /// Optional per-item station override (kitchen | drinks | direct); null = category.
  TextColumn get prepStation => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class Orders extends Table {
  TextColumn get id => text()();
  TextColumn get orderNo => text().unique()();
  TextColumn get orderType =>
      text().withDefault(const Constant('dine_in'))(); // dine_in | takeaway
  TextColumn get tableId => text().nullable()();
  TextColumn get customerLabel => text().nullable()();
  TextColumn get waiterId => text().nullable()();
  TextColumn get cashierId => text().nullable()();
  TextColumn get status =>
      text()(); // open/preparing/ready_for_pickup/picked_up/paid/cancelled
  IntColumn get subtotal => integer().withDefault(const Constant(0))();
  IntColumn get discount => integer().withDefault(const Constant(0))();
  TextColumn get discountType => text().nullable()();
  TextColumn get discountReason => text().nullable()();
  TextColumn get discountApprovedBy => text().nullable()();
  IntColumn get service => integer().withDefault(const Constant(0))();
  IntColumn get tax => integer().withDefault(const Constant(0))();
  IntColumn get total => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get closedAt => dateTime().nullable()();
  // Takeaway handover coordination & audit (all nullable — additive v9).
  TextColumn get claimedBy => text().nullable()();
  TextColumn get claimedByName => text().nullable()();
  DateTimeColumn get claimedAt => dateTime().nullable()();
  TextColumn get handedOverBy => text().nullable()();
  TextColumn get handedOverByName => text().nullable()();
  DateTimeColumn get handedOverAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class OrderItems extends Table {
  TextColumn get id => text()();
  TextColumn get orderId => text().references(Orders, #id)();
  TextColumn get menuItemId => text().references(MenuItems, #id)();
  TextColumn get nameSnapshot => text()();
  IntColumn get priceSnapshot => integer()();
  IntColumn get taxRateSnapshot => integer()(); // bp
  IntColumn get qty => integer()();
  TextColumn get notes => text().nullable()();
  IntColumn get costSnapshot => integer()
      .withDefault(const Constant(0))(); // تكلفة المكونات لهذا العنصر وقت البيع
  TextColumn get status => text().withDefault(const Constant('pending'))();
  DateTimeColumn get sentAt => dateTime().nullable()();
  DateTimeColumn get readyAt => dateTime().nullable()();
  TextColumn get servedBy => text().nullable()();
  TextColumn get servedByName => text().nullable()();
  DateTimeColumn get servedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class Payments extends Table {
  TextColumn get id => text()();
  TextColumn get orderId => text()();
  TextColumn get shiftId => text()();
  TextColumn get method => text()();
  IntColumn get amount => integer()();
  TextColumn get cashierId => text()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class Refunds extends Table {
  TextColumn get id => text()();
  TextColumn get orderId => text()();
  TextColumn get paymentId => text()();
  IntColumn get amount => integer()();
  TextColumn get method => text()();
  TextColumn get reason => text()();
  TextColumn get approvedBy => text()();
  TextColumn get shiftId => text()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class Shifts extends Table {
  TextColumn get id => text()();
  TextColumn get cashierId => text()();
  DateTimeColumn get openedAt => dateTime()();
  DateTimeColumn get closedAt => dateTime().nullable()();
  IntColumn get openingCash => integer()();
  IntColumn get expectedCash => integer().nullable()();
  IntColumn get actualCash => integer().nullable()();
  IntColumn get difference => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class CashDrops extends Table {
  TextColumn get id => text()();
  TextColumn get shiftId => text()();
  TextColumn get type => text()();
  IntColumn get amount => integer()();
  TextColumn get reason => text()();
  TextColumn get userId => text()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class Events extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get type => text()();
  TextColumn get entityId => text()();
  TextColumn get payloadJson => text()();
  TextColumn get deviceId => text().nullable()();
  TextColumn get userId => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
}

class ProcessedRequests extends Table {
  TextColumn get requestId => text()();
  TextColumn get deviceId => text()();
  TextColumn get type => text()();
  TextColumn get resultJson => text()();
  DateTimeColumn get processedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {requestId};
}

class PrintQueue extends Table {
  TextColumn get id => text()();
  TextColumn get orderId => text().nullable()();
  TextColumn get printerId => text()();
  TextColumn get kind => text()();
  TextColumn get payload => text()();
  TextColumn get status => text()();
  IntColumn get retries => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class Printers extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get type => text()();
  TextColumn get address => text().nullable()();
  TextColumn get ownerDeviceId => text()();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

class Expenses extends Table {
  TextColumn get id => text()();
  TextColumn get shiftId => text()();
  TextColumn get category => text()();
  IntColumn get amount => integer()();
  TextColumn get description => text()();
  TextColumn get recordedBy => text()();
  TextColumn get status => text().withDefault(const Constant('pending'))();
  TextColumn get approvedBy => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

// ---------------------------------------------------------------------------
// Schema v3 - جداول نظام الترخيص (مقتطف ومتكيف من PayRolls)
// ---------------------------------------------------------------------------

class LicenseTable extends Table {
  IntColumn get id => integer().withDefault(const Constant(1))();
  TextColumn get licenseJson => text()();
  TextColumn get activatedAt => text()();
  TextColumn get lastCheckDate => text()();
  IntColumn get remainingDays => integer().nullable()();
  TextColumn get rawCode => text()();
  TextColumn get integritySeal => text()();

  @override
  Set<Column> get primaryKey => {id};
}

class ActivatedDeviceTable extends Table {
  TextColumn get deviceFingerprint => text()();
  IntColumn get slotNumber => integer().withDefault(const Constant(0))();
  TextColumn get activatedAt => text()();

  @override
  Set<Column> get primaryKey => {deviceFingerprint};
}

class AppMetaTable extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

// ---------------------------------------------------------------------------
// Schema v4 - نظام التكاليف والوصفات (Recipe / BOM)
// ---------------------------------------------------------------------------

class Ingredients extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get unit =>
      text().withDefault(const Constant('جرام'))(); // جرام, قطعة, ملليلتر
  IntColumn get costPerUnit =>
      integer().withDefault(const Constant(0))(); // بالقرش لكل وحدة
  IntColumn get currentStock =>
      integer().withDefault(const Constant(0))(); // المخزون الحالي بالوحدة
  IntColumn get minStock =>
      integer().withDefault(const Constant(0))(); // حد التنبيه
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class RecipeItems extends Table {
  TextColumn get id => text()();
  TextColumn get menuItemId => text().references(MenuItems, #id)();
  TextColumn get ingredientId => text().references(Ingredients, #id)();
  IntColumn get qty => integer()(); // كمية المكون المطلوبة لصنف واحد
  TextColumn get notes => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

// ---------------------------------------------------------------------------
// Schema v5 - سجل التدقيق (Audit Log)
// ---------------------------------------------------------------------------

class AuditLogs extends Table {
  TextColumn get id => text()();
  TextColumn get action =>
      text()(); // discount, void, refund, price_change, settings_update, create_order, close_shift, etc.
  TextColumn get entityType =>
      text()(); // order, item, menu_item, setting, shift
  TextColumn get entityId => text().nullable()();
  TextColumn get userId => text()();
  TextColumn get userName => text().nullable()();
  TextColumn get oldValues => text().nullable()(); // JSON
  TextColumn get newValues => text().nullable()(); // JSON
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

// ---------------------------------------------------------------------------
// Schema v6 - التعديلات على الأصناف (Modifiers) والمخزون
// ---------------------------------------------------------------------------

class ModifierGroups extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()(); // مثال: الحجم، الإضافات، إزالة مكونات
  IntColumn get minSelection => integer().withDefault(const Constant(0))();
  IntColumn get maxSelection => integer().withDefault(const Constant(1))();
  BoolColumn get isRequired => boolean().withDefault(const Constant(false))();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class ModifierOptions extends Table {
  TextColumn get id => text()();
  TextColumn get groupId => text().references(ModifierGroups, #id)();
  TextColumn get name => text()(); // مثال: كبير، صغير، إضافة جبنة، بدون بصل
  IntColumn get priceAdjustment =>
      integer().withDefault(const Constant(0))(); // بالقرش، يمكن أن يكون سالبًا
  BoolColumn get isDefault => boolean().withDefault(const Constant(false))();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

class MenuItemModifierGroups extends Table {
  TextColumn get menuItemId => text().references(MenuItems, #id)();
  TextColumn get modifierGroupId => text().references(ModifierGroups, #id)();

  @override
  Set<Column> get primaryKey => {menuItemId, modifierGroupId};
}

class OrderItemModifiers extends Table {
  TextColumn get id => text()();
  TextColumn get orderItemId => text().references(OrderItems, #id)();
  TextColumn get modifierOptionId => text().references(ModifierOptions, #id)();
  IntColumn get priceAdjustment =>
      integer().withDefault(const Constant(0))(); // بالقرش وقت الإضافة

  @override
  Set<Column> get primaryKey => {id};
}

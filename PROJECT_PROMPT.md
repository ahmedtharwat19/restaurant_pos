# PROJECT_PROMPT — مرجع مشروع PureSip POS (للمساعد البرمجي)

هذا الملف هو "موجه المشروع" الكامل. يُستخدم لإعادة بناء سياق العمل عند Opening-session جديدة أو عند handoff بين مهمات.

---

## 1. الوصف العام

المشروع: **PureSip POS** — نظام نقاط بيع محلي أولوية (Local-First) للمطاعم.
- جهاز **Windows** يعمل كخادم/كاشير (منفذ WebSocket `8080`).
- أجهزة **Android** تتصل عبر WebSocket: ويتر، مطبخ KDS، مدير، محاسب.
- البيانات تُحفظ محليًا في **SQLite عبر Drift**؛ الخادم هو المرجع النهائي للعمليات المالية.
- الهوية: **PureSip** (`© PureSip - جميع الحقوق محفوظة`).

## 2.렇سان التقنية

| الجزء | التقنية | المسار |
|---|---|---|
| واجهة | Flutter 3.47.9 + Material 3 (`flutter/material`) | `lib/app.dart` |
| إدارة الحالة | Riverpod | `lib/bootstrap.dart` |
| قاعدة البيانات | Drift / SQLite | `lib/core/db/` |
| الاتصال | `shelf` + `shelf_web_socket` + `web_socket_channel` | `lib/core/network/` |
| الخادم المنطقي | `HostServer`: أوامر/أحداث/صلاحيات/تحقق | `lib/core/network/host_server.dart` |
| عميل غير متصل | `Outbox` لإعادة الإرسال | `lib/core/network/outbox.dart` |
| المصادقة | PIN + SHA-256 مع salt، قفل مؤقت | `lib/core/auth/auth_service.dart` |
| الترخيص | License Gate، تجربة 30 يومًا، تفعيل ملف/كود، بصمة جهاز | `lib/core/license/` |
| splash | احترافية (تدرج + تحريك + Wordmark) | `lib/features/splash/splash_screen.dart` |
| الطباعة | إيصالات + TCP 9100 | `lib/core/printing/` |
| الهوية | PureSip | `lib/core/widgets/app_brand.dart` |
| التМестنة | `easy_localization` (تصدير `intl/intl.dart` يُخفي `TextDirection` → استورد باسم `ez`) | `assets/translations/{en,ar}.json` |
| PDF | `pdf` package لتقرير Z | `lib/features/finance/finance_screen.dart` |
| التفضيلات | `shared_preferences` (theme_mode_v1) | `lib/bootstrap.dart` |

## 3. المسارات والملفات الرئيسية

- `lib/app.dart` — `RestaurantApp`: Splash → LicenseGate → MaterialApp. يدعم الوضع الليلي/الفاتح عبر `themeModeProvider`.
- `lib/main.dart` / `main_native.dart` — اختيار Host حسب `Platform.isWindows`.
- `lib/bootstrap.dart` — Providers: `databaseProvider`، `authServiceProvider`، `bootstrapStatusProvider`، `themeModeProvider` (`ThemeModeNotifier` backed by `shared_preferences` key `theme_mode_v1`).
- `lib/core/db/app_database.dart` — `AppDatabase`، `databaseProvider`، **`schemaVersion = 7`**، `onUpgrade` v3→v7، `backupTo`.
- `lib/core/db/tables.dart` — كل الجداول: `Settings`، `Users`، `Devices`، `DiningTables`، `Categories`، `MenuItems`، `Orders`، `OrderItems` (بما فيه `costSnapshot`)، `Payments`، `Refunds`، `Shifts`، `CashDrops`، `Expenses`، `Events`، `ProcessedRequests`، `PrintQueue`، `Printers`، الجداول الترخيصية (schema v3)، Schema v4: `Ingredients`، `RecipeItems`، Schema v5: `AuditLogs`، Schema v6: `ModifierGroups`، `ModifierOptions`، `MenuItemModifierGroups`، `OrderItemModifiers`. Schema v7: `MenuItems.barcode` + فهرس فريد.
- `lib/core/db/app_database.g.dart` — يُعاد توليده بـ `build_runner` (حوالي 74 مخرجات).
- `lib/core/network/host_server.dart` — `_insertItems` يقرأ `costSnapshot` + التعديلات؛ `_recalc` يضيف تعديلات السعر؛ `_deductIngredientsForOrder` يخصم المخزون عند الدفع (BOM)؛ أوامر `MOVE_TABLE`/`MERGE_TABLES`/`SPLIT_ORDER`؛ `_permitted` يحدد الصلاحيات (الرفض افتراضي، مدير فقط للجداول).
- `lib/core/auth/auth_service.dart` — `authServiceProvider`، `bootstrapStatusProvider`، `AuthService.bootstrap`.
- `lib/features/setup/bootstrap_admin_screen.dart` — إنشاء أول مدير في التشغيل الأول.
- `lib/features/setup/recipe_screen.dart` — شاشة الوصفات والمكونات (مدير/محاسب)، حقل `minStock`، تنبيه نفاذ المخزون.
- `lib/features/finance/finance_screen.dart` — الشاشة المالية بخمسة تبويبات (ملخص، قائمة الدخل، المصروفات، تدفق النقدي، تقرير Z) + مقارنة فترات + **تصدير PDF و CSV** + **تفقيط المبلغ بالحروف** في تقرير Z.
- `lib/features/pos/pos_screen.dart` — نقطة البيع، سلة مع تعديلات، دفع مقسّم، إغلاق وردية، نقل/دمج/تقسيم طاولات.
- `lib/core/utils/money.dart` — `netFromGross`، `extractTax`، `totals`، `format` (المبالغ بالقرش `int`)، و`Money.parseOrNull` لإدخال الجنيه من الواجهة مع دعم الفاصلة العشرية (`50,50`) ومفاتيح الآلة (`1,000`) والأرقام العربية.
- `lib/core/utils/amount_in_words.dart` — `AmountInWords.arabic/English` لتفقيط المبلغ بالحروف في الإيصال وتقرير Z.

## 4. قيود تقنية مهمة (لا تُكسر)

1. **PowerShell فقط** — لا تستخدم `bash`/`grep`/`sed`/`tail`/`head`. استخدم `Select-String`، `Get-Content`، `Get-ChildItem`.
2. **مُثيل Flutter واحد فقط** في كل مرة (`flutter run -d windows`) بسبب أقفال PDB/tlog.
3. **مثيل مضيف واحد فقط** على المنفذ 8080.
4. **استيراد drift** في شاشات Flutter: استخدم `import 'package:drift/drift.dart' as drift;` (تجنب تصادم `Table`/`Column`).
5. **easy_localization** يُخفي `TextDirection` — استوردها باسم `ez`، واستخدم `Directionality(textDirection: TextDirection.ltr/rtl)` من Flutter.
6. **المبالغ تُخزن بالقرش كـ `int`** (مثلاً `4500` = 45.00 ج.م)، ولا تُحسب totales في العميل — الخادم يتحقق. إدخال المستخدم في الواجهات يكون بالجنيه فقط عبر `Money.parseOrNull`.
7. **لا تُCommit ملفات `*.bak` ولا `Add-I18n.py`** (`.gitignore` يُتجاهل `*.sqlite.bak` فقط، plain `*.bak` غير مُتجاهل).
8. **لا تُقبل أي تغييرات دون تشغيل `flutter analyze lib` + `flutter test`** होना خالي من الأخطاء.
9. **لا تُعلق (comments) إلا إذا طُلب صراحة.**
10. **واجهة المستخدم بالعربية.**

## 5. أوامر التطوير والتحقق

```powershell
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter analyze lib          # يجب أن يظهر: No issues found
flutter test                 # يجب أن يمر all tests (حالياً 92/92)
flutter run -d windows       # Host/قashier
flutter run -d <android>     # عميل (ويتر/KDS/مدير/محاسب)
```

لإنشاء عميل Android: اختر الدور من شاشة إعداد الجهاز → أدخل IP جهاز Windows (المنفذ 8080) → أدخل كود الربط.

## 6. حالة العمل الحالية (آخر تحديث)

- `flutter analyze lib` → **No issues found** (تنبيهات معلوماتية فقط، لا أخطاء).
- `flutter test` → **92/92 ناجح**.
- آخر commit: `4aca58c` سابقاً؛ الدفعة الحالية تضيف تفقيط المحاسب وإصلاح فاصل الجنيه واختبارات Money.
- الميزات المنفذة والمُلتزمة:
  - نظام الترخيص، ش splash، شاشة أول مدير، الورديات، POS (دفع مقسّم).
  - المحاسبة المالية الشاملة (P&L، تدفق نقدي، مصروفات، مقارنة فترات، **تقرير Z مع تصدير PDF**).
  - وصفات ومكونات (Schema v4 + `costSnapshot`)، **خصم المخزون تلقائياً عند الدفع (BOM)**، **تنبيه نفاذ المخزون**.
  - **التعديلات على الأصناف (Schema v6)**: مجموعات تعديلات، خيارات مع تعديل سعر ديناميكي، تخزين التعديلات لكل صنف في الطلب.
  - **إدارة الطاولات المتقدمة**: نقل طلب (`MOVE_TABLE`)، دمج طاولات (`MERGE_TABLES`)، تقسيم فاتورة (`SPLIT_ORDER`).
  - **سجل التدقيق (Schema v5)**: `AuditLogs` يُسجل من قام بماذا ومتى (خصم، إلغاء، مرتجع، تعديل سعر، إغلاق وردية، إنشاء طلب).
  - **نسخ احتياطي تلقائي**: جدولة يومية (كل 24 ساعة) عبر `drift backupTo` إلى مجلد `backups/`.
  - **وضع الليلي (Dark Mode)**: تبديل via `themeModeProvider` + `shared_preferences`، محفوظ في شاشة المدير.
  - **KDS فعّال (`SET_ITEM_STATUS`)**، **ويتر فعّال (`CREATE_ORDER`)**، **واجهة مرتجع (`REFUND`) في شاشة المحاسب**، **إغلاق وردية داخل POS**.
  - **تفقيط المبلغ بالحروف** (عربي/إنجليزي) في الإيصال وتقرير Z، و**إدخال المبالغ بالجنيه** مع تخزين بالقرش، وتصدير **CSV** لتقرير Z، و`MenuItems.barcode` (Schema v7). وشاشة المحاسب تعرض إجمالي المدفوعات بالحروف، و`Money.parseOrNull` يدعم الفاصلة العشرية ومفاتيح الآلة.
- ما تبقى (عناصر بسيطة غير واجبة):
  - ✅ تم إصلاح تحميل الترجمة: `MaterialApp` في جذر التطبيق و`assets/translations/{ar,en}.json` هما المصدر الوحيد (لا `CodegenLoader`).
  - ⚠️ ملفات أيقونات PNG (`puresip_logo_48/72/144/192/512.png`) غير موجودة؛ يُستخدم SVG حالياً.
- ملفات الاختبار الجديدة: `test/modifier_commands_test.dart` (6 اختبارات)، `test/table_merge_split_test.dart` (6 اختبارات)، `test/inventory_deduction_test.dart` (3 اختبارات)، `test/amount_in_words_test.dart` (18 اختبارًا)، `test/money_test.dart` (17 اختبارًا).

## 7. توجيهات الالتزام (commit/push)

- لا تُCommit إلا بطلب صريح من المستخدم.
- استبعد `*.bak` و `Add-I18n.py` من التغييرات المرحلية (`git add` انتقائي).
- رسالة commit مختصرة وبالإنجليزية أو العربية حسب سياق التغيير.
- دفع إلى `origin/main` بعد commit.
- قبل الالتزام: `flutter analyze lib` و `flutter test` يجب أن يجتازا.

## 8. ملخص ما يُقدمه كل دور

| الدور | ما يراه |
|---|---|
| كاشير (POS) | طاولة/سفري، سلة مع تعديلات، إرسال المطبخ، دفع مقسّم، إغلاق وردية، نقل/دمج/تقسيم طاولات |
| مطبخ (KDS) | وقائع الأصناف وتغيير الحالة (`SET_ITEM_STATUS`) — واجهة جاهزة |
| ويتر | إنشاء طلبات ومتابعة — واجهة جاهزة |
| مدير | لوحة، موظفين، طاولات، إعدادات، أجهزة، مالية، وصفات، وضع الليلي |
| محاسب | المالية، قائمة الدخل، تدفق النقدي، المصروفات، المرتجعات، الوصفات |

## 9. جداول قاعدة البيانات حسب الإصدار

| الإصدار | الجداول المضافة |
|---|---|
| v1 | `Settings`, `Users`, `Devices`, `DiningTables`, `Categories`, `MenuItems`, `Orders`, `OrderItems`, `Payments`, `Refunds`, `Shifts`, `CashDrops`, `Events`, `ProcessedRequests`, `PrintQueue`, `Printers`, `Expenses` |
| v3 | `LicenseTable`, `ActivatedDeviceTable`, `AppMetaTable` |
| v4 | `Ingredients`, `RecipeItems` + `OrderItems.costSnapshot` |
| v5 | `AuditLogs` + فهارس |
| v6 | `ModifierGroups`, `ModifierOptions`, `MenuItemModifierGroups`, `OrderItemModifiers` + فهارس |
| v7 | `MenuItems.barcode` + فهرس فريد `idx_menu_items_barcode` |

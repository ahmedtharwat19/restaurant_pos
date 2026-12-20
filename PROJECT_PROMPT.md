# PROJECT_PROMPT — مرجع مشروع PureSip POS (للمساعد البرمجي)

هذا الملف هو "موجه المشروع" الكامل. يُستخدم لإعادة بناء سياق العمل عند Opening-session جديدة أو عند handoff بين مهمات.

---

## 1. الوصف العام

المشروع: **PureSip POS** — نظام نقاط بيع محلي أولوية (Local-First) للمطاعم.
- جهاز **Windows** يعمل كخادم/كاشير (منفذ WebSocket `8080`).
- أجهزة **Android** تتصل عبر WebSocket: ويتر، مطبخ KDS، مدير، محاسب.
- البيانات تُحفظ محليًا في **SQLite عبر Drift**؛ الخادم هو المرجع النهائي للعمليات المالية.
- الهوية: **PureSip** (`© PureSip - جميع الحقوق محفوظة`).

## 2.렇산 التقنية

| الجزء | التقنية | المسار |
|---|---|---|
| واجهة | Flutter 3.47.9 + Material 3 + `material_ui` | `lib/app.dart` |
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

## 3. المسارات والملفات الرئيسية

- `lib/app.dart` — `RestaurantApp`: Splash → LicenseGate → MaterialApp.
- `lib/main.dart` / `main_native.dart` — اختيار Host حسب `Platform.isWindows`.
- `lib/bootstrap.dart` — Providers: `databaseProvider`، `authServiceProvider`، `bootstrapStatusProvider`.
- `lib/core/db/app_database.dart` — `AppDatabase`، `databaseProvider` (السطر 154)، `schemaVersion = 4`، `onUpgrade` v3→v4، `backupTo`.
- `lib/core/db/tables.dart` — كل الجداول: `Settings`، `Users`، `Devices`، `DiningTables`، `Categories`، `MenuItems`، `Orders`، `OrderItems` (بما فيه `costSnapshot`)، `Payments`، `Refunds`، `Shifts`، `CashDrops`، `Expenses`، `Events`، `ProcessedRequests`، `PrintQueue`، `Printers`، الجداول الترخيصية (schema v3)، وجداول Schema v4: `Ingredients`، `RecipeItems`.
- `lib/core/db/app_database.g.dart` — يُعاد توليده بـ `build_runner` (102 مخرجات).
- `lib/core/network/host_server.dart` — `_insertItems` يقرأ `costSnapshot`؛ `_permitted` يحدد الصلاحيات (الرفض افتراضي).
- `lib/core/auth/auth_service.dart` — `authServiceProvider`، `bootstrapStatusProvider`، `AuthService.bootstrap`.
- `lib/features/setup/bootstrap_admin_screen.dart` — إنشاء أول مدير في التشغيل الأول.
- `lib/features/finance/finance_screen.dart` — الشاشة المالية بأربعة تبويبات (ملخص، قائمة الدخل، المصروفات، تدفق النقدي) + مقارنة فترات.
- `lib/features/pos/pos_screen.dart` — نقطة البيع، سلة، دفع مقسّم، إغلاق وردية.
- `lib/features/setup/recipe_screen.dart` — شاشة الوصفات والمكونات (مدير/محاسب).
- `lib/core/utils/money.dart` — `netFromGross`، `extractTax`، `totals`، `format` (المبالغ بالقرش `int`).

## 4. قيود تقنية مهمة (لا تُكسر)

1. **PowerShell فقط** — لا تستخدم `bash`/`grep`/`sed`/`tail`/`head`. استخدم `Select-String`، `Get-Content`، `Get-ChildItem`.
2. **مُثيل Flutter واحد فقط** في كل مرة (`flutter run -d windows`) بسبب أقفال PDB/tlog.
3. **مثيل مضيف واحد فقط** على المنفذ 8080.
4. **استيراد drift** في شاشات Flutter التي تستورد `material_ui`: استخدم `import 'package:drift/drift.dart' as drift;` (تجنب تصادم `Table`/`Column`).
5. **easy_localization** يُخفي `TextDirection` — استوردها باسم `ez`، واستخدم `Directionality(textDirection: TextDirection.ltr/rtl)` من Flutter.
6. **المبالغ تُخزن بالقرش كـ `int`** (مثلاً `4500` = 45.00 ج.م)، ولا تُحسب totales في العميل — الخادم يتحقق.
7. **لا تُCommit ملفات `*.bak` ولا `Add-I18n.py`** (gliatignore يُتجاهل `*.sqlite.bak` فقط، plain `*.bak` غير مُتجاهل).
8. **لا تُقبل أي تغييرات دون تشغيل `flutter analyze lib` + `flutter test`** होना خالي من الأخطاء.
9. **لا تُعلق (comments) إلا إذا طُلب صراحة.**
10. **واجهة المستخدم بالعربية.**

## 5. أوامر التطوير والتحقق

```powershell
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter analyze lib          # يجب أن يظهر: No issues found
flutter test                 # يجب أن يمر all tests (حالياً 11/11)
flutter run -d windows       # Host/قashier
flutter run -d <android>     # عميل (ويتر/KDS/مدير/محاسب)
```

لإنشاء عميل Android: اختر الدور من شاشة إعداد الجهاز → أدخل IP جهاز Windows (المنفذ 8080) → أدخل كود الربط.

## 6. حالة العمل الحالية (آخر تحديث)

- `flutter analyze lib` → **No issues found**.
- `flutter test` → **11/11 ناجح**.
- آخر commit: `4dfce92` "Add financial statements: P&L, cash flow, expense breakdown, period comparison".
- تم تنفيذ: نظام الترخيص، ش splash، شاشة أول مدير، الورديات، POS (دفع مقسّم)، المحاسبة المالية الشاملة (P&L، تدفق نقدي، مصروفات، مقارنة فترات)، وصفات ومكونات (Schema v4 + `costSnapshot`)، **KDS فعّال (`SET_ITEM_STATUS`)**، **ويتر فعّال (`CREATE_ORDER`)**، **واجهة مرتجع (`REFUND`) في شاشة المحاسب**، **إغلاق وردية داخل POS**.
- ما تبقى: لا توجد مهام وظيفية معلقة. جميع الميزات المخطط لها منجزة.
- إنشاء ملفات أيقونة PNG غير مطلوب (تُستخدم `flutter_svg` من `assets/logo/puresip_logo.svg`).

## 7. توجيهات الالتزام (commit/push)

- لا تُCommit إلا بطلب صريح من المستخدم.
- استبعد `*.bak` و `Add-I18n.py` من التغييرات المرحلية (`git add` انتقائي).
- رسالة commit مختصرة وبالإنجليزية أو العربية حسب سياق التغيير.
- دفع إلى `origin/main` بعد commit.
- قبل الالتزام: `flutter analyze lib` و `flutter test` يجب أن يجتازا.

## 8. ملخص ما يُقدمه كل دور

| الدور | ما يراه |
|---|---|
| كاشير (POS) | طاولة/سفري، سلة، إرسال المطبخ، دفع مقسّم، إغلاق وردية |
| مطبخ (KDS) | وقائع الأصناف وتغيير الحالة (`SET_ITEM_STATUS`) — واجهة جاهزة |
| ويتر | إنشاء طلبات ومتابعة — واجهة جاهزة |
| مدير | لوحة، موظفين، طاولات، إعدادات، أجهزة، مالية، وصفات |
| محاسب | المالية، قائمة الدخل، تدفق النقدي، المصروفات، المرتجعات، الوصفات |

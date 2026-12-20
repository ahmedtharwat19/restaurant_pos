# PureSip POS — نظام نقاط بيع مطعم محلي (Local-First)

نظام إدارة مطعم يعمل محليًا في الأساس (Local-First): جهاز **Windows** يعمل كخادم/كاشير، وتتصل به أجهزة **Android** (ويتر / KDS / مدير / محاسب) عبر WebSocket. البيانات تُحفظ محليًا في SQLite عبر Drift، والخادم هو المرجع النهائي لكل العمليات المالية.

الهوية الحالية: **PureSip**. الحقوق: `© PureSip - جميع الحقوق محفوظة`.

---

## المحتويات

- [ما الذي تم تنفيذه](#ما-الذي-تم-تنفيذه)
- [البنية التقنية](#البنية-التقنية)
- [التشغيل](#التشغيل)
- [سير العمل اليومي](#سير-العمل-اليومي)
- [الشاشات](#الشاشات)
- [الصلاحيات](#الصلاحيات)
- [بروتوكول الأوامر](#بروتوكول-الأوامر)
- [قواعد المال والضريبة](#قواعد-المال-والضريبة)
- [قاعدة البيانات](#قاعدة-البيانات)
- [المالية والورديات](#المالية-والورديات)
- [الطباعة](#الطباعة)
- [النسخ الاحتياطي](#النسخ-الاحتياطي)
- [الفحص والتطوير](#الفحص-والتطوير)
- [ما تبقى](#ما-تبقى)

---

## ما الذي تم تنفيذه

### واجهة واحترافية
- ثيم موحّد (ألوان/بطاقات/حقول/أزرار) في `lib/app.dart` باسم **PureSip POS**.
- لوجو قابل لإعادة الاستخدام `AppLogo` + تذييل حقوق `BrandFooter` في `lib/core/widgets/app_brand.dart`.
- ملف شعار رسمي متجهي: `assets/logo/puresip_logo.svg` (مُعلن في `pubspec.yaml`).
- تحسين شاشات الإعداد/الدخول/الربط/الوردية/الأجهزة لتكون متناسقة.

### شاشة طلب كاملة (POS)
`lib/features/pos/pos_screen.dart`:
- تصنيفات + بحث + شبكة أصناف.
- سلة مع تعديل الكمية، ملاحظات الصنف، حذف الأصناف غير المُرسلة.
- نوع الطلب: صالة (طاولة) أو سفري (اسم عميل اختياري).
- إجمالي فرعي / خصم / خدمة / ضريبة مشمولة / إجمالي.
- إرسال الطلب (`CREATE_ORDER`)، إضافة أصناف لاحقة (`ADD_ITEMS`)، خصم (`APPLY_DISCOUNT`).
- **دفع مقسّم** بعدة طرق دفع في نفس الطلب (`PAY_ORDER`) مع حساب الباقي للعميل.
- حالة الطلب/الأصناف ورسائل خطأ واضحة.

### لوحة إدارة حقيقية
`lib/features/manager/manager_screen.dart`:
- هيدر باللوجو + زر فتح نقطة البيع.
- بطاقات حالة: POS، الوردية، الأجهزة، الإعدادات، الموظفون، المالية، الطاولات.
- إجراءات سريعة لكل وحدة + رابط مباشر للتقارير.

### وحدات إدارية ومالية
- **الموظفون والصلاحيات** `lib/features/staff/staff_screen.dart`: إضافة/تعديل المستخدم، الدور، PIN، صلاحيات الخصم والإلغاء، تنشيط/إيقاف.
- **الورديات والكاشير** `lib/features/pos/shift_screen.dart`: فتح وردية برصيد افتتاحي، إغلاق برصيد فعلي، عرض آخر الورديات والفروق، دخول سريع لـ POS.
- **المالية والتقارير** `lib/features/finance/finance_screen.dart`: مبيعات/مرتجعات/مصروفات/حركات نقد، تصفية حسب الفترة، مبيعات حسب طريقة الدفع، إضافة مصروف وحركة نقد.
- **حالة الطاولات مباشرة** `lib/features/pos/tables_screen.dart`: عرض حي عبر Drift stream، تغيير الحالة عبر `SET_TABLE_STATUS`، مناطق الطاولات والبحث.

---

## البنية التقنية

| الجزء | التقنية | الملف |
|---|---|---|
| واجهة المستخدم | Flutter + Material 3 | `lib/app.dart` |
| إدارة الحالة | Riverpod | `lib/bootstrap.dart` |
| قاعدة البيانات | Drift / SQLite | `lib/core/db/` |
| اتصال الأجهزة | shelf + shelf_web_socket + web_socket_channel | `lib/core/network/` |
| الخادم المنطقي | `HostServer` (أوامر/أحداث/صلاحيات/تحقق) | `lib/core/network/host_server.dart` |
| عميل غير متصل | `Outbox` لإعادة الإرسال | `lib/core/network/outbox.dart` |
| المصادقة | PIN + SHA-256 مع salt، قفل مؤقت بعد المحاولات الفاشلة | `lib/core/auth/auth_service.dart` |
| الترخيص | License Gate، تجربة مجانية 30 يومًا، تفعيل بملف/كود، بصمة جهاز | `lib/core/license/` |
| شاشة शुरء | Splash احترافية (تدرج لوني + تحريك + Wordmark) | `lib/features/splash/splash_screen.dart` |
| الطباعة | طابعة أوامر + TCP 9100 | `lib/core/printing/` |
| الهوية | PureSip | `lib/core/widgets/app_brand.dart` |

**الفكرة الأساسية:** العميل يرسل "أمرًا"، والخادم ينفّذه ويتحقق منه ويبثّ "حدثًا". لا يثق الخادم بالحسابات القادمة من العميل.

---

## التشغيل

### المتطلبات
- Flutter SDK `>=3.3.0` (تم التحليل بـ Flutter الحالي).
- Dart SDK، Windows Desktop / Android SDK حسب الجهاز.

### الخطوات
```bash
flutter create . --platforms=windows,android   # فقط إذا لم تكن مجلدات المنصات موجودة
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter analyze lib
flutter run -d windows
```

لجهاز عميل:
```bash
flutter run -d <android-device>
```
ثم من شاشة إعداد الجهاز اختر الدور، وأدخل IP جهاز Windows (المنفذ `8080`)، ثم أدخل كود الربط الظاهر على الكاشير/المدير.

---

## سير العمل اليومي

1. **أول تشغيل:** لا يوجد مستخدم افتراضي. تظهر شاشة إنشاء أول مدير + اسم المطعم + PIN.
2. **تحديد دور الجهاز:** كاشير/مضيف Windows، شاشة شيف KDS، ويتر، مدير، محاسب.
3. **الدخول:** اسم المستخدم/المعرّف + PIN.
4. **فتح وردية:** رصيد افتتاحي نقدي → نقطة البيع.
5. **بيع:** اختيار طاولة/سفري → إضافة أصناف → إرسال للمطبخ → خصم اختياري → دفع (نقدي/بطاقة/محفظة أو مقسّم).
6. **إغلاق الوردية:** إدخال النقد الفعلي → يحسب الخادم المتوقع والفرق.
7. **المتابعة:** لوحة المدير، المالية، الطاولات، الأجهزة المعلقة.

---

## الشاشات

| الشاشة | الملف | الحالة |
|---|---|---|
| إعداد أول مدير | `features/setup/bootstrap_admin_screen.dart` | كاملة |
| اختيار دور الجهاز | `features/setup/setup_screen.dart` | كاملة |
| الاتصال بالخادم | `features/setup/connect_host_screen.dart` | كاملة |
| الربط بكود الاقتران | `features/setup/pairing_screen.dart` | كاملة |
| تسجيل الدخول | `features/auth/pin_screen.dart` | كاملة |
| لوحة المدير | `features/manager/manager_screen.dart` | كاملة (Dashboard) |
| نقطة البيع / الطلب | `features/pos/pos_screen.dart` | كاملة |
| الورديات | `features/pos/shift_screen.dart` | كاملة |
| الطاولات | `features/pos/tables_screen.dart` | كاملة |
| الموظفون | `features/staff/staff_screen.dart` | كاملة |
| المالية | `features/finance/finance_screen.dart` | كاملة (المرتجعات للعرض) |
| إعدادات المطعم | `features/manager/restaurant_settings_screen.dart` | كاملة |
| الأجهزة المعلقة | `features/manager/pending_devices_screen.dart` | كاملة |
| شاشة المطبخ KDS | `features/kds/kds_screen.dart` | هيكل/Placeholder منظّم |
| شاشة الويتر | `features/waiter/waiter_screen.dart` | هيكل/Placeholder منظّم |
| لوحة المحاسب | `features/accountant/accountant_screen.dart` | هيكل/Placeholder منظّم |

> ملاحظة: شاشات KDS/الويتر/المحاسب حالياً بواجهات منظّمة لكنها لا تنفّذ بعد أوامر التحديث/الإدخال الخاصة بها.

---

## الصلاحيات

القواعد في `_permitted` داخل `host_server.dart` (الرفض هو الافتراضي):

| العملية | المسموح |
|---|---|
| إنشاء طلب / إضافة أصناف / تغيير حالة طاولة | ويتر، كاشير، مدير |
| تحديث حالة صنف (KDS) | طباخ، kds، كاشير، مدير |
| خصم | مدير، أو كاشير بصلاحية `canDiscount` (وتحت سقف `maxDiscountPctForCashier`) |
| إلغاء/مرتجع صنف | مدير، أو كاشير بصلاحية `canVoid` |
| دفع / فتح وردية / إغلاق وردية | كاشير أو مدير |
| الموافقة على الأجهزة / إلغاؤها | كاشير أو مدير |
| إلغاء الطلب / تعديل الصنف | مدير فقط |
| مزامنة `SYNC` | أي مستخدم نشط |

كل مستخدم غير نشط أو غير موجود يُرفض.

---

## بروتوكول الأوامر

الأوامر في `lib/core/network/protocol.dart`:

`CREATE_ORDER`, `ADD_ITEMS`, `VOID_ITEM`, `SET_ITEM_STATUS`, `SET_TABLE_STATUS`, `APPLY_DISCOUNT`, `PAY_ORDER`, `CANCEL_ORDER`, `OPEN_SHIFT`, `CLOSE_SHIFT`, `UPDATE_MENU_ITEM`, `SYNC`, `DEVICE_PAIR_APPROVE`, `DEVICE_REVOKE`.

الأحداث: `ORDER_CREATED`, `ORDER_UPDATED`, `TABLE_UPDATED`, `MENU_UPDATED`, `SHIFT_UPDATED`, `PAYMENT_COMPLETED`, `REFUND_CREATED`, `PRINTER_ALERT`, `DEVICE_PAIRED`, `DEVICE_REVOKED`.

الأجهزة العميلة ترسل `requestId` ويتم تخزين النتيجة في `ProcessedRequests` لضمان عدم تكرار التنفيذ عند إعادة الإرسال.

---

## قواعد المال والضريبة

- كل المبالغ تُخزن **بالقرش** كـ `int` (مثال: `4500` = 45.00 ج.م).
- الأسعار **شاملة الضريبة** (`taxMode = inclusive`)، ونسبة الضريبة افتراضيًا `1400` نقطة أساس = 14%.
- دوال الحساب في `lib/core/utils/money.dart` (`netFromGross`, `extractTax`, `totals`, `format`).
- الإجمالي النهائي والخصم والدفع تُحسب وتُتحقق في الخادم، لا في العميل.
- الخصم لا يمكن أن يتجاوز المبلغ الفرعي، والكاشير مقيد بنسبة قابلة للضبط.
- الدفع المقسّم مسموح: عدة بنود `payments` في أمر `PAY_ORDER`؛ الخادم يرفض الدفع الأقل من الإجمالي ويحسب الباقي.

---

## قاعدة البيانات

المخطط في `lib/core/db/tables.dart` (Schema v1.4):

| الجدول | الغرض |
|---|---|
| `Settings` | إعدادات المطعم والضريبة والطابعات وحد الخصم |
| `Users` | الموظفون، الأدوار، PIN hash، الصلاحيات، حالة القفل |
| `Devices` | الأجهزة، الرموز، الحالة، آخر ظهور |
| `DiningTables` | الطاولات، المنطقة، السعة، الحالة |
| `Categories` / `MenuItems` | التصنيفات والأصناف والأسعار والضريبة |
| `Orders` / `OrderItems` | الطلبات والأصناف مع لقطة السعر/الضريبة |
| `Payments` | المدفوعات (order/shift/method/amount/cashier) |
| `Refunds` | المرتجعات المعتمدة |
| `Shifts` | الورديات، الافتتاحي، المتوقع، الفعلي، الفرق |
| `CashDrops` | سحوبات/إضافات النقد داخل الوردية |
| `Expenses` | المصروفات المرتبطة بالوردية |
| `Events` / `ProcessedRequests` | سجل الأحداث ومنع تكرار الأوامر |
| `PrintQueue` / `Printers` | قائمة مهام الطباعة ومحاولات إعادة الإرسال |

---

## المالية والورديات

- شاشة المالية تعرض: إجمالي المبيعات، عدد الطلبات، المرتجعات، المصروفات، الصافي، وتوزيع الدفع حسب الطريقة.
- إضافة مصروف/حركة نقد تتطلب وردية مفتوحة (لأن الجدول مرتبط بـ `shiftId`).
- عند إغلاق الوردية يحسب الخادم المتوقع تقريبًا:
  `الافتتاحي + نقدي - الباقي المُعطى - مرتجعات نقدية - مصروفات - سحوبات + استلامات`.
- الفرق = `الفعلي - المتوقع` ويُعرض في شاشة الورديات.
- المرتجعات مُخزّنة في `Refunds` وتظهر للمحاسب/المدير؛ إنشاء مرتجع من الواجهة ما زال في خارطة الطريق.

---

## الطباعة

- `PrintService` يحفظ كل مهمة في `PrintQueue` ويعيد المحاولة حتى 3 مرات ثم يعلام عبر `onFailed`.
- الطابعات من نوع `network` تُرسل أوامر ESC/POS عبر TCP إلى `host:port` (الافتراضي 9100).
- الإيصال يتضمن بيانات المطعم من `RestaurantInfo`، تفاصيل الطلب، المدفوعات، الباقي، وتذييل **PureSip / Powered by PureSip**.
- أوامر المطبخ (`kitchenTicket`) تدعم إرسال أصناف محددة عند الإضافة.

---

## النسخ الاحتياطي

في `lib/core/db/app_database.dart`:
```dart
await db.backupTo('/path/to/backup.sqlite.bak');
```
يقوم بـ `wal_checkpoint(TRUNCATE)` ثم `VACUUM INTO` — لا يتم نسخ الملف أثناء الكتابة. اسم الملف يجب أن ينتهي بـ `.sqlite.bak`.

---

## الفحص والتطوير

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter analyze lib
```

الحالة الحالية: `flutter analyze lib` → **No issues found**.

بنية الكود:
```
lib/
  app.dart                 ثيم PureSip والهوية العامة
  bootstrap.dart           Providers وربط الخادم/العميل
  main.dart                اختيار Host حسب Platform.isWindows
  core/
    auth/                  PIN وصلاحيات التسجيل الأولي
    db/                    الجداول + Drift + النسخ الاحتياطي
    network/               بروتوكول، خادم، عميل WebSocket، outbox
    printing/              إيصالات وطابقة الطباعة
    settings/              بيانات المطعم
    utils/                 Money
    widgets/               AppLogo وBrandFooter
  features/
    auth/ setup/           الدخول والتهيئة والربط
    manager/               Dashboard والإعدادات والأجهزة
    pos/                   الطلب، الوردية، الطاولات
    staff/ finance/        الموظفون والمالية
    kds/ waiter/ accountant/  واجهات جاهزة للتوسعة
```

---

## ما تبقى

- تفعيل KDS وويتر فعليًا بأوامر `SET_ITEM_STATUS` و`CREATE_ORDER` من تلك الشاشات.
- إضافة أمر مرتجع (`REFUND`) بدل العرض فقط.
- تقارير أعمق (ربحية الأصناف، متوسط التذكرة، ضرائب، مبيعات بالمنطقة/الطاولة).
- لوحة إغلاق وردية داخل POS مباشرة (متاحة الآن من زر "الوردية" ثم شاشة الورديات).
- إنشاء ملفات أيقونة `.png` للأجهزة من ملف SVG الرسمي عند الحاجة.

---

## الريبو

https://github.com/ahmedtharwat19/restaurant_pos

# PureSip POS — نظام نقاط بيع المطاعم والماركت

نظام نقاط بيع مكتبي (Windows) وويب وويب/موبايل للعملاء مبني بـ **Flutter**، يعمل بمعمارية **خادم مضيف واحد (Host) + عملاء متصلون عبر WebSocket**، مع قاعدة بيانات **SQLite** محلية على الخادم عبر **Drift** (`schemaVersion = 9`). الواجهة ثنائية اللغة (العربية افتراضية RTL / الإنجليزية LTR) مع تبديل فوري للغة.

> **حالة المستودع الحالية (2026-12-30):**
> - `flutter analyze lib` → **0 issues**، و`flutter test` → **153 ناجحًا، 1 متخطّى، 0 فاشل**.
> - بُني Windows Debug (`kernel_blob.bin`) وWeb (`build/web`) بنجاح بعد آخر تعديلات الكود.
> - آخر commit هو `f57b3d5` (`fix: POS dropdown width overflow in dark mode`) وفوقه `73f386b` (dark mode)، `f454505` (مفاتيح ترجمة مفقودة)، `d2b0705` و`b1f028f` (إدارة مجموعات التعديلات). كل التعديلات مودعة ومُرفعة على `origin/main`، وworking tree نظيف.
> - قاعدة البيانات الحية للتشغيل المكتبي هي `build/windows/x64/runner/Debug/resturant_databse.sqlite` (اسم الملف بحرف `resturant` كما هو فعليًا). لا تفتحها بأداة تكتب عليها أثناء العمل ولا تعدّلها يدويًا.

---

## 1. التشغيل السريع والبناء

المتطلبات: Flutter SDK (المستخدم في بيئة التطوير `D:\SDKs\flutter\flutter\bin\flutter`، الإصدار `3.47.9`)، Visual Studio مع أدوات C++ لبناء Windows، Chrome لبناء الويب.

```powershell
flutter pub get
flutter analyze lib
flutter test

# تشغيل سطح المكتب (وضع التطوير)
flutter run -d windows

# بناء Windows Debug / Release
flutter build windows --debug
flutter build windows --release

# بناء نسخة الويب التي يقدّمها الخادم المضيف
flutter build web
```

ملاحظات مهمة للبناء على Windows:

- الـ Debug executable (`build/windows/x64/runner/Debug/restaurant_pos.exe`) لا يتغير تاريخ تعديله غالبًا عند تعديل كود Dart؛ الكود الفعلي داخل `data/flutter_assets/kernel_blob.bin`. للتأكد من وصول تعديلك: أغلق كل نوافذ `restaurant_pos.exe` ثم أعد تشغيلها.
- **يجب إعادة بناء `flutter build web` بعد أي تعديل في شاشات الويب أو الترجمات**، ثم تحديث المتصفح بـ `Ctrl+F5`. الخادم يرسل ترويسة `Cache-Control: no-cache` للملفات الساكنة، لكن التبويب المفتوح يحتفظ بنسخة `main.dart.js` القديمة في الذاكرة حتى يُعاد تحميله.
- بعد `flutter build web` تحقق دائمًا من وجود `build/web/index.html` و`build/web/flutter_bootstrap.js` و`build/web/main.dart.js` معًا (حدث سابقًا أن فقد `index.html` بعد تتابع بناء Windows ثم الويب مباشرة؛ أعد `flutter build web` عند غيابه).
- لا توجد مجلدات `scripts/`؛ الأدوات موجودة في `tool/`:
  - `tool/run_qa_multi.ps1`: تشغيل اختبار متعدد العملاء مع متغير البيئة `PURESIP_TEST_MODE=1` (يرفع حدود الرخصة المؤقتة إلى 10 مستخدمين و10 أجهزة بدل القيم التجريبية المعتادة).
  - `tool/seed_server.dart` و`tool/generate_icons.md`.

### توقيع Android والـ CI

- ملف المثال `android/key.properties.example` موجود، وملف الإعداد الفعلي `android/key.properties` لا يُرفع للمستودع.
- ملف الأيقونة المتجهية `assets/logo/puresip_logo.svg`.
- خط أنابيب GitHub Actions في `.github/workflows/ci.yml` يبني APK بـ `flutter build apk --release` باستخدام الأسرار: `ANDROID_KEYSTORE_BASE64`، `ANDROID_STORE_PASSWORD`، `ANDROID_KEY_PASSWORD`، `ANDROID_KEY_ALIAS`.

---

## 2. المعمارية ونماذج الاتصال

### المكوّنات الأساسية

| المكوّن | المسار | الوظيفة |
|---|---|---|
| نقطة دخول Native | `lib/main.dart` → `lib/app.dart` | `SplashScreen` (6 ثوانٍ) → `LicenseGate` → `SetupScreen` أو `BootstrapAdminScreen` |
| نقطة دخول الويب | `lib/main_web.dart` | قراءة `?role=&host=&port=&device=&name=&token=` ثم بوابة الاقتران `_PairingGate` |
| الخادم المضيف | `lib/core/network/host_server.dart` | HTTP/WebSocket على `0.0.0.0:8080` (المسار `/ws`)، تنفيذ الأوامر، البث، الطباعة، النسخ الاحتياطي |
| عميل محلي (داخل المضيف) | `LocalClient` في `lib/core/network/` | ينفّذ الأوامر مباشرة على `HostServer` دون سوكيت خارجي |
| عميل بعيد | `WsClient` في `lib/core/network/` | اتصال WebSocket بالخادم مع إعادة اتصال و`Outbox` |
| إرسال أوامر الواجهة | `lib/core/network/ui_command.dart` | `sendUiCommand(ref, type, payload)` و`uiErrorText(raw)` لترجمة الأخطاء |

### كيف يعمل الجهاز المضيف والعملاء

- **الجهاز المضيف (Host):** يشغّل `HostServer` ويستمع على `0.0.0.0:8080`. قاعدة بياناته المحلية عبر `databaseProvider` هي نفس قاعدة الخادم الحقيقية. داخل المضيف يكون `wsClientProvider` من نوع `LocalClient`، والواجهات التي تستخدم `ws.sendCommand` أو `sendUiCommand` تعمل محليًا فورًا.
- **جهاز العميل (Client) المكتبي:** يسجل دوره `device_role` في التفضيلات، ويتصل بالخادم عبر `ConnectHostScreen` باستخدام `WsClient`. الأجهزة البعيدة يجب أن تمرّ بموافقة اقتران الجهاز (`PendingDevicesScreen` / رمز اقتران 6 أرقام صالح 5 دقائق) وربط المستخدم بالجهاز (`device_bound_user_mismatch`، والمدير مستثنى).
- **الويب:** المتصفح يفتح `http://<HOST_IP>:8080/` ويُحمّل تطبيق Flutter Web. يحفظ معرف الجهاز `web-$role-<uuid>` في `sessionStorage` تحت المفتاح `web_device_id`، ورمز الجهاز `device_token_$deviceId` في `localStorage`. أثناء وجود الجهاز في حالة `authenticated == false` تعرض بوابة `_PairingGate` رسالة انتظار/اتصال (`web.connecting` = «جار الاتصال بالكاشير...») — **هذه هي الحالة الطبيعية الوحيدة لهذه الرسالة الآن**.
- **الـ `Outbox`:** تُحفظ الأوامر المعلّقة في `SharedPreferences` بالمفتاح `outbox_v1` لإعادة إرسالها عند عودة الاتصال. مهلة انتظار استجابة الأمر 15 ثانية، وبعدها يُرجع الخطأ `timeout`.
- **بروتوكول الرسائل (`protocol.dart`):**
  - أمر: `{kind: 'command', type, requestId, deviceId, userId, payload}`.
  - الحدث/الرد: الأحداث تُبث بالشكل `{kind: 'event', type, eventId, serverTime, payload}`، والردود على الأوامر تُرجع `requestId` نفسه (تم إصلاح مسار الالتقاط العام في `HostServer._onMessage` ليُرجع `requestId` دائمًا بدل ترك الطالب ينتظر 15 ثانية).
  - `ping` كل 10 ثوانٍ، وإغلاق الاتصال الخامل بعد 30 ثانية. `requestId` المكرر يُتجاهل تنفيذه (deduplication عبر `processedRequests`).
  - عند تغير البيانات يرسل الخادم `ack` أولًا ثم يبث اللقطات/الأحداث والطباعة بشكل غير متزامن (`unawaited(_pushSnapshot())` / `_enqueuePrints()`).

### خدمة ملفات الويب من الخادم المضيف

دالة `HostServer._webRoot` تبحث عن مجلد يحتوي **كلًا من** `index.html` و`flutter_bootstrap.js` بالترتيب التالي:

1. `webRoot` الصريح الممرر للخادم.
2. `Directory.current/build/web` (مجلد العمل الحالي).
3. `exeDir/web` (بجوار `restaurant_pos.exe` في البناء المنشور).
4. الصعود حتى 6 مستويات أب في شجرة مجلدات `exeDir` وفحص `dir/web` و`dir/build/web` في كل مستوى.

بذلك يعمل الخادم حتى لو أُقلع `restaurant_pos.exe` من مجلد آخر داخل المشروع، ويقدّم أحدث `build/web`.

---

## 3. الترخيص والإقلاع واختيار الدور

### `LicenseGate` (الرخصة)

- فحص دوري كل دقيقة لحالة الرخصة.
- تجربة محلية لمدة **30 يومًا** (`_localDemoDays = 30`) مرة واحدة لكل جهاز، تُسجَّل في جدول `app_meta` وملف مرآة `.lic_mirror_restaurant_pos` داخل مجلد المستندات.
- تفعيل برخصة `.lic` (اختيار ملف أو لصق النص) مربوط ببصمة الجهاز، أو الوضع غير المحدود حسب الخطة.
- متغير البيئة `PURESIP_TEST_MODE=1` يرفع الحدود لأغراض الاختبار.

### `SetupScreen` (6 بطاقات أدوار)

البطاقات المعروضة: الكاشير (`cashier_host` على المضيف و`cashier` على غيره)، `kds`، `waiter`، `manager`، **`handover` («تسليم التيك أواي» — مضافة حديثًا)**، `accountant`.

| الموقع | سلوك الضغط على البطاقة |
|---|---|
| على المضيف (`hostServerProvider != null`) | ينتقل **مباشرة** إلى `PinScreen(targetRole: id)` **دون** حفظ `device_role` (لا يحوّل المضيف نفسه إلى عميل شبكة) |
| على جهاز غير مضيف | يحفظ `device_role = id` في التفضيلات ثم يفتح `ConnectHostScreen(targetRole: id)` |

- `ConnectHostScreen` يعالج حالة عدم توفر `WsClient` برسالة `connect.host_not_client` («هذا الجهاز هو الخادم الرئيسي ولا يحتاج اتصالًا بالشبكة»)، ويدعم تمرير `targetRole = handover` في رسالة `_hello` (ضمن القائمة البيضاء).
- `PairingScreen` يمرّر `targetRole` للأمام بعد الموافقة على الاقتران.

### تسجيل الدخول والتوجيه (`auth_gate.dart` و`pin_screen.dart`)

- قفل الـ PIN: بعد **5 محاولات فاشلة** يُقفل الحساب **5 دقائق** (`lockedUntil`). نجاح الدخول يصفّر العداد. تحديث الموظف بـ PIN غير فارغ في `StaffScreen` يصفّر القفل والمحاولات.
- `nativeLogin` يستدعي `loginByIdentifier` ثم `hostServerProvider?.bindLocalUser(u.id)` لربط المستخدم بالجلسة المحلية على المضيف.
- بعد نجاح PIN:
  - إذا كان `canOpenTarget(user.role, targetRole)` صحيحًا → `screenForTarget(targetRole)`.
  - وإلا → `screenForRole(user.role)` (مدير → `ManagerScreen`، محاسب → `AccountantScreen`، `kds`/`chef` → `KdsScreen`، `waiter` → `WaiterScreen`، `handover` → `TakeawayHandoverScreen`، وإلا `PosScreen`).
  - هذا يضمن أن المدير الذي يسجل من بطاقة «مدير» على المضيف يدخل `ManagerScreen` ولا يعلق في `PosScreen` بلا خروج.

#### مصفوفة `canOpenTarget(userRole, target)`

| الهدف (`target`) | الأدوار المسموح لها بفتحه مباشرة |
|---|---|
| `cashier_host` | `manager` أو `cashier` (يُحوَّل الهدف إلى `cashier` ثم يسمح للمدير بـ `true`) |
| `manager` | `manager` فقط (`canOpenTarget` يرجع `true` للمدير قبل `switch`، وهدف `manager` نفسه يسقط في `_ => false` لغير المدير) |
| `cashier` | `cashier` فقط |
| `kds` | `kds` أو `chef` |
| `drinks` | `kds` أو `chef` (يفتح `KdsScreen(initialStation: 'drinks')`) |
| `waiter` | `waiter` |
| `accountant` | `accountant` |
| `handover` | `handover` أو `waiter` أو `cashier` |

> ملاحظة: فتح الشاشة لا يعني توسيع صلاحيات الخادم؛ أوامر الخادم خاضعة لـ `_permitted` وربط الدور في الخادم.

#### تبديل المستخدم (`SessionActions`)

زر «تبديل المستخدم» (`auth.switch_user`) موجود في AppBar الشاشات الرئيسية. عند الضغط: `ws.logoutSession()` على `WsClient` أو `nativeUnbindLocalUser(ref)` على المضيف، ثم مسح `currentUserIdProvider` و`currentUserRoleProvider`، ثم `pushAndRemoveUntil(PinScreen())` على Native (وفي الويب تعود `_WebHome` لعرض `PinScreen`).

---

## 4. الأدوار والشاشات في الويب (`main_web.dart`)

بعد نجاح الاقتران وتسجيل الدخول على الويب، تختار `_WebHome` الشاشة هكذا:

1. إذا كان `?role=handover` في الرابط **أو** دور المستخدم في قاعدة البيانات `handover` → `TakeawayHandoverScreen`.
2. إذا كان `?role=drinks` أو `?role=bar` → `KdsScreen(initialStation: 'drinks')`.
3. وإلا حسب دور المستخدم الفعلي: `kds`/`chef` → `KdsScreen`، `accountant` → `AccountantScreen`، `cashier`/`manager` → **`WebCashierScreen` (وليس `ManagerScreen` أبدًا على الويب)**، وما عدا ذلك → `WaiterScreen` (بما فيه القيمة الافتراضية `?role=waiter` عند فتح `/` بدون باراميترات).

روابط مباشرة مفيدة (استبدل `192.168.1.203` بعنوان خادمك الفعلي):

- كاشير الويب: `http://192.168.1.203:8080/?role=cashier`
- التسليم (تيك أواي): `http://192.168.1.203:8080/?role=handover`
- شاشة المطبخ: `http://192.168.1.203:8080/?role=kds`
- شاشة البار/المشروبات: `http://192.168.1.203:8080/?role=drinks`

> انتبه: `_WebHome` توجّه بناءً على `?role` أو الدور، لكن `_permitted` في الخادم يظل الحَكَم؛ مستخدم دوره `kds` قد يرى `TakeawayHandoverScreen` عبر `?role=handover` لكن تنفيذ `handoverOrder` سيُرفض بـ `forbidden`.

---

## 5. محطات التجهيز (`prep_station`) والطباعة وKDS

القيم الثلاث المعتمدة للمحطة هي: `kitchen` («مطبخ»)، `drinks` («بار»)، `direct` («مباشر»).

### معادلة المحطة الفعّالة للصنف

```text
إذا كانت prep_station للصنف ∈ {kitchen, drinks, direct} → تُستخدم هي (override على مستوى الصنف)
وإلا إذا كانت prep_station للفئة ∈ {kitchen, drinks, direct} → تُستخدم محطة الفئة
وإلا → 'kitchen'
```

هذه المعادلة مطبّقة في الخادم (`_itemPrepStations`) وفي واجهة الكاشير (`PosScreen._loadPrepStations`) وفي شاشة KDS.

### توزيع الفئات في قاعدة البيانات الحية (بعد ترحيل v9)

| معرّف الفئة | الاسم بالعربية | الاسم بالإنجليزية | محطة الفئة | `printer_id` | عدد الأصناف |
|---|---|---|---|---|---|
| `cat_food` | طعام | Food | `kitchen` | `pr_kitchen` | 2 |
| `cat_drinks` | مشروبات | Drinks | `direct` | `NULL` | 3 |
| `cat_hot_meals` | وجبات ساخنة | Hot Meals | `kitchen` | `pr_kitchen` | 3 |
| `cat_salads` | سلطات | Salads | `kitchen` | `pr_kitchen` | 2 |
| `cat_market` | ماركت وسناكس | Market & Snacks | `direct` | `NULL` | 10 |
| `cat_juices` | عصائر | Juices | `drinks` | `NULL` | 4 (منها عصير بيتي `mk_beyti_juice` له override `direct`) |
| `cat_cigarettes` | سجائر | Cigarettes | `direct` | `NULL` | 3 |
| `cat_coffee` | قهوة | Coffee | `drinks` | `NULL` | 5 |

إجمالي الأصناف الـ 32 حسب المحطة الفعّالة:

- **`direct` = 17 صنفًا:** 10 ماركت وسناكس + 3 سجائر + كولا (`mi_cola`) + مياه (`mk_water`) + ريد بول (`mk_redbull`) من فئة المشروبات + عصير بيتي (`mk_beyti_juice`) من فئة العصائر.
- **`drinks` = 8 أصناف:** 5 قهوة + 3 عصائر فريش.
- **`kitchen` = 7 أصناف:** 2 طعام + 3 وجبات ساخنة + 2 سلطات.

### سلوك الخادم عند الإرسال والدفع والطباعة

1. عند `createOrder` أو `addItems` يحدّد الخادم لكل سطر جديد `prepStation` ويضع حالة الأصناف `direct` فورًا **`status = 'ready'` مع `readyAt`** (لا تحتاج مطبخًا ولا انتظار تحضير).
2. دالة `_enqueuePrints` تطبع أوامر المطبخ للأصناف التي تحتاج تحضيرًا فقط وتتجاوز (`continue`) أصناف `direct`، فلا تُرسل علب السجائر أو المياه/السناكس إلى طابعة المطبخ.
3. في شاشة KDS: دالة `_stationOf` ترجع `direct` للأصناف المباشرة، وشاشة KDS تعرض فقط أعمدة `kitchen` أو `drinks` → **أصناف `direct` لا تظهر أبدًا في KDS**.

### توزيع الطابعة وما تدعمه الطباعة فعليًا

- الإعدادات الحية: `kitchenPrinterId = "pr_kitchen"` (`Kitchen Printer` على `192.168.1.100:9100`) و`cashierPrinterId = "pr_cashier"` (`Cashier Printer` على `192.168.1.101:9100`). كلا الطابعتين من النوع `network` ونشطة، وترتيبهما في جدول الطابعات هو `pr_kitchen` أولًا ثم `pr_cashier`.
- **المدعوم فعليًا:** طابعات الشبكة عبر TCP على المنفذ **9100** (وظائف الطباعة تُسجَّل في `print_queue` بالحالة `pending` ثم يعالجها الخادم).
- **غير المدعوم حاليًا:** طباعة USB أو Bluetooth الفعلية (الأنواع موجودة كقيم في القوائم لكن التنفيذ الفعلي للإرسال هو شبكة TCP).
- طابعة الإيصال النهائي: `cashierPrinterId` إن كان محددًا وصالحًا، وإلا أول طابعة في الجدول (`printers.first`). لأن `pr_kitchen` تظهر أولًا في القراءة العامة للجدول، أي كود يسقط على `printers.first` بدل `cashierPrinterId` قد يطبع الإيصال على طابعة المطبخ (انظر عيوب `OrderHistoryScreen` أدناه).

### مصفوفة المحطات عبر الشاشات

| المحطة | `status` السطر عند الإدراج (`_insertItems`/`scanAddItem`) | KDS المطبخ | KDS البار | الطباعة في `_enqueuePrints` | شاشة التسليم |
|---|---|---|---|---|---|
| `kitchen` | `pending` | نعم (أعمدة جديد/قيد التحضير/جاهز/تم التسليم) | لا | إلى `cat.printerId` إن وُجد وإلا `kitchenPrinterId` (وإلا `printers.last.id` عند غياب صف الإعداد) | تظهر ضمن الجاهز بعد `ready` (أو «تسليم الآن» مع تأكيد `allowNotReady`) |
| `drinks` | `pending` | لا | نعم (بدون عمود «تم التسليم»، ويختفي السطر فور `served`) | **لا تُطبع** إلا إذا كان `cat.printerId` محددًا وغير فارغ (طابعة البار الخاصة بالفئة)؛ وإلا تكفي شاشة البار | تظهر ضمن الجاهز بعد `ready` |
| `direct` | **`ready` + `readyAt` فورًا** | لا أبدًا | لا أبدًا | لا أبدًا (`continue` قبل تجميع الطابعة) | **تظهر فورًا جاهزة للتسليم** |

> ملاحظة دقيقة: فئات `drinks` و`coffee` و`juices` لها `printer_id = NULL` حاليًا بعد ترحيل v9، أي أصناف القهوة والعصائر تظهر في شاشة البار (`drinks` KDS) دون تذكرة طباعة ما لم تُسند طابعة صريحة للفئة.

---

## 6. تسليم التيك أواي (`TakeawayHandoverScreen`)

ملف الشاشة: `lib/features/pos/takeaway_handover_screen.dart`.

### كل مداخل الشاشة (قبل وبعد إعادة تشغيل البرنامج)

1. **فورًا من المتصفح دون انتظار إعادة تشغيل أي شيء** (نسخة `build/web` الحالية تحتوي شاشة التسليم): افتح `http://192.168.1.203:8080/?role=handover` وسجّل الدخول بمستخدم صالح.
2. أيقونة AppBar غير المكتوب عليها نص في بعض الشاشات (`Icons.takeout_dining_outlined`) — موجودة في `PosScreen`، `WebCashierScreen`، و`WaiterScreen` (في `PosScreen` و`WebCashierScreen` صار بجوارها النص الصريح «تسليم التيك أواي»).
3. بطاقة «تسليم التيك أواي» (`manager.takeaway_handover`) في لوحة المدير `ManagerScreen`.
4. **بعد إغلاق وفتح `restaurant_pos.exe` الجديد:**
   - زر نصي واضح «تسليم التيك أواي» في AppBar الكاشير (`PosScreen` و`WebCashierScreen`).
   - البطاقة السادسة في شاشة اختيار الدور `SetupScreen` («تسليم التيك أواي») → تفتح `PinScreen(targetRole: 'handover')` على المضيف.
   - مستخدم دوره `handover` يُوجَّه تلقائيًا إلى `TakeawayHandoverScreen` في `screenForRole` و`screenForTarget` و`canOpenTarget` و`_hello` في الخادم و`_WebHome` في الويب.

> **مستخدمون قاعدة البيانات الحية حاليًا (5 نشطين، كلهم `canDiscount=0` و`canVoid=0`):**
> - `B001` — `Bakr` — دور `manager`
> - `B002` — `Mohamed` — دور `waiter`
> - `B003` — `Aly` — دور `kds`
> - `B004` — `Reda` — دور `cashier`
> - `B005` — `Tamer` — دور `accountant`
>
> **لا يوجد حاليًا مستخدم بدور `handover`** في القاعدة الحية. لإنشائه: من شاشة الموظفين `StaffScreen` (على المضيف) أضف موظفًا بمعرّف بصيغة أحرف كبيرة ثم أرقام مثل `B006` (النمط `^[A-Z]+[0-9]{2,}$`) واختر الدور «موظف تسليم» (`staff.role_handover`) وعيّن PIN. أو سجّل الدخول مباشرة بحساب `manager` أو `waiter` أو `cashier` لفتح الشاشة وتنفيذ التسليم فورًا — الثلاثة مصرّح لهم بأوامر `claimHandover` و`handoverOrder` و`printProforma`.

### منطق الشاشة وقواعد الخادم

- **قائمة المصدر `_allTakeaway`:** يدمج `[..._snap.openOrders, ..._snap.paidOrders]` ويزيل التكرار بالمعرف `id`، ويُبقي فقط ما كان `orderType == 'takeaway'` وحالته `open` أو `paid` — لذلك طلب الماركت المدفوع يظهر فورًا.
- **السطور النشطة `_activeLines`:** كل السطور ما عدا `status == 'cancelled'`.
- **قائمة الانتظار `_waitingOrders`:** كل طلب من `_allTakeaway` له سطر نشط واحد على الأقل وليس كل سطوره النشطة `served` (أي `lines.any((l) => l['status'] != 'served')`). الترتيب:
  1. الطلبات «المكتملة الجاهزية» `_isReady` أولًا (حيث كل سطر نشط حالته `ready` أو `served` → المجموعة `0`، وإلا `1`).
  2. داخل كل مجموعة يُرتّب حسب `createdAt` **تنازليًا (الأحدث إنشاءً أولًا)** وليس الأقدم!
- **الفلاتر الثلاثة `_visibleOrders()`:**
  - «الكل» (`filter_all`) — `_filter = 'all'` (الافتراضي): يعرض فعليًا **`_waitingOrders`** (طلبات الانتظار فقط — أي الطلبات التي لم يكتمل تسليمها بعد، وليس شاملة المُسلَّم!). والرقم بين قوسين في شريحة «الكل (N)» هو `waiting.length`.
  - «حجوزي / قيدي» (`filter_mine`): `_mineOrders` = `_waitingOrders` التي `claimedBy == currentUserId`.
  - «تم التسليم» (`filter_done`): `_doneOrders` = الطلبات من `_allTakeaway` التي `handedOverAt` غير فارغ، مرتبة حسب `handedOverAt` تنازليًا (أحدث تسليم أولًا)، **مع `.take(60)`** — حد الـ 60 طلبًا يطبّق على تبويب «تم التسليم» فقط. (ملاحظة: لأن `_doneOrders` يُبنى من `_allTakeaway`، لو تغيرت حالة الطلب مستقبلًا من `open`/`paid` إلى `closed` مثلًا سيختفي من هذا التبويب أيضًا.)
  - رسائل الفراغ حسب التبويب: `handover.empty` (الكل)، `handover.empty_mine` (حجوزي)، `handover.empty_done` (تم التسليم). وشارات الملخص العلوية `handover.summary_waiting` و`handover.summary_ready`.
- الشارات الظاهرة على البطاقة: `handover.paid` («مدفوع») أو `handover.unpaid` («غير مدفوع»)، `handover.ready_for_pickup` / `handover.preparing` حسب `_isReady`، و`claimed_by_me` أو `claimed_by` مع اسم الحاجز (و`handover.takeover` باسمه على زر الاستلام).
- **حجز الطلب (`claimHandover`) وأزراره:**
  - الزر الأول في صف الأزرار له 3 حالات: إن لم يوجد حاجز فعّال → `handover.claim` (`_claim(order)`); إن كان الحاجز هو أنا → `handover.release` (`_claim(order, release: true)` برسالة نجاح `handover.released_toast`); إن كان الحاجز زميلًا آخر لحجز ساري → `handover.takeover` باسم الحاجز (الضغط يفتح تأكيد `handover.takeover_title` و`handover.takeover_confirm` بالاسم وعند الموافقة يرسل `force: true` ورسالة نجاح `handover.claimed_toast`).
  - **مدة الحجز 15 دقيقة في الواجهة والخادم:** دالة `_freshClaimer` في الواجهة و`_handoverClaimTtl = Duration(minutes: 15)` في الخادم يعتبران الحجز لاغيًا إذا مرّ عليه 15 دقيقة أو أكثر من `claimedAt` — فلا يمنع الحجز القديم أحدًا ولا يحتاج `force` بعد انتهاء ربع الساعة.
  - على الخادم عند `release: true` (أو `claim: false`): إذا كان `claimedBy != userId` والمستخدم ليس مديرًا يرمي `not order claimer` (المدير يستطيع إلغاء حجز أي شخص).
- **تنفيذ التسليم (`handoverOrder`) — أزرار الكمية الكاملة والجزئية:**
  - زر الجاهز «تسليم الجاهز ({count})» (`handover.serve_ready` — يظهر فقط إذا `readyLines.isNotEmpty` و`unserved.isNotEmpty`): يستدعي `_handover(order)` **بدون** `itemIds` وبدون `allRemaining` → في الخادم فرع `wantedIds == null` يلتقط كل السطور غير الملغاة وغير المسلّمة ذات الحالة `ready`.
  - زر «تسليم الكل الآن» (`handover.serve_all_now` — يظهر فقط إذا `readyLines.length < unserved.length` أي توجد سطور غير جاهزة): يرسل `allRemaining: true` و`allowNotReady: true`. قبل الإرسال: إن كان الطلب محجوزًا لزميل آخر بحجز ساري يعرض تأكيد الاستلام من الزميل (`force: true`)، وإلا يعرض تأكيد التسليم غير الجاهز بعنوان `serve_all_now` ونص `confirm_not_ready_order` (ملاحظة منطق `else if` في `_handover`: عند تعدد الحجز تظهر رسالة الاستلام من الزميل ويُرسل معها أيضًا `allowNotReady: true` لأنها معاملة في الحمولة بناءً على معامل الدالة).
  - أزرار كل سطر (`_buildLineRow`): إذا كان السطر `ready` → زر `handover.serve_line` يرسل `itemIds: [line.id]` بدون `allowNotReady`؛ وإذا كان السطر غير `ready` (وغير مسلّم/ملغي) → زر `handover.serve_anyway` يرسل `itemIds: [line.id]` مع `allowNotReady: true` ويعرض تأكيد `confirm_not_ready_line` باسم الصنف (أو تأكيد سحب الحجز من زميله أولًا إن كان محجوزًا).
  - الحمولة المرسلة للخادم: `{orderId, if (itemIds != null) 'itemIds': itemIds, if (allRemaining) 'allRemaining': true, if (allowNotReady) 'allowNotReady': true, if (force) 'force': true}`.
  - منطق الأهلية في الخادم بالضبط لكل سطر من `activeUnserved` (`status != 'cancelled' && status != 'served'`):
    `(allRemaining || (wantedIds != null && wantedIds.contains(i.id)) || (wantedIds == null && i.status == 'ready')) && (i.status == 'ready' || allowNotReady)`.
    إذا كانت النتيجة فارغة يرمي `'no ready items to hand over'`.
  - قاعدة تجاوز الحجز في الخادم: `final force = pl['force'] == true || u.role == 'manager'` — أي **المدير يتجاوز فحص حجز الزملاء تلقائيًا دون الحاجة لـ `force` من الواجهة**، وغير المدير يُرفض بـ `order already claimed` إذا وُجد حجز آخر ساري.
  - الأثر على السطر: `status = 'served'` مع ختم `servedBy`/`servedByName`/`servedAt` (يعمل حتى على الطلب `paid` لأنه تسليم فيزيائي لا تعديل فاتورة)، ويُسجّل تدقيق `action: 'handover_items'`.
  - **دالة الختم والحجز التلقائي `_updateHandoverMeta(oid, ..., claimToUser: true)`:**
    - إذا كانت **كل** السطور غير الملغاة `served` (وعددها غير صفري): يكتب `handedOverBy` و`handedOverByName` و`handedOverAt` على الطلب و**يفرّغ الحجز تلقائيًا** (`claimedBy` و`claimedByName` و`claimedAt` تصبح `NULL`) → يخرج الطلب من «الكل» و«حجوزي» ويدخل «تم التسليم»، وتظهر شارات `handover.served_by` و`handover.handed_over_by` (`handover.partial_served` للتسليم الجزئي).
    - وإذا بقي أي سطر نشط غير مسلّم (تسليم جزئي): يضبط `handedOverAt = null` ويُبقي/ينقل الحجز إليك تلقائيًا (`claimToUser: true` يحدّث `claimedBy/claimedByName/claimedAt` إلى المستخدم المنفّذ) → لا يظهر الطلب في «تم التسليم» أبدًا حتى يكتمل تسليمه 100%.
  - رسالة النجاح العامة للتسليم في الشاشة هي `handover.handover_done`.
- زر «الفاتورة المؤقتة» (`handover.proforma`): **يفتح نافذة المعاينة `ProformaDialog.showForOrder` مباشرة** (مع تمرير `tableName: order['customerLabel']`، والعنوان بالشاشة يكون `order.dine_in` أو `order.takeaway`) ولا يطبع فور ضغط هذا الزر — الطباعة تتم فقط عند الضغط على زر `proforma.print` داخل النافذة (تُرسل `Cmd.printProforma` بالحمولة `{orderId}` عبر `sendUiCommand`؛ النتائج: `res['proformaQueued'] == false` → تحذير `proforma.no_printer`، نجاح مع `true` → رسالة `proforma.printed` وإغلاق النافذة، خطأ → `proforma.print_failed` بالنص `{error}`). النافذة نفسها آمنة للويب وNative ولا تستخدم `dart:io` أو Drift.
- **أمثلة حية فورية:** الطلب الحي `20261229-0001` (حالته `paid`، الإجمالي 160.00 ج.م، وفيه سطر `Marlboro Red` بكمية 2 بحالة `ready`) يظهر فورًا في فلتر «الكل» كجاهز للتسليم.

---

## 7. الكاشير الأصلي (`PosScreen`) وكاشير الويب (`WebCashierScreen`)

### `PosScreen` (Native — قراءة القوائم محليًا + أوامر عبر `ws`)

- مصادر القراءة المحلية: الفئات والأصناف (`_loadPrepStations`)، الوردية المفتوحة (`_loadShift`)، الطاولات (`_pickTable`)، إعداد `cashierPrinterId` وطابعة `_testPrint` — كلها تُقرأ من `databaseProvider` المحلي. على المضيف هذه هي قاعدة الخادم الحقيقية ومتزامنة؛ **على عميل مكتبي بعيد أو في الويب قاعدة `databaseProvider` المحلية ليست لحظية من الخادم**، لذا استخدم الشاشات عبر WS على المضيف أو استخدم `WebCashierScreen` على المتصفح.
- السلة والإضافات:
   - الضغط على الصنف يضيفه للسلة، وإن كانت له مجموعات إضافات (`menuItemModifierGroups`) يفتح حوار الإضافات `_showModifierDialog` (قراءة من القاعدة المحلية) ويُرسل `modifiers` مع السطر. **واجهة إدارة كاملة للمجموعات والأصناف والربط موجودة في `ModifierGroupsScreen`** (`lib/features/manager/modifier_groups_screen.dart`، تُفتح من لوحة المدير تحت قسم "إدارة الأصناف")، وهي مقتصرة على دور المدير، وتُدرج بيانات المجموعات في اللقطات الحية.
  - شارة محطة ملوّنة على كل سطر في السلة: «مباشر» (`pos.station_direct`) / «بار» (`pos.station_drinks`) / «مطبخ» (`pos.station_kitchen`).
  - ارتباط بصنف موجود في طلب مفتوح أو إضافات جديدة يُميَّز بعدد غير المُرسل `unsentQty`.
- الأزرار العلوية وخيارات الطاولة:
  - اختيار الطاولة/تيك أواي، «طلب جديد» (`pos.new_order`) لتفريغ السياق الحالي والبدء بطلب جديد (`_showSnack('pos.new_order_hint')`)، وزر «الطلبات المفتوحة» الذي يستدعي `Cmd.getOpenOrders` عبر `_sendCommand` لعرض الطلبات المفتوحة واسترجاع طلب للتعديل/الدفع.
  - زر عمليات الطاولة (`pos.table_ops`): نقل (`moveTable`) ودمج (`mergeTables`) وتقسيم (`splitOrder`) و`setTableStatus` — **الخادم يقصر `moveTable`/`mergeTables`/`splitOrder` على المدير فقط** وكلها ضمن أوامر الوردية الإلزامية.
- الحسابات في الواجهة (تقدير للعرض — الأرقام المعتمدة هي `_recalc` في الخادم؛ كل المبالغ أعداد صحيحة بوحدة **القرش `piasters` `int`**):

```text
_subtotal = مجموع lineTotal لكل سطور السلة
_discount = Money.parseOrNull(_discountCtrl.text.trim()) ?? 0  مقيّمًا داخل 0.._subtotal (خصم ثابت بالقرش)
_service  = (_subtotal * _servicePctBp) ~/ 10000
_gross    = _subtotal - _discount + _service
_tax (ضريبة مضمّنة داخل السعر وليست مضافة فوقه):
  taxableGross = _serviceTaxable ? _gross : (_subtotal - _discount)
  _tax = taxableGross - ((taxableGross * 10000) ~/ (10000 + _taxRateBp))
_total = _gross
```

في القاعدة الحية: `servicePct = 0`، `defaultTaxRate = 1400` (أي 14%)، `serviceTaxable = true`، والإعداد يُعرض أسفل الزر كـ «الأسعار تشمل الضريبة».

- زر الإرسال ورسائل النجاح:
  - عنوان الزر: `pos.send_order` («إرسال الطلب») إذا `_activeOrderId == null`، و`pos.send_additions` («إرسال الإضافات») لطلب قائم — وفي `WebCashierScreen` نفس المنطق (`_selectedOrder != null ? pos.send_additions : pos.send_order`).
  - الرسائل المنبثقة بعد نجاح الإرسال في `PosScreen` تعتمد على محطات سطور السلة المرسلة:
    - كل السطور `direct` → `pos.order_sent_ready`: «تم تأكيد الطلب {orderNo} — أصناف جاهزة للتسليم مباشرة (بدون مطبخ)».
    - خليط فيه `direct` مع غيره → `pos.order_sent_mixed`: «تم إرسال الطلب {orderNo} — التجهيز للمطبخ/البار، والأصناف المباشرة جاهزة للتسليم».
    - مطبخ/بار فقط → `pos.order_sent`: «تم إرسال الطلب {orderNo} للتجهيز».
  - `WebCashierScreen` يعرض عند النجاح `waiter.order_sent` = «تم إرسال الطلب».
- الدفع `_payOrder` — الحمايات بالترتيب قبل فتح نافذة الدفع:
  1. `_shift == null` → رسالة `shift.manager_shift_required` («لازم المدير يفتح الشيفت الأول قبل أي معاملة»).
  2. `_activeOrderId == null` → خطأ `pos.pay_first` («أرسل الطلب أولاً ثم قم بالدفع») — لا دفع لطلب لم يُرسل للخادم.
  3. `_hasUnsentItems` (`_cart.any((l) => l.unsentQty > 0)`) → خطأ `pos.unsent_items` («يوجد أصناف غير مُرسلة. أرسلها قبل الدفع.»).
  4. نافذة `_PaymentDialog(total: _total)` تدعم طرق `cash` و`card` و`wallet` مع إمكانية الدفع المقسّم (عدة أسطر دفع `payments: [{id: Uuid().v4(), method, amount}]`) والبقشيش/الباقي المحسوب من المدفوع.
  5. إذا كان `_discount > 0` يُرسل `applyDiscount` بـ `discountType: 'fixed'` أولًا، وإذا فشل أو أرجع `null` يتوقف الدفع فورًا ولا يُكمل `payOrder` (لا خصم محلي صامت). إذا كان `_discount == 0` لا يُرسل `applyDiscount` أصلًا.
  6. يُرسل `payOrder` وعند النجاح تظهر `ReceiptSlideDialog` بقيم `total` و`paid` و`change` (من `res['change']`) و`orderId`، ثم `_clearCart()`.
  7. **الطباعة النهائية للإيصال تتم مرة واحدة في الخادم** (`_enqueuePrints` لنوع `payOrder`) — تم حذف استدعاء الطباعة المكرر محليًا من `PosScreen._payOrder`.
- الفاتورة المؤقتة (`_showProforma` و`ProformaDialog`):
  - زر «الفاتورة المؤقتة» (`proforma.button`). إذا لم يُرسل الطلب بعد (`_activeOrderId == null`) تظهر رسالة تحذير `proforma.no_order` («أرسل الطلب أولاً لإصدار الفاتورة المؤقتة») — **تم إصلاحها لتسقط عبارة «للمطبخ» القديمة**.
  - إذا وُجد طلب مرسل: تجلب أحدث نسخة منه عبر `Cmd.getOpenOrders` (مع رجوع لبيانات الطلب من السلة الحالية إن لم يُوجد في القائمة) ثم تفتح `ProformaDialog.showForOrder` — نافذة معاينة فاتورة مؤقتة (عنوان `proforma.title` وشرح `proforma.subtitle` وشارة `proforma.not_final` أنها فاتورة مؤقتة غير نهائية، تعرض الطاولة/التيك أواي وأعمدة الصنف والكمية والإجمالي والمجموع والخصم والخدمة والضريبة المضمّنة والإجمالي النهائي مع شريط متعرج أسفل الفاتورة). زر الطباعة داخلها (`proforma.print`) يرسل `Cmd.printProforma` بالحمولة `{orderId}` عبر `sendUiCommand` ويعرض `proforma.printed` (ويغلق النافذة)، أو تحذير `proforma.no_printer` إذا عادت `proformaQueued == false`، أو `proforma.print_failed` مع نص الخطأ.
  - أمر `printProforma` في الخادم: يتحقق من `orderId` (`order not found`)، يختار طابعة الفاتورة المؤقتة من `cashierPrinterId` إن كانت ضمن الطابعات النشطة وإلا `printers.first.id`، ويُدرج مهمة `kind: 'proforma'` في `print_queue` بحالة `pending`، ويُرجع `_fullOrder(oid)` مع `proformaQueued` و`proformaJobId` لتعالجها `_enqueuePrints` فورًا.
- أيقونة الطابعة في AppBar (`_testPrint`، تلميح `pos.test_printer`) — **ليست اختبار طابعة حقيقيًا ولا `Cmd.testPrinter`!**
  - تستعلم محليًا أول صف من جدول الطلبات `db.select(db.orders)..limit(1)` وتأخذ `orders.first.id` ثم تستدعي `printSvc.enqueueReceipt(orders.first.id, _receiptPrinterId)`.
  - النتيجة: تعيد طباعة **أقدم/أول طلب في قاعدة البيانات** (قد يكون طلبًا قديمًا جدًا وليس الحالي) على طابعة `cashierPrinterId` المحلية، وتظهر رسالة `pos.test_print_sent`. أخطاؤها المحتملة: `order_history.print_service_unavailable`، `pos.test_print_no_orders`، `pos.no_receipt_printer`.
  - الاختبار الحقيقي للطابعة هو أمر `Cmd.testPrinter` (`testPrinter`) المتاح لأدوار `cashier`/`manager` والذي يشغّل `_runTestPrint` في الخادم.

### `WebCashierScreen` (كاشير المتصفح)

- يعمل بالكامل عبر اللقطات الحية (`Snapshot`) وأوامر WS (`Cmd.createOrder` و`Cmd.addItems` فقط للإرسال — لا يستدعي `payOrder` ولا `applyDiscount`!).
- يعرض الطاولات والطلبات التيك أواي والطلبات المفتوحة، ويُرسل الطلب الجديد بزر `pos.send_order` والإضافات لطلب محدد بزر `pos.send_additions` (رسالة نجاح `waiter.order_sent`).
- فيه زر «الفاتورة المؤقتة» (`proforma.button` عبر `_printProforma`) وزر «تسليم التيك أواي» النصي (`handover.title` بأيقونة `takeout_dining_outlined`).
- شريط اختصارات المدير (`manager.manager_shortcuts`) عندما يكون دور المستخدم `manager` يفتح شاشات إدارية — **احذر فتح شاشات تعتمد `databaseProvider` المحلية من المتصفح لأنها ستقرأ/تكتب قاعدة محلية فارغة داخل المتصفح بدل قاعدة الخادم** (راجع قسم «الشاشات التي تقرأ القاعدة المحلية»).

---

## 8. الخصم والمرتجعات وشروط الدفع في الخادم

### `applyDiscount` (الخادم)

- الصلاحية في `_permitted`: `manager` أو (`cashier` ولديه `canDiscount == true`). دور `waiter` أو `accountant` أو `handover` مرفوض بـ `forbidden`.
- يشترط أن تكون حالة الطلب `open` (`_requireOpen`) — تعديل الخصم على طلب `paid` أو `closed` يرمي `'order is <status>, cannot modify'` (تُعرض كنص إنجليزي خام بسبب `default: return raw` في `uiErrorText`).
- أنواع الخصم المدعومة في الكود: `fixed` (بالقرش) أو `percent` (بالنقاط الأساسية bp حيث 10000 = 100%)، والدالة `_discountType` تقبل أيضًا `complimentary` عند تمريرها. أي `percent` أكبر من 10000 أو خصم سالب أو أكبر من `subtotal` يرمي `StateError('invalid discount')` (يظهر كنص خام `'invalid discount'`).
- فحص الصلاحية والحد **لا يُعاد إلا عند تغيّر قيمة الخصم** (`if (disc != o.discount)`) — إعادة إرسال نفس الخصم لا تفشل حتى لو تغيرت صلاحية المستخدم، ولا يضرب الخصم الثابت مرتين (`fixed` يستبدل القيمة).
- حد الكاشير: إذا كان `u.role == 'cashier'` يُفحص `disc * 10000 > o.subtotal * maxBp` حيث `maxBp` من إعداد `maxDiscountPctForCashier` (افتراضي الخادم 0 عند غياب الإعداد، والقيمة الحية `1000` = **10%**). تجاوز الحد يرمي `'discount exceeds cashier limit'` وتُترجمها `uiErrorText` إلى `pos.discount_exceeds_limit`.
- الكتابة: يحدّث `discount` و`discountType` و`discountReason` و`discountApprovedBy`، ثم `_recalc` وقيد تدقيق `audit` بإجراء `discount`.

### `payOrder` في الخادم

- طرق الدفع المقبولة: `cash` و`card` و`wallet` (المدفوعات مصفوفة `{id, method, amount}` بأعداد صحيحة بالقرش).
- منع الدفع الناقص (`underpayment`): إذا كان مجموع المدفوعات أقل من الإجمالي المستحق يرمي خطأ `underpayment...` الذي تترجمه `uiErrorText` إلى `pos.underpayment` («المبلغ المدفوع أقل من الإجمالي المستحق — راجع المدفوع أو الخصم»). المبلغ الزائد يُعاد كباقٍ (`change`).
- بعد الدفع تصبح حالة الطلب `paid` ولا يُقبل فيه `addItems` أو `applyDiscount` أو `voidItem` (`_requireOpen`).

### المرتجعات (`CREATE_REFUND` مقابل زر «مرتجع» المعطوب)

- **الحقيقة في الخادم:** الأمر المعتمد هو `Cmd.createRefund` (`CREATE_REFUND`)، ويشترط:
  - الصلاحية: `manager` أو `accountant` (`_permitted`)، وداخل مجموعة أوامر الوردية الإلزامية (12 أمرًا تحتاج وردية مدير مفتوحة عبر `_activeManagerShift` — حيث يُحلّ عبر `_resolveExpenseShift` هنا).
  - الحمولة: `orderId` لطلب حالته `paid`، و`paymentId` يخص دفعة من دفعات نفس الطلب، و`amount` عدد صحيح `> 0`، و`reason` نص غير فارغ، وأن `amount <= pay.amount - sum(alreadyRefundedForPayment)`.
  - الأثر: يُنشئ سجل مرتجع ويُسجّله في التدقيق ويُطلق حدث `REFUND_CREATED` — **لكنه لا يعيد المكونات إلى المخزون ولا يغيّر حالة الطلب إلى `refunded`**.
- **العطل الموجود حاليًا في الواجهة:** شاشة المحاسب `AccountantScreen` تبعت `Cmd.refund` (القيمة `'REFUND'`) بدون `paymentId`، بينما لا يوجد `case Cmd.refund` داخل `_applyCommand` (الثابت ما زال معلنًا في `protocol.dart` لكن معالجه غير موجود). النتيجة: الخادم يرمي `unknown command REFUND` وتظهر رسالة `accountant.refund_failed` («فشل المرتجع») دائمًا.
- **لم يتم تعديل هذا الزر في جولة الإصلاحات الحالية** — موثّق هنا كعطل معروف يحتاج قرار تصميمي (إصلاح الزر ليستدعي `Cmd.createRefund` مع اختيار الدفعة والمبلغ والسبب).
- أمر `Cmd.refund` (النص `'REFUND'`) غير موجود أيضًا في مصفوفة الصلاحيات `_permitted` — وصلاحياته تسقط في `default: return false`.

---

## 9. الورديات والنقدية (`Shifts` و`CashDrops`)

### فتح وإغلاق الوردية

- `openShift` و`closeShift` في `_permitted` **مقتصرة على المدير (`manager`) فقط**، ولا تدخل ضمن الـ 12 أمرًا المشروطة بوجود وردية مفتوحة أصلًا (الوردية نفسها هي البداية/النهاية).
- `_activeManagerShift`: يُرجع أحدث وردية `closedAt IS NULL` فتحها مستخدم دوره في جدول المستخدمين `manager`. معظم الأوامر التشغيلية تشترط وجودها عبر `_requireManagerShift` (وإلا `manager shift required` التي تُترجم إلى `shift.manager_shift_required`، وفي `LocalClient` يُترجم بعضها مسبقًا إلى نص محلي).
- فتح وردية أثناء وجود وردية مفتوحة لنفس الكاشير يرمي `'cashier already has open shift'` → تُعرض كـ `shift.already_open`. والإغلاق يتحقق من: `actualCash` عدد صحيح `>= 0`، وليس `shift already closed`، ولا يغلق غيره إلا مدير (`cannot close another cashier shift`).
- `ShiftScreen` يرسل `openShift`/`closeShift` عبر `sendUiCommand` ويعرض رسالة `shift.shift_closed_detail` بالمتوقع والفعلي والفرق — **ولا يطبع تقرير Z تلقائيًا عند الإغلاق**. (وفي `PosScreen` يوجد أيضًا استدعاء `Cmd.closeShift` ضمن تدفق الوردية.)

### معادلة النقدية المتوقعة (`expected`) في `closeShift`

```text
expected = openingCash
         + مجموع المدفوعات النقدية pays[method == 'cash']
         - cashChangeGiven
         - مجموع المرتجعات النقدية refs[method == 'cash']
         - مجموع كل المصروفات (expenses — بغض النظر عن حالة الاعتماد approved أم pending!)
         - مجموع حركات النقدية ذات type == 'drop' (سحب من الدرج)
         + مجموع حركات النقدية ذات type == 'pickup' (إيداع في الدرج)

cashChangeGiven لكل طلب له دفعات داخل الوردية:
  ordPaid = مجموع كل دفعات الطلب على مستوى جميع الورديات
  إذا ordPaid > ord.total → نضيف min(ordPaid - ord.total, مجموع الدفعات النقدية لهذا الطلب داخل هذه الوردية)

difference = actualCash - expected
```

وعند الإغلاق تُحفظ `expectedCash` و`actualCash` و`difference` و`closedAt` ويُكتب قيد تدقيق `close_shift`.

### فخ نوع حركة النقدية (`cashDrops.type`)

- الخادم و`closeShift` و`Z-Report` لا يحسبون من حركات `cashDrops` إلا النوعين الحرفيين **`'drop'`** و**`'pickup'`**.
- لكن شاشة `FinanceScreen` عند إضافة حركة نقدية تكتب:

```dart
type: typeCtrl.text.trim().isEmpty ? 'finance.movement_type'.tr() : typeCtrl.text.trim()
```

أي أن الحقل **نص حر**، والقيمة الافتراضية إذا تُرك فارغًا هي ترجمة عنوان الحقل نفسه (مثل «نوع الحركة»)، **وليست `'drop'` ولا `'pickup'`**! نتيجة ذلك: الحركة تُحفظ في الجدول ولا تظهر أثرها في `expected` ولا في تقرير Z إلا إذا كتب المستخدم حرفيًا `drop` أو `pickup` (أو عدّل كود الشاشة لتكون قائمة منسدلة). هذا عطل موثّق لم يُغيَّر سلوكه بعد.

---

## 10. بروتوكول الأوامر والصلاحيات (`_permitted` و`_applyCommand`)

### كيف يدخل الأمر ويُعالج في `HostServer._onMessage`

1. استخراج النوع `type` والحمولة `payload` و`userId` و`deviceId` و`requestId`.
2. `LOGIN` يُعالج قبل `_applyCommand` (مصادقة PIN/معرف الموظف وربط الجلسة وإرجاع بيانات المستخدم).
3. ربط الجهاز بالمستخدم (`_deviceBound`): المستخدم غير المدير يجب أن يكون `userId` المُرسل مطابقًا للمستخدم المرتبط بالجهاز (وإلا `device_bound_user_mismatch` تُعرض كـ `error.no_permission`). دور `manager` مستثنى من هذا القيد.
4. `Cmd.sync` (`SYNC`) له فرع خاص قبل `_applyCommand` يستدعي `_sync(ch, lastEventId, force: true)` لإرسال اللقطة والأحداث الناقصة.
5. بقية الأوامر تدخل `_applyCommand`:
   - يوجد **36 فرع `case Cmd.`** داخل `_applyCommand` (المجموع منفذ فعليًا للأوامر: 36 + `LOGIN` + `SYNC` = **38 نوع أمر يعمل**)، و`default` يرمي `StateError('unknown command $type')`.
   - ثوابت `Cmd` في `protocol.dart` عددها **39** (38 المدعومة + `refund = 'REFUND'` غير المنفذ).
   - أحداث `Evt` في `protocol.dart` عددها **17**: `ORDER_CREATED`، `ORDER_UPDATED`، `TABLE_UPDATED`، `MENU_UPDATED`، `SHIFT_UPDATED`، `PAYMENT_COMPLETED`، `REFUND_CREATED`، `EXPENSE_UPDATED`، `SETTINGS_UPDATED`، `PRINTER_UPDATED`، `PRINTER_ALERT`، `DEVICE_PAIRED`، `DEVICE_REVOKED`، `ORDER_MOVED`، `TABLES_MERGED`، `ORDER_SPLIT`، `STOCK_UPDATED`.
6. قبل التنفيذ يُفحص `_permitted(user, type)` — والقاعدة الافتراضية **منع كل شيء (`default DENY`)**، والمستخدم غير النشط (`isActive == false`) مرفوض. المرفوض يرمي `'forbidden'` → `error.no_permission` في `uiErrorText`.

### الـ 36 أمرًا المنفذة داخل `_applyCommand` (بقيم `Cmd` الثابتة)

`CREATE_ORDER` (`createOrder`)، `ADD_ITEMS` (`addItems`)، `GET_OPEN_ORDERS` (`getOpenOrders`)، `VOID_ITEM` (`voidItem`)، `SET_ITEM_STATUS` (`setItemStatus`)، `CLAIM_HANDOVER` (`claimHandover`)، `HANDOVER_ORDER` (`handoverOrder`)، `APPLY_DISCOUNT` (`applyDiscount`)، `CANCEL_ORDER` (`cancelOrder`)، `PAY_ORDER` (`payOrder`)، `SET_TABLE_STATUS` (`setTableStatus`)، `UPDATE_MENU_ITEM` (`updateMenuItem`)، `OPEN_SHIFT` (`openShift`)، `CLOSE_SHIFT` (`closeShift`)، `CREATE_CATEGORY` (`createCategory`)، `UPDATE_CATEGORY` (`updateCategory`)، `CREATE_MENU_ITEM` (`createMenuItem`)، `CREATE_TABLE` (`createTable`)، `UPDATE_TABLE` (`updateTable`)، `UPSERT_PRINTER` (`upsertPrinter`)، `TEST_PRINTER` (`testPrinter`)، `UPDATE_SETTINGS` (`updateSettings`)، `MOVE_TABLE` (`moveTable`)، `MERGE_TABLES` (`mergeTables`)، `SPLIT_ORDER` (`splitOrder`)، `CREATE_EXPENSE` (`createExpense`)، `APPROVE_EXPENSE` (`approveExpense`)، `CREATE_REFUND` (`createRefund`)، `LOOKUP_BARCODE` (`lookupBarcode`)، `SCAN_ADD_ITEM` (`scanAddItem`)، `STOCK_IN` (`stockIn`)، `STOCK_OUT` (`stockOut`)، `OPEN_DRAWER` (`openDrawer`)، `PRINT_PROFORMA` (`printProforma`)، `DEVICE_PAIR_APPROVE` (`devicePairApprove`)، `DEVICE_REVOKE` (`deviceRevoke`).

> ملاحظتان على تفاصيل التنفيذ:
> - `OPEN_DRAWER` (`openDrawer`) ليس طباعة ولا كود فتح درج مباشر عبر المنفذ: يسجّل قيد تدقيق `open_drawer` (ليس له أي زر في الواجهة الحالية — لم يُعثر على `Cmd.openDrawer` داخل `lib/features`).
> - `voidItem` يشترط `_requireOpen` (طلب `open` فقط)، ويسمح بالإلغاء لسطر لم تتجاوز حالته `pending` أو للمدير (`printed item void: manager only` لغير المدير إذا تجاوز `pending`) ومعه `void not allowed` لغير صاحب `canVoid`. و`cancelOrder` (المسموح للمدير فقط في `_permitted`) ليس له زر في واجهة الكاشير الحالية.

### مصفوفة الصلاحيات `_permitted` حسب الدور

| الأمر | الأدوار المسموحة في `_permitted` | قيود إضافية داخل الحالة |
|---|---|---|
| `cancelOrder` | `manager` فقط | طلب مفتوح |
| `voidItem` | `manager` أو (`cashier` مع `canVoid`) | داخل الحالة يشترط أيضًا `canVoid` لغير المدير، ومنع غير المدير من إلغاء سطر تجاوز `pending` |
| `createRefund` / `approveExpense` | `manager` أو `accountant` | `createRefund` داخل الوردية الإلزامية |
| `createExpense` | `cashier` أو `manager` أو `accountant` | داخل الوردية الإلزامية |
| `createCategory` / `updateCategory` / `createMenuItem` / `updateMenuItem` / `createTable` / `updateTable` / `upsertPrinter` / `updateSettings` | `manager` فقط | — |
| `testPrinter` | `cashier` أو `manager` | يمرر عبر `_runTestPrint` |
| `devicePairApprove` / `deviceRevoke` | `cashier` أو `manager` | — |
| `createOrder` / `addItems` / `setTableStatus` / `lookupBarcode` / `scanAddItem` | `waiter` أو `cashier` أو `manager` | — |
| `moveTable` / `mergeTables` / `splitOrder` | `manager` فقط | داخل الوردية الإلزامية |
| `setItemStatus` | `chef` أو `kds` أو `waiter` أو `cashier` أو `manager` (**ليس `handover`**) | على طلب `paid` يسمح فقط بالحالة `served` |
| `claimHandover` / `handoverOrder` | `cashier` أو `manager` أو `waiter` أو `handover` | طلب `takeaway` وحالته `open` أو `paid` |
| `printProforma` | `waiter` أو `cashier` أو `manager` أو `handover` | طلب موجود |
| `applyDiscount` | `manager` أو (`cashier` مع `canDiscount`) | فحص حد `maxDiscountPctForCashier` للكاشير عند تغير الخصم |
| `payOrder` / `openDrawer` | `cashier` أو `manager` | `payOrder` داخل الوردية الإلزامية |
| `openShift` / `closeShift` | `manager` فقط | داخل الإغلاق كود يدعم إغلاق صاحب الوردية لكن `_permitted` يسبقه ويمنع غير المدير |
| `stockIn` / `stockOut` | `manager` أو `accountant` | `stockOut` يقصّ الرصيد عند الصفر |
| `sync` / `getOpenOrders` | أي مستخدم نشط (`true`) | — |
| `REFUND` (النص القديم) وأي نوع غير مذكور | **مرفوض (`false`)** | — |

### الـ 12 أمرًا المشروطة بوردية مدير مفتوحة (`shiftRequired`)

`CREATE_ORDER`، `ADD_ITEMS`، `SCAN_ADD_ITEM`، `CREATE_EXPENSE`، `CREATE_REFUND`، `PAY_ORDER`، `APPLY_DISCOUNT`، `VOID_ITEM`، `CANCEL_ORDER`، `MOVE_TABLE`، `MERGE_TABLES`، `SPLIT_ORDER` — جميعها تستدعي `_requireManagerShift` (`_activeManagerShift`) قبل التنفيذ.

**أوامر غير مشروطة بالوردية:** `openShift` و`closeShift`، `approveExpense`، `setItemStatus`، `claimHandover` و`handoverOrder`، `printProforma`، `testPrinter`، `setTableStatus`، `stockIn` و`stockOut`، إدارة القوائم/الفئات/الطاولات/الطابعات/الإعدادات، `devicePairApprove` و`deviceRevoke`، `lookupBarcode`، `getOpenOrders`، `openDrawer` (التدقيقي).

---

## 11. قاعدة البيانات (SQLite + Drift)، المسارات، والنسخ الاحتياطي

### الملفات والمسارات

- اسم ملف قاعدة البيانات: **`resturant_databse.sqlite`** (هذا هو الاسم الفعلي في الكود بحروفه).
- على نسخة سطح المكتب المنقولة (portable) بجوار الملف التنفيذي يكون المسار بجوار `restaurant_pos.exe` عند توفر نسخة محلية/وضع portable، وفي التطوير الحي المسار الفعلي هو `build/windows/x64/runner/Debug/resturant_databse.sqlite`. تحقق دائمًا من مسار قاعدة البيانات الفعلي للعملية قبل أي فحص ولا تعدّل ملف SQLite الجذر (`resturant_databse.sqlite` في جذر المستودع) ولا ملفات `.lic` أو `license_keys.txt`.
- فحص القاعدة الحية برمجيًا يجب أن يكون **للقراءة فقط فقط** عبر URI:

```python
import sqlite3
con = sqlite3.connect(r'file:D:/Projects/restaurant_pos/build/windows/x64/runner/Debug/resturant_databse.sqlite?mode=ro', uri=True)
```

- لا تطبع أبدًا قيم `pin_hash` أو `pin_salt` أو التوكنز أو مفاتيح الترخيص (`license_keys.txt`) في أي سجل أو تقرير. بيانات الموظفين المسموح عرضها في التوثيق: المعرف، الاسم، الدور، `canDiscount`، `canVoid`، `isActive`.

### المخطط `schemaVersion = 9` (ملخص الترحيلات)

| الإصدار | التغيير |
|---|---|
| v3 | جداول الترخيص |
| v4 | `Ingredients` (المكونات) و`RecipeItems` (وصفات الأصناف) وعمود `costSnapshot` في سطور الطلبات |
| v5 | `AuditLogs` (سجل التدقيق) |
| v6 | جداول الإضافات الأربعة (مجموعات الإضافات والخيارات وربطها بالأصناف وسطور الطلبات) |
| v7 | فهرس فريد جزئي على `barcode` (يسمح بتعدد قيم NULL مع عدم تكرار الباركود الفعلي) |
| v8 | عمود **`menu_items.image_url`** (`imageUrl`) لصور الأصناف كنص Data URI |
| v9 | أعمدة حجز وتسليم الطلب (`orders.claimedBy/claimedByName/claimedAt/handedOverBy/handedOverByName/handedOverAt` و`orderItems.servedBy/servedByName/servedAt`)، وعمود `categories.prepStation` (غير قابل لـ NULL افتراضي `'kitchen'`) و`menuItems.prepStation` (قابل لـ NULL للتجاوز)، مع بذر الفئات: `cat_drinks` و`cat_market` و`cat_cigarettes` → `direct`، و`cat_coffee` و`cat_juices` → `drinks`، وتصفير `printer_id` لهذه الفئات الخمس، وجعل `mk_beyti_juice` بمحطة `direct` |

### النسخ الاحتياطي والاستعادة (`app_database.dart` و`BackupRestoreScreen`)

- `backupTo(path)`:
  - يتطلب أن ينتهي المسار بالامتداد **`.sqlite.bak`** وإلا يرمي خطأ.
  - ينفّذ `PRAGMA wal_checkpoint(TRUNCATE)` ثم `VACUUM INTO` لإنتاج ملف SQLite سليم مكتمل، ويرفض الكتابة فوق ملف موجود.
- الاستعادة `restoreFrom(path)`:
  - نافذة الاختيار (`FilePicker`) تعرض المرشح `.bak` و`.sqlite` و`.sqlite3`، **لكن الدالة نفسها تشترط انتهاء المسار بـ `.sqlite.bak`** وترمي خطأ لغيره! (فخ واجهة معروف: ملف ينتهي بـ `.sqlite` يظهر في نافذة الاختيار ثم يرفض.)
  - تنشئ نسخة أمان قبل الاستبدال، تستبدل الملف، ثم تعرض الشاشة رسالة `backup.restart_required` لأن الاتصالات الحالية ما زالت ممسكة بالملف القديم — **يلزم إغلاق البرنامج وفتحه**.
- النسخ اليدوي من `BackupRestoreScreen`: يحفظ الملفات باسم `pos_YYYYMMDD_HHmm.sqlite.bak` داخل مجلد `<ApplicationDocuments>/backups/`.
- **النسخ الاحتياطي التلقائي (`_startAutoBackup` في `HostServer`):**
  - يعمل عبر `Timer.periodic(Duration(hours: 24), ...)`، ويحفظ الملف باسم `pos_backup_YYYYMMDD_HHmm.sqlite.bak` داخل `<ApplicationDocuments>/backups/`.
  - **ملاحظة واقعية تخالف التعليق داخل الكود:** يوجد تعليق يوحي بأن أول نسخة تعمل بعد دقيقة واحدة من الإقلاع، لكن التنفيذ الفعلي لا ينشئ أي مؤقت دقيقة — **أول نسخة احتياطية تلقائية تتم بعد مرور 24 ساعة كاملة من استمرار تشغيل الخادم**.

---

## 12. أين تُحفظ صور الأصناف وكيف تُضاف؟

**الصور لا تُحفظ كملفات `.png` منفصلة على القرص.** تُحفظ كنص **PNG Data URI** بصيغة:

```text
data:image/png;base64,iVBORw0KGgoAAA...
```

داخل العمود **`menu_items.image_url`** في ملف قاعدة البيانات نفسه (`resturant_databse.sqlite`).

### مسار الإضافة والضغط (`MenuItemsScreen` + `image_helper.dart`)

1. في شاشة إدارة الأصناف `MenuItemsScreen` (التي تعمل بأوامر WS وتُفتح من لوحة المدير) يختار المدير الصنف ويضغط زر الصورة.
2. تُستدعى `pickImageAsDataUri()` من `lib/core/utils/image_helper.dart`:
   - تفتح `FilePicker.pickFiles(type: FileType.image)`.
   - `compressImageBytes` يعيد ترميز الصورة بصيغة PNG بحجم مربع/أبعاد مقيدة بحد أقصى للضلع الأكبر: يجرّب **256px** ثم **192px** ثم **144px** حتى يصبح الحجم `<= 260*1024` بايت (~260KB) (عند 144px يرجع الناتج).
   - `encodePngDataUri` يحول البايتات إلى سلسلة `data:image/png;base64,...`.
   - بديل الاحتياط (fallback): إذا تعذر ضغط PNG بالمسار المعتاد وكانت البايتات الخام `<= 200*1024` بايت يُرجعها كـ base64 data URI، وإلا يُرجع `null`.
3. عند الحفظ يُرسل الأمر `createMenuItem` أو `updateMenuItem` (صلاحية `manager` فقط في `_permitted` ودون شرط وردية).
4. في الخادم يمر النص على `_cleanImageUrl`:
   - بعد إزالة الفراغات يجب ألا يكون فارغًا وأن يكون طوله **أقل من أو يساوي 900,000 حرف**، وإلا يرمي `'invalid image'` التي تترجمها `uiErrorText` إلى `menu_mgmt.image_error`.
   - دالة الخادم لا تفحص بادئة `data:image` بنفسها، لكن دالة العرض `decodeDataUri` تشترط `startsWith('data:image')` لعرضها.
5. العرض في الواجهة عبر `decodeDataUri(imageUrl)` وودجت `MenuItemImage` (واللقطات المرسلة للعملاء تتضمن الحقل `imageUrl`).
6. **النسخ الاحتياطي والمزامنة:** لأن الصورة عمود داخل SQLite فهي تدخل تلقائيًا في نسخ `.sqlite.bak` وتُستعاد مع القاعدة، وتنتقل في لقطات المزامنة للعملاء — لا حاجة لنسخ مجلد صور منفصل.

---

## 13. دليل بقية الشاشات حسب الدور

### المدير (`ManagerScreen` — `manager_screen.dart`)

- لوحة تحكم تعتمد على القراءات المحلية (`databaseProvider` / اللقطات) لحساب مؤشرات KPI: المبيعات الصافية (`kpi_net_sales`)، الطلبات المفتوحة (`kpi_open_orders`)، الطاولات (`kpi_tables`)، حالة الوردية (`kpi_shift` — مفتوحة/مغلقة)، الأجهزة المعلّقة (`kpi_pending_devices`).
- بطاقات الإجراءات السريعة (`quick_actions`): فتح نقطة البيع (`open_pos` → `PosScreen`)، الورديات (`shifts` → `ShiftScreen`)، الموظفون (`staff.title` → `StaffScreen`)، الأصناف (`menu_mgmt.title` → `MenuItemsScreen`)، الطاولات (`tables.title` → `TablesScreen`)، الفواتير/سجل الطلبات (`order_history.title` → `OrderHistoryScreen`)، الإعدادات (`settings.title` → `RestaurantSettingsScreen`)، الطابعات/الأجهزة والأجهزة المعلّقة (`PendingDevicesScreen`)، المالية (`finance.title` → `FinanceScreen`)، التكاليف والوصفات (`manager.costs_card_title` → `RecipeScreen`)، النسخ الاحتياطي والاستعادة (`manager.backup_restore_title` → `BackupRestoreScreen`)، المزامنة المركزية (`central.title` → `CentralSyncScreen`)، شاشة الشيف KDS والبار (`kds.drinks_title`)، وبطاقة **«تسليم التيك أواي»** (`manager.takeaway_handover` → `TakeawayHandoverScreen`).
- تفعيل/حالة الترخيص (الخطة، الأجهزة، المستخدمون، الأيام المتبقية أو غير محدود)، تبديل الوضع الليلي (**مُطبَّق فعلًا** عبر `ThemeModeNotifier` في `bootstrap.dart`، مفتاح التفضيل `theme_mode_v1` بقيم `light`/`dark`/`system`، ومفتاح `Switch` في `ManagerScreen._toggleTheme` مع `manager.dark_mode`، ولون البذرة `0xFF1F4E5F` في `app.dart`؛ شاشات `PosScreen` و`WebCashierScreen` مُحوَّلة بالكامل للألوان المستندة للسمة (`Theme.of(context).colorScheme`) وتستجيب للوضع الليلي على المضيف والويب على حد سواء)، وشارة وضع الاختبار المحلي عند `PURESIP_TEST_MODE`.
- تنبيه بنيوي: أجزاء من لوحة المدير وبعض الشاشات المفتوحة منها تقرأ من `databaseProvider` المحلي؛ على المضيف هي مباشرة ودقيقة، أما على متصفح الويب فتقرأ SQLite محليًا داخل المتصفح لا قاعدة الخادم. **لإدارة النظام افتح `restaurant_pos.exe` على المضيف** — وعلى الويب مع دور `manager` ستدخل أصلًا إلى `WebCashierScreen` (الكاشير) لا `ManagerScreen`.

### الموظفون (`StaffScreen` — `staff_screen.dart`)

- **تقرأ وتكتب مباشرة على `databaseProvider` المحلي** (ليست أوامر WS) → تعمل بشكل صحيح على **جهاز المضيف فقط**.
- معرف الموظف (الكود) إلزامي ويطابق التعبير النمطي **`^[A-Z]+[0-9]{2,}$`** (أحرف إنجليزية كبيرة متبوعة برقمين على الأقل، مثل `B001`).
- الأدوار المتاحة: `manager`، `cashier`، `waiter`، `kds`، `accountant`، **`handover` («موظف تسليم» عبر `staff.role_handover`)** (ويدعم النظام دور `chef` كمكافئ لـ `kds` في شاشة الشيف).
- PIN: الحقل الفارغ عند تعديل موظف قائم **يُبقي PIN القديم كما هو دون تغيير**؛ إدخال PIN جديد غير فارغ يحسب hash جديدًا و**يصفّر قفل المحاولات (`lockedUntil`) وعداد المحاولات**.
- علامتا صلاحية `canDiscount` (السماح بالخصم) و`canVoid` (السماح بإلغاء الأصناف) و`isActive` — كما ذكرنا كل المستخدمين الحاليين الخمسة لديهم `canDiscount=0` و`canVoid=0`؛ ومعنى ذلك أنه حتى الكاشير الحالي `Reda` (`B004`) **لن يستطيع تطبيق أي خصم** قبل تفعيل `canDiscount` من شاشة الموظفين (وعندها يسري حد 10% `maxDiscountPctForCashier`).

### إدارة الأصناف والإعدادات والأجهزة والنسخ والمزامنة

- `MenuItemsScreen`: تعمل بالكامل عبر أوامر WS (`createMenuItem`، `updateMenuItem`، `createCategory`، `updateCategory` — كلها `_permitted` للمدير فقط، غير مشروطة بالوردية) وقراءة من اللقطة (`_snap`).
  - **حوار الصنف (`_ItemFormDialog`):** يدعم الاسم (`item_name` / `name_required`)، الفئة (`category` — ويمكن اختيار «+ إضافة فئة» `_newCatValue` فتُنشأ الفئة تلقائيًا قبل حفظ الصنف ويُستبدل `categoryId` بمعرّفها الجديد من `catRes['id']`)، السعر (`price` → `menu_mgmt.error_price` عند الخطأ)، التكلفة (`cost` → `error_cost`)، الضريبة % (`tax_pct` → تُرسل في الحمولة كـ `taxRate` وعند خطئها `error_tax`)، الباركود (`barcode` — اختياري، وتفرده مفروض بفهرس v7 ورسالة `barcode_exists`)، الصورة (`imageUrl` وزرا `pick_image`/`change_image` و`remove_image`)، التوفر (`isAvailable` / `is_available` أو `unavailable`)، ومحطة التجهيز (`prep_station` بأربعة خيارات في القائمة: **`'inherit'` («وراثة من الفئة» `prep_inherit`)**، و`'kitchen'` (`prep_kitchen`)، و`'drinks'` (`prep_drinks`)، و`'direct'` (`prep_direct`) — مع نص مساعد `prep_station_hint`، وتُرسل في الحمولة كـ `'prepStation': res['prepStation']`؛ وعلى مستوى الصنف `NULL` مسموح في الخادم ليرث محطة الفئة). الحمولة الكاملة عند الحفظ: `{categoryId, name, price, cost, taxRate, barcode, imageUrl, isAvailable, prepStation}` ويُضاف `'id'` عند التعديل. رسالة النجاح `menu_mgmt.item_saved`.
  - **إجراءات سريعة على بطاقة الصنف دون فتح الحوار:** مفتاح تبديل التوفر `_toggleAvailable` يرسل `updateMenuItem` بـ `{'id', 'isAvailable'}`, وزر تغيير الصورة السريع `_quickPickImage` يستدعي `pickImageAsDataUri()` مباشرة ثم `updateMenuItem` بـ `{'id', 'imageUrl'}` ورسالة نجاح `menu_mgmt.image_updated` (أو `menu_mgmt.image_error` عند الاستثناء). ويوجد شريط بحث `menu_mgmt.search_hint` وفلتر «كل الفئات» `all_categories` وزر تعديل الفئة `tap_to_edit`/`edit_category`.
  - **حوار الفئة (`_CategoryFormDialog`):** يعدّل الاسم (`category_name` / `category_name_required`)، و`sortOrder` (يُرسل **فقط عند إنشاء فئة جديدة** `existing == null` ولا يُرسل عند تعديل فئة قائمة من حوار الفئة)، وطابعة الفئة **`printerId`** (`menu_mgmt.category_printer` مع تلميح `category_printer_hint` وخيار الطابعة الافتراضية للمطبخ `default_kitchen_printer` — تذكّر أن لأصناف `drinks` لا تُطبع تذكرة بار إلا إذا حددت هنا طابعة للفئة!)، ومحطة الفئة `prepStation` بثلاثة خيارات فقط (`kitchen` أو `drinks` أو `direct`، والافتراضي للفئة الجديدة `'kitchen'`، ولا يوجد خيار `inherit` للفئة لأن عمودها غير قابل لـ NULL). في الخادم `updateCategory` يحدّث `printerId` عند وجود المفتاح في الحمولة (`_trimOrNull`) و`prepStation` عبر `_cleanPrepStation(...) ?? 'kitchen'`، ورسالة النجاح `menu_mgmt.category_saved`.
- `RestaurantSettingsScreen` (`restaurant_settings_screen.dart`): صفحة تمرير واحدة (`SingleChildScrollView`) تدير اسم المطعم والعملة والعنوان والهاتف والرقم الضريبي ونسبة الضريبة الافتراضية (`defaultTaxRate` bp) ونسبة الخدمة (`servicePct`) وخضوع الخدمة للضريبة وحد خصم الكاشير `maxDiscountPctForCashier` وتذييل الإيصال، وإدارة الطابعات (`upsertPrinter` بعنوان/نوع/عنوان IP ومنفذ TCP 9100 واختبار `testPrinter`). جميعها أوامر WS مقصورة على المدير.
- `PendingDevicesScreen`: شاشة الأجهزة المعلّقة واعتمادها أو رفضها (`devicePairApprove`/`deviceRevoke`)، وتتطلب عملها على **المضيف فقط** (قيود `host_only` / الطابعات والأجهزة المملوكة لـ `host`).
- `BackupRestoreScreen`: نسخ يدوي واستعادة على المضيف (المسار والامتداد والقيود في القسم 11).
- `CentralSyncScreen` (`central_sync_screen.dart`): شاشة مزامنة القاعدة مع **مركز التحكم المركزي** الخارجي الذي يقع مجلده المجاور في `../restaurant_center` (أي `D:\Projects\restaurant_center` في بيئة التطوير) عبر نقطة نهاية `/api/sync`، مع وجود اختبار في `test/central_sync_export_test.dart` (للتصدير/الاختبار المركزي — ليست بديلًا عن اللحظية المحلية للشبكة).

### الويتر (`WaiterScreen` — `waiter_screen.dart`)

- مسودة محلية لكل طاولة (`Map` بالطاولة) ووضع تيك أواي مستقل (`_takeawayMode`).
- يحرس الإرسال `_sendOrder()` بشرط وجود وردية مدير مفتوحة (`_hasManagerShift` وإلا `AppToast.error('shift.manager_shift_required')`).
- إذا كانت للطاولة طلبية مفتوحة `existing` يرسل `Cmd.addItems` بـ `{orderId: existing['id'], items}`، وإلا `Cmd.createOrder` بـ `{orderType: isTakeaway ? 'takeaway' : 'dine_in', if (!isTakeaway && _tableId != null) 'tableId': _tableId, items}` (لا يرسل `customerName` — الحقل في الطلب هو `customerLabel` اختياريًا ولا تملأه هذه الشاشة باسم زبون).
- عند نجاح الإرسال يُفرّغ السلة ويظهر تأكيد (`waiter.order_sent`).
- زر «تسليم» على السطر الجاهز يستدعي `_markServed(itemId)` → `Cmd.setItemStatus` بالحمولة `{itemId, status: 'served'}` — والخادم يسمح بذلك حتى للطلب `paid` (تسليم فعلي).
- لا توجد في شاشة الويتر نافذة إضافات ولا دفع ولا خصم؛ وفيه أيقونة الوصول للتسليم في AppBar.

### شاشة الشيف والبار (`KdsScreen` — `kds_screen.dart`)

- أهم المتغيرات: `_showServed` افتراضيًا **`true`**، و`_station` تكون `'drinks'` أو `'kitchen'` حسب الفتح (`KdsScreen(initialStation: 'drinks')` للبار، وأداة التبديل العلوية شريحتا «المطبخ» و«بار المشروبات»).
- العنوان: `kds.title` = «الشيف KDS» للمطبخ، و`kds.drinks_title` = «بار المشروبات والعصائر» للبار.
- دالة تحديد المحطة `_stationOf(item)`:
  - `prepStation == 'drinks'` → `'drinks'`
  - `prepStation == 'direct'` → `'direct'`
  - أي قيمة أخرى → `'kitchen'`
- مصدر الطلبات `_stationOrders()`:
  - للبار (`drinks`): يدمج `_snap.openOrders` و`_snap.paidOrders` مع إزالة تكرار الطلب بنفس `id` (**طلبات البار المدفوعة لا تختفي من شاشة البار بمجرد الدفع!**).
  - للمطبخ (`kitchen`): يأخذ `_snap.openOrders` فقط (**سطور المطبخ غير المسلّمة تختفي من شاشة KDS فور دفع الطلب!**).
- تصفية السطور داخل كل طلب: استبعاد `status == 'cancelled'`، وفي البار فقط استبعاد `status == 'served'`، واشتراط `_stationOf(it) == _station`. الطلبات التي لا يتبقى فيها سطر مطابق تُحذف من العرض، والترتيب تصاعدي حسب `createdAt` (الأقدم أولًا).
- الأعمدة: «جديد» (`pending` — `kds.new`، لون `0xFF1F4E5F`)، «قيد التحضير» (`cooking` — `kds.cooking`، `0xFFB26A00`)، «جاهز» (`ready` — `kds.ready`، `0xFF2E7D5B`)، وعمود رابع «تم التسليم» (`served` — `kds.served`، `0xFF607D8B`) **يُعرض فقط إذا `_showServed && _station == 'kitchen'`**.
- عدّاد التراكم `_stationBacklog`: يعدّ السطور ذات الحالة `pending` + `cooking` للمحطة الحالية.
- تغيير الحالة يتم عبر `Cmd.setItemStatus` (مسموح لـ `chef`/`kds`/`waiter`/`cashier`/`manager` — ليس `handover`).
- **تلميح زر العين سليم:** `kds.show_served` يُستدعى مع `namedArgs: {'count': '$servedCount'}` (`kds_screen.dart:229`) فلا يظهر `{count}` حرفيًا. وإخفاء المُسلّم (`_showServed = false`) يخفي عمود `served` في المطبخ بينما `served` في البار يختفي أصلًا من الفلتر.

### المحاسب (`AccountantScreen` — `accountant_screen.dart`)

- 4 تبويبات عبر `TabController(length: 4)`: «ملخص» (`accountant.tab_summary`)، «مصروفات» (`accountant.tab_expenses`)، «مرتجعات» (`accountant.tab_refunds`)، «الطلبات» (`accountant.tab_orders`).
- تبويب «ملخص»: أرقام المدفوعات والعدد مع كتابة المبلغ بالحروف (`amount_in_words.dart`)، وزر/بطاقة التكاليف (`accountant.costs_title`) الذي يفتح **`RecipeScreen`** (وكذلك `ManagerScreen` يفتحها من بطاقة التكاليف).
- تبويب «مصروفات»: زر اعتماد المصروف (`approveExpense`) الذي يعمل فعليًا وينقل الحالة من `pending` إلى `approved` (صلاحية `manager`/`accountant`، **غير مشروط بالوردية**، ويرفض مصروفًا معتمدًا مسبقًا). المصروف المعتمد لا يغيّر معادلة `expected` في الوردية لأن المعادلة تخصم كل المصروفات بغض النظر عن الاعتماد — اعتماده يخص الضبط المحاسبي والتقارير.
- تبويب «مرتجعات»: زر «تنفيذ» (`refund_execute`) يُرسل `Cmd.refund` المعطوب كما شرحنا في القسم 8 (`accountant.refund_failed` دائمًا حتى يُصلح الكود).
- تبويب «الطلبات»: يعرض الطلبات/الطلبات المدفوعة من اللقطة.

### المالية (`FinanceScreen` — `finance_screen.dart`)

- 5 ألسنة نصية (`_tabButton` + `IndexedStack`): الملخص (`accountant.tab_summary`)، الإيرادات (`finance.tab_income`)، المصروفات (`accountant.tab_expenses`)، التدفق النقدي (`finance.tab_cashflow`)، وتقرير Z (`finance.tab_zreport`).
- شريط الفترة `SegmentedButton` بأربع قيم بالأيام: **`1` (اليوم)، `7` (7 أيام)، `30` (30 يومًا)، `0` (الكل)**.
- القراءة والكتابة على `databaseProvider` المحلي (تعمل بشكل صحيح على المضيف فقط):
  - إضافة مصروف من `FinanceScreen` يكتب مباشرة في جدول `expenses` محليًا بحالة `status = 'pending'` **دون المرور بأمر `CREATE_EXPENSE`** (أي دون قيد التدقيق الخاص بالخادم ودون حماية `_permitted`، لكنه يفحص وجود وردية مفتوحة ويعرض `shift.manager_shift_required` إن غابت).
  - إضافة حركة نقدية تكتب في `cashDrops` بنص حر في `type` (الفخ الموضح في القسم 9).
- أزرار تقرير Z الأربعة — سلوك كل زر بدقة (تُنفّذ محليًا عبر `dart:io` ولا تعتمد أوامر WS):
  1. **PDF:** ينشئ `pw.Document` ويعرض/يحفظ ملف PDF لتقرير Z. **يوجد خطأ مطبعي في مفتاح الترجمة داخله:** يستدعي النص `'  finance.payment_cash'.tr()` (بمسافتين بادئتين قبل `finance`)، فلا يجد الترجمة ويظهر النص الخام أو المفتاح بدل «نقدي».
  2. **CSV:** يكتب ملفًا بترميز **UTF-8 مع BOM (`\uFEFF`)** ليُفتح بالعربية صحيحًا في Excel إلى المسار `<Documents>/Z_Report_<date>.csv` (يعمل على Native حيث `dart:io` متاح).
  3. **`print_report` (طباعة التقرير):** لا يرسل أي أمر طباعة للطابعة — يفتح فقط حوار المعاينة `_showReportDialog`.
  4. **`save_as_text` (حفظ كنص):** لا يحفظ ملفًا على القرص — يفتح أيضًا `_showReportDialog` فقط.

### الطاولات (`TablesScreen` و`tables_nav_*.dart`)

- تعرض الطاولات الست الحالية (`Table 1`..`Table 6`، سعة 4، حالة `available` — وتُعرض بالعربية كـ «طاولة 1»..«طاولة 6» عبر `tableDisplayName`).
- تغيير حالة الطاولة يرسل `Cmd.setTableStatus` عبر `sendUiCommand` (`waiter`/`cashier`/`manager` مسموح لهم)، وإضافة/تعديل الطاولة (`createTable`/`updateTable`) للمدير فقط.
- زر «الذهاب لنقطة البيع» (`pos.goto_pos`) يستدعي الدالة المشتركة `openPosFromTables(context, {tableId})`:
  - في `tables_nav_native.dart` تفتح `const PosScreen()` **وتتجاهل باراميتر `tableId` تمامًا** — أي الضغط من بطاقة طاولة لا يختار تلك الطاولة تلقائيًا في السلة (يجب اختيار الطاولة يدويًا داخل الكاشير).
  - وفي `tables_nav_web.dart` نسخة الويب للتنقل.

### الوصفات (`RecipeScreen`) والشاشات غير القابلة للوصول

- `RecipeScreen` (`recipe_screen.dart`): تُفتح من `ManagerScreen` و`AccountantScreen`. قراءاتها وكتاباتها تتم محليًا على `databaseProvider` على المضيف (حيث تُحفظ الوصفات فعليًا وتنعكس في خصم المخزون في الخادم)، بينما نسخة الويب من إدخال الوصفات عبر ملف `recipe_entry_web.dart` محدودة/واجهة رابط بديل — لذلك أدخل وعدّل الوصفات من برنامج Windows على المضيف.
- **خريطة «الشاشات التي تبدو مفقودة»:**
  - **المرتجعات:** ليست شاشة مستقلة؛ تبويب `accountant.tab_refunds` داخل `AccountantScreen` + سجل `finance.refunds_log` في `FinanceScreen` (والزر معطوب كما في القسم 8).
  - **المخزون:** تبويب `recipe.ingredients_tab` داخل `RecipeScreen` (تُفتح من لوحة المدير) يعرض الأرصدة والتنبيهات.
  - **الوصفات:** بطاقة «التكاليف والوصفات» في `ManagerScreen` تفتح `RecipeScreen`.
  - **الوضع الليلي:** صف `manager.dark_mode` بمفتاح `Switch` داخل `ManagerScreen` على المضيف فقط (انظر القسم 13).
  - **شاشات موجودة في الكود بلا أي رابط واجهة:** `StockScreen` (`lib/features/setup/stock_screen.dart`)، `PrintQueueScreen` (`lib/features/manager/print_queue_screen.dart`)، `AuditLogScreen`، `MobileScannerScreen` (`lib/features/pos/mobile_scanner_screen.dart`) — لا توجد أي إحالة إليها من أي قائمة أو زر داخل `lib/`، ولا يمكن فتحها إلا بتعديل كود الملاحة. وفي الكاشير لا يوجد حقل إدخال باركود بالماسح المدمج حاليًا (رغم دعم الخادم لـ `lookupBarcode` و`scanAddItem`).

### سجل الطلبات (`OrderHistoryScreen` — `order_history_screen.dart`)

- يقرأ الطلبات محليًا من `databaseProvider` (دقيق على المضيف).
- عند إعادة طباعة إيصال من سجل الطلبات يختار أول طابعة من نوع `network` في قائمة الطابعات المحلية `_printers` (الأولى حاليًا هي `pr_kitchen` على `192.168.1.100`!) بدل احترام `cashierPrinterId` — **عيب معروف**: إعادة الطباعة من سجل الطلبات ستوجه الإيصال لطابعة المطبخ ما لم تُعدّل الطابعة الأولى أو كود الشاشة.

---

## 14. الترجمة وأسماء الكيانات وترجمة أخطاء الخادم

### ملفات الترجمة

- المسار: `assets/translations/ar.json` و`assets/translations/en.json` (متداخلان بمفاتيح مجمّعة مثل `pos` و`handover` و`kds` — نحو 915 مفتاحًا نهائيًا مسطّحًا في كل ملف ومتطابقان عددًا).
- تُستخدم في الواجهة الصيغة `'key.name'.tr()` و`context.locale.languageCode` و`.tr(namedArgs: {'name': ...})`.
- **تنبيه لأي أداة أو مولّد نصوص:** عند قراءة JSON من Python لا تفترض أن كل مفتاح نصي في الجذر — ابحث بالتفكيك المتداخل (`pos.order_sent` → `ar['pos']['order_sent']`)، وتأكد من تطابق مفاتيح `ar` و`en` عند إضافة أي مفتاح جديد.

### أسماء الكيانات المترجمة (`lib/core/localization/entity_names.dart`)

- الملف **Dart خالص وآمن للويب** (لا يستورد `dart:io` ولا قاعدة بيانات)، وتوقيع دواله يأخذ `langCode` صراحة (`context.locale.languageCode` من المستدعي):
  - `categoryDisplayName(id, fallback, langCode)`
  - `itemDisplayName(id, fallback, langCode)` — يبحث أولًا بمعرف الصنف `id` في خريطة الأسماء (8 أصناف أساسية + 24 صنفًا من `kMarketSeedCatalog` في `lib/core/auth/market_seed_catalog.dart`)، ثم بالاسم البديل `fallback` كاسم مستعار، وإن لم يعرفه أرجع `fallback` كما هو.
  - `tableDisplayName(id, fallback, langCode)` — يتعرّف على الأنماط `طاولة N` / `Table N` (بأي رقم) والمعرفات `T01`..`T05` ليُرجع «طاولة N» بالعربية و`Table N` بالإنجليزية.
- أسماء الأصناف الإنجليزية الجديدة للماركت (مثل `Marlboro Red`) تبقى كما هي عند غياب مقابل عربي في الخريطة — السلوك مقصود لعدم اختلاق أسماء غير موجودة.

### خريطة أخطاء الخادم إلى النصوص (`uiErrorText` في `ui_command.dart`)

الدالة `sendUiCommand(ref, type, payload)` ترسل عبر `wsClientProvider` (`LocalClient` على المضيف، `WsClient` على العميل/الويب)، وإذا كان `ws == null` ترجع `{'error': 'offline'}` مباشرة. والدالة `uiErrorText(raw)`:

1. تزيل بادئة `Bad state: ` من النص القادم من الاستثناء.
2. تطابق الأخطاء بالترتيب التالي (القيم الإنجليزية التي يطلقها الخادم):

| النص الخام من الخادم (`raw` بعد إزالة `Bad state: `) | مفتاح الترجمة المعروض | النص العربي |
|---|---|---|
| يبدأ بـ `underpayment` | `pos.underpayment` | المبلغ المدفوع أقل من الإجمالي المستحق — راجع المدفوع أو الخصم |
| `discount not allowed` | `pos.discount_not_allowed` | الخصم غير مسموح لهذا المستخدم |
| `discount exceeds cashier limit` | `pos.discount_exceeds_limit` | الخصم يتجاوز الحد المسموح للكاشير |
| `manager shift required` أو `no open shift` | `shift.manager_shift_required` | لازم المدير يفتح الشيفت الأول قبل أي معاملة |
| `cashier already has open shift` | `shift.already_open` | يوجد وردية مفتوحة بالفعل |
| `order already claimed` | `handover.already_claimed` | الطلب محجوز بالفعل لمستخدم آخر |
| `not order claimer` | `handover.not_claimer` | لست صاحب حجز الطلب |
| `no ready items to hand over` | `handover.no_ready_items` | لا توجد أصناف جاهزة للتسليم |
| `not a takeaway order` | `handover.not_takeaway` | ليس طلب تيك أواي |
| `order is paid, cannot modify` | `handover.order_paid_no_modify` | الطلب مدفوع ولا يمكن تعديله |
| `order is cancelled/paid/refunded/closed, cannot hand over` | `handover.order_closed_no_modify` | لا يمكن تسليم هذا الطلب في حالته الحالية |
| `invalid prep station` | `menu_mgmt.invalid_prep_station` | محطة تجهيز غير صالحة |
| `forbidden` / `login_required` / `device_bound_user_mismatch` | `error.no_permission` | ليس لديك صلاحية لهذا الإجراء |
| `timeout` | `error.timeout` | انتهت مهلة الانتظار — الخادم لم يستجب. تحقق من الشبكة وأعد المحاولة |
| `offline` | `error.offline` | غير متصل بالكاشير حاليًا — أعد المحاولة بعد لحظات |
| `internal` | `common.failed` | فشل / حدث خطأ داخلي |
| `invalid_credentials` | `auth.invalid_credentials` | بيانات غير صحيحة أو مقفل مؤقتا |
| `table name required` / `table_name_required` | `tables.name_required` | اسم الطاولة مطلوب |
| `invalid capacity` | `tables.capacity_error` | خطأ في سعة الطاولة |
| `table already exists` | `tables.duplicate_name` | الطاولة موجودة مسبقًا |
| `invalid price` / `invalid cost` / `invalid tax rate` | `menu_mgmt.error_price` / `menu_mgmt.error_cost` / `menu_mgmt.error_tax` | نصوص أخطاء السعر/التكلفة/الضريبة |
| `category and name required` / `category name required` / `category not found` | `menu_mgmt.name_required` / `menu_mgmt.category_name_required` / `menu_mgmt.category_missing` | نصوص التحقق من اسم الصنف والفئة |
| `barcode already exists` / `invalid image` | `menu_mgmt.barcode_exists` / `menu_mgmt.image_error` | الباركود مستخدم مسبقًا / صورة غير صالحة |
| `printer name required` / `invalid printer type` / `invalid printer address` / `printer not found` | `settings.error_printer_name` / `settings.error_printer_address` / `settings.error_printer_address` / `settings.no_printers` | أخطاء الطابعات (لاحظ أن `invalid printer type` يشير لنفس مفتاح العنوان، و`printer not found` يعرض رسالة `no_printers`) |
| **أي نص آخر (`default`) أو نص فارغ** | الفارغ → `common.failed`، وغيره → — | النص الفارغ يعرض `common.failed`، والباقي **يُرجع `raw` كنص إنجليزي خام كما هو!** |

- `ui_command.dart` يستخدم مكتبة `easy_localization` (`import 'package:easy_localization/easy_localization.dart'`).

أمثلة على أخطاء تظهر **بالإنجليزية الخام** بسبب `default` (موثّقة للمستخدم حتى لا يستغربها):
- `'invalid discount'` (مبلغ خصم سالب أو أكبر من المجموع أو نسبة > 100%).
- `'order is paid, cannot modify'` عند محاولة تعديل خصم/أصناف طلب مدفوع (في `applyDiscount` يرمي `_requireOpen` النص `'order is $status, cannot modify'`).
- `'insufficient_stock: ...'` عند نقص المخزون إن تفعّل التحقق.
- `'unknown command REFUND'` (داخل معالج المحاسب يلتقطه `catch` ويعرض `accountant.refund_failed`).
- ملاحظة: `LocalClient` على المضيف يترجم `forbidden` و`manager shift required` محليًا باستدعاء `.tr()` قبل إرجاع الخطأ — لذا قد يصل الخطأ أحيانًا مترجمًا بالعربية أو عبر مفتاح، و`uiErrorText` يعالج النصوص الخام القادمة من `WsClient` و`LocalClient`.

---

## 15. مجموعات الإضافات (Modifiers) — دليل الاستخدام

### 목적 الشاشة
تُستخدم `ModifierGroupsScreen` (`lib/features/manager/modifier_groups_screen.dart`) لإدارة مجموعات الإضافات (`modifierGroups`)، وأصناف الإضافات (`modifierOptions`)، وربط المجموعات بالأصناف (`menuItemModifierGroups`). الشاشة متاحة فقط لدور المدير (`role == 'manager'`)، وتُفتح من لوحة المدير (`ManagerScreen`) تحت بطاقة «إدارة المجموعات الإضافية» (`modifier.title`)، وكذلك من شريط الاختصارات الإدارية في `WebCashierScreen` و `WaiterScreen` عندما يكون المستخدم مديرًا.

### ما تفعله الشاشة
1. **إنشاء مجموعة إضافية:** تُدخل اسم المجموعة وتحدد ما إذا كانت إلزامية (`isRequired`) واختيارية (`isOptional`)، وعدد الاختيارات المسموح (`maxSelection`؛ `0` يعني غير محدود).
2. **إضافة أصناف إضافية للمجموعة:** لكل مجموعة تُضيف أصنافًا (`modifierOptions`) باسم وسعر تعديل (بالقرش، قد يكون سالبًا للخصم).
3. **ربط مجموعة بصنف قائمة:** تربط مجموعة إضافية واحدة أو أكثر بصنف من قائمة الأصناف (`menu_items`). عندما يختار الكاشير الصنف في `PosScreen`، تفتح نافذة الإضافات (`_showModifierDialog`) وتظهر المجموعات المرتبطة بهذا الصنف، ويُرسل اختيار الإضافات مع سطر الطلب إلى الخادم.
4. **تعديل/حذف:** يمكن تعديل اسم المجموعة أو أصنافها أو إلغاء ربطها بصنف.

### سير العمل في نقطة البيع (`PosScreen`)
- عند الضغط على صنف لديه مجموعات إضافات مرتبطة، تفتح نافذة التعديل التلقائي.
- إذا كانت المجموعة إلزامية (`isRequired`) ولم يكن هناك اختيار افتراضي، تُعطّل كافة المربعات حتى يُفعل 선택 واحد على الأقل.
- تُحسب تكلفة الخط كالتالي: `lineTotal = (price + sum(modifierAdjustments)) * qty`.
- تُرسل الإضافات مع سطر الطلب عبر `Cmd.createOrder` / `Cmd.addItems` بصيغة `modifiers: [{modifierOptionId, priceAdjustment}]`.

### ما يُدرج في اللقطة الحية (Snapshot)
بيانات المجموعات والأصناف والربط تُدرج في لقطة WebSocket الحية (`snapshotData`) عبر الحقول:
- `modifierGroups`
- `modifierOptions`
- `menuItemModifierGroups`

ويستقبلها `WebCashierScreen` و `WaiterScreen` عبر `SnapshotData.fromJson()` لعرضها عند الحاجة.

### صلاحيات الوصول
- مقتصرة على دور المدير فقط (`_permitted` يفحص `u.role == 'manager'` لكل أمر `modifier.*`).
- أوامر الخادم المقابلة: `modifierGroup.create`، `modifierGroup.update`، `modifierGroup.delete`، `modifierOption.create`، `modifierOption.update`، `modifierOption.delete`، `modifierGroup.linkMenuItem`، `modifierGroup.unlinkMenuItem`.
- كل الأوامر تُنشأ حدثًا `Evt.modifierGroupUpdated` أو `Evt.modifierOptionUpdated` وتُبث للأجهزة المتصلة.

### ملاحظات حالية (معروفة)
- الإضافات لا تصل بعد إلى طباعة الإيصال (`PrintService._build` / `ReceiptBuilder` لا تقرأ `order_item_modifiers`).
- حلقة recalculate في `PosScreen` تعمل على كل السطور بما في ذلك الملغاة (`cancelled`).
- نافذة `_showModifierDialog` تعطّل كل المربعات إذا كانت مجموعة إلزامية بلا اختيار افتراضي.

---

## 16. خصم المخزون والوصفات (حقائق مؤكدة من الكود وأثرها على التشغيل)

- جدول المكونات في القاعدة الحية يحتوي **10 مكونات** (`ingredients`)، وجدول الوصفات يحتوي **22 سطر وصفة (`recipe_items`) موزعة على 7 أصناف فقط من أصل 32 صنفًا**، ولا توجد حاليًا مصروفات أو مرتجعات مسجلة في القاعدة الحية.
- دالة الخصم `_deductIngredientsForOrder(orderId)` تُستدعى في مكان واحد فقط: **داخل `payOrder` قبل تسجيل الدفعات** وداخل معاملة واحدة (`db.transaction`):
  - تستعلم عن سطور الطلب التي تحقق **فقط** الشرط `status == 'pending'` (`t.status.equals('pending')`).
  - لكل سطر تجلب وصفاته من `recipe_items` وتضرب `totalQty = recipe.qty * item.qty` (عدد الوحدات × كمية الوصفة)، وتفحص `ing.currentStock < totalQty` → إذا نقص المخزون ترمي `StateError('insufficient_stock:<name>:need_<totalQty>:have_<currentStock>')` **فتُلغي عملية الدفع كلها وتفشل**، وتظهر الرسالة للكاشير كنص إنجليزي خام `insufficient_stock:...` لأنها تسقط في `default` من `uiErrorText`.
  - **تبعات هذا الشرط الفعلية (تخالف التعليق المكتوب فوق الدالة):**
    1. التعليق يقول «all non-cancelled order items» و«Includes modifier qty impact»، لكن الكود الفعلي لا يشمل السطور `cooking` ولا `ready` ولا `served` ولا `served` بعد التحضير — أي **إذا أخذ الشيف الصنف إلى «قيد التحضير» أو «جاهز» قبل دفع الفاتورة لن يُخصم من مخزونه إطلاقًا!**
    2. أصناف `direct` (الماركت والسجائر والمشروبات المباشرة) تُدرج أصلًا بحالة `ready` فور الإنشاء → **لا تُخصم أبدًا من المخزون تلقائيًا** حتى لو أُضيفت لها وصفات لاحقًا.
    3. كميات الإضافات (`modifiers`) لا تدخل في حساب `totalQty` رغم ذكرها في التعليق.
  - لذلك لا تعتمد على أرقام المخزون الحية في القاعدة الحالية كقياس دقيق للاستهلاك الفعلي؛ الدقة تتطلب تغيير معيار الخصم (مثلًا خصم السطور غير الملغاة بغض النظر عن حالة التحضير مع سجل يمنع الخصم المزدوج، وضبط خصم أصناف `direct` مع البيع).

وأيضًا فيما يخص الأمان في السجلات: الخادم يستخدم `_safeLogPayload` في طباعة سجل الأوامر (`[HOST_CMD]`) بحيث يستبدل نص الصورة الطويل `imageUrl` بـ `<image N chars>` بدل طباعة نص base64 الضخم في اللوق.

---

## 17. قائمة العيوب المعروفة المتبقية (لم تُصلح في جولة 2026-12-29)

> **تحديث 30 ديسمبر 2026:** معظم البنود أدناه أُصلحت في جولة الإصلاحات الجديدة — راجع **القسم 20** للتفاصيل والحالة النهائية لكل بند. القسم محفوظ هنا كسجل تاريخي لمراجعة 29 ديسمبر.

هذه قائمة شفافة بما وجدناه في الكود الفعلي وتركناه كما هو تجنبًا لتغيير سلوك الأعمال دون قرار من المالك:

1. **زر تنفيذ المرتجع في شاشة المحاسب معطوب:** يرسل `'REFUND'` (`Cmd.refund`) بدل `'CREATE_REFUND'` (`Cmd.createRefund`) وبدون `paymentId` → يفشل دائمًا برسالة «فشل المرتجع». المطلوب لإصلاحه: تحويل الواجهة لاستدعاء `Cmd.createRefund` مع حقل اختيار الدفعة من دفعات الطلب المدفوع والمبلغ والسبب.
2. **حركات النقدية (`cashDrops`) في `FinanceScreen` بنوع نص حر:** القيمة الافتراضية عبارة مترجمة غير `'drop'`/`'pickup'` → لا تدخل في `expected` ولا Z-Report. المطلوب: قائمة منسدلة (`dropdown`) بخيارين محددين `drop` و`pickup`.
3. **تقرير Z في `FinanceScreen`:**
   - زرا `print_report` و`save_as_text` يفتحان حوار معاينة `_showReportDialog` فقط ولا يطبعان ولا يحفظان ملفًا.
   - مفتاح PDF فيه مسافتان زائدتان `'  finance.payment_cash'.tr()` → يظهر المفتاح خامًا في خانة النقدي بالـ PDF.
4. **قراءة/كتابة قاعدة البيانات المحلية من شاشات مفتوحة خارج المضيف:** `StaffScreen`، `FinanceScreen`، `OrderHistoryScreen`، `RecipeScreen`، أجزاء من `ManagerScreen`، و`PosScreen` (في اختيار الطاولات والوردية وقائمة الطابعات ومحطات الأصناف) تستخدم `databaseProvider` المحلي. تعمل بشكل صحيح على المضيف فقط؛ من المتصفح أو عميل سطح مكتب بعيد قد تعرض بيانات غير متزامنة (أو تكتب محليًا دون الخادم — خصوصًا مصروفات `FinanceScreen` التي تتجاوز `CREATE_EXPENSE` والتدقيق).
5. **`_testPrint` في أيقونة طابعة `PosScreen` يطبع أول طلب في الجدول** (`orders.first` مع `limit(1)`) وليس اختبار طابعة ولا الطلب الحالي. والمطلوب لاختبار الطابعة هو استدعاء `Cmd.testPrinter` أو نافذة «اختبار طابعة» في الإعدادات.
6. **إعادة طباعة الإيصال من `OrderHistoryScreen` تختار أول طابعة `network`** في الجدول (وهي `pr_kitchen` حاليًا) بدل `cashierPrinterId`.
7. **`openPosFromTables` في `tables_nav_native.dart` يتجاهل `tableId`** ويفتح `const PosScreen()` بدون اختيار الطاولة تلقائيًا.
8. **لا توجد واجهة إلغاء/إبطال كاملة للأوامر المرسلة:**
   - الخادم يدعم `voidItem` و`cancelOrder` بقواعد صارمة (الكاشير يحتاج `canVoid` والسطر `pending` وطلب `open`؛ المدير وحده لغير `pending` و`cancelOrder`)، لكن **لا يوجد زر في واجهة الكاشير لإرسال `voidItem` أو `cancelOrder`**. عمليًا إذا أُرسل صنف خطأ إلى المطبخ لا يوجد زر إلغاء له في `PosScreen` حاليًا!
   - لا يوجد إدخال باركود مرئي في `PosScreen` رغم وجود `lookupBarcode` و`scanAddItem` في الخادم.
9. **الشاشات غير القابلة للوصول:** `StockScreen` (إدارة المخزون/الرصيد)، `PrintQueueScreen` (طابور الطباعة وإعادة المحاولة)، `AuditLogScreen` (سجل التدقيق)، و`MobileScannerScreen` (المسح بالكاميرا) غير موصولة بأي زر أو قائمة تنقل. أما المرتجعات فمكانها تبويب في `AccountantScreen`، والمخزون والوصفات في `RecipeScreen`، والوضع الليلي في `ManagerScreen` (خريطة كاملة في القسم 13).
10. **مجموعات الإضافات (Modifiers):** الاختيار منها يعمل في `PosScreen` عندما توجد مجموعات في قاعدة البيانات، وتم إضافة شاشة إدارة كاملة (`ModifierGroupsScreen` في `lib/features/manager/modifier_groups_screen.dart`) لإنشاء/تعديل/حذف المجموعات والأصناف والربط بالأصناف، مقتصرة على دور المدير، ومُدرَجة في اللقطات الحية.
11. **طباعة USB/Bluetooth غير مدعومة فعليًا:** المدعوم طباعة الشبكة TCP 9100 فقط.
12. **خصم المخزون معطوب منطقيًا وغير شامل:** يقتصر في `payOrder` على السطور التي ما زالت `status == 'pending'` لحظة الدفع — فيفوّت السطور التي وصلت لـ `cooking`/`ready` قبل الدفع، ويفوّت كل أصناف `direct` (لأنها `ready` منذ الإنشاء)، ولا يحسب كميات الإضافات رغم التعليق، ونقص المخزون يمنع الدفع برسالة خام `insufficient_stock:...`، و7 أصناف فقط لها وصفات من أصل 32، والمرتجع (`createRefund`) لا يعيد الخامات للمخزون.
13. **عناصر نائبة مسماة تُستدعى بمعاملات موضعية (`args:` بدل `namedArgs`)** فتظهر حرفيًا في الواجهة: `PosScreen` (`pos.opening_cash_pos`، `pos.note_label`، `pos.current_table`)، `ShiftScreen` (`shift.shift_closed_detail`)، `FinanceScreen` (`finance.z_report_date` في 3 مواضع، `finance.report_saved`)، `PrintQueueScreen` (`print_queue.status`، `print_queue.order`)، `StockScreen` (`stock.edit_stock`، `stock.current_stock`)، `MobileScannerScreen` (`mobile_scanner.price`، `mobile_scanner.barcode`). (**سليم عكس ذلك:** `kds.show_served` و`pos.open_order_subtitle` و`finance.amount_in_words_ar`/`_en` تستخدم `namedArgs`.)
14. **سطور المطبخ تختفي من KDS بمجرد دفع الطلب** (لأن `kitchen` يعتمد `_snap.openOrders` فقط بينما `drinks` يدمج `paidOrders` أيضًا) — قد يفاجأ الشيف بطلب لم يُسلَّم فعليًا اختفى عند دفعه الكاشير.
15. **أول نسخة احتياطية تلقائية بعد 24 ساعة** وليس بعد دقيقة كما يوحي التعليق العربي في `host_server.dart`؛ ونافذة اختيار الاستعادة تعرض `.sqlite` بينما `restoreFrom` يرفض كل ما لا ينتهي بـ `.sqlite.bak`.
16. **رسائل أخطاء إنجليزية خام** تسقط في `default` من `uiErrorText` مثل `invalid discount` و`order is paid, cannot modify` و`order is closed, cannot modify`.
17. **`openDrawer` في الخادم تسجيل تدقيق فقط** (لا تشغّل منفذ الدرج الفعلي) ولا يوجد زر لها في الواجهة.
18. **الإضافات (Modifiers) لا تصل للطباعة ولا تُحسب بدقة:** `_orderJson` و`PrintService._build` و`ReceiptBuilder` لا تقرأ `order_item_modifiers` أبدًا؛ وحلقة الإضافات في `_recalc` تعمل على كل السطور بما فيها `cancelled`؛ ونافذة `_showModifierDialog` تعطّل كل المربعات إذا كانت مجموعة إلزامية بلا اختيار افتراضي ولا تطبّق `maxSelection` إلا عندما `== 1`.
19. **تقسيم الحساب وعمليات الطاولات:** `splitOrder.itemIds` يرسل `menuItemId` بينما الخادم يبحث في `orderItems.id` → `Bad state: No element` دائمًا؛ `moveTable` يحرّر الطاولة المصدر بلا فحص، و`mergeTables` يُبقي الطلبات منفصلة.
20. **أحداث غير مُصدَرة:** ثوابت `Evt.orderMoved` و`Evt.tablesMerged` و`Evt.orderSplit` لا تُبث أبدًا، والاحتياطي `Evt.orderUpdated` يُطلق حتى لأوامر للقراءة فقط مثل `lookupBarcode` و`openDrawer`.
21. **تصفية اللقطة وإعدادات الخصم:** `_publicSettingKeys` (11 مفتاحًا) يستثني `taxMode` و`maxDiscountPctForCashier` من لقطة WebSocket؛ `PosScreen._tax` يتجاهل `taxMode` و`_service` يحسب قبل الخصم؛ `applyDiscount` يعامل `complimentary` كخصم مبلغ ثابت؛ و`stockOut` يصفّر الرصيد عند الصفر بلا فحص «رصيد غير كافٍ».

---

## 18. سجل الإصلاحات المنفّذة (2026-12-29) — الإجابات الأربع لمشاكل المستخدم

### 1) «الماركت والسجائر بتتبعت للمطبخ»

- **الخادم أصلًا صحيح ولم يكن يطبعها ولا يضعها في KDS:** السجائر والماركت والمشروبات المباشرة محطتها `direct`، وتُدرج سطورها بحالة `ready` و`readyAt` فورًا، وتتجاوزها `_enqueuePrints` ولا تطبعها على طابعة المطبخ، وشاشة KDS لا تعرض `direct` أبدًا.
- **سبب اللبس:** نصوص الواجهة — زر «إرسال للمطبخ» ورسالة النجاح «تم إرسال الطلب للمطبخ» ورسالة الفاتورة المؤقتة «...للمطبخ» كانت تقول كلها «للمطبخ» حتى لو كانت السلة سجائر فقط!
- **الإصلاح المطبّق:**
  - زر الكاشير للطلب الجديد أصبح **`pos.send_order` («إرسال الطلب»)** والإضافات تبقى `pos.send_additions` («إرسال الإضافات»).
  - رسائل النجاح أصبحت حسب محطات السلة: `pos.order_sent_ready` (كلها مباشرة: «أصناف جاهزة للتسليم مباشرة (بدون مطبخ)»)، `pos.order_sent_mixed` (طلب مختلط)، و`pos.order_sent` («تم إرسال الطلب {orderNo} للتجهيز» بدل «للمطبخ»).
  - `proforma.no_order` أصبحت «أرسل الطلب أولاً لإصدار الفاتورة المؤقتة» (بدون ذكر المطبخ).
  - أضيفت **شارة ملوّنة لمحطة كل سطر في سلة `PosScreen`** (`_CartLine.prepStation` و`_loadPrepStations`): «مباشر» / «بار» / «مطبخ» حتى يرى الكاشير توزيع كل صنف قبل الإرسال.
  - `WebCashierScreen` زر الإرسال الجديد أصبح `pos.send_order` ورسالته `waiter.order_sent` («تم إرسال الطلب»).

### 2) «الشاشات بتقول جار الاتصال بالكاشير... عند الضغط عليها»

الأسباب الجذرية التي وُجدت وأُصلحت:

- `SetupScreen` كان يرسل 4 أو 5 بطاقات على جهاز المضيف نفسه إلى `ConnectHostScreen` ويحفظ `device_role`، فيحاول المضيف الاتصال بنفسه كعميل، ويصل لـ `LocalClient as WsClient` أو ينتظر مهلة. الآن: البطاقات الست على المضيف تفتح `PinScreen(targetRole: id)` مباشرة دون حفظ `device_role`، وعلى غير المضيف تحفظ الدور وتفتح `ConnectHostScreen`.
- `uiErrorText` كان يحوّل خطأ `timeout` (مهلة 15 ثانية في `Outbox`/`WsClient`) وخطأ `offline` (`ws == null`) إلى المفتاح `web.connecting` («جار الاتصال بالكاشير...») — أي أن رسالة «جار الاتصال» كانت تظهر كرسالة خطأ دائمة عند أي بطء أو انقطاع! الآن:
  - `timeout` → `error.timeout` («انتهت مهلة الانتظار — الخادم لم يستجب...»)
  - `offline` → `error.offline` («غير متصل بالكاشير حاليًا — أعد المحاولة بعد لحظات»)
  - `internal` → `common.failed`
  - `invalid_credentials` → `auth.invalid_credentials`
  - و`PinScreen` صار يمرر أخطاء WebSocket عبر `uiErrorText` بدل خلطها بأخطاء كلمة المرور.
- `HostServer._onMessage` كان في مسار الالتقاط العام للأخطاء غير المتوقعة يرسل رد خطأ **بدون `requestId`**، فيظل العميل ينتظر حتى مهلة 15 ثانية ثم يرمي `timeout` → `web.connecting`! الآن مسار الخطأ يرد بنفس `requestId` فورًا.
- رسالة المفتاح `connect.host_not_client` أُضيفت لحماية `ConnectHostScreen` إذا فُتح على المضيف رغم كل شيء، ودعم دور `handover` أُضيف في `ConnectHostScreen` و`PairingScreen` وقائمة `_hello` البيضاء.

### 3) «شاشة التسليم مخفية / مش لاقيها»

- أُضيفت كبطاقة سادسة صريحة في `SetupScreen` («تسليم التيك أواي»).
- أُضيفت أزرار نصية باسمها «تسليم التيك أواي» في AppBar شاشتي `PosScreen` و`WebCashierScreen` (بجانب أيقونة الـ takeout الموجودة أصلًا).
- رُبط الدور `handover` في كل طبقات التوجيه: `auth_gate.dart` (`canOpenTarget` و`screenForRole` و`screenForTarget`)، `_hello` في الخادم، `ConnectHostScreen`، `PairingScreen`، و`main_web.dart` (`?role=handover` ودور المستخدم `handover`).
- أُضيف الدور في `StaffScreen` («موظف تسليم»)، وفي الخادم كانت أوامر `claimHandover` و`handoverOrder` و`printProforma` مسموحة أصلًا للأدوار `handover` و`waiter` و`cashier` و`manager`.
- للوصول الفوري قبل إغلاق البرنامج: الرابط المباشر `http://192.168.1.203:8080/?role=handover` (بعد تسجيل الدخول بـ `Bakr` أو `Mohamed` أو `Reda`).

### 4) صلاحيات الدخول وشاشة المدير والخصم وطباعة الإيصال المكررة

- `PinScreen`: إذا فُتح بـ `targetRole` يسمح به `canOpenTarget` يذهب له، وإلا يوجّه حسب `screenForRole` — و`manager` يذهب الآن إلى `ManagerScreen` بدل `PosScreen` العالقة.
- `WebCashierScreen` رُتّبت فيه أزرار الجلسة (`SessionActions` واحدة فقط دون تكرار) وزر التسليم الواضح.
- الخصم:
  - `PosScreen._payOrder` يرسل `applyDiscount` فقط عندما `_discount > 0`، وإذا أرجعت الخادم خطأً أو `null` **يتوقف الدفع فورًا** ولا يمضي للدفع بسعر غير مخفّض ثم يبتلع المستخدم الفرق.
  - الخادم في `applyDiscount` أصبح يفحص صلاحية `canDiscount` وحد `maxDiscountPctForCashier` فقط عند تغيّر قيمة الخصم فعليًا (`disc != o.discount`).
  - `uiErrorText` يترجم الآن `discount not allowed`، `discount exceeds cashier limit`، و`underpayment...` لنصوص عربية واضحة (`pos.discount_not_allowed`، `pos.discount_exceeds_limit`، `pos.underpayment`).
- الإيصال النهائي: أُزيلت الطباعة المحلية المكررة من `PosScreen._payOrder` ليكون الإيصال النهائي يُطبع مرة واحدة من الخادم في `_enqueuePrints` عند `payOrder` فقط.
- خدمة ملفات الويب في `HostServer` (`_webRoot`):
  - أُصلحت للبحث في `webRoot` ثم `Directory.current/build/web` ثم `exeDir/web` ثم الصعود حتى 6 مستويات أب لفحص `dir/web` و`dir/build/web` مع اشتراط وجود `index.html` **و** `flutter_bootstrap.js` معًا (كان الإقلاع من بعض مجلدات المشروع يؤدي لعدم العثور على `build/web` فتفشل صفحة المتصفح).
  - كل الاستجابات الساكنة تُرسل الآن بترويسة `cache-control: no-cache` لتقليل تعليق المتصفح على نسخة JS قديمة بعد البناء.

---

## 19. التحقق الآلي وحالة الأمان

أُجريت بعد التعديلات وقبل كتابة هذا التوثيق:

- `flutter analyze lib` → **No issues found!**
- `flutter test` → **153 passed, 1 skipped, 0 failed** (من ضمنها اختبارات التصدير المركزي في `test/central_sync_export_test.dart` واختبارات الخادم/البروتوكول).
- `flutter build windows --debug` → نجح وتم تحديث `build/windows/x64/runner/Debug/data/flutter_assets/kernel_blob.bin`.
- `flutter build web` → نجح وتم تحديث `build/web/index.html` و`main.dart.js` و`flutter_bootstrap.js`.
- قاعدة البيانات الحية لم تُفتح إلا بوضع القراءة فقط (`mode=ro`) ولم تتغير (الحجم `823296` بايت، وSHA256 عند الفحص: `C78341DF21E2873F5E2CCD704B10CC8A83873AAF9EB0972F3791BC34C77144F2`). لا تُعدّل القاعدة الحية أو ملفات الترخيص يدويًا أثناء التشغيل.

**لتطبيق التعديلات الجديدة على الجهاز الفعلي — خطوتان إلزاميتان:**

1. **أغلق جميع نوافذ `restaurant_pos.exe` نهائيًا ثم افتح البرنامج من جديد** (عملية كانت مفتوحة من قبل البناء ما زالت تحمل `kernel_blob.bin` القديم في الذاكرة).
2. **حدّث تبويبات المتصفح بـ `Ctrl+F5`** (Hard Reload) على أجهزة الكاشير/الويتر/التسليم لتحميل `main.dart.js` الجديد بدل النسخة المخزنة في ذاكرة الصفحة.

---

## 20. جولة إصلاح العيوب (2026-12-30) — حالة بنود القسم 17

التعديلات التالية مطبّقة في working tree فوق `911ae30` (**بلا commit أو push أو revert**)، ومُثبتة بـ `flutter analyze lib test` (نظيف)، `flutter test` (**161 ناجح / 1 متخطّى / 0 فاشل**)، `flutter build windows --debug` و`flutter build web` (كلاهما نجح).

### أُصلحت بالكامل
- **بنود 1، 2، 3 (المرتجعات والنقدية وتقرير Z):** `AccountantScreen` يرسل `Cmd.createRefund` مع اختيار الدفعة؛ `createRefund` يمنع تجاوز إجمالي المرتجعات لقيمة الطلب (`order.total - refundedOnOrder`)؛ `cashDrops` بنوع ثابت `drop` (سحب)/`pickup` (إيداع) بقائمة منسدلة؛ الباقي النقدي للعميل يُطرح من `grossSales` و`byMethod['cash']` و`prevNetSales` وتقرير Z؛ السحوبات لا تدخل في `netProfit`؛ زر «حفظ كنص» يكتب ملفًا فعليًا (`_saveZReportText`)؛ وأُصلحت `'  finance.payment_cash'.tr()` وكل مفاتيح `namedArgs` الموضعية.
- **بنود 5، 6، 7، 8 جزئيًا، 9، 13، 18، 19 جزئيًا، 21 جزئيًا (الواجهة والطباعة):** `_testPrint` يرسل `Cmd.testPrinter`؛ `OrderHistoryScreen` يفضّل `cashierPrinterId` والطابعات النشطة؛ `tables_nav_native.dart` يمرر `tableId`؛ `PosScreen` فيه أزرار إلغاء الصنف (`voidItem`) وإلغاء الطلب (`cancelOrder`) ونافذة الإضافات تحترم `minSelect`/`maxSelection`؛ لوحة المدير فيها بطاقات `StockScreen` و`PrintQueueScreen` و`AuditLogScreen` و`MobileScannerScreen`؛ استعادة النسخة تقبل `.sqlite.bak` فقط؛ الإضافات وأسعار الوحدة المعدّلة تظهر في الإيصال وتذكرة المطبخ والفاتورة المؤقتة؛ `_recalc` و`_deductIngredientsForOrder` يتجاهلان `cancelled`؛ `_publicSettingKeys` و`_eventForCommand` و`_orderJson` و`PosScreen._taxMode`/الإضافات المجانية و`splitOrder.itemId` و`moveTable` و`ui_command.dart` (`insufficient_stock`) كلها مضبوطة.
- **طباعة العربية الحرارية:** أُضيف `thermal_codepage.dart` (ترميز CP1256 بخانة تبديل حرفية `ESC t 50`) وإعداد جديد في «الإعدادات ← الطابعات»: `thermalArabicCodePage` باختيار `CP1256` (افتراضي لمعظم طابعات 80 مم العربية) أو `utf8` (لطابعات تدعم العربية مباشرة). المطعم بيحدد ترميز طابعته حسب الموديل.
- **البناء والأمان:** نقل `ThemeModeNotifier` إلى `lib/core/utils/theme_mode.dart` فأصبح `flutter build web` ينجح بدون سحب `dart:ffi` عبر `bootstrap.dart`؛ وحماية `LocalTestMode` بـ `kDebugMode` فلا يعمل في نسخة الإنتاج؛ و`Cmd.login` لا يُخزَّن أبدًا في `Outbox` مع إجبار تفريغ الطابور بعد الدخول (`force: true`) وحفظ `login_required` للطلب المؤجَّل.
- **الخادم (`host_server.dart`):** تصفية أحداث `refundCreated`/`expenseUpdated` حسب الدور في اللقطات (`_authedRoles`/`_canSeeEvent`)؛ نسخة احتياطية تلقائية بعد دقيقة عند التشغيل ثم كل 24 ساعة؛ إعادة محاولة مهام الطباعة المعلّقة كل 15 ثانية وإلغاء المؤقت في `stop()`؛ تحرير الطاولة المصدر في `cancelOrder`/`payOrder`/`moveTable` فقط عند عدم وجود طلب مفتوح آخر؛ `stockOut` يرفض النقص بـ `insufficient_stock:...` بدل تصفير الرصيد؛ `_emitPrinterAlert`، وإصلاح `_eventForCommand` لعدم إطلاق `orderUpdated` على أوامر القراءة.
- **الترجمة:** أُضيفت 9 مفاتيح لكل لغة في `ar.json`/`en.json`، واستُبدل النص العربي الثابت في `modifier_groups_screen.dart` بمفتاح ترجمة، وكل مفاتيح `.tr()` الـ 839 موجودة في اللغتين.

### متبقٍ (عتاد / قرارات تصميمية)
- **بند 4:** الشاشات التي تقرأ `databaseProvider` المحلي تعمل بدقة على المضيف فقط؛ على عميل بعيد/ويب قد تظهر بيانات غير لحظية (ولا يُنصح بإدخال مصروفات من غير المضيف).
- **بند 8 جزئيًا:** لا يوجد حقل باركود يدوي داخل `PosScreen` (متاح عبر `MobileScannerScreen` من لوحة المدير، والخادم يدعم `lookupBarcode`/`scanAddItem`).
- **بند 10، 11، 12، 14، 15، 16، 17، 19 جزئيًا، 20، 21 جزئيًا:** الطباعة USB/Bluetooth غير مدعومة (TCP 9100 فقط)؛ `openDrawer` تدقيق فقط؛ كميات الإضافات لا تُخصم من مكونات الوصفة (`order_item_modifiers` بلا عمود `qty`) و7 أصناف فقط لها وصفات؛ المرتجع لا يُعيد الخامات للمخزون؛ KDS المطبخ يعرض `openOrders` فقط واختفاء السطور عند الدفع سلوك تصميمي مقصود؛ `mergeTables` يُبقي الطلبات منفصلة ولا تُبث أحداث `orderMoved`/`tablesMerged`/`orderSplit`؛ ثوابت `Evt.*` المذكورة في بند 20 لا تزال غير مُصدَرة؛ رسائل الأخطاء الإنجليزية الخام في بعض مسارات `default` من `uiErrorText` لم تُترجم كلها.
- **ملاحظات أمنية عامة:** بروتوكول HTTP/ws على الشبكة المحلية لا يشفّر الـ PIN أثناء النقل؛ مفتاح تشفير الترخيص موجود في المستودع العام؛ بنية عميل سطح المكتب تعتمد قاعدة محلية وخادم مضيف.

### التحقق من قاعدة البيانات الحية
القاعدة `build/windows/x64/runner/Debug/resturant_databse.sqlite` **لم تُفتح إلا بوضع القراءة فقط (`mode=ro` / `uri=True`)** ولم تُعدَّل في هذه الجولة. الحجم `823296` بايت، وآخر تعديل لها `'12/30/2026 8:53:50 AM'` (قبل بدء التعديلات)، وSHA256 الحالي `4a7bae4057b22ab8b955d6f27e84a820ceaff5c5d6e6bd7f0221bff4c239dfe8` (يختلف عن بصمة 29 ديسمبر `c78341df…` بسبب تشغيل التطبيق صباح اليوم قبل الجولة، دون أي كتابة من هذه الجولة). لا توجد ملفات `.sqlite-wal` أو `.sqlite-shm` أو `.tmp` في مجلد التشغيل.

الدليل ثنائي اللغة المُحدَّث (`docs/PURESIP_POS_USER_GUIDE.pdf` و`docs/guide.html`) أُضيفت له **الصفحة 21 / الملحق ج** بملخص هذه الجولة (21 صفحة A4، فحص التخطيط `BAD PAGES 0` وفحص PDF `ERRORS 0`).

---

## 21. تشخيص وإصلاح فشل ربط جهاز جديد (2026-12-31)

**السبب المؤكَّد:** الترخيص النشط في القاعدة الحية (`LOCAL_DEMO_V1`) من نوع `demo` بـ `maxDevices = 1`، بينما جدول `devices` يحتوي **4 أجهزة `qa-*` معتمدة** من جولات الاختبار السابقة. عند الموافقة على أي جهاز جديد كان `LicenseService.ensureDeviceSlotAvailable()` يرمي `license_error_device_limit`، فكان الجهاز الجديد يفضل عرض كود الربط بلا أي تفسير.

**الإصلاحات البرمجية:**
- `HostServer._notifyPairingError` يبث `kind: pairing_error` لقناة الجهاز المعلّق عند انتهاء الكود / خطأ الكود / قفل الكود / تجاوز حد الترخيص.
- `WsClient.pairingError` + بوابة `_PairingGate` تعرض سبب الرفض المترجم مع زر «إعادة الربط» بدل الانتظار اللانهائي.
- `PendingDevicesScreen` يعرض رسالة الخطأ كشريط أعلى القائمة (بدل إخفاء القائمة) ويضيف قسم **الأجهزة المعتمدة** مع زر «إلغاء الاعتماد» لتحرير خانة ترخيص من الواجهة دون تعديل القاعدة يدويًا.
- `error.pairing_locked` و`pairing.failed` و`devices.approved*` أُضيفت للعربي والإنجليزي.

**خطوات التشغيل بعد التحديث:**
1. على المضيف: «لوحة المدير ← الأجهزة المعلقة» → إلغاء اعتماد أجهزة `qa-*` غير المستخدمة (أو تفعيل ترخيص بـ `maxDevices` يكفي لعدد الأجهزة الفعلي).
2. على الجهاز التاني افتح `http://<HOST_IP>:8080/?role=...` (تأكد من عنوان المضيف الحالي بأمر `ipconfig`؛ العنوان القديم `192.168.1.203` في الأقسام الأقدم قد يكون تغيّر، وعنوان المضيف أثناء هذا الفحص كان `192.168.1.18`)، ثم وافق على الكود الظاهر.
3. للتجربة المحلية متعددة الأجهزة فقط: تشغيل المضيف بـ `PURESIP_TEST_MODE=1` في Debug يرفع الحد إلى 10 أجهزة (`tool/run_qa_multi.ps1`) دون تغيير ملف الترخيص.

**التحقق:** اختبار جديد `test/pairing_error_test.dart` · `flutter analyze lib test` نظيف · `flutter test` **168 ناجح / 1 متخطّى** · بناء Windows Debug والويب نجحا.

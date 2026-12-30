# PROJECT_PROMPT.md — السياق التشغيلي والتعليمات الإلزامية للعمل على PureSip POS

> استخدم هذا الملف كـ System Prompt / سياق تأسيسي لأي مطور أو وكيل ذكاء اصطناعي (AI coding agent) يعمل على مستودع `D:\Projects\restaurant_pos`. كل الحقائق هنا مفحوصة مباشرة على الكود الفعلي وقاعدة البيانات الحية (للقراءة فقط) بتاريخ **2026-12-29**.

> **تحديث 2026-12-30:** جولة إصلاحات واسعة نُفّذت فوق `911ae30` وأُصلح معظم ما ورد في هذا السياق من عيوب (المرتجعات، النقدية وتقرير Z، اختبار الطابعة، الطباعة بالعربية via CP1256، إلغاء الأصناف والطلبات، ربط الشاشات، الصلاحيات، Outbox، بناء الويب، إلخ). راجع **القسم 20 في `README.md`** والملحق ج في `docs/PURESIP_POS_USER_GUIDE.pdf` للحالة النهائية قبل الاعتماد على أي بند قديم أدناه.

---

## 1. مهمتك وحدودك

أنت تعمل على نظام نقاط بيع مطاعم وماركت باسم **PureSip POS**:
- تطبيق Windows Native + تطبيق ويب يُقدَّم من نفس الخادم المضيف + شاشات أدوار متعددة (مدير، كاشير، ويتر، شيف/مطبخ، بار، تسليم تيك أواي، محاسب، مالية).
- لغة الواجهة والترجمة: عربية RTL وإنجليزية LTR عبر `easy_localization` (`assets/translations/ar.json` و`en.json` — نحو 915 مفتاحًا لكل لغة ومتطابقة العدد).
- قاعدة البيانات: SQLite عبر `drift` (`AppDatabase` — `schemaVersion = 9`) على المضيف فقط، والبقية يتواصلون مع الخادم عبر WebSocket (`/ws` على المنفذ `8080`).

عند تنفيذ أي طلب من المستخدم:
1. افحص الكود الفعلي أولًا — لا تفترض سلوكًا من اسم دالة أو تعليق. توجد تعليقات في الكود تخالف التنفيذ الفعلي (مثل تعليق النسخ الاحتياطي «بعد دقيقة» بينما المؤقت 24 ساعة، وتعليق خصم المخزون «كل السطور غير الملغاة مع الإضافات» بينما الكود يفلتر `status == 'pending'` فقط ويحسب `qty` الصنف وحدها).
2. اجعل تعديلاتك محددة ومتسقة مع أسلوب الملف المحيط (الألوان، `AppToast`، `sendUiCommand`، `material_ui`).
3. **ممنوع إضافة تعليقات Dart جديدة** إلا إذا طلب المستخدم ذلك صراحةً. (الإصلاحات السابقة التزمت بذلك.)
4. أي مبلغ مالي في قاعدة البيانات والخادم هو **`int` بوحدة القرش (piasters)** — 100 قرش = 1 جنيه. استخدم `Money.parseOrNull` / `Money.format` الموجودة في `lib/core/utils/money.dart` ولا تستخدم `double` في تخزين المبالغ.

---

## 2. قواعد الأمان غير القابلة للتفاوض (Non-negotiables)

### قاعدة البيانات الحية والملفات الحساسة

- قاعدة البيانات الحية للتشغيل:
  `D:\Projects\restaurant_pos\build\windows\x64\runner\Debug\resturant_databse.sqlite`
  (الاسم مكتوب فعليًا `resturant_databse` — لا «تصححه» في الكود دون ترحيل كامل.)
- افتحها **دائمًا للقراءة فقط** عبر URI صريح:

  ```python
  import sqlite3
  con = sqlite3.connect(
      r'file:D:/Projects/restaurant_pos/build/windows/x64/runner/Debug/resturant_databse.sqlite?mode=ro',
      uri=True,
  )
  ```

- **ممنوع منعًا باتًا** تعديل قاعدة البيانات الحية أو ملفاتها المصاحبة (`-wal` / `-shm`)، أو تعديل التفضيلات `SharedPreferences` الخاصة بالمستخدم، أو ملفات الترخيص `.lic` وملف المرآة `.lic_mirror_restaurant_pos` وملف `license_keys.txt`، أو ملف SQLite الجذر `D:\Projects\restaurant_pos\resturant_databse.sqlite`.
- **ممنوع طباعة أو نسخ أو عرض**:
  - أعمدة `pin_hash` أو `pin_salt` أو قيم PIN الفعلية (حتى لو صادفتها لا تعرضها في الرد).
  - التوكنز (`device_token` وغيرها) ومفاتيح الترخيص أو محتوى `license_keys.txt`.
  - البيانات المسموح بها للموظفين في التقارير والتوثيق فقط: المعرف (`id`/`code` المستخدم في الدخول مثل `B001`)، الاسم، الدور `role`، `canDiscount`، `canVoid`، `isActive`.
- في لوج الخادم: الخادم يستخدم `_safeLogPayload` لإخفاء طول نصوص `imageUrl` الطويلة (`<image N chars>`). حافظ على أي تخفيض مماثل ولا تطبع base64 كاملًا في اللوق.

### Git والملفات غير المرغوب حذفها

- آخر commit هو `ff50480ad05918449e9df8c5a3cb0f5c199f3699` (`feat: multi-order support - new order + open orders dialog` بتاريخ `2026-12-27`).
- شجرة العمل الحالية فيها **عشرات الملفات المعدّلة `M` والملفات الجديدة غير المتتبعة `??`** (بما فيها شاشات رئيسية مثل `lib/features/pos/takeaway_handover_screen.dart` و`lib/features/pos/web_cashier_screen.dart` و`lib/core/network/ui_command.dart` وأجزاء من ترحيل v9!).
- **لا تعمل `git commit` أو `git push` أو `git checkout -- <file>` أو `git reset --hard` أو `git clean` إلا إذا طلب المستخدم ذلك حرفيًا وباسم الملفات التي يقصدها.** تشغيل هذه الأوامر يمسح عملًا غير مُودع لا يمكن استرجاعه.
- لا تحذف ملفات اللوق الموجودة في جذر المشروع قبلك: `analyze_out.txt`، `build_verbose.log`، `pub_err.log`، `pub_out.log`، `seed_out.log`، وملف `pubspec.yaml.bak`.
- نظّف فقط الملفات المؤقتة التي أنشأتها أنت بنفسك.

### العمليات (Processes) وبيئة Windows

- PowerShell هو الـ shell الافتراضي هنا.
- **لا تقتل عمليات `flutter_tools` التابعة لـ VS Code** (الـ PIDs المعروفة `25388` و`37428` ما دامت هي نفسها — تحقق من سطر الأوامر قبل قتل أي عملية عامة).
- **لا تقتل عمليات Chrome الخاصة بالمستخدم.** إذا احتجت Chrome لاختبار واجهة أو طباعة PDF بلا واجهة، شغّل نسخة خاصة بك فقط بـ `--user-data-dir` داخل مجلد temp خاص بك وأغلقها عبر CDP `Browser.close` أو بقتل العملية التي تحمل `--user-data-dir` الخاص بك فقط.
- **كتابة الملفات ذرية إلزاميًا على Windows:** اكتب في ملف مؤقت في **نفس المجلد** ثم افتحه بـ `encoding='utf-8', newline='\n'`، نفّذ `f.flush(); os.fsync(f.fileno())`، ثم `os.replace(tmp, target)` مع إعادة المحاولة عند `PermissionError`. لا تكتب فوق الملفات الهدف مباشرة.
- **حد طول سطر الأوامر في Windows (`os error 206`):** لا تمرر سكربتات Python كبيرة (> ~30KB) عبر here-string داخل أمر PowerShell. استخدم أداة `write` لإنشاء ملف السكربت أو الملف الجزئي على القرص ثم نفّذه بسطر قصير، أو اكتب النصوص الطويلة في ملفات جزئية `.part` ثم ادمجها بسكربت دمج صغير.
- لا تفتح `restaurant_pos.exe` أثناء `flutter build windows --debug` — القفل على الملفات يُفشل البناء. وإذا فحصت حالة البرنامج، راقب فقط ولا تقتل عملية المستخدم دون إذنه.

---

## 3. خريطة الكود المرجعية (المسار ← أين الحقيقة؟)

| الموضوع | الملف المرجعي | الدوال/الأقسام الحاكمة |
|---|---|---|
| الإقلاع والرخصة والثيم | `lib/main.dart`, `lib/app.dart` | `SplashScreen` (6s)، `LicenseGate` (30 يوم تجربة، فحص كل دقيقة)، `themeModeProvider` (بذرة `0xFF1F4E5F`) |
| دخول الويب والتوجيه | `lib/main_web.dart` | قراءة query (`role` افتراضي `waiter`، `host`، `port`، `device`، `token`)، `_PairingGate`، `_WebHome` |
| التوجيه حسب الدور/الهدف | `lib/features/auth/auth_gate.dart` | `canOpenTarget`, `screenForRole`, `screenForTarget`, `nativeLogin`, `nativeUnbindLocalUser` |
| PIN والقفل | `lib/features/auth/pin_screen.dart` و`auth_service` | 5 محاولات → 5 دقائق قفل، `PinScreen(targetRole: ...)` |
| اختيار الدور والاتصال | `lib/features/setup/setup_screen.dart`, `connect_host_screen.dart`, `pairing_screen.dart` | 6 بطاقات، سلوك المضيف مقابل غير المضيف، `_hello` whitelist |
| الخادم المضيف | `lib/core/network/host_server.dart` | `HostServer`، `_onMessage`، `handleLocalCommand`، `_applyCommand` (36 فرع `case Cmd.`)، `_permitted`، `_activeManagerShift`، `_requireManagerShift`، `_recalc`، `applyDiscount`، `closeShift`، `_enqueuePrints`، `_runTestPrint`، `_cleanImageUrl`، `_webRoot`، `_startAutoBackup`، `_autoBackup`، `_deductIngredientsForOrder`، `_insertItems`، `_effectiveStationForItem`، `_itemPrepStations`، `_safeLogPayload`، `bindLocalUser` |
| ثوابت الرسائل | `lib/core/network/protocol.dart` | `Msg.command`/`Msg.event`، `Cmd` (39 ثابتًا منها `refund='REFUND'` غير منفّذ)، `Evt` (17 ثابتًا) |
| إرسال أوامر الواجهة والأخطاء | `lib/core/network/ui_command.dart` | `sendUiCommand` (يستخدم `wsClientProvider`، يرجع `offline` إن كان `null`)، `uiErrorText` |
| الكاشير الأصلي | `lib/features/pos/pos_screen.dart` | `PosScreen`، `_CartLine` (`prepStation`, `unsentQty`)، `_loadPrepStations`، `_showModifierDialog`، `_discount`/`_service`/`_tax`/`_total`، `_sendOrder`، `_payOrder`، `_showProforma`، `_testPrint`، `_showTableOpsBottomSheet`، `_showOpenOrders` |
| كاشير الويب | `lib/features/pos/web_cashier_screen.dart` | `WebCashierScreen` (`createOrder`/`addItems` فقط، `_printProforma`) |
| الفاتورة المؤقتة | `lib/features/pos/proforma_dialog.dart` | `ProformaDialog` و`showForOrder` (`printProforma` عند الضغط على طباعة) |
| تسليم التيك أواي | `lib/features/pos/takeaway_handover_screen.dart` | `_allTakeaway`، `_waitingOrders`، الفلاتر `all`/`mine`/`done`، `_claim`، `_handover` |
| شاشة الشيف/البار | `lib/features/kds/kds_screen.dart` | `_stationOf`, `_stationOrders`, `_showServed`, `_stationBacklog` |
| الويتر | `lib/features/waiter/waiter_screen.dart` | مسودات لكل طاولة، `_sendOrder` (`createOrder`/`addItems`)، `_markServed` (`setItemStatus` `served`) |
| المدير وإدارياته | `lib/features/manager/` و`lib/features/pos/order_history_screen.dart` | `manager_screen.dart`, `menu_items_screen.dart`, `restaurant_settings_screen.dart`, `pending_devices_screen.dart`, `backup_restore_screen.dart`, `central_sync_screen.dart`، و`order_history_screen.dart` موجود داخل مجلد `pos/` |
| الموظفون | `lib/features/staff/staff_screen.dart` | قراءة/كتابة محلية `databaseProvider`، صيغة المعرف، PIN |
| المحاسب والمالية | `lib/features/accountant/accountant_screen.dart`, `lib/features/finance/finance_screen.dart` | تبويبات المحاسب (4)، تبويبات المالية (5)، Z-report، `approveExpense`، `Cmd.refund` المعطوب |
| الورديات والطاولات والسجل | `lib/features/pos/shift_screen.dart`, `tables_screen.dart`, `order_history_screen.dart`, `tables_nav_native.dart`, `tables_nav_web.dart` | `openShift`/`closeShift`، `openPosFromTables` |
| قاعدة البيانات والترحيلات | `lib/core/db/app_database.dart`, `lib/core/db/tables.dart` | `schemaVersion = 9`، `onUpgrade` (`from < 8` ثم `from < 9`...)، `backupTo`، `restoreFrom` |
| الصور | `lib/core/utils/image_helper.dart` | `pickImageAsDataUri`, `compressImageBytes`, `encodePngDataUri`, `decodeDataUri`, `MenuItemImage` |
| أسماء الكيانات المترجمة | `lib/core/localization/entity_names.dart` و`lib/core/auth/market_seed_catalog.dart` | `categoryDisplayName`, `itemDisplayName`, `tableDisplayName` |
| المبلغ بالحروف والنقود | `lib/core/utils/amount_in_words.dart`, `lib/core/utils/money.dart` | تحويل المبالغ بالحروف وتنسيق الجنيه المصري |
| الأدوات والسكربتات | `tool/` (وليس `scripts/`) | `run_qa_multi.ps1`، `seed_server.dart`، `generate_icons.md` |
| الترجمات | `assets/translations/ar.json`, `assets/translations/en.json` | أي مفتاح جديد يُضاف في الملفين معًا |

> ملاحظة حول الاستيراد: أغلب الشاشات تستورد واجهة Material عبر الغلاف `package:material_ui/material_ui.dart` (وليس `package:flutter/material.dart` مباشرة في تلك الملفات)، وتستخدم `ConsumerStatefulWidget`/`ConsumerWidget` من Riverpod (`WidgetRef ref`). التزم بنفس نمط الاستيراد في كل ملف تعدّله.

---

## 4. ثوابت النظام المؤكدة (لا تكسرها عند التعديل)

### 4.1 الأموال والضريبة والخصم

- المعادلات الحاكمة في الخادم (`_recalc` بعد إنشاء/إضافة/خصم/إلغاء سطر):
  - `subtotal` مجموع أسعار السطور غير الملغاة (`priceSnapshot * qty` مع تعديلات الإضافات المسجلة للسطر).
  - `discount` بالقرش (أو محسوب من النسبة bp)، و`service` يُحسب من `servicePct` (القيمة الحية `servicePct = 0`).
  - الضريبة **مضمّنة في السعر (inclusive)** وليست مضافة فوق الإجمالي: `defaultTaxRate = 1400` bp (14%)، و`_tax = taxableGross - ((taxableGross * 10000) ~/ (10000 + _taxRateBp))` مع `serviceTaxable = true` في القاعدة الحية. أي أن `_total = _gross` وليس `_gross + _tax`.
- الخصم في الخادم (`applyDiscount`):
  - `_permitted`: `manager` أو (`cashier` و`canDiscount`). الكاشير لديه حد `maxDiscountPctForCashier` (`1000` = 10% حيًا).
  - يشترط `status == 'open'` عبر `_requireOpen`.
  - أنواع الخصم `fixed` (بالقرش) و`percent` (bp `<= 10000`) (و`_discountType` يقبل أيضًا `complimentary`).
  - فحص الصلاحية والحد فقط عند تغير قيمة الخصم (`if (disc != o.discount)`) — لا تُعدّل هذا الشرط دون فهم لماذا أُضيف (يمنع رفض الخصم المطبق سلفًا عند تعديل شيء آخر).
  - الأخطاء المترجمة في `uiErrorText`: `discount not allowed` → `pos.discount_not_allowed`، `discount exceeds cashier limit` → `pos.discount_exceeds_limit`. أما `invalid discount` فتظهر خامًا لغيابها من `uiErrorText`.
- الدفع `payOrder`:
  - الصلاحية `cashier`/`manager`، ويدخل ضمن الـ 12 أمرًا المشروطة بوردية مدير مفتوحة.
  - طرق الدفع `cash` و`card` و`wallet` (كل دفعة `{id, method, amount}` بالقرش). إذا كان مجموع المدفوع أقل من الإجمالي يرمي `'underpayment paid=$paid total=${o.total}'` التي تُترجم إلى `pos.underpayment`.
  - الخادم يحسب الباقي `change` ويُرجعه ضمن النتيجة، ويضبط حالة الطلب `paid`، وقبل تسجيل الدفعات يستدعي `_deductIngredientsForOrder` (انظر 4.3).
  - طباعة الإيصال النهائي تتم **مرة واحدة في الخادم فقط** عبر `_enqueuePrints` عند `payOrder` على `cashierPrinterId` (وإن غاب صف الإعداد يستخدم `printers.first.id` من قائمة الطابعات النشطة). لا تُعد استدعاء `enqueueReceipt` داخل `PosScreen._payOrder` بعد نجاح `payOrder`.

### 4.2 محطات التجهيز (`prep_station`) — لماذا «السجائر لا تذهب للمطبخ» فعلًا

- القيم الثلاث فقط: `kitchen`، `drinks`، `direct`. أي قيمة أخرى تُرفض في أوامر التحديث بـ `invalid prep station`.
- المعادلة الفعّالة الموحدة في الخادم والواجهة:
  `item.prepStation` إن كانت من القيم الثلاث، وإلا `category.prepStation` إن كانت من القيم الثلاث، وإلا `'kitchen'`.
- الحالة الابتدائية للسطر عند `_insertItems` و`scanAddItem`:
  - `direct` → `status = 'ready'` و`readyAt = now` (جاهز فورًا).
  - `kitchen` أو `drinks` → `status = 'pending'`.
- الطباعة في `_enqueuePrints` عند `createOrder`/`addItems` لكل عنصر في `result['insertedItems']`:
  - `direct` → `continue` (لا يُطبع أبدًا ولا يدخل في تذاكر المطبخ).
  - `drinks` → يُطبع **فقط** إذا كانت `cat.printerId` محددة وغير فارغة (على طابعة الفئة تلك)، وإلا يكتفي بشاشة البار KDS.
  - `kitchen` → يُطبع على `cat.printerId ?? kpId` حيث `kpId` من إعداد `kitchenPrinterId` أو `printers.last.id` عند غياب صف الإعداد. (لاحظ الفرق: الفاتورة النهائية fallback إلى `printers.first.id` وطباعة المطبخ fallback إلى `printers.last.id` عند غياب صف الإعداد نفسه، بينما الإعدادات الحية محددة بـ `pr_cashier` و`pr_kitchen`.)
- KDS لا يعرض `direct` أبدًا لأن `_stationOf` يُرجع `direct` والشاشة تعرض فقط `_station` المختارة (`kitchen` أو `drinks`).
- نصوص الواجهة المعتمدة الآن (حافظ عليها ولا ترجع لعبارة «للمطبخ» العامة):
  - زر الإرسال: `pos.send_order` («إرسال الطلب») للطلب الجديد و`pos.send_additions` («إرسال الإضافات») للإضافات.
  - رسائل نجاح `PosScreen`: كلها `direct` → `pos.order_sent_ready`؛ خليط فيه `direct` → `pos.order_sent_mixed`؛ غير ذلك → `pos.order_sent` («تم إرسال الطلب {orderNo} للتجهيز»). `WebCashierScreen` يعرض `waiter.order_sent` («تم إرسال الطلب»).
  - رسالة منع الفاتورة المؤقتة قبل الإرسال: `proforma.no_order` («أرسل الطلب أولاً لإصدار الفاتورة المؤقتة»).
  - شارات المحطة في سلة الكاشير: `pos.station_direct` («مباشر»)، `pos.station_drinks` («بار»)، `pos.station_kitchen` («مطبخ»).

### 4.3 المخزون والوصفات — الفخ الذي يجب أن تعرفه قبل لمسه

- `_deductIngredientsForOrder(oid)` تُستدعى **فقط من `payOrder` قبل إدخال الدفعات** داخل transaction.
- تفلتر سطور الطلب بـ `t.status.equals('pending')` فقط (رغم أن التعليق يقول «all non-cancelled» و«Includes modifier qty impact»).
- تحسب `totalQty = recipe.qty * item.qty` (بدون كميات الإضافات)، وإن نقص `ing.currentStock` ترمي `'insufficient_stock:...'` و**تُفشل الدفع كليًا** (وتظهر للكاشير بالإنجليزية الخام عبر `uiErrorText` default).
- النتيجة الحالية: أي صنف أصبح `cooking` أو `ready` أو `served` قبل الدفع لا يُخصم من مخزونه، وأصناف `direct` (`ready` منذ الإنشاء) لا تُخصم أبدًا.
- **لا تغيّر منطق خصم المخزون أو تعيد تصميمه من نفسك دون سؤال المستخدم صراحة** — لأن تغييره لحظة محاسبية يؤثر على المخزون الفعلي، وقد يتسبب في خصم مزدوج إن دمجته مع خصم عند `addItems`. إذا طُلب منك إصلاحه، اقترح آلية خصم واحدة حاسمة (مثل جدول حركات مخزون مرجعية بـ `orderItemId` تمنع التكرار وتُخصم عند الإرسال أو الدفع بقاعدة واضحة لكل المحطات).

### 4.4 الورديات والمصروفات والحركات النقدية

- `_activeManagerShift` = أحدث وردية `closedAt IS NULL` صاحبها مستخدم `role == 'manager'`. وجود وردية كاشير مفتوحة وحده لا يكفي للأوامر الاثني عشر المشروطة بالوردية (ويرمي `manager shift required`).
- الـ 12 أمرًا المشروطة بالوردية: `CREATE_ORDER`, `ADD_ITEMS`, `SCAN_ADD_ITEM`, `CREATE_EXPENSE`, `CREATE_REFUND`, `PAY_ORDER`, `APPLY_DISCOUNT`, `VOID_ITEM`, `CANCEL_ORDER`, `MOVE_TABLE`, `MERGE_TABLES`, `SPLIT_ORDER`.
- `openShift` و`closeShift` مقصورة على `manager` في `_permitted` (لا تُضِف `closeShift` للكاشير دون تعديل `_permitted` أيضًا لأن فحص الكود الداخلي لن يصله أصلًا).
- معادلة `expected` في `closeShift`:
  `openingCash + cashPays - cashChangeGiven - cashRefunds - ALL expenses (بصرف النظر عن status الاعتماد) - drops[type=='drop'] + pickups[type=='pickup']`، مع `cashChangeGiven` المحسوب كحد أدنى من فرق الدفع الزائد وفق الدفعات النقدية داخل الوردية.
- اعتماد المصروف `approveExpense` (للمدير/المحاسب، غير مشروط بالوردية) ينقل `pending` → `approved` فقط ولا يغير معادلة النقدية أعلاه.
- `FinanceScreen` تكتب `expenses` محليًا مباشرة بحالة `pending` (تتجاوز `CREATE_EXPENSE` والتدقيق) وتكتب `cashDrops.type` كنص حر لا يطابق `'drop'`/`'pickup'` غالبًا.

### 4.5 تسليم التيك أواي (`TakeawayHandoverScreen` + الخادم)

- الأدوار المسموح لها بـ `claimHandover` و`handoverOrder`: `cashier`، `manager`، `waiter`، `handover`.
- الدور `handover` **ليس مسموحًا له بـ `setItemStatus`** في `_permitted` (لا تضف أزرار تغيير حالة تحضير تعتمد `setItemStatus` في شاشة التسليم لأنها ستفشل بـ `forbidden` لموظف التسليم؛ التسليم نفسه يتم عبر `handoverOrder`).
- `printProforma` مسموح لـ `waiter` و`cashier` و`manager` و`handover`.
- الشاشة تعرض طلبات `takeaway` بحالة `open` أو `paid`؛ والتسليم `handoverOrder` يسمح على الطلب `open` أو `paid` ويضبط السطر `served` (فعل مسموح بعد الدفع لأنه حركة فيزيائية لا تغيير سعر).
- مدة الحجز الفعّالة 15 دقيقة (`_handoverClaimTtl = Duration(minutes: 15)`)، وأخذ الطلب من حجز شخص آخر ساري يتطلب حوار تأكيد وإرسال `force: true`.
- الأهلية في `handoverOrder` تُحسب لكل سطر من السطور النشطة غير المسلّمة بصيغة: `(allRemaining || (wantedIds != null && wantedIds.contains(id)) || (wantedIds == null && status == 'ready')) && (status == 'ready' || allowNotReady)` — وإن فرغت النتيجة يُرمى `no ready items to hand over`.
- تجاوز الحجز في الخادم: `force = pl['force'] == true || u.role == 'manager'` — المدير يتجاوز حجز أي زميل تلقائيًا، وغيره يُرفض بـ `order already claimed` ما لم تكن مدة الـ 15 دقيقة انقضت أو أُرسل `force: true` بعد تأكيد المستخدم.
- دالة `_updateHandoverMeta(..., claimToUser: true)` تُستدعى بعد كل `handoverOrder`: إذا أصبحت كل السطور غير الملغاة `served` تكتب `handedOverBy/Name/At` وتمسح الحجز (`claimedBy/Name/At = null`); وإلا فهي تضبط `handedOverAt = null` وتُبقي/تنقل الحجز للمنفّذ الحالي (`claimToUser: true`).
- في واجهة الشاشة: فلتر «الكل» (`all`) يعرض `_waitingOrders` فقط (طلبات لم تكتمل) مرتبة `_isReady` أولًا ثم `createdAt` تنازليًا (الأحدث أولًا)، وحد `.take(60)` خاص بقائمة «تم التسليم» (`_doneOrders` المبنية على `handedOverAt != null` من `_allTakeaway`). زر `proforma` في البطاقة يفتح `ProformaDialog.showForOrder` ولا يطبع مباشرة إلا عند الضغط على زر الطباعة داخلها (`proformaQueued == false` → تحذير `proforma.no_printer`).

### 4.6 الوصول للشاشات والتوجيه

- `canOpenTarget(userRole, target)`:
  - `cashier_host` → يُحوَّل إلى `cashier`، فيُسمح لـ `manager` أو `cashier` فقط.
  - `manager` → `true` للمدير **فقط** (لا يفتح شاشة المدير لأي مستخدم آخر؛ `canOpenTarget` يتحقق من `userRole == 'manager'` قبل `switch`، وهدف `manager` نفسه يسقط في `_ => false` لغير المدير).
  - `cashier` → `userRole == 'cashier'`.
  - `kds` و`drinks` → `kds` أو `chef`.
  - `waiter` → `waiter` فقط.
  - `accountant` → `accountant` فقط.
  - `handover` → `handover` أو `waiter` أو `cashier`.
- `screenForRole`: `manager` → `ManagerScreen` (تم إصلاحه من سقوطه في `PosScreen`)، `accountant` → `AccountantScreen`، `kds`/`chef` → `KdsScreen`، `waiter` → `WaiterScreen`، `handover` → `TakeawayHandoverScreen`، والباقي `PosScreen`.
- على المضيف في `SetupScreen`: كل البطاقات الست تنتقل مباشرة إلى `PinScreen(targetRole: id)` ولا تحفظ `device_role` ولا تفتح `ConnectHostScreen` أبدًا. إعادة إدخال الانتقال لـ `ConnectHostScreen` على المضيف يُرجع عطل «جار الاتصال بالكاشير».
- في الويب `main_web.dart` `_WebHome`:
  - `?role=handover` أو دور المستخدم `handover` → `TakeawayHandoverScreen`.
  - `?role=drinks` أو `?role=bar` → `KdsScreen(initialStation: 'drinks')`.
  - دور المستخدم `cashier` أو `manager` → `WebCashierScreen` (وليس `ManagerScreen` — لا تغيّر ذلك بلا طلب لأن `ManagerScreen` فيه شاشات تعتمد قاعدة البيانات المحلية غير المتزامنة على المتصفح).

### 4.6.1 الوضع الليلي (موجود فعلًا — لا تضف شاشة جديدة)

- `ThemeModeNotifier` في `bootstrap.dart` (الأسطر 71–104) يحفظ `light`/`dark`/`system` تحت مفتاح `theme_mode_v1`، والافتراضي `ThemeMode.system`.
- مفتاح التبديل موجود داخل `ManagerScreen` (`_toggleTheme` في 219–223، و`ListTile` + `Switch` في 509–538 بنصوص `manager.dark_mode` و`manager.switch_to_dark`/`switch_to_light`).
- `app.dart` يمرّر `themeMode` و`theme` و`darkTheme` (`colorSchemeSeed: 0xFF1F4E5F`)، لكن `main_web.dart` `_WebApp` يضبط `theme` فقط بلا `darkTheme`/`themeMode` → **الوضع الليلي للمضيف الأصلي فقط، لا لتبويبات الويب**.

### 4.7 الشبكة، المهلة، وملفات الويب

- مهلة الأمر في العميل 15 ثانية → ترجع `'timeout'` → `error.timeout` («انتهت مهلة الانتظار...»). انقطاع/غياب الـ `ws` يرجع `'offline'` → `error.offline`. لا تُعد ربط `timeout` أو `offline` بـ `web.connecting` أبدًا — `web.connecting` («جار الاتصال بالكاشير...») مخصص لحالة بوابة الاقتران `_PairingGate` العادية أثناء انتظار مصادقة الجهاز.
- **أي رد خطأ في `HostServer` يجب أن يحمل `requestId` الخاص بالطلب** — سبب رئيسي سابق لانتظار 15 ثانية كان إرسال استثناءات `_onMessage` العامة بدون `requestId`. حافظ على هذا في كل `catch` جديد.
- `LocalClient` (داخل المضيف) ليس `WsClient` — لا تكتب `ref.read(wsClientProvider) as WsClient` على المضيف؛ استخدم الواجهة المشتركة أو `sendUiCommand`.
- `HostServer._webRoot` يشترط وجود `index.html` و`flutter_bootstrap.js` معًا ويبحث بالترتيب: `webRoot` → `Directory.current/build/web` → `exeDir/web` → الصعود حتى 6 أب لفحص `web` و`build/web`. الترويسات الساكنة تحمل `cache-control: no-cache`.

### 4.8 الصور، النسخ الاحتياطي، الطابعات

- **صور الأصناف** تُخزن كنص `data:image/png;base64,...` في `menu_items.image_url` (schema v8) — ليست ملفات على القرص. الضغط في `pickImageAsDataUri()` يعيد الترميز PNG بأضلاع حدها الأقصى 256 → 192 → 144px حتى ≤260KB (والرجوع ≤200KB خام). الخادم يقبل حتى طول 900,000 حرف (`_cleanImageUrl` → `'invalid image'`)، والعرض عبر `decodeDataUri` الذي يشترط بادئة `data:image`. لا تضف مسارات ملفات محلية للصور لأن العملاء عبر الشبكة والويب لن يصلوا لقرص المضيف.
- **النسخ الاحتياطي:** `backupTo`/`restoreFrom` يشترطان امتداد `.sqlite.bak`. النسخ التلقائي `Timer.periodic(24h)` يبدأ بعد 24 ساعة من تشغيل الخادم (وليس بعد دقيقة). لا تحذف القيود هذه دون تحديث الواجهة والمستخدم.
- **الطباعة:** الفعلي هو TCP 9100 للطابعات `network` فقط. إعادة الطباعة من الخادم تمر عبر `PrintService` و`print_queue` (`status = 'pending'`). انتبه لعيوب الواجهة المعروفة (زر طابعة `PosScreen` يعيد طباعة `orders.first`؛ `OrderHistoryScreen` يختار أول `network` printer وهي حاليًا طابعة المطبخ `pr_kitchen`).

---

## 5. العيوب المعروفة المقبولة حاليًا (Known Issues — لا تدّعِ إصلاحها دون تعديلها)

لا «تُصلح» هذه صامتةً ضمن مهمة أخرى دون إخبار المستخدم، ولا تقل في ردك أو توثيقك إنها تعمل بينما هي معطوبة:

1. زر المرتجع في `AccountantScreen` يرسل `Cmd.refund` (`'REFUND'`) بدون `paymentId` والخادم لا يملك `case` له → `unknown command REFUND` ثم `accountant.refund_failed`. الحل الصحيح عند طلب الإصلاح: `Cmd.createRefund` مع `orderId` و`paymentId` و`amount` و`reason` من نافذة تختار دفعة من دفعات الطلب المدفوع (الأمر نفسه لا يعيد الخامات للمخزون ولا يغير حالة الطلب إلى `refunded`).
2. `FinanceScreen` حركات النقدية `cashDrops.type` نص حر → لا تدخل معظمها في `expected` ولا Z-report (`'drop'`/`'pickup'` فقط تدخل). ومصروفاتها تُدرج محليًا `pending` بلا أمر `CREATE_EXPENSE` ولا تدقيق خادم.
3. Z-report في `FinanceScreen`:
   - مفتاح PDF المعطوب `'  finance.payment_cash'.tr()` (مسافتان بادئتان) → يظهر خامًا.
   - زرا `print_report` و`save_as_text` يفتحان `_showReportDialog` فقط (لا طباعة ولا حفظ ملف).
   - زر CSV يعمل ويحفظ `<Documents>/Z_Report_<date>.csv` بترميز UTF-8 BOM (`\uFEFF`).
4. شاشات `databaseProvider` المحلية (`StaffScreen`، `FinanceScreen`، `OrderHistoryScreen`، `RecipeScreen`، وقراءات محلية داخل `PosScreen` للطاولات والوردية والطابعات): تعتمد على القاعدة المحلية ولا تصلح كبيانات لحظية للخادم إلا على المضيف. على المتصفح قاعدة `databaseProvider` محلية بالمتصفح.
5. `PosScreen._testPrint` يطبع إيصال `orders.first` (`limit(1)`) على `_receiptPrinterId` بدل `Cmd.testPrinter`.
6. `OrderHistoryScreen` يعيد الطباعة على أول طابعة `network` في الجدول (حاليًا `pr_kitchen`) متجاهلًا `cashierPrinterId`.
7. `openPosFromTables` (`tables_nav_native.dart`) يتجاهل `tableId` ويفتح `const PosScreen()` بلا اختيار طاولة.
8. لا توجد أزرار في واجهة الكاشير لـ `voidItem` أو `cancelOrder` رغم وجودهما في الخادم، ولا يوجد حقل باركود في `PosScreen` رغم دعم `lookupBarcode`/`scanAddItem`.
9. `StockScreen` و`PrintQueueScreen` و`AuditLogScreen` و`MobileScannerScreen` غير موصولة بأي نقطة تنقل في `lib/` (لا يمكن فتحها من الواجهة). أما «المرتجعات» فهي تبويب داخل `AccountantScreen`، و«المخزون/الوصفات» داخل `RecipeScreen`، و«الوضع الليلي» مفتاح `Switch` داخل `ManagerScreen` (على المضيف فقط).
10. مجموعات الإضافات لا تملك شاشة إدارة لإنشائها، وتظهر نافذتها فقط في `PosScreen` (وليس `WebCashierScreen` ولا `WaiterScreen`).
11. طباعة USB/Bluetooth غير منفذة (الدعم TCP 9100 فقط).
12. خصم المخزون يقتصر على سطور `pending` وقت `payOrder` (يفوّت `cooking`/`ready` و`direct` والإضافات) ورسالة نقصه خام `insufficient_stock:...`، والمرتجع لا يعيد للمخزون.
13. KDS:
    - **تصحيح اتهام قديم:** `kds.show_served` يستخدم `namedArgs: {'count': ...}` بشكل صحيح **ولا** يظهر `{count}` حرفيًا. أما استدعاءات العناصر النائبة المسماة بمعاملات موضعية `args:` فهي: `pos.opening_cash_pos` و`pos.note_label` و`pos.current_table` في `PosScreen`، `shift.shift_closed_detail` في `ShiftScreen`، `finance.z_report_date` (3 مواضع) و`finance.report_saved` في `FinanceScreen`، `print_queue.status` و`print_queue.order` في `PrintQueueScreen`، `stock.edit_stock` و`stock.current_stock` في `StockScreen`، `mobile_scanner.price` و`mobile_scanner.barcode` في `MobileScannerScreen`.
    - عمود «تم التسليم» يظهر في المطبخ فقط (`_showServed && _station == 'kitchen'`)، و`drinks` يحذف أسطر `served` مباشرة من الفلتر.
    - مطبخ KDS يعرض `openOrders` فقط → سطور الطلب تختفي منه فور دفع الطلب حتى لو لم تُسلَّم، بينما بار KDS يدمج `openOrders` و`paidOrders`.
14. أخطاء `uiErrorText` غير المدرجة تعود بالنص الإنجليزي الخام (`invalid discount`، `order is paid, cannot modify`، `order is closed, cannot modify`، `insufficient_stock:...` وغيرها). و`invalid printer type` يشير في `uiErrorText` إلى مفتاح `settings.error_printer_address`، و`printer not found` يشير إلى `settings.no_printers` (خطأان مطبعيان في التوجيه موجودان في الكود).
15. `restoreFrom` يرفض أي ملف لا ينتهي بـ `.sqlite.bak` رغم سماح مرشح FilePicker بـ `.bak` و`.sqlite` و`.sqlite3`، والنسخ التلقائي أول تشغيل له بعد 24 ساعة (تعليق الكود يخالفه).
16. `OPEN_DRAWER` (`openDrawer`) في الخادم يسجّل `audit` فقط ولا يحرّك درج النقدية فعليًا، ولا زر له في الواجهة.
17. `createRefund` الحقيقي في الخادم (حتى لو أُصلح الزر) لا يغيّر `order.status` إلى `refunded` ولا يعيد مكونات المخزون — لا تفترض أن هذه الحالة ستظهر في واجهة الطلبات من تلقاء نفسها.
18. الإضافات: لا تُضمَّن في `_orderJson` ولا `PrintService._build` ولا `ReceiptBuilder` (لا تظهر على الورق)؛ `_recalc` يحسبها حتى للسطور `cancelled`؛ و`_showModifierDialog` يعطّل كل مربعات مجموعة إلزامية بلا افتراضي ولا يفرض `maxSelection` إلا إذا كان `== 1`.
19. `splitOrder.itemIds` يرسل `menuItemId` بدل `orderItems.id` → `Bad state: No element` دائمًا؛ `moveTable` يحرّر المصدر بلا فحص و`mergeTables` لا يدمج الطلبات.
20. `Evt.orderMoved` و`Evt.tablesMerged` و`Evt.orderSplit` لا تُبث أبدًا، و`Evt.orderUpdated` يُطلق حتى لـ `lookupBarcode`/`openDrawer`.
21. `_publicSettingKeys` يستثني `taxMode` و`maxDiscountPctForCashier` من لقطة WebSocket؛ `PosScreen._tax` يتجاهل `taxMode`؛ `applyDiscount` يعامل `complimentary` كخصم مبلغ ثابت؛ و`stockOut` لا يفحص الرصيد الكافي.

---

## 6. سياق البيانات الحية (Live Snapshot) وقواعد التعامل معها

- مسار القاعدة الحية: `build/windows/x64/runner/Debug/resturant_databse.sqlite`
- الحجم عند آخر فحص: `823296` بايت، وSHA256: `C78341DF21E2873F5E2CCD704B10CC8A83873AAF9EB0972F3791BC34C77144F2` (لم تُعدّل القاعدة أثناء إصلاحات 2026-12-29 ولا توثيقها). إذا تغيرت البصمة لاحقًا بسبب تشغيل المستخدم للبرنامج فهذا طبيعي — تحقق فقط أنك لم تفتحها إلا `mode=ro`.
- المستخدمون النشطون (5): `B001 Bakr (manager)`، `B002 Mohamed (waiter)`، `B003 Aly (kds)`، `B004 Reda (cashier)`، `B005 Tamer (accountant)` — كلهم `canDiscount = 0` و`canVoid = 0`، ولا يوجد مستخدم بدور `handover` حاليًا.
- الطاباعتان: `pr_kitchen` (`Kitchen Printer`, `192.168.1.100:9100`, `network`, نشطة — **أول صف** عند الاستعلام) و`pr_cashier` (`Cashier Printer`, `192.168.1.101:9100`, `network`, نشطة). `owner_device_id = 'host'` لكلتيهما.
- الإعدادات الحية: `restaurantName = "Tajen beck"`، `currency = "EGP"`، `defaultTaxRate = 1400`، `servicePct = 0`، `serviceTaxable = true`، `maxDiscountPctForCashier = 1000`، `cashierPrinterId = "pr_cashier"`، `kitchenPrinterId = "pr_kitchen"`، `receiptFooter = "Thank you for your visit - Powered by PureSip"` (العنوان والهاتف والرقم الضريبي فارغة).
- الفئات الثماني ومحطاتها:
  - `kitchen`: `cat_food` (طعام، 2 صنف)، `cat_hot_meals` (وجبات ساخنة، 3 أصناف)، `cat_salads` (سلطات، صنفان).
  - `drinks`: `cat_coffee` (قهوة، 5 أصناف)، `cat_juices` (عصائر، 4 أصناف منها `mk_beyti_juice` تجاوزه على مستوى الصنف `direct`).
  - `direct`: `cat_drinks` (مشروبات، 3 أصناف كلها مباشرة)، `cat_market` (ماركت وسناكس، 10 أصناف)، `cat_cigarettes` (سجائر، 3 أصناف).
  - المجموع الفعّال: **17 `direct`، 8 `drinks`، 7 `kitchen`** (32 صنفًا، 24 لها باركود `622109...` و8 بلا باركود، وكلها متاحة `is_available=1` وضريبتها `1400`).
- الطاولات: 6 طاولات `Table 1`..`Table 6` بسعة 4 و`available`، تُعرض عربيًا «طاولة 1»..«طاولة 6».
- وردية مفتوحة واحدة فاتحها `B001` (مدير) بـ `opening_cash = 0` (لاحظ أن `openShift` يخص المدير لذا هذه الوردية تحقق `_activeManagerShift`).
- طلب حي مثال للتسليم: `20261229-0001` (حالته `paid`، الإجمالي 160.00 ج.م) يحتوي سطر `Marlboro Red` بكمية 2 وحالته `ready` → دليل حي أن `direct` جاهز ويظهر في شاشة التسليم ولا يذهب للمطبخ.
- الوصفات: 10 مكونات، 22 سطر وصفة لـ 7 أصناف فقط، 0 مصروفات، 0 مرتجعات.
- عنوان الخادم على الشبكة في بيئة المستخدم الحالية: `192.168.1.203` على المنفذ `8080` (مثل `http://192.168.1.203:8080/?role=handover`). اجعل كودك يعتمد عنوان الخادم المكتشف أو `Uri.base.host` ولا تُثبّت `192.168.1.203` hardcoded داخل التطبيق.

---

## 7. دورة التعديل والتحقق الإلزامية

بعد أي تعديل في Dart أو JSON اتبع هذا التسلسل ولا تكتفِ ببناء واحد منهما:

```powershell
# 1) فحص التحليل الثابت (الهدف دائمًا No issues found!)
flutter analyze lib

# 2) الاختبارات (الحالة المرجعية الحالية: 153 passed, 1 skipped, 0 failed)
flutter test

# 3) بناء سطح المكتب بعد التأكد من إغلاق أي عملية restaurant_pos.exe مفتوحة
flutter build windows --debug

# 4) بناء الويب (إن كان التعديل يظهر في المتصفح أو الترجمات — وهو غالبًا كذلك)
flutter build web
```

تحققات إلزامية بعد البناء:

1. **ملفات الويب الثلاثة:** تأكد من وجود وحداثة تاريخ تعديل `build/web/index.html` و`build/web/flutter_bootstrap.js` و`build/web/main.dart.js`. حدث في هذه البيئة أن التتابع المباشر `build windows --debug` ثم `build web` ترك `index.html` غير موجود — إذا غاب أعد تشغيل `flutter build web` منفردًا وافحص مجددًا.
2. **كود الـ Debug الفعلي:** في وضع Debug لا يُعاد توليد `restaurant_pos.exe` بالضرورة؛ الكود داخل `build/windows/x64/runner/Debug/data/flutter_assets/kernel_blob.bin`. تأكد من تحديث وقت تعديل `kernel_blob.bin` بعد كل بناء.
3. **ترجمات JSON:** إذا أضفت مفاتيح في `ar.json` أو `en.json` فتأكد من صحة JSON ومن وجود المفتاح بنفس البنية المتداخلة في **الملفين معًا** (`json.load` ثم فحص تطابق مجموعة المفاتيح المسطّحة)، ولا تضع مسافات بادئة أو لاحقة في المفتاح (`'  finance.payment_cash'` خطأ وقع سابقًا).
4. **التشغيل الفعلي لدى المستخدم:**
   - عملية `restaurant_pos.exe` التي فُتحت قبل البناء ما زالت تنفذ الكود القديم المحمّل في ذاكرتها → **يجب إغلاقها بالكامل وإعادة فتحها**.
   - المتصفح يحتفظ بـ `main.dart.js` القديم في ذاكرة التبويب → **يجب تحديث الصفحة بـ `Ctrl+F5`**.
   - لا تخبر المستخدم بأن التعديل ظهر في برنامجه قبل ذكر هاتين الخطوتين بوضوح.

### مراجعة ما ستغيّره قبل الكتابة

- هل الشاشة التي أعدّلها تعتمد `sendUiCommand` (WS) أم `databaseProvider` (محلي) أم `_sendCommand` الخاص بالشاشة (`PosScreen` فيه `_sendCommand` يستدعي `ws.sendCommand` مباشرة ويعرض `_error` ولا يمر كل شيء عبر `uiErrorText` — انتبه لذلك عند عرض رسالة خطأ جديدة فيه: `PosScreen._sendCommand` يعيد الخريطة `res` ليستخرجها المستدعي بـ `res['error']`، بينما أماكن أخرى تعرض `_error` نصًا)؟
- هل الإجراء جديد يحتاج `Cmd` في `protocol.dart` **و** فرع `case` في `_applyCommand` **و** فرع في `_permitted` **و** تحديد هل يدخل في `shiftRequired` أم لا **و** اختبار وحدة؟ (نسيان `_permitted` يجعل `default DENY` يرفضه بـ `forbidden` دائمًا حتى لو كتبت `case` كاملًا.)
- إذا كانت الرسالة من نوع تحتاج دعم `_hello` أو اختيار دور جديد: راجع `_hello` whitelist في `host_server.dart`، و`ConnectHostScreen` و`PairingScreen` و`auth_gate.dart` (`canOpenTarget` و`screenForRole` و`screenForTarget`) و`main_web.dart` و`setup_screen.dart` معًا.

---

## 8. الإجابات المرجعية المعتمدة لشكاوى المستخدم الأربع

عند سؤال المستخدم أو أي وكيل آخر عن هذه النقاط، استخدم الحقائق التالية (لا تخترع أسبابًا أخرى):

1. **«الماركت والسجائر بتروح للمطبخ — وعايز رايك»:**
   - رأينا الفني: إسناد الماركت والسجائر والمشروبات الجاهزة إلى محطة **`direct` («مباشر»)** هو **القرار الصحيح**، والخادم مطبّقه بشكل سليم أصلًا: السطر يُنشأ `status='ready'` مع `readyAt` فورًا، و`_enqueuePrints` يتخطاه (`continue`) فلا يطبع على طابعة المطبخ، وشاشة KDS لا تعرضه (`_stationOf` يعيد `direct` والشاشة تعرض `kitchen` أو `drinks` فقط)، ويظهر فورًا في شاشة تسليم التيك أواي (`orderType = 'takeaway'`, حالة `open` أو `paid`). الطلب الحي `20261229-0001` (مدفوع، 160.00 ج.م) فيه `Marlboro Red` بكمية 2 بحالة `ready` يثبت ذلك.
   - سبب الشكوى كان **نصوص الواجهة فقط** («إرسال للمطبخ» و«تم إرسال الطلب للمطبخ» و`proforma.no_order` القديمة التي ذكرت المطبخ) وليس إرسال بياناتها للمطبخ.
   - ما تم إصلاحه: زر «إرسال الطلب» (`pos.send_order`) والإضافات (`pos.send_additions`)، ورسائل النجاح الثلاثة حسب محطة السلة (`order_sent_ready` / `order_sent_mixed` / `order_sent` بصياغة «للتجهيز»)، وتعديل `proforma.no_order` («أرسل الطلب أولاً لإصدار الفاتورة المؤقتة»)، وإضافة شارة المحطة الملوّنة («مباشر»/«بار»/«مطبخ») لكل سطر في سلة `PosScreen`، وتوضيح معادلة المحطة الفعّالة (صنف ← فئة ← `kitchen`).

2. **«عند الضغط على حاجة تظهر رسالة جار الاتصال بالكاشير...» (`web.connecting`):**
   - الأسباب الفعلية التي وُجدت:
     - `SetupScreen` كان يوجّه بطاقات الكاشير/الشيف/الويتر/المدير/المحاسب على المضيف نفسه إلى `ConnectHostScreen` ويحفظ `device_role`، فيدخل المضيف في محاولة اتصال شبكي بنفسه وفي مسار `LocalClient as WsClient` الخاطئ.
     - `uiErrorText` كان يحوّل خطأي `timeout` و`offline` إلى `web.connecting` — فتحوّل أي تأخير 15 ثانية أو غياب سوكيت إلى الرسالة المضللة «جار الاتصال بالكاشير...».
     - `HostServer._onMessage` كان يرسل أخطاء الاستثناء العامة بدون `requestId`، فيفقد العميل تطابق الرد وينتظر حتى `timeout`.
     - `PinScreen` كان يعامل أخطاء WebSocket كبيانات دخول خاطئة/عامة، والمدير على المضيف كان يدخل `PosScreen` بلا زر خروج واضح لأن `screenForRole` كان يسقط للوضع الافتراضي.
     - عدم العثور على مجلد الويب `build/web` عند إقلاع الخادم من مسار عمل آخر (عالج في `_webRoot` بالصعود حتى 6 مستويات مع `no-cache`).
   - الحالة الطبيعية الوحيدة المتبقية لرسالة «جار الاتصال بالكاشير...»: بوابة `_PairingGate` في `main_web.dart` أثناء انتظار اعتماد الجهاز على الخادم (`authenticated == false`) — وهي حالة انتظار اتصال فعلية لا خطأ تشغيل.
   - التعديلات المطبقة: مسار المضيف المباشر في `SetupScreen`، فصل `error.timeout` و`error.offline` و`common.failed` و`auth.invalid_credentials` في `uiErrorText`، إعادة `requestId` في رد الخطأ داخل `_onMessage`، استخدام `uiErrorText` في `PinScreen`، توجيه المدير لـ `ManagerScreen`، وحماية `connect.host_not_client`.

3. **«شاشة التسليم مخفية / مش لاقيها»:**
   - اسمها `TakeawayHandoverScreen` ومفتاح عنوانها `handover.title` («تسليم التيك أواي»).
   - مداخل الوصول الفورية **قبل** إغلاق البرنامج القديم:
     - المتصفح: `http://192.168.1.203:8080/?role=handover` (نسخة `build/web` تحتوي الشاشة) — تسجيل الدخول بأي مستخدم من الأدوار المسموحة (`manager`/`waiter`/`cashier`)؛ ملاحظة فتحها عبر `?role=handover` لمستخدم دوره مثلًا `kds` يعرض الشاشة لكن أوامر التسليم سترفضها صلاحيات الخادم.
     - أيقونة `Icons.takeout_dining_outlined` في AppBar (كانت غير مكتوب بجوارها نص في النسخة القديمة) داخل الكاشير أو الويتر، أو بطاقة «تسليم التيك أواي» في `ManagerScreen` (يدخلها المدير من الكاشير عبر شاشة اختيار الدور أو `?role=...` حسب الجهاز).
   - المداخل المضافة بعد إغلاق `restaurant_pos.exe` وفتحه الجديد وعمل `Ctrl+F5` في المتصفح:
     - البطاقة السادسة في `SetupScreen` («تسليم التيك أواي») مع `PinScreen(targetRole: 'handover')`.
     - أزرار نصية باسم «تسليم التيك أواي» في AppBar كلٍّ من `PosScreen` و`WebCashierScreen` (واحد منها موجود بالفعل بجوار أيقونة الطابعة في AppBar الأصلي).
     - دعم `handover` في `screenForRole` و`screenForTarget` و`canOpenTarget` و`_hello` و`ConnectHostScreen` و`PairingScreen` و`_WebHome` و`StaffScreen` («موظف تسليم»).
   - لا يوجد في قاعدة البيانات الحية مستخدم بدور `handover` حاليًا: للاستخدام الفوري سجّل بحساب `Bakr` (مدير) أو `Reda` (كاشير) أو `Mohamed` (ويتر) — ولا تُنشئ مستخدمًا بكتابة SQL مباشرة في القاعدة الحية، بل من `StaffScreen` على المضيف.

4. **«فين بيتخزن صور المنتجات؟»:**
   - تُخزن كنص **PNG Data URI** (`data:image/png;base64,...`) مضغوطة داخل العمود **`menu_items.image_url`** في ملف SQLite نفسه (`resturant_databse.sqlite` على المضيف، الجدول `menu_items`، العمود المضاف في schema v8). **ليست ملفات صور مستقلة في مجلد على القرص.**
   - إضافتها من `MenuItemsScreen` ← `pickImageAsDataUri()` (`lib/core/utils/image_helper.dart`) ← ضغط PNG بحدود ضلع 256/192/144px تحت ~260KB ← تحقق الخادم في `_cleanImageUrl` (≤900,000 حرف) عبر `createMenuItem`/`updateMenuItem` (للمدير فقط) ← العرض عبر `decodeDataUri`/`MenuItemImage`، وتنتقل تلقائيًا في لقطات WS ونسخ `.sqlite.bak` الاحتياطية.

---

## 9. دليل المستخدم المصوّر ثنائي اللغة (PDF / HTML)

المخرجات المعتمدة عند طلب تحديث دليل المستخدم:

- `D:\Projects\restaurant_pos\docs\PURESIP_POS_USER_GUIDE.pdf`
- `D:\Projects\restaurant_pos\docs\PURESIP_POS_USER_GUIDE.html`
- نسخة للمستخدم في `D:\Downloads\PURESIP_POS_USER_GUIDE.pdf`
- مرجع التصميم البصري (للقراءة فقط وليس للتعديل): `D:\Downloads\on the run\POS_OPERATOR_GUIDE.pdf`.

### مواصفات التصميم والتخطيط المتبعة

- مقاس A4 صريح لكل صفحة (`<section class="page">` بعرض `210mm` وارتفاع `297mm` مع `@page { size: A4; margin: 0; }` وفواصل صفحات صريحة `break-after: page`).
- **بنية الصفحة على نمط المرجع:** شريط بطل كحلي (`#102542`) في الصفحة الأولى + شريط حبوب ملخص (pills) بخلفية `#F8FAFC`، ثم لكل قسم:
  - شريط عنوان القسم بعرض الصفحة كاملًا يحمل رقم القسم وعنوانه بالإنجليزية على اليسار وبالعربية على اليمين.
  - داخل القسم حاوية عمودين `.cols` (flex): عمود إنجليزي يسار `dir="ltr"` وعمود عربي يمين `dir="rtl"` بمحاذاة متقابلة للفقرة نفسها.
- الخطوط محلية عبر `@font-face` (`Cairo.ttf` / `Tajawal` للعربية، `Inter` للاتيني، `NotoSansMono` للأكواد) — لا تعتمد تحميل خطوط من الإنترنت أثناء التصيير بلا اتصال.
- نصوص الترجمة المقتبسة من الواجهة تُسحب حرفيًا من `assets/translations/ar.json` و`en.json` بدالة `t(key, lang)` تفشل (`KeyError`) إن كان المفتاح غير موجود (لتكتشف أي مفتاح متغير فورًا بدل طباعة النص المفتاح خامًا). أسماء الأصناف والفئات والطاولات تُؤخذ عبر نفس منطق `entity_names.dart` (أو من بيانات مُجهزة مسبقًا بنفس القواعد).
- **فحص التخطيط برمجيًا (إلزامي — لا تعتمد على مجرد عدد الصفحات):**
  1. عبر Chrome headless مع CDP (`Runtime.evaluate`) قبل `Page.printToPDF` (مع `printBackground: True` و`preferCSSPageSize: True`): افحص كل `.page` لعدم وجود `scrollHeight > clientHeight` ولا `scrollWidth > clientWidth`، وأن أسفل آخر عنصر محتوى قبل التذييل أقل من أو يساوي `footer.getBoundingClientRect().top`، وأن عناصر الصفحة داخل حدود الصفحة (`210mm` × `297mm`).
  2. اجعل التذييل داخل التدفق العادي (`display:flex; flex-direction:column` على `.page` مع `margin-top:auto` للتذييل) بدل `position:absolute` حتى يلتقط فحص التداخل تزاحم النص معه فورًا.
  3. بعد التوليد افحص ملف PDF بمكتبة `pymupdf` (`fitz`): عدد صفحات PDF الناتج يساوي عدد عناصر `.page` تمامًا (إذا زاد عدد الصفحات فذلك دليل تدفّق صفحة HTML خارج حدودها ويجب تقليص المحتوى في تلك الصفحة لا تركها تنكسر)، وجميع `bbox` النصوص داخل مستطيل الصفحة، ولا يوجد نص محتوى يتداخل مع صندوق التذييل، ووجود نص إنجليزي وعربي في كل صفحة.
  4. لا تعتمد على قراءة الصور بالنموذج للتحقق من التخطيط — استخدم الفحص البرمجي أعلاه (`scrollHeight`، `getBoundingClientRect`، `page.get_text("blocks")`).
- عند التصدير النهائي للملفات الثلاثة اكتب بشكل ذري (ملف temp ثم `fsync` و`os.replace`) داخل المجلد الهدف نفسه، وأنشئ مجلد `docs/` إن لم يكن موجودًا.

---

## 10. ملخص سريع لما نُفّذ وما تبقى (حتى 2026-12-29)

### نُفّذ وتم التحقق منه

- إصلاح لبس «إرسال للمطبخ» للمباشر (أزرار، رسائل توست، شارات محطة السلة، `proforma.no_order`) + ترجمات جديدة في `ar.json` و`en.json`.
- إصلاح «جار الاتصال بالكاشير...» عند الضغط (مسار مضيف `SetupScreen` المباشر، فصل `timeout`/`offline`، إرجاع `requestId` في أخطاء `_onMessage`، `ConnectHostScreen` و`connect.host_not_client`، `PairingScreen`، `_hello` لدور `handover`).
- إظهار وتوجيه شاشة التسليم (بطاقة سادسة في `SetupScreen`، أزرار نصية في `PosScreen` و`WebCashierScreen`، دعم `handover` في `auth_gate.dart` و`main_web.dart` و`StaffScreen`، `screenForRole('manager')` إلى `ManagerScreen`).
- إصلاحات الخصم والدفع والإيصال (`_payOrder` لا يرسل `applyDiscount` إلا إن `_discount > 0` ويتوقف عند فشل الخصم، حذف طباعة الإيصال المحلية المكررة، شرط تغير الخصم في الخادم، ترجمة أخطاء الخصم والنقص في `uiErrorText` مع `error.timeout` و`error.offline`).
- إصلاح `_webRoot` و`Cache-Control: no-cache` في `host_server.dart`.
- تحديث `README.md` و`PROJECT_PROMPT.md` بالكامل لتطابق الكود الفعلي والقاعدة الحية دون تعديل القاعدة الحية أو التفضيلات أو ملفات الترخيص.

### لم يُنفّذ عمدًا (بانتظار قرار المستخدم)

- إصلاح زر مرتجع المحاسب (`Cmd.refund` → `createRefund` بواجهة اختيار الدفعة) — **لم يُغيَّر** لأنه يغيّر تدفق محاسبي يحتاج مواصفات واجهة واضحة.
- تعديل طريقة خصم المخزون أو معادلة مصروفات الوردية أو نوع `cashDrops` أو سلوك أزرار Z-report أو `_testPrint` أو طابعة `OrderHistoryScreen` أو توصيل `StockScreen`/`MobileScannerScreen` — جميعها موثّقة في القسم 5 أعلاه كعيوب معروفة، ولا تذكر للمستخدم أنها تم إصلاحها.

### القاعدة الذهبية عند الرد على المستخدم

- اذكر المسارات الكاملة للملفات التي عدّلتها أو أنشأتها (قابلة للنقر).
- فرّق بوضوح بين: **تم إصلاحه في الكود والبناء**، و**يعمل أصلًا في الخادم لكن الواجهة كانت مضللة**، و**عيب متبقٍ لم يُصلح بعد**.
- ذكّر دائمًا بإغلاق وفتح `restaurant_pos.exe` وعمل `Ctrl+F5` في المتصفح.
- اكتب الرد النهائي للمستخدم بلغته (العربية المصرية الواضحة)، بلا حشو ولا مصطلحات غامضة بلا شرح.

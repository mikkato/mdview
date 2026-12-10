# Research: интеграция mdview в «Открыть в…» (VIEW intent), minSdk 31 → target 37

Дата: 2026-12-10. Исследователь: read-only волна. Все ключевые утверждения — с URL.
Проверено по: developer.android.com, android.googlesource.com (AOSP), pub.dev, github.com (API).

---

## 1. AndroidManifest: точный набор intent-filter

### 1.1 Правила матчинга, которые всё определяют (проверено в исходниках AOSP)

`IntentFilter.matchData()` / `findMimeType()` (AOSP `frameworks/base/core/java/android/content/IntentFilter.java`, refs/heads/main):

- **Фильтр с `mimeType` без `scheme` неявно принимает только `content:` и `file:`** (и intent без scheme). Схема `http(s)` и прочие не сматчатся. Подтверждено и в доке `<data>`: «If filter has mimeType but no scheme, the content: and file: schemes are assumed» — https://developer.android.com/guide/topics/manifest/data-element
- **Если `<data>` вообще без `scheme`, path/host-атрибуты игнорируются** — чтобы работал `pathPattern`/`pathSuffix`, обязаны быть `scheme` + `host` (host хотя бы `*`) — там же, в доке `<data>`.
- **Intent с типом `*/*` матчится с ЛЮБЫМ фильтром, у которого задан хоть один mimeType** (`findMimeType`: `if (type.equals("*/*")) return !t.isEmpty();`). Это двусторонняя ловушка: (а) плохо ведущий менеджер с типом `*/*` попадёт к нам, если мы что-то объявили; (б) объявлять `*/*` в фильтре без path-ограничения = ловить все VIEW-интенты подряд.
- Intent с `type=text/plain` сматчится только если `text/plain` явно перечислен в фильтре.
- MIME/scheme-матчинг **case-sensitive** — всё пишем строчными (дока `<data>` и javadoc `IntentFilter.matchData`).
- `pathSuffix` и `pathAdvancedPattern` введены в **API 31** (дока `<data>`) — ровно наш minSdk; они заменяют уродливые цепочки `.*\..*\.md` у Markor.

### 1.2 Система знает `.md` → `text/markdown`

Таблица MIME Android генерится из `external/mime-support/mime.types` (`java_genrule debian.mime.types.minimized` в `external/mime-support/Android.bp`): в тегах `android-12.0.0_r1` и `android-16.0.0_r1` есть строка `text/markdown md markdown` — https://android.googlesource.com/platform/external/mime-support/+/refs/tags/android-12.0.0_r1/mime.types (строка 746). Значит `MediaStore`/`MediaProvider.getType(contentUri)` и `MimeTypeMap.getMimeTypeFromExtension("md")` вернут `text/markdown`, а `mdown/mdtxt` — **нет** (в mime.types только `md markdown`), для них менеджер даст `text/plain`, `application/octet-stream` или ничего.

`Intent.resolveType()`: явный `type` важнее данных; если type не задан и схема `content` — спрашивается провайдер (`resolver.getType(uri)`) — AOSP `core/java/android/content/Intent.java` (≈строка 9215), https://developer.android.com/reference/android/content/Intent#resolveType(android.content.ContentResolver). Отсюда: **один и тот же .md придёт то как text/markdown, то как text/plain, то вообще без type** — зависит от того, поставил ли менеджер `setType()`.

### 1.3 Рекомендуемый манифест (два фильтра, не один)

```xml
<activity
    android:name=".MainActivity"
    android:exported="true"
    android:launchMode="singleTask"
    android:configChanges="orientation|keyboardHidden|keyboard|screenSize|locale|layoutDirection|fontScale|screenLayout|density|uiMode"
    android:windowSoftInputMode="adjustResize">

    <!-- (обязательно существующий MAIN/LAUNCHER фильтр опущен) -->

    <!-- Фильтр A: по MIME. Без scheme ⇒ неявные content:/file: -->
    <intent-filter>
        <action android:name="android.intent.action.VIEW" />
        <category android:name="android.intent.category.DEFAULT" />
        <data android:mimeType="text/markdown" />
        <data android:mimeType="text/x-markdown" />   <!-- любят Linux-исходные менеджеры -->
        <data android:mimeType="text/plain" />        <!-- большинство ФМ для .md -->
        <data android:mimeType="application/octet-stream" /> <!-- иногда для неизвестных -->
    </intent-filter>

    <!-- Фильтр B: по расширению. Требует scheme+host (см. 1.1). -->
    <intent-filter>
        <action android:name="android.intent.action.VIEW" />
        <category android:name="android.intent.category.DEFAULT" />
        <data android:scheme="content" android:host="*" android:pathSuffix=".md" />
        <data android:scheme="content" android:host="*" android:pathSuffix=".markdown" />
        <data android:scheme="content" android:host="*" android:pathSuffix=".mdown" />
        <data android:scheme="content" android:host="*" android:pathSuffix=".mdtxt" />
        <data android:scheme="file"    android:host="*" android:pathSuffix=".md" />
        <data android:scheme="file"    android:host="*" android:pathSuffix=".markdown" />
        <data android:scheme="file"    android:host="*" android:pathSuffix=".mdown" />
        <data android:scheme="file"    android:host="*" android:pathSuffix=".mdtxt" />
    </intent-filter>
</activity>
```

Замечания:
- **`pathSuffix` вместо `pathPattern`**: цепочки `.*\..*\.md` (10 шт. на расширение) у Markor — наследие до API 31; в AOSP-доке прямо сказано, что алгоритм pathPattern — однопроходный без backtracking, `.*` ленив, и рекомендует pathPrefix/pathSuffix вместо паттернов с `.*` — https://developer.android.com/guide/topics/manifest/data-element. Markor как образец «как делают все markdown-вьюеры» (Apache-2.0, идеями заимствуем, кодом — нет): https://github.com/gsantner/markor/blob/master/app/src/main/AndroidManifest.xml (фильтры VIEW с `text/*`, `text/markdown`, `text/x-markdown`, `application/octet-stream`, `*/*`+pathPattern).
- **`pathSuffix` регистрозависим?** Дока не обещает case-insensitive — на практике `.MD` файлы теряются. Минимизируем: принимаем `.MD` вторым набором либо полагаемся на фильтр A (обычно для `.MD` MediaStore всё равно отдаёт text/markdown — расширение в MimeMap ищется lowercase, а имя файла в path при этом `.MD` не сматчится pathSuffix — принять как известный edge-case).
- **Не добавляем `android:mimeType="*/*"` без path** — перехватим все VIEW (см. 1.1 про findMimeType), чем гремит рецепт `mimeType="*/*" scheme="content"` из README receive_sharing_intent (https://pub.dev/packages/receive_sharing_intent) — для нашего «не перехватывать всё подряд» он не годится.
- **`.text`?** В программе он упомянут; расширения `.text` в системном MimeMap нет — либо отдельный pathSuffix=".text" (шумно), либо не делать. Рекомендация: не делать в v1.
- `application/octet-stream` — спорный: добавляет нас в chooser на скачанные «непонятные» файлы. Markor его держит. Оставить, с runtime-фильтром (см. ниже).
- **BROWSABLE не добавляем** — нам не нужны клики из браузера.
- Runtime-валидация обязательна: даже с этими фильтрами к нам придут чистые `.txt` (через text/plain) и мусорные octet-stream. Политика: определили markdown-расширение или содержимое похоже на markdown — открываем; иначе показываем «открыть как текст»/plain-вью (не падаем, не молчим).

### 1.4 file:// vs content://

- С API 24 отправитель `file://` ловит `FileUriExposedException` (https://developer.android.com/reference/android/os/FileUriExposedException), поэтому современные менеджеры шлют `content://`. Но сам приём `file://` не запрещён, и старые/кустарные ФМ (особенно OEM-китайские) его шлют — поэтому фильтр `scheme="file"` держим.
- **`file://` не даёт никаких прав**: read-доступ к пути зависит от наших разрешений. На API 29+ (scoped storage) прямое чтение произвольного `file:///storage/emulated/0/...` без `MANAGE_EXTERNAL_STORAGE` не гарантировано даже если файл «публичный» — надёжный путь только через MediaStore/SAF. Итог: `file://` читаем try/catch, при AccessFailure предлагаем пересохранить/открыть через SAF (`ACTION_OPEN_DOCUMENT`).

---

## 2. Пакет не нужен: нативный Kotlin-шлюз + MethodChannel

### 2.1 Статус пакетов (проверено 2026-12-10)

| пакет | статус | факт |
|---|---|---|
| `flutter_app_actions` | **мёртв** | pub.dev отвечает 404 (проверено HTTP), репо KasimirVB/flutter_app_actions — 404. Не использовать. |
| `receive_sharing_intent` 1.9.0 | жив, Apache-2.0 (https://pub.dev/packages/receive_sharing_intent/license) | Заточен под SEND/SEND_MULTIPLE («share sheet»); для VIEW-«Open With» — обходной мануал с `mimeType="*/*"`; на трекере подтверждённые проблемы «Open With» и дропа интентов на cold start (issue #250: https://github.com/KasemJaffer/receive_sharing_intent/issues/250; список issues: https://github.com/KasemJaffer/receive_sharing_intent/issues). Тянет лишний Kotlin/плагин-слой. |
| `app_links` 7.2.2 | жив, Apache-2.0 (https://pub.dev/packages/app_links/license) | Позиционируется как App Links / Deep Links / custom URL schemes — это про http/схемные URI, не про MIME-typed VIEW с content://. Не наш кейс. |
| `share_handler`, `receive_intent` | живы (MIT) | Ниша — share-экстеншены/общий intent-бродкаст; не закрывают persistable-permission/VIEW-mIME сценарий без того же самодельного слоя. |

**Вывод: пакет не нужен.** Наш случай (VIEW + MIME/расширение + content:// + persist + recent files) требует собственного кода в любом случае; пакет лишь добавит зависимость. Flutter сам умеет deep-linking только для URL-роутов (docs.flutter.dev/ui/navigation/deep-linking), content-интенты — вне его модели.

### 2.2 Рабочий паттерн (Flutter 3.x / engine embedder, любой 3.4x; singleTask)

`MainActivity.kt`:

```kotlin
package dev.mikkato.mdview

import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    private var pendingIntentJson: String? = null   // холодный старт: Dart ещё не готов
    private var channel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mdview/intents")
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                // Dart спросил интент при старте (cold start)
                "getInitialIntent" -> { result.success(pendingIntentJson); pendingIntentJson = null }
                // Dart подтвердил, что обработал — иначе не чистим
                "acknowledgeIntent" -> { result.success(true) }
                else -> result.notImplemented()
            }
        }
        channel = ch
        // ВАЖНО: на cold start intent уже здесь (getIntent()), а Dart-isolate ещё не поднялся —
        // кэшируем, Dart заберёт через getInitialIntent.
        pendingIntentJson = describeIntent(intent)
    }

    // hot/warm start: singleTask + CLEAR_TOP ⇒ новый интент приходит сюда, НЕ recreated()
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)  // без этого getIntent() на последующих recreation покажет старый
        val json = describeIntent(intent) ?: return
        val ch = channel
        if (ch != null) ch.post { ch.invokeMethod("onIntent", json) } else pendingIntentJson = json
    }

    private fun describeIntent(i: Intent?): String? {
        if (i == null || (i.action != Intent.ACTION_VIEW && i.action != Intent.ACTION_SEND)) return null
        val uri: Uri = i.data ?: i.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java) ?: return null
        val type: String? = i.type ?: i.resolveType(contentResolver)
        return """{"uri":"${uri}","mime":"$type","action":"${i.action}"}"""
    }
}
```

Manifest: `launchMode="singleTask"` + `exported="true"` (см. 1.3). Тот же совет даёт и README receive_sharing_intent: singleTask «to prevent creating new activity instance on every new intent» (https://pub.dev/packages/receive_sharing_intent); поведение launchMode — https://developer.android.com/guide/topics/manifest/activity-element#lmode.

Dart-сторона (app root, разово):

```dart
const ch = MethodChannel('mdview/intents');

void initIntentHandling(void Function(IntentPayload) open) {
  ch.setMethodCallHandler((c) async {
    if (c.method == 'onIntent') open(IntentPayload.parse(jsonEncode(c.arguments)));
  });
  // cold start
  final initial = await ch.invokeMethod<String>('getInitialIntent');
  if (initial != null) open(IntentPayload.parse(initial));
}
```

Почему singleTask, а не стандартный multiple/singleTop: `standard` плодёт новые инстансы активности на каждый «Открыть в…», `singleTop` работает только если активность уже на вершине стека; `singleTask` гарантирует один экземпляр + `onNewIntent` из любой позиции стека (developer.android.com/guide/topics/manifest/activity-element#lmode).

---

## 3. Чтение content://, DISPLAY_NAME, persistable, scoped storage (API 31+)

1. **Права.** Отправитель обязан добавить `FLAG_GRANT_READ_URI_PERMISSION`; многие менеджеры добавляют и `FLAG_GRANT_PERSISTABLE_URI_PERMISSION`. Без read-grant чтение `openInputStream` упадёт с SecurityException — ловим и деградируем в SAF.
2. **Заголовок-имя.** `contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)` → `OpenableColumns.DISPLAY_NAME`; для document-URIM — `DocumentsContract.Document.COLUMN_DISPLAY_NAME`. Для `content://media/...` также можно `MediaStore.MediaColumns.DISPLAY_NAME/TITLE`. Это и имя в «recent», и основа для угадывания расширения, когда mime=text/plain. (OpenableColumns / DocumentsContract — reference docs на developer.android.com.)
3. **Persist.** Прямые цитаты из доков:
   - `FLAG_GRANT_PERSISTABLE_URI_PERMISSION`: «the URI permission grant can be persisted across device reboots until explicitly revoked with Context.revokeUriPermission… the receiving application must call ContentResolver.takePersistableUriPermission to actually persist» — https://developer.android.com/reference/android/content/Intent#FLAG_GRANT_PERSISTABLE_URI_PERMISSION
   - `takePersistableUriPermission`: «Once taken, the permission grant will be remembered across device reboots. Only URI permissions granted with FLAG_GRANT_PERSISTABLE_URI_PERMISSION can be persisted» — https://developer.android.com/reference/android/content/ContentResolver#takePersistableUriPermission(android.net.Uri,%20int)
   - Шаблон: try/catch(SecurityException) — если отправитель grant не предложил, persist невозможен (частый случай у сторонних ФМ):
     ```kotlin
     try {
         contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
     } catch (_: SecurityException) { /* не предложили — живой только текущий grant */ }
     ```
   - `getPersistedUriPermissions()` отдаёт сохранённые выдачи (там же) — по нему строим recent list и чистим протухшие (provider умер → SecurityException при чтении → удаляем запись из рецента).
4. **Надёжность для рецента**: персистable переживает reboot, но не защищает от удаления файла/смены провайдера. Практика robust-viewer: на «открыть» читать побайтово в кэш приложения (app-specific storage не требует пермишенов), recent хранить как {uri, name, cachePath, ts}; открытие из кэша всегда работает, live-reload — по URI когда grant ещё жив.
5. **Scoped storage (API 29+, и особенно 30+ для file://)**: никаких `Environment.getExternalStorageDirectory()`-обходов, READ_EXTERNAL_STORAGE не просим (он и так capped на 32, API 33 заменил на READ_MEDIA_*); для «открыть файл самому» — `ACTION_OPEN_DOCUMENT` (returns persistable grants per Intent.ACTION_OPEN_DOCUMENT docs: https://developer.android.com/reference/android/content/Intent#ACTION_OPEN_DOCUMENT — «persistable read and write permission grants… takePersistableUriPermission»).

---

## 4. Harmony OS «AOSP 12»

- Граница рынка: HarmonyOS 1–4 (до 2024, включая HarmonyOS 4.x — AOSP-based, APK работают штатно); **HarmonyOS NEXT / 5+ AOSP-слой вырезан полностью, APK не устанавливаются** — https://en.wikipedia.org/wiki/HarmonyOS_5 («does not include the Android AOSP core and is incompatible with Android applications», аналогично разборы: https://bestforandroid.com/huawei-hongmeng-os). Для нашего требования «Harmony OS, совместимая с AOSP 12» (т.е. HarmonyOS 3/4-эпохи) вывод: **стандартные intent-фильтры работают как на AOSP** — интент-разрешение реализует AOSP PackageManager/IntentResolver, ничего проприетарного в трактовке ACTION_VIEW нет (тест-верификация на реальном устройстве всё равно нужна; эмулятора без Huawei-сервисов мало).
- Известные грабли по этому классу устройств (все — следствия AOSP-механики + OEM-приложения Huawei «Files»):
  1. Системный «Files» часто шлёт **text/plain без type-распознавания markdown** (в MimeMap `.md` есть, но у своих провайдеров type может быть заглушкой) → фильтр обязан принимать text/plain (сделано в 1.3).
  2. Часть OEM-ФМ ставит только `FLAG_GRANT_READ_URI_PERMISSION` без PERSISTABLE → recent-файлы после reboot умирают; наш fallback на кэш-копию (п.3.4) это закрывает.
  3. Нет Google-сервисов — не использовать nothing-зависимые либы; у нас нативный код, ок.
  4. HarmonyOS 4 «Files» умеет слать `file://` на пути внутри общих директорий; чтение возможно только когда файл реально доступен по scoped-storage (п.1.4) — деградация в SAF обязательна.
  5. NEXT-устройства (HarmonyOS 5+) — APK физически не поставится; это non-goal программы, но в README стоит честно написать supported matrix.

---

## 5. Recent files / повторный доступ

- **content:// URI сам по себе переживает перезапуск приложения** (URI — просто строка), переживает ли он reboot **как доступ** — зависит только от takePersistableUriPermission (п.3.3): взял → живёт до revoke/uninstall/reboot-независимо; не взял → временный grant привязан к выдаче и после завершения связывающей задачи/перезагрузки недоступен (https://developer.android.com/reference/android/content/Intent — FLAG_GRANT_* группа; https://developer.android.com/reference/android/content/Context#revokeUriPermission(android.net.Uri,%20int)).
- Стратегия mdview (рекомендация):
  1. При каждом успешном открытии: try-take persistable; независимо от успеха — кэш-копия байтов в app storage.
  2. Recent list = список в app storage; элемент помечается «live» если `getPersistedUriPermissions()` содержит URI и пробное `openInputStream` удалась, иначе «cache only».
  3. Кнопка refresh в реценте = повторный take; при SecurityException — переселект через SAF.
  4. `uncanonicalize`/`canonicalize` (ContentResolver) не нужны — работаетем с сырыми URI; `revokeUriPermission` при удалении из recents, если grant наш (https://developer.android.com/reference/android/content/ContentResolver#uncanonicalize(android.net.Uri) — существование API, не используем).

---

## license_table

```
github.com/gsantner/markor | Apache-2.0 | no        (идёи манифеста; код не заимствуем)
pub.dev receive_sharing_intent (KasemJaffer/receive_sharing_intent) | Apache-2.0 | no (не используем)
pub.dev app_links (llfbandit/app_links) | Apache-2.0 | no (не используем)
pub.dev share_handler | MIT | no (не используем)
pub.dev receive_intent | MIT | no (не используем)
pub.dev file_picker | MIT | no (потенциально для SAF-открывалки)
flutter_app_actions (ex-pub.dev, KasimirVB) | не определена (пакет и репо удалены) | yes (недоступен)
AOSP frameworks/base (чтение IntentFilter.java/Intent.java) | Apache-2.0 | no (референс поведения)
platform/external/mime-support | public-domain/unencumbered (AOSP license kind legacy_unencumbered) | no (данные)
```

Ни GPL/AGPL не встречалось — GPL-BLOCKED позиций нет.

## Открытые вопросы, оставленные архитектору

1. `.MD` uppercase: добавить ли удвоенный pathSuffix-набор или принять потерю (Android FS case-insensitive, `.MD` встречается часто).
2. `.text` из ТЗ — в v1 не делать (в системе расширения нет, шум в chooser).
3. Runtime-политика «что считать markdown» для text/plain/octet-stream (по display name + первые байты).

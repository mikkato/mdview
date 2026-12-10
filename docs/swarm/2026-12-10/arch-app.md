# Архитектура mdview: каркас, интенты, вьюер, UI (спецификация для кодера)

Дата: 2026-12-10. Автор: архитектор (read-only волна). Обязательные ограничения взяты из:
`docs/PROGRAM-2026-12-10.md`, `docs/swarm/2026-12-10/research-intent-integration.md`,
`research-viewers.md`, `research-platform-compat.md`. Всё, что ниже — контракт, а не намерение:
манифест, MainActivity и публичные сигнатуры даны полными текстами.

Версии пакетов проверены живыми запросами к pub.dev API 2026-12-10 (см. §6).

Toolchain-константы (из PROGRAM, не обсуждаются в v1):
Flutter 3.47.8 / Dart 3.13.7; `compileSdk = 36`, `targetSdk = 36`, `minSdk = 31`
(compileSdk 37 на 3.47 — fatal flutter#192111; миграция API 37 → backlog Flutter 3.50+).
Package id Android: `dev.mikkato.mdview`.

---

## 1. Структура Flutter-проекта (слой lib/)

```
lib/
  main.dart
  app/
    app.dart                       # MdviewApp — MaterialApp, темы, стартовый экран
    theme/
      app_theme.dart               # Material 3 light/dark + MarkdownStyleSheet-хуки
  features/
    intents/
      intent_bridge.dart           # MethodChannel 'mdview/intents' (обёртка, singleton)
      intent_payload.dart          # IntentPayload (модель входящего интента)
      incoming_document_router.dart# приём payload → DocumentOpener → навигация во вьюер
    home/
      home_screen.dart             # «Открыть файл» + список недавних
      widgets/recent_file_tile.dart
    viewer/
      viewer_screen.dart           # экран документа (AppBar + контент + ошибки)
      viewer_app_bar.dart          # Toolbar: имя, размер, экспорт/шаринг/инфо
      widgets/markdown_view.dart           # полный рендер (файл ≤ 1 МБ)
      widgets/chunked_markdown_view.dart   # ленивый sliver-рендер (> 1 МБ)
      widgets/plain_view.dart              # fallback «открыть как текст»
      widgets/error_views.dart             # NoAccess / Binary / TooLarge / NotMarkdown
      widgets/info_sheet.dart              # модалка «инфо» о документе
      code_highlight_builder.dart          # syntaxHighlighter → flutter_highlight
      table_builder.dart                   # кастомный табличный билдер (GFM-выравнивание)
      document_loader.dart                 # байты → LoadedDocument | DocumentError
      document_chunker.dart                # разбиение на блоки для ленивого рендера
    export/                                # волна 3 (в wave 1–2 — заглушки кнопок)
      export_menu.dart                     # PopupMenu: PDF / DOCX / TXT
      export_dispatcher.dart               # AST → конвертер → SAF ACTION_CREATE_DOCUMENT
  core/
    documents/
      opened_document.dart         # OpenedDocument (модель открытого документа)
      document_opener.dart         # единая точка открытия: intent / picker / recent
      document_inspector.dart      # детект: binary / markdown / размер / политика
    storage/
      file_cache.dart              # кэш-копии байтов в app documents + ротация
      recent_files_store.dart      # recent-список поверх SharedPreferencesAsync
    settings/
      settings_store.dart          # ThemeMode ('system'|'light'|'dark'), SharedPreferencesAsync
```

Android-слой:

```
android/app/src/main/
  AndroidManifest.xml              # §2.1 (полный текст)
  kotlin/dev/mikkato/mdview/MainActivity.kt   # §2.2 (полный текст)
  res/xml/file_paths.xml           # §2.3
android/app/build.gradle.kts       # см. §2.4
```

Правило зависимостей слоёв: `features/*` импортируют `core/*` и `app/theme`;
`core/*` не импортирует `features/*`; `app/` не знает про intents/documents (только виджеты-обёртки).
Навигация — императивная (`Navigator.push` → `ViewerScreen`), роутер не вводим (go_router — лишняя зависимость).

Тесты (gate `flutter test`): `test/document_chunker_test.dart`,
`test/document_inspector_test.dart`, `test/recent_files_store_test.dart`,
`test/intent_payload_test.dart`, `golden/` — не обязательны в wave 1–2.

---

## 2. Android-слой

### 2.1 `android/app/src/main/AndroidManifest.xml` — полный текст

Основан на research-intent-integration §1.3 (два фильтра; `pathSuffix` легален ровно с API 31 =
наш minSdk;mime-фильтр без `*/*`; BROWSABLE не добавляем; `.text` в v1 не делаем — решение
исследователя принято). `<uses-permission>` — ноль, по PROGRAM и research-platform-compat §4.1.

```xml
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <!-- Ни одного <uses-permission>: приём файлов идёт через intent-grants,
         отдача — через FileProvider, сохранение — через SAF. -->
    <application
        android:label="mdview"
        android:name="${applicationName}"
        android:icon="@mipmap/ic_launcher"
        android:enableOnBackInvokedCallback="true">
        <activity
            android:name=".MainActivity"
            android:exported="true"
            android:launchMode="singleTask"
            android:theme="@style/LaunchTheme"
            android:configChanges="orientation|keyboardHidden|keyboard|screenSize|smallestScreenSize|locale|layoutDirection|fontScale|screenLayout|density|uiMode"
            android:hardwareAccelerated="true"
            android:windowSoftInputMode="adjustResize">
            <!-- обычный запуск с лаунчера -->
            <intent-filter>
                <action android:name="android.intent.action.MAIN"/>
                <category android:name="android.intent.category.LAUNCHER"/>
            </intent-filter>

            <!-- Фильтр A: по MIME. <data> без scheme ⇒ неявные content:/file:
                 (developer.android.com/guide/topics/manifest/data-element).
                 text/plain держим: большинство ФМ и HarmonyOS «Files» шлют .md как text/plain. -->
            <intent-filter>
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <data android:mimeType="text/markdown" />
                <data android:mimeType="text/x-markdown" />
                <data android:mimeType="text/plain" />
                <data android:mimeType="application/octet-stream" />
            </intent-filter>

            <!-- Фильтр B: по расширению. pathSuffix требует scheme+host (research §1.1).
                 НИКОГДА не объявлять mimeType="*/*" — перехватим все VIEW (findMimeType). -->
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

        <!-- Do not delete the meta-data below (Flutter). -->
        <meta-data
            android:name="flutterEmbedding"
            android:value="2" />

        <!-- Отдача файлов (шаринг экспорта). exported=false, права — только грантом на URI. -->
        <provider
            android:name="androidx.core.content.FileProvider"
            android:authorities="${applicationId}.fileprovider"
            android:exported="false"
            android:grantUriPermissions="true">
            <meta-data
                android:name="android.support.FILE_PROVIDER_PATHS"
                android:resource="@xml/file_paths" />
        </provider>
    </application>
</manifest>
```

Примечания кодеру:
- `enableOnBackInvokedCallback="true"` — обязателен (research-platform-compat §3.1); в Dart —
  только `PopScope`, никаких `WillPopScope`.
- `android:windowOptOutEdgeToEdgeEnforcement` НЕ добавлять (мёртв на API 36+).
- `file://` принимаем фильтром B (OEM-ФМ, HarmonyOS 4), но читать try/catch с деградацией в SAF (§3.4).
- `.MD` uppercase в v1 не покрываем отдельным набором pathSuffix — известный edge-case
  (research §1.3); для него работает фильтр A, когда MediaStore отдаёт `text/markdown`.

### 2.2 `android/app/src/main/kotlin/dev/mikkato/mdview/MainActivity.kt` — полный каркас

Паттерн: cold-start кэш в `configureFlutterEngine` + `onNewIntent` + MethodChannel
`mdview/intents` (research-intent-integration §2.2). Никаких внешних плагинов приёма интентов
(`flutter_app_actions` мёртв, `receive_sharing_intent` не наш кейс — research §2.1).

```kotlin
package dev.mikkato.mdview

import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.ByteArrayOutputStream

class MainActivity : FlutterActivity() {

    // Холодный старт: intent уже здесь, а Dart-isolate ещё не поднялся —
    // кэшируем JSON; Dart заберёт через getInitialIntent и подтвердит acknowledgeIntent.
    private var pendingIntentJson: String? = null
    private var channel: MethodChannel? = null

    private companion object {
        const val CHANNEL = "mdview/intents"
        const val DEFAULT_MAX_READ_BYTES = 20L * 1024 * 1024
    }

    private class TooLargeException(limit: Long) : Exception("size>$limit")

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        ch.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    // Cold start: вернуть закэшированный интент (null если запуск с лаунчера).
                    "getInitialIntent" -> result.success(pendingIntentJson)

                    // Dart подтвердил обработку — только теперь чистим кэш.
                    "acknowledgeIntent" -> { pendingIntentJson = null; result.success(true) }

                    // try takePersistable; false если отправитель не предложил PERSISTABLE grant.
                    "takePersistableUri" -> {
                        val uri = uriArg(call)
                        val ok = try {
                            contentResolver.takePersistableUriPermission(
                                uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            true
                        } catch (_: SecurityException) { false }
                        result.success(ok)
                    }

                    // Отзываем свой persistable-grant при удалении из recent.
                    "releasePersistedUri" -> {
                        try {
                            contentResolver.releasePersistableUriPermission(
                                uriArg(call), Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        } catch (_: SecurityException) { /* grant не наш — молча */ }
                        result.success(true)
                    }

                    // OpenableColumns.DISPLAY_NAME (research §3.2), fallback — lastPathSegment.
                    "resolveDisplayName" -> result.success(displayName(uriArg(call)))

                    // Побайтовое чтение в память с жёстким лимитом (для кэш-копии).
                    // Возвращает Uint8List; ошибки: "too_large", "unreadable", "intent_error".
                    "readUriBytes" -> {
                        val max = call.argument<Number>("maxBytes")?.toLong()
                            ?: DEFAULT_MAX_READ_BYTES
                        try {
                            result.success(readBytes(uriArg(call), max))
                        } catch (e: TooLargeException) {
                            result.error("too_large", e.message, null)
                        }
                    }

                    // Пробное чтение для пометки recent-записи live/cache-only.
                    "probeUriReadable" -> {
                        val ok = try {
                            contentResolver.openInputStream(uriArg(call))
                                ?.use { it.read(); true } ?: false
                        } catch (_: Exception) { false }
                        result.success(ok)
                    }

                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("intent_error", e.message, null)
            }
        }
        channel = ch
        pendingIntentJson = describeIntent(intent)
    }

    // singleTask + новый VIEW: приходит сюда, НЕ recreated(). Без setIntent()
    // последующие recreation покажут старый intent.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val json = describeIntent(intent) ?: return
        val ch = channel
        if (ch != null) ch.post { ch.invokeMethod("onIntent", json) } else pendingIntentJson = json
    }

    private fun uriArg(call: MethodCall): Uri =
        Uri.parse(call.argument<String>("uri") ?: error("missing 'uri' argument"))

    private fun readBytes(uri: Uri, max: Long): ByteArray =
        contentResolver.openInputStream(uri)?.use { input ->
            val out = ByteArrayOutputStream()
            val buf = ByteArray(64 * 1024)
            var total = 0L
            var n = input.read(buf)
            while (n > 0) {
                total += n
                if (total > max) throw TooLargeException(max)
                out.write(buf, 0, n)
                n = input.read(buf)
            }
            out.toByteArray()
        } ?: throw SecurityException("openInputStream returned null for $uri")

    private fun displayName(uri: Uri): String? {
        if (uri.scheme == "content") {
            contentResolver.query(
                uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null
            )?.use { c ->
                if (c.moveToFirst()) {
                    val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) return c.getString(idx)
                }
            }
        }
        return uri.lastPathSegment?.substringAfterLast('/')
    }

    // ACTION_VIEW (open-with) и ACTION_SEND (share-to). Только они; MAIN — не наш кейс.
    @Suppress("DEPRECATION") // getParcelableExtra(String, Class) требует API 33 > minSdk 31
    private fun describeIntent(i: Intent?): String? {
        if (i == null) return null
        if (i.action != Intent.ACTION_VIEW && i.action != Intent.ACTION_SEND) return null
        val uri: Uri = i.data
            ?: (i.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri)
            ?: return null
        val type: String? = i.type ?: i.resolveType(contentResolver)
        return JSONObject()
            .put("uri", uri.toString())
            .put("mime", type ?: JSONObject.NULL)
            .put("action", i.action)
            .toString()
    }
}
```

Требуемый импорт обработчика: `import io.flutter.plugin.common.MethodCall` (для `uriArg`).
Контракт канала (JSON-строка в `getInitialIntent`/`onIntent`):
`{"uri": string, "mime": string|null, "action": "android.intent.action.VIEW"|"android.intent.action.SEND"}`.

### 2.3 `android/app/src/main/res/xml/file_paths.xml`

```xml
<?xml version="1.0" encoding="utf-8"?>
<paths>
    <!-- кэш-копии открытых документов (Application Documents) -->
    <files-path name="mdview_docs" path="mdview_docs/" />
    <!-- готовые экспорты для шаринга -->
    <cache-path name="mdview_share" path="mdview_share/" />
</paths>
```

Авторити `dev.mikkato.mdview.fileprovider`. `share_plus` регистрирует собственный provider —
наш нужен для wave 3 (шаринг PDF/DOCX из кэша и future-ручек «отдать файл»); в wave 1–2
объявление разрешено, кода не требует.

### 2.4 `android/app/build.gradle.kts` — единственный non-default фрагмент

```kotlin
android {
    defaultConfig {
        applicationId = "dev.mikkato.mdview"
        minSdk = 31            // PROGRAM: AOSP 12 (включая HarmonyOS 2–4); дефолт Flutter 24 не берём
        targetSdk = 36         // compileSdk остаётся дефолтом flutter.compileSdkVersion = 36;
                               // 37 запрещён на Flutter 3.47.x (fatal flutter#192111)
        // versionCode/versionName — по релиз-процессу
    }
}
```

Никаких prebuilt `.so`-плагинов (16 KB page size, research-platform-compat §3.2); GMS — ноль
(HarmonyOS 2–4 без Google-сервисов).

---

## 3. Dart-слой интентов и документов

### 3.1 `features/intents/intent_payload.dart`

```dart
/// Модель входящего VIEW/SEND-интента (JSON от MainActivity).
class IntentPayload {
  const IntentPayload({required this.uri, required this.action, this.mime});

  final Uri uri;
  final String action;      // 'android.intent.action.VIEW' | 'android.intent.action.SEND'
  final String? mime;       // null если нативный слой не смог разрешить тип

  bool get isSend => action == 'android.intent.action.SEND';

  /// Парсинг контракта канала; null при битом JSON (не кидать — интент может быть чужим).
  static IntentPayload? tryParse(String? jsonSource);
}
```

### 3.2 `features/intents/intent_bridge.dart`

```dart
/// Тонкая обёртка над MethodChannel 'mdview/intents'. Статический класс, без состояния,
/// кроме установленного обработчика. Все ошибки нативного слоя → IntentChannelException.
class IntentBridge {
  static const String channelName = 'mdview/intents';

  /// Установить обработчик hot-start интентов. Вызывать РОВНО ОДИН раз до getInitialIntent.
  static void setOnIntent(void Function(IntentPayload payload) handler);

  /// Cold-start: закэшированный MainActivity интент или null (запуск с лаунчера).
  static Future<IntentPayload?> getInitialIntent();

  /// Подтвердить обработку cold-start интента (нативный кэш очищается только здесь).
  static Future<void> acknowledgeIntent();

  /// try takePersistableUriPermission. true — grant переживёт reboot;
  /// false — отправитель не предложил PERSISTABLE (частый случай OEM-ФМ), живой только
  /// текущий grant → обязательна кэш-копия (DocumentOpener делает её ВСЕГДА).
  static Future<bool> takePersistableUri(Uri uri);

  static Future<void> releasePersistedUri(Uri uri);          // при удалении из recent
  static Future<String?> resolveDisplayName(Uri uri);        // OpenableColumns.DISPLAY_NAME
  static Future<Uint8List> readUriBytes(Uri uri, {int maxBytes = 20 * 1024 * 1024});
  static Future<bool> probeUriReadable(Uri uri);             // для live/cache-only в recent
}

class IntentChannelException implements Exception {
  final String code;   // 'too_large' | 'unreadable' | 'intent_error' | MissingPluginException
  final String? message;
}
```

`MissingPluginException` (тест-среда/десктоп) обрабатывается в `IntentBridge` как «интентов нет»,
чтобы виджет-тесты не падали.

### 3.3 `core/documents/opened_document.dart` и `document_opener.dart`

```dart
/// Документ, успешно открытый для просмотра. localFile — гарантийная копия в app documents.
class OpenedDocument {
  const OpenedDocument({
    required this.id,            // sha256(uriString|path).substring(0,16) — ключ recent/кэша
    required this.name,          // DISPLAY_NAME или имя из picker
    required this.localFile,     // кэш-копия, всегда читается без grant'ов
    required this.sizeBytes,
    required this.openedAt,
    this.sourceUri,              // content:// … ; null для picker-файлов по path
    this.persisted = false,      // успех takePersistableUri
  });

  final String id;
  final String name;
  final File localFile;
  final int sizeBytes;
  final DateTime openedAt;
  final Uri? sourceUri;
  final bool persisted;
}

/// Единая точка входа всех трёх путей открытия. Бросает DocumentFailure (§3.5).
class DocumentOpener {
  DocumentOpener({required FileCache cache, required RecentFilesStore recents});

  /// Путь «из интента»: resolveDisplayName → try takePersistable (fallback молча) →
  /// readUriBytes → FileCache.writeCopy → recent.upsert → OpenedDocument.
  /// file:// → сначала прямой File.read try/catch, SecurityException/FileException → failure
  /// PermissionLost (предложить SAF).
  Future<OpenedDocument> openFromIntent(IntentPayload payload);

  /// Путь «Открыть файл» (file_picker, ACTION_OPEN_DOCUMENT): bytes/path → кэш → recent.
  Future<OpenedDocument> openPicked(PlatformFile picked);

  /// Путь «из недавних»: probe live-URI (probeUriReadable); при неудаче — localFile
  /// (cache-only запись). Если cache-копия потеряна → failure PermissionLost.
  Future<OpenedDocument> openRecent(RecentEntry entry);
}
```

Порядок в `openFromIntent` (контрактный, не вариативный):
1. `displayName = await IntentBridge.resolveDisplayName(uri) ?? uri.lastPathSegment`
2. `persisted = await IntentBridge.takePersistableUri(uri)` — try/catch внутри bridge,
   false ≠ ошибка (research §3.3: OEM-ФМ шлют только READ-grant).
3. `bytes = await IntentBridge.readUriBytes(uri, maxBytes: _maxBytes)` — `too_large` →
   `DocumentFailure.tooLarge`.
4. Кэш-копия ВСЕГДА: `FileCache.writeCopy(id, bytes)` — независимо от persisted
   (research §3.4: robust-viewer-практика; reboot/grant-death закрыт копией).
5. `recents.upsert(RecentEntry.from(doc))` (cap 20, LRU).
6. Прогнать `DocumentInspector.inspect(bytes)` (§3.5) до показа вьюера.

### 3.4 `core/storage/file_cache.dart`, `recent_files_store.dart`

```dart
/// Кэш-копии байтов: <ApplicationDocuments>/mdview_docs/<id>.md (+ ротация по капе).
class FileCache {
  Future<File> writeCopy(String id, Uint8List bytes);
  Future<File?> lookup(String id);
  Future<void> remove(String id);
  Future<void> prune({int maxTotalBytes = 64 * 1024 * 1024, int keepRecent = 20});
  // prune: удалять записи, не открытые дольше 30 дней, пока общий размер ≤ капы;
  // id из живых recent-записей не удалять, пока recent их держит.
}

/// Recent-запись = {id, name, uriString?, cachePath, sizeBytes, openedAt}.
class RecentEntry {
  final String id; final String name; final String? uriString;
  final String cachePath; final int sizeBytes; final DateTime openedAt;
  Map<String, Object?> toJson(); static RecentEntry fromJson(Map<String, Object?> j);
}

/// Recent-список поверх SharedPreferencesAsync (ключа 'mdview.recent.v1', JSON-массив String).
/// shared_preferences достаточно: ≤20 записей, атомарность не нужна.
class RecentFilesStore {
  Future<List<RecentEntry>> load();                       // отсортирован по openedAt desc
  Future<void> upsert(RecentEntry entry);                 // dedupe by id, cap 20 (LRU)
  Future<void> remove(String id);                         // + IntentBridge.releasePersistedUri
  Future<void> clear();
}
```

`getPersistedUriPermissions` нативно не оборачиваем отдельным методом: live-статус определяется
дешевле через `probeUriReadable` при открытии (research §5, п.2).

### 3.5 `core/documents/document_inspector.dart` — политика «что открывать»

```dart
class DocumentInspection {
  final bool isBinary;          // NUL в первых 8 КБ или Unicode-decode fail
  final bool looksLikeMarkdown; // расширение ИЛИ сигнатура содержимого
  final int sizeBytes;
}

class DocumentInspector {
  static const maxSizeBytes = 20 * 1024 * 1024;   // >20 МБ — отказ (PROGRAM-контракт)
  static const lazyThresholdBytes = 1024 * 1024;  // >1 МБ — chunked-рендер (§4.3)
  static const mdExtensions = {'.md', '.markdown', '.mdown', '.mdtxt'};

  static DocumentInspection inspect(Uint8List bytes, String displayName);
}
```

- **binary**: первые 8192 байта содержат `0x00`, либо `utf8.decode(allowMalformed: false)`
  бросает на пределе первых 8 КБ.
- **looksLikeMarkdown**: расширение ∈ `mdExtensions`, иначе преамбула (первые 4 КБ) содержит
  ≥1 строку, матвящую `^(#{1,6} )`, `^\s*[-*+] `, `^\s*\d+\. `, `^> `, `^\|`, ` ``` `, или
  `\[.+\]\(.+\)`. Иначе — не markdown: вьюер покажет `NotMarkdownView` с кнопкой
  «Открыть как текст» (research-intent §1.3, runtime-политика; закрывает text/plain-octet-stream noise).
- Отказ по размеру — до декодирования.

Ошибки (sealed-иерархия, `document_opener.dart`):

```dart
sealed class DocumentFailure { String userMessage(); }
class PermissionLost extends DocumentFailure {}   // SecurityException/grant умер → кнопка SAF
class TooLarge extends DocumentFailure {}          // >20 МБ
class BinaryFile extends DocumentFailure {}        // бинарь
class NotMarkdown extends DocumentFailure {}       // текст не-md → plain view
class ReadFailed extends DocumentFailure {}        // прочее I/O
```

### 3.6 `features/intents/incoming_document_router.dart` — wiring

```dart
/// Один экземпляр в state MdviewApp. Порядок init (главный контракт cold/hot):
///   1) setOnIntent(...)            — до anything-else
///   2) initial = await getInitialIntent()
///   3) если initial != null: открыть и показать вьюер; затем await acknowledgeIntent()
class IncomingDocumentRouter {
  IncomingDocumentRouter({required DocumentOpener opener});
  Future<void> init();                        // вызывается из MdviewApp.initState
  Future<void> handle(IntentPayload p);       // open → Navigator.push(ViewerScreen)
  // Повторный push в ViewerScreen, если тот уже сверху с тем же id, — no-op (singleTask
  // может прислать тот же файл).
}
```

---

## 4. Вьюер-экран

### 4.1 `viewer_screen.dart`

```dart
class ViewerScreen extends StatefulWidget {
  const ViewerScreen({super.key, required this.document});
  final OpenedDocument document;
}
```

Скелет (контрактный):
- Корень — `PopScope(canPop: true)` (предиктивный back = выход во «домой», без кастома);
  `Scaffold` + `ViewerAppBar` + контент. Весь контент внутри `SafeArea` (top+bottom) —
  edge-to-edge обязателен на targetSdk 36 (research-platform-compat §2); статус-бар/нав-бар
  прозрачные (`SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge)` — Flutter 3.27+
  дефолт, не мешать ему).
- `initState` → `DocumentLoader.load(document)` → `FutureBuilder` с четырьмя состояниями:
  loading (Spinner) / error (`ErrorViews`) / loaded-small (`MarkdownView`) / loaded-big
  (`ChunkedMarkdownView`).
- Файл перечитывается с `document.localFile` (кэш-копия) — grant-смерть на него не влияет.

`document_loader.dart`:

```dart
sealed class LoadedDocument {}
class SmallDocument extends LoadedDocument { final String text; }                    // ≤1 МБ
class ChunkedDocument extends LoadedDocument { final List<String> chunks; }          // >1 МБ
class PlainDocument extends LoadedDocument { final String text; }                    // not-md fallback

class DocumentLoader {
  /// Чтение UTF-8 + inspection. Ошибки → DocumentFailure (TooLarge/Binary/...).
  static Future<LoadedDocument> load(OpenedDocument doc);
}
```

### 4.2 Рендер ≤1 МБ — `markdown_view.dart`

- `flutter_markdown_plus` `MarkdownBody` c `selectable: true`,
  `extensionSet: markdown.ExtensionSet.gitHubFlavored` (GFM: таблицы, task list, strikethrough,
  autolink — обязателен явный set), `styleSheet:` из `app_theme.dart`
  (`MarkdownStyleSheet.fromTheme(theme)` + наши правки).
- `syntaxHighlighter:` → `code_highlight_builder.dart` (`flutter_highlight` + `AtomOneDark`-
  подобная тема в dark, `AtomOneLight` в light; неизвестный язык — monospace без подсветки).
- Таблицы — `builders:` override для `table`: `table_builder.dart` с горизонтальным
  `SingleChildScrollView` и выравниванием колонок по GFM `:---:`. Паттерн заимствования
  (указать в комментарии-источнике): `gpt_markdown/lib/html_table.dart` (BSD-3) и
  `flutter-smooth-markdown/lib/src/renderer/builders/table_builder.dart` (MIT) — идея/раскладка,
  GPL нет.
- Изображения: сетевые — стандартным `Image.network` билдером с errorWidget
  (заглушка-иконка; паттерн `gpt_markdown/lib/custom_widgets/custom_error_image.dart`);
  `cached_network_image` в v1 НЕ тянем (минимум зависимостей). Относительные локальные пути
  картинок не резолвятся из content:// — рендерим placeholder с alt-текстом (v1).

### 4.3 Ленивый рендер >1 МБ — `document_chunker.dart` + `chunked_markdown_view.dart`

Стратегия «построчно-по-блочная», без Rust/FFI:
1. `chunkMarkdown(String text, {int targetBytes = 64 * 1024}) -> List<String>` — чистая функция:
   - режет на **блочные единицы**: пустые строки вне code-fence, строки заголовков `^#{1,6} `,
     начало/конец таблиц — границы единиц; fenced code (```` ``` ````/`~~~`) — атомарная единица,
     никогда не режется;
   - жадно группирует единицы в чанки ≈64 КБ (чанк может быть крупнее цели, если единица крупнее —
     не режем никогда);
   - инвариант: `chunks.join()` == исходный текст; каждый чанк — валидный самостоятельный
     markdown-документ. Unit-тесты на фенсы/таблицы/Windows CRLF.
2. `ChunkedMarkdownView` — `CustomScrollView` со `SliverList.builder`: чанк i рендерится
   `MarkdownBody` только при попадании в viewport (ленивость sliver'а), `addAutomaticKeepAlives:
   false`, `RepaintBoundary` на чанк. Паттерн sliver-рендера: идея из
   `gpt_markdown/lib/plusparse/sliver.dart` и smooth-markdown «viewport-based rendering»
   (donor-идеи, не код).

Кнопка/жалоба на скролл-прыжки в v1 не решаются (стабильность важнее), фиксируется в backlog.

### 4.4 Тема и `app/theme/app_theme.dart`

- Material 3: `ColorScheme.fromSeed(seedColor: …)`, `useMaterial3: true`;
  `ThemeData lightTheme()` / `darkTheme()`, MaterialApp получает `themeMode: ThemeMode system|light|dark`.
- `SettingsStore` (`core/settings/settings_store.dart`):

```dart
class SettingsStore {
  Future<ThemeMode> themeMode();             // дефолт ThemeMode.system
  Future<void> setThemeMode(ThemeMode mode); // 'mdview.theme.v1', SharedPreferencesAsync
}
```

- Переключатель темы — в `info_sheet.dart` (segmented: система/светлая/тёмная).
- `MarkdownStyleSheet` строится от активной темы (паттерн
  `flutter_markdown_plus/lib/src/style_sheet.dart::fromTheme`).

### 4.5 `viewer_app_bar.dart` (Toolbar)

```dart
class ViewerAppBar extends StatelessWidget implements PreferredSizeWidget {
  const ViewerAppBar({super.key,
    required this.document,
    required this.onShare,        // wave 1: share_plus XFile(localFile)
    required this.onInfo,         // wave 1: info sheet
    required this.onExport,       // wave 3: ExportMenu.show; wave 1–2 — PopUp с disabled-пунктами
  });
  final OpenedDocument document;
  final Future<void> Function() onShare;
  final void Function() onInfo;
  final Future<void> Function(ExportFormat) onExport;
}
```

Заголовок: `document.name` (ellipsis) + подпись «N МБ · cache-only/live» мелким шрифтом.
Иконки: `Icons.ios_share` (шаринг), `Icons.download`-меню (экспорт), `Icons.info_outline` (инфо).
Экспорт-пункты в wave 1–2 disabled с tooltip «появится позже».

Шаринг wave 1: `SharePlus.instance.share(ShareParams(files: [XFile(doc.localFile.path)],
fileName: doc.name, mime: 'text/markdown'))` — share_plus сам прокинет FileProvider-грант.

`info_sheet.dart` — `showModalBottomSheet`: имя, размер, кол-во строк, источник
(intent/picker/recent), режим доступа (persistable / grant-only / cache-only), переключатель темы.

### 4.6 Ошибки — `error_views.dart`

| Failure | UI | Действие |
|---|---|---|
| `PermissionLost` | иконка 🔒, текст «Нет доступа к файлу…» | кнопка «Открыть заново» → `ACTION_OPEN_DOCUMENT` (file_picker) |
| `BinaryFile` | «Файл не является текстовым» | одна кнопка «Закрыть» |
| `TooLarge` | «Файл больше 20 МБ — не поддерживается» | «Закрыть» |
| `NotMarkdown` | «Похоже, это не Markdown» | «Открыть как текст» → `PlainDocument` (`plain_view.dart`: `SelectableText` monospace) |

Все экраны ошибок — с `PopScope`-совместимым поведением (обычный back).

---

## 5. Стартовый экран (`home_screen.dart`)

Показывать всегда при запуске **без** файла (getInitialIntent вернул null, cold и hot).

```dart
class HomeScreen extends StatefulWidget { ... }
```

- Пустое состояние: лого/название, крупнаяFilledButton «Открыть файл», подпись
  «или откройте .md из любого приложения через „Открыть в…“».
- «Открыть файл» → `FilePicker.platform.pickFiles(type: FileType.custom,
  allowedExtensions: ['md','markdown','mdown','mdtxt'], withData: true)` — на Android это
  SAF `ACTION_OPEN_DOCUMENT` (persistable-permissive, research-intent §3.5); результат →
  `DocumentOpener.openPicked` → Navigator.push(ViewerScreen). `FileType.custom` + whitelist
  важнее `any`: фильтр chooser'а снижает мусор.
- Ниже — recent: `ListView` из `RecentFilesStore.load()` (`recent_file_tile.dart`: имя,
  «2 дня назад · 12 КБ», свайп/dismiss = `RecentFilesStore.remove` + releasePersistedUri;
  чип «cache» если URI мёртв). Клик → `DocumentOpener.openRecent`.
- Обновление списка — после каждого возврата из вьюера (`await Navigator.push` + reload).
- Верх/низ — `SafeArea`; AppBar домашки отсутствует (чистый экран), кнопка инфо/темы — в
  recent-тулбаре мелкая `Icons.palette` → та же `info_sheet` тема-секция (опционально, wave 1).

---

## 6. pubspec.yaml — полный текст

Версии latest проверены живыми запросами `pub.dev/api/packages/*` 2026-12-10.

```yaml
name: mdview
description: Быстрый просмотрщик Markdown для Android.
publish_to: "none"
version: 0.1.0+1

environment:
  sdk: ^3.13.7          # Dart 3.13.7 из Flutter 3.47.8 (PROGRAM-контракт)

dependencies:
  flutter:
    sdk: flutter

  # Рендер: преемник discontinued flutter_markdown; BSD-3; активен (push 2026-12-04);
  # транзитивные зависимости = markdown+meta+path → минимальный APK delta.
  flutter_markdown_plus: ^1.0.12

  # Единый AST-парсер (dart-lang, BSD-3): chunker вьюера и все конвертеры (волна 3)
  # ходят по одному markdown.Document / ExtensionSet.gitHubFlavored.
  markdown: ^7.3.1

  # Подсветка кода в код-блоках (MIT) через syntaxHighlighter-хук flutter_markdown_plus.
  # SDK-ограничение ">=2.12.0 <3.0.0" легален на Dart 3 (null-safety upper-bound relaxation).
  flutter_highlight: ^0.7.0

  # Открытие файлов: SAF ACTION_OPEN_DOCUMENT / ACTION_CREATE_DOCUMENT (MIT, maintenance
  # active 2026). Единственный «тяжёлый» UI-плагин — оправдан, свой SAF-chooser дороже.
  file_picker: ^13.6.1

  # Шаринг: обёртка ACTION_SEND + собственный FileProvider-грант (MIT, Flutter Favorite).
  share_plus: ^13.3.1

  # Пути app documents/кэша для FileCache (BSD-3, flutter/packages).
  path_provider: ^2.1.6

  # Recent-список и тема: SharedPreferencesAsync (BSD-3). 20 записей — БД не нужна.
  shared_preferences: ^2.5.6

  # Волна 3: собственный OOXML-генератор DOCX (docx = zip) (MIT). ~400–700 LOC своего кода.
  archive: ^4.7.1

  # Волна 3: PDF (Apache-2.0, чистый Dart, без printing): AST→pw.Widget своими руками;
  # шрифты — только локальные TTF-ассеты (Roboto/RobotoMono), PdfGoogleFonts запрещён.
  pdf: ^3.13.1

dev_dependencies:
  flutter_test:
    sdk: flutter
  flutter_lints: ^6.0.0

flutter:
  uses-material-design: true
  assets:
    - assets/fonts/Roboto-Regular.ttf      # wave 3 (PDF); пустая заглушка раньше не нужна —
    - assets/fonts/RobotoMono-Regular.ttf  # ассеты добавляются волной 3 атомарно
```

Не берутся осознанно: `printing` (PROGRAM-запрет), `cached_network_image` (APK delta),
`receive_sharing_intent`/`app_links` (не наш кейс, research §2.1), `gpt_markdown`/
`flutter_smooth_markdown`/`markdown_widget` (donors идей, не зависимости), LaTeX-стек (non-goal v1).

---

## 7. План волн (один кодер за раз)

### Wave 1 — scaffold + viewer (дом и просмотр файла из picker)
Объём: §1 каркас целиком (кроме intents-файлов и export/), §4 (весь вьюер, включая chunked и
ошибки), §5 (дом с picker + recent store с локальными путями), §6 pubspec + шрифты не нужны.
MainActivity — дефолтный шаблонный; манифест без VIEW-фильтров (добавляются wave 2, иначе
тестируем не то). `FileCache` уже используется (picker → кэш → recent), чтобы wave 2 менял
только источник байтов.
Готовность:
- [ ] `flutter analyze` — 0 errors; `flutter test` зелёные (chunker, inspector, recent store ≥ 12 кейсов);
- [ ] `flutter build apk --debug` собирается;
- [ ] на устройстве API 31+: открыт .md с GFM-таблицей и код-блоком — таблица со скроллом,
      подсветка кода, темы system/light/dark переключаются, SafeArea под статус-баром;
- [ ] файл 1.5+ МБ рендерится чанками, скролл без drop-кадров >32 мс профилером debug;
- [ ] бинарный и 25-МБ файл дают экраны ошибок, не краш;
- [ ] recent переживает рестарт приложения (cache-запись открывается).

### Wave 2 — intents (open-with + share-to + persist/cash-кэш)
Объём: §2 (манифест+MainActivity+file_paths), §3 (IntentBridge…Router), интеграция в `app.dart`
(IncomingDocumentRouter.init до первого кадра), `openRecent` с live-пробой.
Готовность:
- [ ] analyze/test/build-гейты зелёные (новые тесты: IntentPayload.tryParse, порядок
      getInitialIntent→acknowledge на моке канала);
- [ ] manual-матрица на устройстве: «Открыть в…» из Files, Telegram, Chrome (download),
      Total Commander — .md открывается, cold start (свайпнуть приложение) и hot start
      (приложение живое) оба работают; .markdown и .mdown открываются;
- [ ] `adb shell am start -a android.intent.action.VIEW -d content://…` cold-start — файл
      открыт; повторный интент hot — второй файл открыт в новой странице, не новый экземпляр
      активности (проверка `adb shell dumpsys activity` — один MainActivity);
- [ ] takePersistable упавший (ФМ без persistable grant) не блокирует: recent-запись
      открывается после reboot по cache-копии;
- [ ] chooser НЕ показывает mdview для .jpg/.pdf/.zip (нет `*/*`) — проверка на 3 мимах.

### Wave 3 — конвертеры + экспорт
Объём: `core/converters/{ast_utils,pdf_exporter,docx_exporter,txt_exporter}.dart` +
`features/export/*` + кнопки тулбара активны; SAF `ACTION_CREATE_DOCUMENT` (file_picker
`saveFile`) MIME: `application/pdf`,
`application/vnd.openxmlformats-officedocument.wordprocessingml.document`, `text/plain`;
шаринг готового файла — FileProvider §2.3 через share_plus.
Правила конвертеров — по PROGRAM §«жёсткие ограничения»: PDF через пакет `pdf` + локальные
TTF (PdfGoogleFonts запрещён); DOCX — свой OOXML поверх `archive`, golden-тесты (распаковка
zip → diff document.xml); TXT — pandoc-PlainText-совместимая раскладка (колонки с `====` под
шапкой, код-отступ 4, HTML удалять, soft-break→space, без hard-wrap, вывод LF; код pandoc —
GPL — не заимствовать).
Готовность:
- [ ] гейты зелёные + golden-тесты DOCX (3 докa: таблицы, вложенные списки, code) и TXT
      (колонки/таблица) в `test/golden/`;
- [ ] экспортированные PDF и DOCX открываются внешними вьюерами (Google Drive viewer / WPS),
      таблицы сохранены табличной сеткой, не текстом;
- [ ] экспорт >1 МБ документа (чанки не ломают AST — парсится полный текст, не чанки);
- [ ] сохранение в Downloads через picker работает без разрешений; шаринг PDF в другое
      приложение проходит (FileProvider-грант).

Ревьюер после каждой волны: лицензионный скан (`license_table` исследователей обязателен к
соблюдению: в комментариях заимствований — репо+файл+лицензия), `GPL-BLOCKED` позиций нет.

---

## Open questions (для владельца)

1. **`.MD` uppercase**: удваивать ли набор `pathSuffix` (`.MD`/`.MARKDOWN`/…) в фильтре B —
   сейчас принято «нет» (MediaStore обычно отдаёт `text/markdown`, фильтр A ловит), но на
   ФМ без type-распознавания `.MD` не попадёт в chooser. Решение — после manual-матрицы wave 2.
2. **Автоматическое сохранение экспорта в `MediaStore.Downloads`** без диалога (by-program
   опция) — включать как быстрый путь в ExportMenu или только SAF-диалог в v1?
3. **Относительные локальные изображения** (`![](img/pic.png)` рядом с .md) в v1 — placeholder.
   Принять ли в v1 деградацию (спека так и делает) или просить владельца сузить требование
   «изображения (локальные + сеть)» до cache-копии всей папки (дорого: копирование всей
   директории источника)?
4. **Каппы кэша** (64 МБ / 20 записей / 30 дней в `FileCache.prune`) — согласовать порядок
   с ожиданиями владельца по storage footprint.
5. **Порог lazy-рендера 1 МБ и чанк 64 КБ** — стартовые константы; тюнинг по профилям
   реальных устройств (Pixel + бюджетник HarmonyOS) отложить до wave 1 manual-тестов или
   фиксировать сразу?

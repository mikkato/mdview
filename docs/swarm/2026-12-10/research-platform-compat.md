# Research: совместимость mdview (Flutter) — Android 12 (API 31, вкл. Harmony OS AOSP-совместимые) → Android 17 (API 37, Pixel 11 Pro)

Дата: 2026-12-10. Агент: исследователь (read-only). Формат: утверждение → URL-источник. Все URL проверены 2026-12-10.

---

## 1. Версионная матрица Flutter / Dart / toolchain и Android 17 (API 37)

**Факты:**

1. **Flutter 3.47.8 — валидный hotfix стабильной ветки 3.47** (23 октября 2026, Dart 3.13.7, security-фиксы certificate-validation / Android trust-store).
   - https://github.com/flutter/flutter/issues/195000 (официальный hotfix-трекер 3.47.8)
   - https://flutter.dev/blog/whats-new-in-flutter-3-47 (матрица 3.47)

2. **Flutter 3.47 проверен против: Java 17 (min), KGP 2.4.0, AGP 9.1.0 (max проверенный), Gradle 9.3.1. Дефолтные переменные SDK: `flutter.compileSdkVersion` = API 36, `flutter.targetSdkVersion` = API 36, `flutter.minSdkVersion` = API 24** (мин. Android 24, что ниже нашей цели API 31 — лимитов по min-платформе нет).
   - https://flutter.dev/blog/whats-new-in-flutter-3-47 (раздел «Android dependency matrix»)

3. **compileSdk 37 (Android 17) официально поддерживается AGP 9.1.1+ — и это минимум Flutter 3.50, а не 3.47.** Дословно: «AGP 9.1.1 and later support compileSdk 37 (Android 17), preparing Flutter to target Android 17 without raising the minimum version again». Flutter 3.50 требует AGP ≥ 9.1.1, Gradle ≥ 9.3.1, KGP ≥ 2.4.10; AGP 10 запрещён.
   - https://docs.flutter.dev/release/breaking-changes/android-build-tool-minimum-versions

4. **На Flutter 3.47.x сборка с Android SDK platform 37 ломается** — публичный воспроизводимый баг «Flutter 3.47.2 + AGP 9.1.0 + Gradle 9.3.1 + Android SDK 37 (Windows)», fatal, на чистом hello-world без плагинов.
   - https://github.com/flutter/flutter/issues/192111

5. **CI самого Flutter ещё только адаптируется к API 37** (tracking issue; «The latest AGP version that supports API 37 and is also KGP+Gradle compatible is 9.3.1»).
   - https://github.com/flutter/flutter/issues/189518

6. **Android 17 достиг Platform Stability на Beta 3 (март 2026), Beta 4.1 — июнь 2026**; API заморожен, целевые приложения можно публиковать.
   - https://developer.android.com/about/versions/17/release-notes

**Вывод по версии (для PROGRAM):**
- **На Flutter 3.47.8: compileSdk = 36, targetSdk = 36, minSdk = 31** (override через `flutter.minSdkVersion`; дефолт 24 нас устраивает ещё больше, но целевой минимум программы — 31, ставить выше 24 смысла нет — чем ниже minSdk, тем шире охват Harmony OS AOSP-устройств; см. §6).
  targetSdk 36 уже включает всё, что ломает UI: принудительный edge-to-edge и predictive back по умолчанию (§2, §3). Android 17-устройства будут запускать targetSdk-36 приложение в режиме совместимости.
- **compileSdk/targetSdk 37 требует Flutter 3.50 (AGP 9.1.1+)** — переход на 3.50 плановый, не блокер v1. Плюс 3.50 даёт hardened release-mode Intent validation (см. §5 примечание).
  - https://flutter.dev/blog/whats-new-in-flutter-3-50 (раздел «Intent security hardening», defaults: compileSdk/targetSdk 36, minSdk 24 — даже в 3.50 defaults ещё API 36)

---

## 2. Edge-to-edge (targetSdk 35+): обязательно

**Факты:**

1. **Android 15 (API 35): edge-to-edge принудительно для всех приложений, targetящих SDK 35** — окно рисуется под system bars; opt-out был через `windowOptOutEdgeToEdgeEnforcement`.
   - https://developer.android.com/about/versions/15/behavior-changes-15#edge-to-edge (первоисточник, цитируется ниже)
2. **Android 16 (API 36): для targetSdk 36+ opt-out `windowOptOutEdgeToEdgeEnforcement` deprecated AND disabled — выключить нельзя.**
   - https://developer.android.com/about/versions/16/behavior-changes-16#edge-to-edge
3. **Flutter начиная с 3.27 таргетит Android 15+ по умолчанию и автоматически включён в edge-to-edge** (SystemUiMode.edgeToEdge как дефолт). Официальная migration note Flutter.
   - https://docs.flutter.dev/release/breaking-changes/default-systemuimode-edge-to-edge
4. Официальный гайд по insets (system bars / display cutout / system gesture insets) — концепция та же для Flutter: контент должен реагировать на insets.
   - https://developer.android.com/develop/ui/views/layout/edge-to-edge

**Что обязательно сделать в mdview (Flutter-конкретика):**
- Не добавлять `android:windowOptOutEdgeToEdgeEnforcement` в `styles.xml` — на API 36+ он мёртв (п.2).
- Контент-области рендерера и нижнюю панель тулбара оборачивать в `SafeArea` / paddings из `MediaQuery.paddingOf(context)` (insets system bars), иначе тулбар уедет под навиг-бар на Android 15+.
- `SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge)` с прозрачными `SystemUiOverlayStyle` (statusBarColor/navBarColor = transparent) — чтобы на Android 12–14 (API 31–34, наш нижний край) вид был идентичный, а на 15+ совпадал с enforced-поведением. На API 31+ `SystemUiOverlayStyle` полностью поддерживается.

---

## 3. Predictive back (targetSdk 36) и 16 KB page size

### 3.1 Predictive back

1. **Для targetSdk 36+ на Android 16+: системные predictive-back анимации (back-to-home, cross-task, cross-activity) включены по умолчанию; `onBackPressed` больше не вызывается, `KEYCODE_BACK` не диспатчится.** Оптовиться временно можно `android:enableOnBackInvokedCallback="false"`.
   - https://developer.android.com/about/versions/16/behavior-changes-16#predictive-back
2. **Flutter поддерживает predictive back**: включить `android:enableOnBackInvokedCallback="true"` в `<application>` манифеста; в Dart использовать `PopScope(canPop:, onPopInvokedWithResult:)` вместо removed-подобного `WillPopScope`. Flutter-доки:
   - https://docs.flutter.dev/platform-integration/android/predictive-back (включение флага в манифест)
   - https://docs.flutter.dev/release/breaking-changes/android-predictive-back (PopScope-миграция)

**Действие для mdview:** вьюер — одноэкранный; бэк = выход из приложения (predicive home-анимация работает «сама» при enabled callback). Если диалог экспорта/выбора файла должен перехватывать back — использовать `PopScope(canPop: false, …)`. Флаг `enableOnBackInvokedCallback="true"` безопасен на API 31+ (атрибут игнорируется старыми версиями). Не оставляем opt-out `false`.

### 3.2 16 KB page size — влияет ли на «чистый» Flutter

1. **Требование официально: все приложения, targetящие Android 15 (API 35)+, должны поддерживать 16 KB page size на 64-битных устройствах; с 1 февраля 2027 обновления без поддержки не публикутся в Play.**
   - https://developer.android.com/guide/practices/page-sizes
2. **Чистый Dart — всё равно native**: Flutter-приложение всегда содержит `libflutter.so` (движок) и `libapp.so` (AOT Dart). Это тоже `.so` — приложение в scope требования. Движок Flutter 16 KB-aligned начиная с Flutter 3.16; при AGP ≥ 8.5.1 zip-align тоже корректный. Риск смещён на плагины с prebuilt `.so` и старый AGP.
   - https://docs.flutter.dev/release/release-notes/release-notes-3.27.0 (официальные release notes 3.27: «support android 15 16k page size for template plugin_ffi», «Migrator for android 35/16kb page size» — официальная поддержка инструментария Flutter с 3.27)
   - Независимые замеры (не официальный источник, для контекста): https://android-16kb-fixmap.pages.dev/16kb-page-size-flutter (libflutter.so 16KB-aligned от 3.16.0; замерено вплоть до 3.47.5)
3. Flutter 3.47 требует AGP 8.11.1+/9.1.0 —远高于 8.5.1 → упаковка корректна «из коробки».

**Вывод:** на Flutter 3.47.8 + AGP 9.x чистый Flutter-проект **проходит 16 KB автоматически**; на mdview это «не делать ничего», кроме правила: **не тянуть плагины с prebuilt 4KB-aligned .so без проверки** (проверка: `zipalign -c -P 16` / Play Console pre-launch). Если экспорт PDF/DOCX делаем чистым Dart (без нативных libs) — risk = 0.

---

## 4. Открытие файлов («Открыть в…») и экспорт: разрешения на API 31–37

### 4.1 Приём файла — подтверждения, что разрешения НЕ нужны

1. **Приём через intent-фильтр** (`ACTION_VIEW` / `ACTION_SEND` + `<data android:mimeType="text/markdown">`, `text/plain`): файловый менеджер запускает mdview с `content://` URI; временное read-разрешение передаётся вместе с URI, декларировать runtime-разрешения не нужно.
   - https://developer.android.com/develop/ui/compose/sharing/receive (intent-фильтры для приёма ACTION_SEND; тот же механизм для ACTION_VIEW + `<data>`)
   - https://developer.android.com/guide/components/intents-filters#ExampleFilters (матчинг фильтров)
2. **Механика временных grant'ов** задокументирована в FileProvider API: «A content URI allows you to grant read and write access using temporary access permissions… available to the client app for as long as the stack for a receiving Activity is active».
   - https://developer.android.com/reference/androidx/core/content/FileProvider
3. **READ_EXTERNAL_STORAGE не нужен** для доступа к файлам, открытым через SAF/intent: официальный guidance прямо рекомендует обходиться MediaStore/SAF вместо `READ_EXTERNAL_STORAGE`, а на API 33+ этот permission вообще legacy (заменён READ_MEDIA_* и scoped access).
   - https://developer.android.com/training/data-storage/shared/media (раздел «Storage permissions»: «Most developers don't need to use MediaStore.Files… you don't need [permissions on Android 10+]» для собственных файлов и SAF-полученных URI)

**Подтверждено: для «Открыть в…» не нужно НИ ОДНОГО `<uses-permission>`.** Манифест mdview: только intent-filters (VIEW/SEND, `text/markdown`, `text/plain`, схемы `file|content`, паттерны `\.md` и т.п.). Для file:// URI от старых менеджеров (API ≤ 23 — не наш диапазон) можно принять `file://` fallback, но на API 31+ приходим только к `content://`.

### 4.2 Экспорт (PDF/DOCX/TXT): ACTION_CREATE_DOCUMENT vs MediaStore Downloads

1. **SAF `ACTION_CREATE_DOCUMENT`** — канонический способ «сохранить как…» без разрешений: пользователь выбирает имя и локацию через system picker, приложение получает persistable write URI. Официально: «Use ACTION_OPEN_DOCUMENT if you want long-term, persistent access»; `ACTION_CREATE_DOCUMENT` — тот же SAF-механизм для создания.
   - https://developer.android.com/guide/topics/providers/document-provider
   - https://developer.android.com/training/data-storage/shared/documents-files
2. **MediaStore Downloads**: на API 29+ скачанные файлы — в `MediaStore.Downloads`; добавление элемента своим приложением не требует разрешения (scoped storage), но локация фиксирована (Downloads/), нет выбора папы/имени пользователем, на API 36+ добавлен MediaStore version lockdown.
   - https://developer.android.com/training/data-storage/shared/media#add-item
   - https://developer.android.com/about/versions/16/behavior-changes-16#mediastore-lockdown
3. MediaStore — для медиа-коллекций (изображения/видео/аудио); `.md/.pdf/.docx` — документы, а не медиа → документный путь = SAF.

**Рекомендация:** основной экспорт — **`ACTION_CREATE_DOCUMENT` через SAF** (file_picker-подобный плагин или метод-канал на `Intent.ACTION_CREATE_DOCUMENT`; MIME `application/pdf`, `application/vnd.openxmlformats-officedocument.wordprocessingml.document`, `text/plain`). Опционально — быстрый «Сохранить в Downloads» через MediaStore.Downloads без диалога. Никаких `MANAGE_EXTERNAL_STORAGE` / `WRITE_EXTERNAL_STORAGE` — на targetSdk 33+ они не работают.

### 4.3 Share intent (отдача результата)

1. **Отдача: `ACTION_SEND` + `content://` URI от FileProvider + `FLAG_GRANT_READ_URI_PERMISSION`** (или `Intent.EXTRA_STREAM`). Файловые URI (`file://`) запрещены с API 24 (FileUriExposedException) — только FileProvider.
   - https://developer.android.com/reference/androidx/core/content/FileProvider (назначение FileProvider: «secure sharing of files… creating a content:// Uri… Granting Temporary Permissions to a URI»)
   - https://developer.android.com/develop/ui/compose/sharing/send (отправка ACTION_SEND/EXTRA_STREAM — парная страница к уже извлечённой receive)
   - https://developer.android.com/guide/components/intents-filters (построение implicit intent, force chooser)
2. Flutter-обёртка — `share_plus` (`XFile` + mime) из под каталога выше API или метод-канал; для v1 это единственный «инфраструктурный» плагин экспорта наряду с file_picker.
3. Примечание: на Flutter 3.50+ release-сборки игнорируют враждебные engine-flags из incoming Intent extras — ещё один аргумент обновиться до 3.50 перед публичным релизом, т.к. mdview принимает внешние intents по определению.
   - https://docs.flutter.dev/release/breaking-changes/stricter-android-entrypoint-intent-verification

---

## 5. Android 17 (API 37) target-gated изменения — релевантность для mdview

Из полного списка https://developer.android.com/about/versions/17/behavior-changes-17 :
- **Не трогают mdview**: RemoteViews/widget memory cap (нет виджетов), lock-free MessageQueue (не рефлексируем), local network permission (нет LAN-сокетов; есть только HTTPS-загрузки картинок — ECH/CT по умолчанию прозрачны для Dart http), background audio (нет аудио), Bluetooth.
- **Могут косвенно коснуться**: *Static final fields unmodifiable* (JNI/reflection — чистый Flutter не трогает; следить при добавлении нативных плагинов) и *large-screen ignore-orientation opt-out removal* (targetSdk 37: на sw≥600dp игнорируются orientation/resize-ограничения, opt-out удалён — для вьюера это благо, но layout должен выдерживать resizing; Flutter-приложения ресайзятся штатно).
  - https://developer.android.com/about/versions/17/behavior-changes-17#large-screen-ignore-constraints
- Для targetSdk 36 (наш план v1) ни одно из этих изменений не активно, кроме уже учтённых (§2–§3).

---

## 6. Harmony OS: AOSP-совместимые vs HarmonyOS NEXT — критично для формулировки целевой платформы

1. **HarmonyOS 1–4 (2019–2024) основаны на AOSP** — Android-приложения (APK) устанавливаются и работают нативно; Flutter-приложения, собранные как обычный APK, работают без изменений (при наличии AOSP-совместимого API-уровня; HarmonyOS 2–4 ≈ Android 10–13 API-базы). Официальная позиция Huawei на HDC 2023: следующий этап — NEXT — «supports only native APP apps via Ark Compiler and native APIs».
   - https://en.wikipedia.org/wiki/HarmonyOS_5 (с цитатами первоисточников HDC; «Unlike Android-based HarmonyOS versions 1 to 4 … Next does not include the Android AOSP core and is incompatible with Android applications»)
   - https://www.huawei.com/cn/news/2024/6/hdc2024 (анонс HDC 2024)
2. **HarmonyOS NEXT (= потребительские HarmonyOS 5/6) НЕ содержит AOSP-слой: обычный APK не устанавливается и не запускается нативно.** Работает только через сторонние контейнеры совместимости (卓易通/DroiTong, 出境易) с выборочной совместимостью — это не гарантия и не целевая платформа.
   - https://en.wikipedia.org/wiki/HarmonyOS_5
   - https://consumer.huawei.com/cn/support/content/zh-cn16061787/ (инструкция Huawei по установке отдельных APK через 卓易通 — подтверждает отсутствие нативной поддержки)
3. **Flutter для HarmonyOS NEXT не поддерживается официальным Flutter SDK**: это community-форк «Flutter for OpenHarmony» (CPF-Flutter/oh-flutter `flutter_flutter`, движок с ohos-эмбеддингом, сборка .hap, отдельная ветка-версия типа `3.47.8-ohos-1.0.0`, DevEco Studio). Официальный flutter/flutter HarmonyOS support issue остаётся открытым как unsupported platform.
   - https://gitcode.com/CPF-Flutter/flutter_flutter (описание форка: «OpenHarmony adaptation of the Flutter SDK… no separate engine repo since 3.35.7»)
   - https://github.com/flutter/flutter/issues/152463 (HarmonyOS support — не официальный платформенный порт)
4. Следствие: путь «mdview на HarmonyOS NEXT» — отдельный форк-SKILL (другой SDK, .hap-сборка, другие intent-механизмы: у NEXT свои want-фильтры вместо Android intent filters). Это **отдельный продукт, non-goal v1**.

**Формулировка целевой платформы для PROGRAM (предложение):**
> Минимум: AOSP 12 / API 31. Совместимость с «Harmony OS» означает HarmonyOS 2/3/4 (AOSP-совместимые, APK-совместимы, API ≤ ~33) — покрывается automatically сборкой чистого APK без GMS-зависимостей и без не-AOSP API. HarmonyOS NEXT/5+ (HarmonyOS 6 включительно) APK не принимает — не поддерживается и не декларируется; при необходимости — будущий порт через OpenHarmony Flutter fork (CPF-Flutter).

Практические следствия для сборки v1: никаких Google Play Services / Firebase зависимостей (HarmonyOS 2–4 без GMS); никаких AndroidX-фич, требующих GMS; все намерения — стандартные framework intents.

---

## Сводка обязательных изменений платформ (чеклист для кодера)

| # | Требование | Источник |
|---|---|---|
| 1 | Flutter 3.47.8, compileSdk/targetSdk 36, minSdk 31; не пытаться compileSdk 37 на 3.47 (баг #192111); 37 — только с Flutter 3.50 | flutter blog 3.47, breaking-changes 3.50, issues 192111/189518 |
| 2 | Edge-to-edge: не использовать opt-out; SafeArea/MediaQuery insets; прозрачные SystemUiOverlayStyle | behavior-changes-15#edge-to-edge, behavior-changes-16#edge-to-edge, docs.flutter default-systemuimode-edge-to-edge |
| 3 | Predictive back: `enableOnBackInvokedCallback="true"`, `PopScope` для диалогов | behavior-changes-16#predictive-back, docs.flutter predictive-back |
| 4 | 16 KB page size: OK из коробки (engine aligned с 3.16/3.27 tooling; AGP 9.x); запрет на непроверенные prebuilt `.so`-плагины | developer.android.com/guide/practices/page-sizes, docs.flutter release-notes-3.27.0 |
| 5 | Приём файлов: intent-filters VIEW/SEND, content://, ноль permissions; READ_EXTERNAL_STORAGE не объявлять | intents-filters, sharing/receive, FileProvider, shared/media |
| 6 | Экспорт: SAF ACTION_CREATE_DOCUMENT (осн.), опция MediaStore.Downloads; без MANAGE/WRITE_EXTERNAL_STORAGE | document-provider, shared/media#add-item |
| 7 | Share: FileProvider + ACTION_SEND + GRANT_READ_URI_PERMISSION; никаких file:// | FileProvider ref, sharing/send |
| 8 | Без GMS-зависимостей (HarmonyOS 2–4); HarmonyOS NEXT вне цели (APK не ставится) | HarmonyOS 5 (wiki/HDC/Huawei support), gitcode CPF-Flutter fork, flutter#152463 |

## Открытые риски
- Play target-API deadline: к моменту публикации может требоваться targetSdk 36 — наш план (targetSdk 36) этому уже соответствует; срок принуждения 16 KB для обновлений — 2027-02-01 (guide page-sizes).
- При миграции на Flutter 3.50: mandatory AGP 9.1.1+ / AGP 10 rejected — заложить в backlog (docs breaking-changes android-build-tool-minimum-versions).

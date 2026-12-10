# mdview

Быстрый просмотрщик Markdown для Android с интеграцией в «Открыть в…» и экспортом в PDF, DOCX и TXT. Без разрешений, без сети, без аккаунтов (MIT).

## Возможности

- **Просмотр**: GitHub-Flavored Markdown — заголовки, вложенные списки, таблицы, код с подсветкой, цитаты, ссылки, task-list, сноски. Тёмная/светлая/системная тема.
- **«Открыть в…»**: приём `.md`/`.markdown`/`.mdown`/`.mdtxt` из любого приложения (по MIME и расширению, `content://` и `file://`), включая отправителей `text/plain`; плюс встроенный выборщик файлов.
- **Экспорт** (с сохранением форматирования и таблиц):
  - **PDF** — офлайн-генерация, встроенные шрифты Roboto/RobotoMono (кириллица гарантирована), ссылки — endnotes в конце;
  - **DOCX** — собственный OOXML-генератор: стили Heading1–6, настоящие списки Word (нумерация каждого списка с 1), таблицы, код, цитаты, гиперссылки;
  - **TXT** — читабельная выкладка в духе pandoc plain: заголовки с `====`/`----`, таблицы выравниваемыми колонками, код с отступом, без HTML-мусора.
  Сохранение: диалог «Сохранить как…» (SAF) или быстрый «В Downloads» (MediaStore). После экспорта — шаринг в один тап.
- **Недавние файлы** с кэш-копией: документ открывается, даже если приложение-источник отозвало права; при живых правах содержимое перечитывается с источника.
- Большие файлы: ленивый поблочный рендер (>1 МБ), лимит входа 20 МБ; парсинг и конвертация — вне UI-потока.

## Платформы

| Платформа | Статус |
|---|---|
| Android 12 (API 31) — Android 17 (API 37), вкл. Pixel 11 Pro | ✅ цель (minSdk 31, targetSdk 36 на Flutter 3.47; target 37 — после Flutter 3.50) |
| HarmonyOS 1–4 (AOSP-совместимые) | ✅ обычный APK, стандартные intent-фильтры |
| HarmonyOS NEXT / 5+ | ❌ APK не устанавливается (нет AOSP-слоя); порт только через OpenHarmony-форк Flutter |

Без Google Mobile Services и нативных prebuilt-библиотек (16 KB page size — из коробки).

## Разрешения

Ни одного `<uses-permission>`. Приём файлов — через intent-grants, отдача — через FileProvider, сохранение — через SAF/MediaStore.

Стек: Flutter 3.47.8 / Dart 3.13.7. Архитектура: `lib/features/intents` — Kotlin-шлюз интентов (singleTask, cold/hot start, persistable grants с fallback, фоновый IO); `lib/features/viewer` — `flutter_markdown_plus` + чанкер больших документов; `lib/src/converters` — единый Doc AST (парсер `markdown`) → PDF (`pdf` + локальные TTF), DOCX (OOXML на `archive`), TXT. Спецификации и исследования — `docs/swarm/2026-12-10/`, контракт — `docs/PROGRAM-2026-12-10.md`, открытый хвост — `docs/BACKLOG.md`.

## Сборка и гейты

```
flutter pub get
flutter analyze        # 0 issues
flutter test           # 95 тестов, включая golden-набор конвертеров
flutter build apk --debug
```

Релизная подпись: создайте `android/keystore.properties` по образцу `android/keystore.properties.example` (файл игнорируется git). Без него release-сборка подписывается debug-ключом. Pinned-сертификат релизного ключа (SHA-256): `f4ea0e433da76fc10e64b9b376b935bf78cdc1dfbe96eef4f18d146f9f7937ed`, DN `CN=mdview, OU=mdview, O=Tolmachev, L=Saint Petersburg, C=RU`.

## Заимствования и лицензии

Код написан заново; использованы открытые пакеты (MIT/BSD/Apache — см. `pubspec.yaml`). Правила текстового рендера TXT соответствуют plain-writer'у pandoc (GPL — заимствованы правила, не код). Шрифты Roboto/RobotoMono — Apache-2.0 (`assets/fonts/`). Идея табличного рендера — `gpt_markdown` (BSD-3).

## Лицензия

MIT © 2026 Михаил Толмачев

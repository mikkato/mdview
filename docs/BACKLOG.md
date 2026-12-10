# Backlog (после волны ревью, 2026-12-10)

- PDF `maxPages: 400` (pdf_converter.dart) — документы >400 страниц обрезаются; считать cap от числа блоков.
- Recent store: двойное JSON-кодирование (recent_files_store.dart) — формат уже на устройствах, миграция не окупилась.
- PDF: clickable-аннотации ссылок (сейчас endnotes) — v2.
- compileSdk/targetSdk 37 — после миграции на Flutter 3.50+ / AGP 9.1.1 (на 3.47 fatal #192111).
- HarmonyOS NEXT/5+ — вне цели (APK не ставится); порт только через CPF-Flutter fork.
- Опция «Печать…» через printing/WebView — не тянуть в v1.
- `.MD` uppercase-расширения: решить по живой матрице (фильтр A mime пока покрывает).
- RobotoMono-Bold.ttf: ассет загружается, прямо не используется — кандидат на удаление вместе с загрузкой в loadPdfFontBytes (осторожно: asset-not-found).

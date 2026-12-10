import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

/// Кастомизация таблиц для GFM-выравнивания + горизонтального скролла — arch-app §4.2.
///
/// Паттерн заимствования (donor-идеи, не код; лицензия BSD-3/MIT):
///  - gpt_markdown/lib/html_table.dart (BSD-3) — таблица с intrinsic-колонками
///    внутри horizontal SingleChildScrollView;
///  - flutter-smooth-markdown/lib/src/renderer/builders/table_builder.dart (MIT) —
///    выравнивание колонок по GFM `:---:`.
/// GPL нет.
///
/// Реализация: flutter_markdown_plus уже строит GFM-выравнивание из атрибута
/// `align` (унаследованного парсером `markdown` из divider-строки `:---:`), а
/// горизонтальный скролл включается, когда styleSheet.tableColumnWidth —
/// Intrinsic/Fixed (см. builder.dart::visitElementAfter, ветка 'table'). Поэтому
/// контрактный результат (скролл + выравнивание) достигается настройкой
/// style-sheet'а здесь, без переопределения внутреннего табличного пайплайна
/// билдера (builders['table'] подменил бы только обёртку, но не сборку строк).
MarkdownStyleSheet applyGfmTableLayout(MarkdownStyleSheet base) {
  return base.copyWith(
    // Intrinsic ⇒ обёртка Scrollbar + SingleChildScrollView(horizontal) в билдере.
    tableColumnWidth: const IntrinsicColumnWidth(),
    tablePadding: const EdgeInsets.symmetric(vertical: 8),
  );
}

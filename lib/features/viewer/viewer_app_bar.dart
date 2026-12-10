import 'package:flutter/material.dart';

import '../../core/documents/opened_document.dart';
import '../export/export_menu.dart';

/// Toolbar вьюера — arch-app §4.5.
/// Заголовок: имя (ellipsis) + подпись «N МБ · cache-only/live».
/// Иконки: ios_share (шаринг), download-меню (экспорт; wave 1–2 — disabled),
/// info_outline (инфо).
class ViewerAppBar extends StatelessWidget implements PreferredSizeWidget {
  const ViewerAppBar({
    super.key,
    required this.document,
    required this.onShare,
    required this.onInfo,
    required this.onExport,
  });

  final OpenedDocument document;
  final Future<void> Function() onShare;
  final void Function() onInfo;
  final Future<void> Function(ExportFormat) onExport;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  String get _sizeLabel {
    final kb = document.sizeBytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} КБ';
    return '${(kb / 1024).toStringAsFixed(1)} МБ';
  }

  String get _accessLabel => document.persisted ? 'live' : 'cache-only';

  @override
  Widget build(BuildContext context) {
    return AppBar(
      leading: BackButton(onPressed: () => Navigator.of(context).maybePop()),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(document.name,
              maxLines: 1, overflow: TextOverflow.ellipsis),
          Text('$_sizeLabel · $_accessLabel',
              style: Theme.of(context).textTheme.labelSmall),
        ],
      ),
      actions: [
        IconButton(
          icon: const Icon(Icons.ios_share),
          tooltip: 'Поделиться',
          onPressed: () => onShare(),
        ),
        Builder(
          builder: (buttonContext) => IconButton(
            icon: const Icon(Icons.download),
            tooltip: 'Экспорт (появится позже)',
            onPressed: () async {
              final box = buttonContext.findRenderObject() as RenderBox?;
              if (box == null) return;
              final offset = box.localToGlobal(Offset.zero);
              final position = RelativeRect.fromRect(
                Rect.fromPoints(offset, offset.translate(box.size.width, box.size.height)),
                offset & box.size,
              );
              // wave 1–2: внутри только disabled-пункты, null всегда;
              // onExport подключается волной 3 (SAF ACTION_CREATE_DOCUMENT).
              final format = await ExportMenu.show(buttonContext, position);
              if (format != null) await onExport(format);
            },
          ),
        ),
        IconButton(
          icon: const Icon(Icons.info_outline),
          tooltip: 'О документе',
          onPressed: onInfo,
        ),
      ],
    );
  }
}

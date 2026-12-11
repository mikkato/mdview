import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/documents/opened_document.dart';
import '../../core/settings/settings_store.dart';
import '../../core/utils/app_snack.dart';
import '../export/export_menu.dart';
import '../export/export_service.dart';
import '../intents/intent_bridge.dart';
import 'document_loader.dart';
import 'viewer_app_bar.dart';
import 'widgets/chunked_markdown_view.dart';
import 'widgets/error_views.dart';
import 'widgets/info_sheet.dart';
import 'widgets/markdown_view.dart';
import 'widgets/plain_view.dart';

/// Экран документа — arch-app §4.1.
/// Корень — PopScope(canPop: true) (предиктивный back = выход во «домой»);
/// Scaffold + ViewerAppBar + контент внутри SafeArea (edge-to-edge, targetSdk 36).
class ViewerScreen extends StatefulWidget {
  const ViewerScreen({super.key, required this.document});

  final OpenedDocument document;

  @override
  State<ViewerScreen> createState() => _ViewerScreenState();
}

/// «Как есть» — маркер выбора шаринга исходного .md (в отличие от null =
/// отмена sheet).
const _shareOriginal = Object();

class _ViewerScreenState extends State<ViewerScreen> {
  late Future<Object> _load; // LoadedDocument | DocumentFailure
  bool _asPlainText = false;

  @override
  void initState() {
    super.initState();
    // Файл перечитывается с document.localFile (кэш-копия) — grant-смерть на
    // него не влияет.
    _load = _loadDocument();
  }

  Future<Object> _loadDocument() async {
    try {
      if (_asPlainText) {
        // decode до 20 МБ — в compute() (ревью fix #2); байты из opener'а.
        final doc = widget.document;
        final bytes = doc.initialBytes ??
            await File(doc.localFile).readAsBytes();
        return await DocumentLoader.loadPlainFromBytes(bytes);
      }
      return await DocumentLoader.load(widget.document);
    } on DocumentFailure catch (f) {
      return f;
    } catch (e) {
      return ReadFailed(e.toString());
    }
  }

  /// Шаринг с выбором формата (решение владельца 10.12): исходный .md,
  /// PDF, DOCX или TXT — не-исходные форматы конвертируются автоматически
  /// перед отправкой (compute-путь, картинка-резолвер от папки документа).
  Future<void> _share() async {
    if (_exporting) return;
    final doc = widget.document;
    final choice = await showModalBottomSheet<Object>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text('Поделиться',
                  style: Theme.of(ctx).textTheme.titleMedium),
            ),
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: Text('Как есть (${doc.name})'),
              onTap: () => Navigator.of(ctx).pop(_shareOriginal),
            ),
            for (final f in ExportFormat.values)
              ListTile(
                leading: Icon(f.icon),
                title: Text('Конвертировать в ${f.label} и отправить'),
                onTap: () => Navigator.of(ctx).pop(f),
              ),
          ],
        ),
      ),
    );
    // null = отмена свайпом/нажатием вне sheet — ничего не делаем.
    if (choice == _shareOriginal) {
      await SharePlus.instance.share(ShareParams(
        files: [XFile(doc.localFile)],
        fileNameOverrides: [doc.name],
      ));
      return;
    }
    if (choice is! ExportFormat || !mounted) return;
    setState(() => _exporting = true);
    try {
      final tmp = await ExportService.renderToTempFromPath(
          doc.localFile, choice, doc.name);
      if (!mounted) return;
      final name = tmp.uri.pathSegments.last;
      await SharePlus.instance.share(ShareParams(
        files: [XFile(tmp.path)],
        fileNameOverrides: [name],
      ));
    } on ExportException catch (e) {
      _showErrorSnack('Ошибка конвертации: ${e.code}');
    } catch (e) {
      _showErrorSnack('Не удалось поделиться: $e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  bool _exporting = false;

  /// Волна 3: формат → «Куда сохранить?» («Сохранить как…» SAF — дефолт, или
  /// быстрый «В Downloads») → рендер через конвертеры → снак с шарингом.
  Future<void> _export(ExportFormat format) async {
    if (_exporting) return;
    final dest = await showDialog<_ExportDest>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Экспорт в ${format.label}'),
        content: const Text('Куда сохранить файл?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, _ExportDest.cancel),
              child: const Text('Отмена')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, _ExportDest.downloads),
              child: const Text('В Downloads')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, _ExportDest.saveAs),
              child: const Text('Сохранить как…')),
        ],
      ),
    );
    if (dest == null || dest == _ExportDest.cancel || !mounted) return;

    setState(() => _exporting = true);
    File? tmp;
    try {
      final doc = widget.document;
      // Ревью fix #1: чтение, decode, парсинг, PDF-layout, zip — в compute();
      // сюда возвращаются готовые байты в temp-файле, каналу — только bytes.
      tmp = await ExportService.renderToTempFromPath(
          doc.localFile, format, doc.name);
      final name = tmp.uri.pathSegments.last;
      final result = dest == _ExportDest.downloads
          ? await ExportService.saveToDownloads(tmp, format, name)
          : await ExportService.saveWithDialog(tmp, format, name);
      if (!mounted) return;
      if (result == null) return; // SAF: пользователь отменил
      _showDoneSnack(result);
    } on IntentChannelException catch (e) {
      _showErrorSnack('Не удалось сохранить: ${e.code}');
    } on ExportException catch (e) {
      _showErrorSnack('Ошибка экспорта: ${e.code}');
    } catch (e) {
      _showErrorSnack('Ошибка экспорта: $e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _showDoneSnack(ExportResult r) {
    AppSnack.show(
      context,
      'Сохранено: ${r.displayName}',
      action: SnackBarAction(
        label: 'Поделиться',
        onPressed: () => SharePlus.instance.share(ShareParams(
          files: [XFile(r.tempFile.path)],
          fileNameOverrides: [r.displayName],
        )),
      ),
    );
  }

  void _showErrorSnack(String text) {
    if (!mounted) return;
    AppSnack.show(context, text);
  }

  void _openAsText() {
    setState(() {
      _asPlainText = true;
      _load = _loadDocument();
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      child: Scaffold(
        appBar: ViewerAppBar(
          document: widget.document,
          onShare: _share,
          onInfo: () => InfoSheet.show(
            context,
            document: widget.document,
            settings: SettingsStore(),
          ),
          onExport: _export,
        ),
        body: SafeArea(
          child: FutureBuilder<Object>(
            future: _load,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              final result = snapshot.data;
              if (result is DocumentFailure) return _failureView(result);
              if (result is SmallDocument) {
                return SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: MarkdownView(data: result.text),
                );
              }
              if (result is ChunkedDocument) {
                return ChunkedMarkdownView(chunks: result.chunks);
              }
              if (result is PlainDocument) {
                return PlainView(text: result.text);
              }
              return ErrorViews.binary(context);
            },
          ),
        ),
      ),
    );
  }

  Widget _failureView(DocumentFailure f) => switch (f) {
        PermissionLost() => _PermissionLostView(onReopen: _reopenWithPicker),
        BinaryFile() => ErrorViews.binary(context),
        TooLarge() => ErrorViews.tooLarge(context),
        NotMarkdown() =>
          ErrorViews.notMarkdown(context, onOpenAsText: _openAsText),
        ReadFailed() => _ReadFailedView(message: f.userMessage()),
      };

  /// «Открыть заново» → SAF ACTION_OPEN_DOCUMENT. Home-экран показывает picker
  /// сам; здесь просто выходим назад с флагом, чтобы home открыл picker.
  void _reopenWithPicker() => Navigator.of(context).pop(true);
}

/// Куда сохраняет пользователь после выбора формата (решение владельца 10.12:
/// SAF «Сохранить как…» — дефолт; быстрый «В Downloads» — MediaStore).
enum _ExportDest { cancel, saveAs, downloads }

class _PermissionLostView extends StatelessWidget {
  const _PermissionLostView({required this.onReopen});

  final VoidCallback onReopen;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline, size: 56),
              const SizedBox(height: 16),
              Text('Нет доступа к файлу…',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(
                'Права на исходный файл потеряны. Откройте файл заново — '
                'это выдаст новые права через системный выборщик.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 24),
              FilledButton(
                  onPressed: onReopen, child: const Text('Открыть заново')),
            ],
          ),
        ),
      );
}

class _ReadFailedView extends StatelessWidget {
  const _ReadFailedView({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 56),
              const SizedBox(height: 16),
              Text(message,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge),
              const SizedBox(height: 24),
              FilledButton.tonal(
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: const Text('Закрыть')),
            ],
          ),
        ),
      );
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/documents/opened_document.dart';
import '../../core/settings/settings_store.dart';
import '../export/export_menu.dart';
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
        final bytes = await File(widget.document.localFile).readAsBytes();
        return PlainDocument(utf8.decode(bytes, allowMalformed: true));
      }
      return await DocumentLoader.load(widget.document);
    } on DocumentFailure catch (f) {
      return f;
    } catch (e) {
      return ReadFailed(e.toString());
    }
  }

  Future<void> _share() => SharePlus.instance.share(ShareParams(
        files: [XFile(widget.document.localFile)],
        fileNameOverrides: [widget.document.name],
      ));

  Future<void> _export(ExportFormat format) async {
    // wave 3: ExportDispatcher (AST → конвертер → SAF ACTION_CREATE_DOCUMENT)
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Экспорт появится позже')),
    );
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

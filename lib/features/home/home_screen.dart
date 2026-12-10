import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/documents/opened_document.dart';
import '../../core/storage/recent_files_store.dart';
import '../documents/document_opener.dart';
import '../viewer/viewer_screen.dart';
import 'widgets/recent_file_tile.dart';

/// Стартовый экран — arch-app §5.
/// Показывается всегда при запуске без файла (getInitialIntent вернул null).
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.opener,
    required this.recents,
  });

  final DocumentOpener opener;
  final RecentFilesStore recents;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<RecentEntry> _entries = const [];
  bool _picking = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final entries = await widget.recents.load();
    if (mounted) setState(() => _entries = entries);
  }

  Future<void> _openFile() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      // SAF ACTION_OPEN_DOCUMENT; whitelist снижает мусор chooser'а.
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['md', 'markdown', 'mdown', 'mdtxt'],
      );
      if (picked.isEmpty) return;
      final doc = await widget.opener.openPicked(picked.first);
      await _pushViewer(doc, source: 'Выбранный файл');
    } on DocumentFailure catch (f) {
      if (mounted) _showFailure(f);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _openRecent(RecentEntry entry) async {
    try {
      final doc = await widget.opener.openRecent(entry);
      await _pushViewer(doc, source: 'Из недавних');
    } on DocumentFailure catch (f) {
      if (mounted) _showFailure(f);
    }
  }

  /// Обновление recent-списка — после каждого возврата из вьюера.
  Future<void> _pushViewer(OpenedDocument doc, {required String source}) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => ViewerScreen(document: doc)),
    );
    await _reload();
  }

  void _showFailure(DocumentFailure f) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(f.userMessage())));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
              children: [
                const SizedBox(height: 24),
                Icon(Icons.article_outlined,
                    size: 72, color: theme.colorScheme.primary),
                const SizedBox(height: 12),
                Center(
                  child: Text('mdview',
                      style: theme.textTheme.headlineMedium
                          ?.copyWith(fontWeight: FontWeight.w600)),
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: _picking ? null : _openFile,
                  icon: _picking
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.folder_open),
                  label: const Text('Открыть файл'),
                  style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16)),
                ),
                const SizedBox(height: 8),
                Center(
                  child: Text(
                    'или откройте .md из любого приложения через «Открыть в…»',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.outline),
                  ),
                ),
                const SizedBox(height: 32),
                if (_entries.isNotEmpty) ...[
                  Row(
                    children: [
                      Text('Недавние',
                          style: theme.textTheme.titleSmall),
                      const Spacer(),
                      if (_entries.length > 1)
                        TextButton(
                          onPressed: () async {
                            await widget.recents.clear();
                            await _reload();
                          },
                          child: const Text('Очистить'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  for (final e in _entries)
                    RecentFileTile(
                      entry: e,
                      onTap: () => _openRecent(e),
                      onDismissed: () async {
                        await widget.recents.remove(e.id);
                        await _reload();
                      },
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

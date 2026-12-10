import 'package:flutter/material.dart';

import '../../core/documents/opened_document.dart';
import '../viewer/viewer_screen.dart';
import 'intent_bridge.dart';
import 'intent_payload.dart';
import '../documents/document_opener.dart';

/// Один экземпляр в state MdviewApp — arch-app §3.6.
///
/// Порядок init (главный контракт cold/hot):
///   1) setOnIntent(...)            — до anything-else
///   2) initial = await getInitialIntent()
///   3) если initial != null: открыть и показать вьюер; затем await acknowledgeIntent()
class IncomingDocumentRouter {
  IncomingDocumentRouter({required this.opener, this.onFailure});

  final DocumentOpener opener;
  final void Function(DocumentFailure failure)? onFailure;

  NavigatorState? _navigator;
  String? _viewerTopId;

  /// Вызывается из MdviewApp.initState. [navigator] — NavigatorState root-навигатора
  /// (navigatorKey), чтобы толкать вьюер поверх HomeScreen без BuildContext гонки.
  Future<void> init(NavigatorState? navigator) async {
    _navigator = navigator;
    IntentBridge.setOnIntent((payload) => handle(payload));
    final initial = await IntentBridge.getInitialIntent();
    if (initial != null) {
      await handle(initial);
      await IntentBridge.acknowledgeIntent();
    }
  }

  /// open → Navigator.push(ViewerScreen).
  /// Повторный push в ViewerScreen, если тот уже сверху с тем же id, — no-op
  /// (singleTask может прислать тот же файл).
  Future<void> handle(IntentPayload p) async {
    final nav = _navigator;
    if (nav == null) return;
    final OpenedDocument doc;
    try {
      doc = await opener.openFromIntent(p);
    } on DocumentFailure catch (f) {
      onFailure?.call(f);
      return;
    }
    if (_viewerTopId == doc.id) return; // тот же файл уже открыт сверху
    _viewerTopId = doc.id;
    // ignore: use_build_context_synchronously — root navigator, контекст приложения
    await nav.push<bool>(
      MaterialPageRoute(builder: (_) => ViewerScreen(document: doc)),
    );
    if (_viewerTopId == doc.id) _viewerTopId = null; // вьюер закрыт
  }
}

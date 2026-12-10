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

  /// Стек id открытых вьюеров (ревью fix #10): одиночный _viewerTopId терял
  /// нижние страницы — after push A → push B → pop B флаг сбрасывался в null,
  /// и повторный onIntent(A) дублировал страницу поверх A.
  final List<String> _viewerStack = <String>[];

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
  /// Повторный push в ViewerScreen, если тот уже Сверху с тем же id, — no-op
  /// (singleTask может прислать тот же файл); тот же id ниже по стеку — норм
  /// (откроем копию поверх, стек это учитывает).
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
    if (_viewerStack.isNotEmpty && _viewerStack.last == doc.id) return;
    _viewerStack.add(doc.id);
    // ignore: use_build_context_synchronously — root navigator, контекст приложения
    await nav.push<bool>(
      MaterialPageRoute(builder: (_) => ViewerScreen(document: doc)),
    );
    // pop этой страницы — снимаем её со стека (защита от перепопаданного id
    // снизу: снимаем последний entry, принадлежащий именно этому await)
    if (_viewerStack.isNotEmpty) _viewerStack.removeLast();
  }
}

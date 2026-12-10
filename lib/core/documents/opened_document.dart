import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'document_inspector.dart';

/// Документ, успешно открытый для просмотра — arch-app §3.3.
/// localFile — гарантийная кэш-копия в app documents (всегда читается без grant'ов).
class OpenedDocument {
  const OpenedDocument({
    required this.id,
    required this.name,
    required this.localFile,
    required this.sizeBytes,
    required this.openedAt,
    this.sourceUri,
    this.persisted = false,
    this.initialBytes,
    this.inspection,
  });

  /// sha256(uriString|path).substring(0,16) — ключ recent/кэша.
  final String id;
  final String name;
  final String localFile; // FileSystemEntity.path (String, чтобы модель была чистой)
  final int sizeBytes;
  final DateTime openedAt;

  /// content:// … ; null для picker-файлов по path.
  final Uri? sourceUri;

  /// Успех takePersistableUri.
  final bool persisted;

  /// Байты, уже прочитанные opener'ом (ревью fix #2): вьюер переиспользует их
  /// вместо повторного readAsBytes кэш-копии. Никогда не сериализуется
  /// (toMap/recent store).
  final Uint8List? initialBytes;

  /// Результат inspection из opener'а (ревью fix #14): loader не инспектирует
  /// байты второй раз.
  final DocumentInspection? inspection;

  static String computeId(String key) =>
      sha256.convert(utf8.encode(key)).toString().substring(0, 16);

  /// Для unit-тестов и сериализации.
  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'name': name,
        'localFile': localFile,
        'sizeBytes': sizeBytes,
        'openedAt': openedAt.toIso8601String(),
        'sourceUri': sourceUri?.toString(),
        'persisted': persisted,
      };
}

/// Ошибки открытия — sealed-иерархия (arch-app §3.5).
sealed class DocumentFailure implements Exception {
  const DocumentFailure();

  String userMessage();
}

/// SecurityException/grant умер → кнопка SAF.
class PermissionLost extends DocumentFailure {
  const PermissionLost([this.detail]);
  final String? detail;

  @override
  String userMessage() =>
      'Нет доступа к файлу — права потеряны. Откройте файл заново.';
}

/// >20 МБ.
class TooLarge extends DocumentFailure {
  const TooLarge([this.sizeBytes]);
  final int? sizeBytes;

  @override
  String userMessage() => 'Файл больше 20 МБ — не поддерживается.';
}

/// Бинарный файл.
class BinaryFile extends DocumentFailure {
  const BinaryFile();

  @override
  String userMessage() => 'Файл не является текстовым.';
}

/// Текст не-md → plain view.
class NotMarkdown extends DocumentFailure {
  const NotMarkdown();

  @override
  String userMessage() => 'Похоже, это не Markdown.';
}

/// Прочее I/O.
class ReadFailed extends DocumentFailure {
  const ReadFailed([this.detail]);
  final String? detail;

  @override
  String userMessage() => 'Не удалось прочитать файл.';
}

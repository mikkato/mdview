import 'package:flutter/material.dart';

/// Единая точка показа Snackbar (решение владельца 10.12): любая плашка
/// гаснет через 5 секунд, а новая вытесняет предыдущую — «залипших»
/// плашек после сохранения/ошибок быть не должно.
class AppSnack {
  AppSnack._();

  static const duration = Duration(seconds: 5);

  static void show(BuildContext context, String text,
      {SnackBarAction? action}) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.clearSnackBars();
    messenger.showSnackBar(SnackBar(
      content: Text(text),
      action: action,
      duration: duration,
    ));
  }
}

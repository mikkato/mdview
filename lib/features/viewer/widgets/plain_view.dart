import 'package:flutter/material.dart';

/// Fallback «открыть как текст» — arch-app §4.6 (NotMarkdown → PlainDocument).
class PlainView extends StatelessWidget {
  const PlainView({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: SelectableText(
        text,
        style: const TextStyle(
          fontFamily: 'monospace',
          fontSize: 13,
          height: 1.45,
        ),
      ),
    );
  }
}

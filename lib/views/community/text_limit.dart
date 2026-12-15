import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The community API and PostgreSQL measure Unicode code points.
class CodePointLimit extends TextInputFormatter {
  const CodePointLimit(this.limit);
  final int limit;
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (!newValue.composing.isCollapsed || newValue.text.runes.length <= limit)
      return newValue;
    final buffer = StringBuffer();
    var size = 0;
    for (final cluster in newValue.text.characters) {
      size += cluster.runes.length;
      if (size > limit) break;
      buffer.write(cluster);
    }
    return TextEditingValue(
      text: buffer.toString(),
      selection: TextSelection.collapsed(offset: buffer.length),
    );
  }
}

InputCounterWidgetBuilder codePointCounter(TextEditingController controller) =>
    (
      context, {
      required currentLength,
      required isFocused,
      required maxLength,
    }) => Text(controller.text.runes.length.toString() + ' / $maxLength');

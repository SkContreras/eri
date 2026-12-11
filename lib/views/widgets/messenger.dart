import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart' as material;
import 'package:flutter/widgets.dart';

showPlatformSnackbar({
  required BuildContext context,
  required String content,
  String title = '',
  Widget? action,
  fluent.InfoBarSeverity severity = fluent.InfoBarSeverity.info,
}) {
  if (Platform.isAndroid) {
    final message = Text("$title $content");
    return material.ScaffoldMessenger.of(context).showSnackBar(
      material.SnackBar(
        content: action == null || action is material.SnackBarAction
            ? message
            : Row(children: [Expanded(child: message), action]),
        action: action is material.SnackBarAction ? action : null,
      ),
    );
  }
  return fluent.displayInfoBar(context, builder: (context, close) {
    return fluent.InfoBar(
      title: Text(title),
      content: Text(content),
      action: action,
      severity: severity,
    );
  });
}

showPlatformDialog({
  required BuildContext context,
  required String title,
  required Widget? content,
  required List<Widget>? actions,
  double? maxWidth,
}) {
  if (Platform.isAndroid) {
    return material.showDialog(
      context: context,
      builder: (context) {
        return material.AlertDialog(
          scrollable: true,
          title: Text(title),
          content: content,
          actions: actions,
        );
      },
    );
  }
  return fluent.showDialog(
    context: context,
    builder: (context) => fluent.ContentDialog(
      constraints: BoxConstraints(maxWidth: maxWidth ?? 368),
      title: Text(title),
      content: content,
      actions: actions,
    ),
  );
}

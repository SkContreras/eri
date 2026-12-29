import 'dart:async';
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart' as material;
import 'package:flutter/widgets.dart';

void showPlatformSnackbar({
  required BuildContext context,
  required String content,
  String title = '',
  Widget? action,
  fluent.InfoBarSeverity severity = fluent.InfoBarSeverity.info,
}) {
  if (Platform.isAndroid) {
    final message = Text("$title $content");
    material.ScaffoldMessenger.of(context).showSnackBar(
      material.SnackBar(
        content: action == null || action is material.SnackBarAction
            ? message
            : Row(children: [Expanded(child: message), action]),
        action: action is material.SnackBarAction ? action : null,
      ),
    );
    return;
  }
  unawaited(fluent.displayInfoBar(context, builder: (context, close) {
    return fluent.InfoBar(
      title: Text(title),
      content: Text(content),
      action: action,
      severity: severity,
    );
  }));
}

Future<void> showPlatformDialog({
  required BuildContext context,
  required String title,
  required Widget? content,
  required List<Widget>? actions,
  double? maxWidth,
}) {
  if (Platform.isAndroid) {
    return material.showDialog<void>(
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
  return fluent.showDialog<void>(
    context: context,
    builder: (context) => fluent.ContentDialog(
      constraints: BoxConstraints(maxWidth: maxWidth ?? 368),
      title: Text(title),
      content: content,
      actions: actions,
    ),
  );
}

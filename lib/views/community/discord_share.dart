import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:jiruhub/views/widgets/sameeri_overlay_theme.dart';
import 'package:share_plus/share_plus.dart';

/// Accept a Discord DM or a message copied from that DM. Rebuild the
/// destination, dropping the message ID. Never open the pasted URL itself.
Uri? discordChat(String input) {
  final match = RegExp(
    r'^https://discord\.com/channels/@me/([1-9]\d{16,19})(?:/[1-9]\d{16,19})?/?$',
  ).firstMatch(input.trim());
  return match == null
      ? null
      : Uri.https('discord.com', '/channels/@me/${match[1]}');
}

typedef _Choice = ({Uri? destination});

/// Returns a notice for the caller. Cancelling has no clipboard side effects.
Future<String?> shareViaDiscord(
  BuildContext context, {
  required String message,
  required bool es,
  String? animeTitle,
  bool Function()? stillValid,
  Future<bool> Function(Uri) openExternal = ExternalBrowserService.open,
}) async {
  String t(String a, String b) => es ? a : b;
  if (Platform.isAndroid || Platform.isIOS) {
    try {
      final box = context.findRenderObject() as RenderBox?;
      await Share.share(
        message,
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      );
      return null;
    } catch (_) {
      return t(
        'No se pudo compartir. Usa la opción de copiar.',
        'Could not share. Use the copy option.',
      );
    }
  }

  final choice = await showDialog<_Choice>(
    context: context,
    builder: (_) => SameeriOverlayTheme(
      child: _DiscordDialog(es: es, animeTitle: animeTitle),
    ),
  );
  if (!context.mounted || choice == null) return null;
  final expired = t(
    'La invitación ya no está activa.',
    'This invitation has expired.',
  );
  if (stillValid?.call() == false) return expired;
  try {
    await Clipboard.setData(ClipboardData(text: message));
  } catch (_) {
    return t(
      'No se pudo copiar al portapapeles.',
      'Could not copy to clipboard.',
    );
  }
  if (!context.mounted || stillValid?.call() == false) return expired;
  final copied = animeTitle == null
      ? t('Invitación copiada.', 'Invitation copied.')
      : t('Enlace copiado.', 'Link copied.');
  final destination = choice.destination;
  if (destination != null) {
    var opened = false;
    try {
      // Discord web has no prefilled DM URL. Keep the message (including
      // the private room key) out of the browser and activity history.
      opened = await openExternal(destination);
    } catch (_) {
      // The user can still paste into an existing window.
    }
    if (!context.mounted || stillValid?.call() == false) return expired;
    if (!opened) {
      return '$copied ${t('Abre Discord y pega el mensaje en el chat.', 'Open Discord and paste into the chat.')}';
    }
  }
  return '$copied ${t('Pega con $_paste en el chat y pulsa Enter.', 'Paste with $_paste in the chat and press Enter.')}';
}

final _paste = Platform.isMacOS ? '⌘V' : 'Ctrl+V';

class _DiscordDialog extends StatefulWidget {
  const _DiscordDialog({required this.es, required this.animeTitle});
  final bool es;
  final String? animeTitle;

  @override
  State<_DiscordDialog> createState() => _DiscordDialogState();
}

class _DiscordDialogState extends State<_DiscordDialog> {
  bool direct = false;
  String input = '';

  String t(String a, String b) => widget.es ? a : b;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final room = widget.animeTitle == null;
    final destination = direct
        ? discordChat(input)
        : Uri.https('discord.com', '/channels/@me');
    void finish(Uri? uri) => Navigator.pop(context, (destination: uri));
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      title: Row(
        children: [
          Icon(Icons.discord, color: colors.primary, size: 30),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              room
                  ? t('Invitar por Discord', 'Invite via Discord')
                  : t('Compartir por Discord', 'Share via Discord'),
            ),
          ),
          IconButton(
            tooltip: t('Cancelar', 'Cancel'),
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: colors.primary.withValues(alpha: .09),
                border: Border.all(color: colors.primary.withValues(alpha: .2)),
              ),
              child: ListTile(
                leading: Icon(
                  room ? Icons.lock_outline : Icons.movie_outlined,
                  color: colors.primary,
                ),
                title: Text(
                  widget.animeTitle ??
                      t('Watch Party privada', 'Private Watch Party'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  room
                      ? t(
                          'Comparte la invitación solo con personas de confianza.',
                          'Only share this invitation with people you trust.',
                        )
                      : t('Enlace de Sameeri', 'Sameeri link'),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              direct
                  ? t(
                      'Pega aquí la dirección del chat privado de Discord o el enlace de un mensaje de ese chat.',
                      'Paste the direct message URL or a link to a message in that chat.',
                    )
                  : t(
                      '1. En Discord, usa «Buscar o iniciar una conversación» para abrir el chat de tu amigo.',
                      '1. In Discord, find your friend and open their direct messages.',
                    ),
            ),
            if (direct) ...[
              const SizedBox(height: 12),
              TextField(
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.url,
                onChanged: (value) => setState(() => input = value),
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  labelText: t(
                    'Enlace del chat privado',
                    'Direct message link',
                  ),
                  hintText: 'https://discord.com/channels/@me/…',
                  errorMaxLines: 2,
                  errorText: input.isNotEmpty && destination == null
                      ? t(
                          'Usa un enlace de un chat privado de discord.com.',
                          'Use a direct message link from discord.com.',
                        )
                      : null,
                ),
              ),
            ],
            const SizedBox(height: 10),
            Text(
              direct
                  ? t(
                      'Cuando se abra el chat, pega el mensaje con $_paste y pulsa Enter para enviarlo.',
                      'Once the chat opens, paste the message with $_paste and press Enter to send.',
                    )
                  : t(
                      '2. Pega con $_paste, revisa el mensaje y pulsa Enter.',
                      '2. Paste with $_paste, review the message and press Enter.',
                    ),
            ),
            const SizedBox(height: 6),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: () => setState(() {
                  direct = !direct;
                  input = '';
                }),
                icon: Icon(direct ? Icons.arrow_back : Icons.link),
                label: Text(
                  direct
                      ? t('Elegir en Discord', 'Choose in Discord')
                      : t('Ya tengo el enlace del chat', 'I have a chat link'),
                ),
              ),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: destination == null ? null : () => finish(destination),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: Text(
                direct
                    ? t('Copiar y abrir chat', 'Copy and open chat')
                    : t('Copiar y abrir Discord', 'Copy and open Discord'),
              ),
            ),
            TextButton.icon(
              onPressed: () => finish(null),
              icon: const Icon(Icons.copy, size: 16),
              label: Text(t('Solo copiar', 'Copy only')),
            ),
          ],
        ),
      ),
    );
  }
}

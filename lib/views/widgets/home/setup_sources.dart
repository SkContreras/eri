import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/public_source_page.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/quick_source.dart';
import 'package:jiruhub/services/user_repository.dart';
import 'package:jiruhub/utils/extension.dart';

/// Only a new installation or an explicit reactivation is allowed here.
/// A changed script must go through the normal replacement review.
class SetupSource {
  SetupSource._(
    this.name,
    this.id,
    this.type,
    this.detail,
    this._state,
    this._apply,
  );

  final String name, id, detail;
  final ExtensionType type;
  final QuickSourceState Function() _state;
  final Future<void> Function(QuickSourceState, DiscoverCancellation) _apply;

  QuickSourceState get state => _state();

  Future<void> apply(
    QuickSourceState expected,
    DiscoverCancellation token,
  ) async {
    token.throwIfCancelled();
    if (state != expected ||
        (expected != QuickSourceState.available &&
            expected != QuickSourceState.disabled)) {
      throw StateError('Source changed');
    }
    await _apply(expected, token);
    if (state != QuickSourceState.active) throw StateError('Inactive source');
  }

  static Future<List<SetupSource>> load({
    RepositoryReader readIndex = PublicSourcePage.readIndex,
    RepositoryReader readScript = PublicSourcePage.readScript,
  }) async {
    if (!isStoreEdition) {
      return [
        for (final row in await QuickSource.load())
          SetupSource._(
            row.name,
            row.package,
            row.type,
            row.host,
            () => row.state,
            row.addOrEnable,
          ),
      ];
    }
    final repo = await UserRepository.load(
      UserRepository.suggested,
      read: readIndex,
    );
    return [for (final row in repo.entries) _store(row, readScript)];
  }

  static SetupSource _store(RepositoryEntry row, RepositoryReader read) {
    QuickSourceState state() {
      if (row.status == RepositoryStatus.available) {
        return QuickSourceState.available;
      }
      if (row.status != RepositoryStatus.current ||
          ExtensionUtils.needsReview(row.package)) {
        return QuickSourceState.manage;
      }
      if (ExtensionUtils.runtimes.containsKey(row.package)) {
        return QuickSourceState.active;
      }
      return ExtensionUtils.isEnabled(row.package)
          ? QuickSourceState.manage
          : QuickSourceState.disabled;
    }

    return SetupSource._(
      row.name,
      row.package,
      row.type,
      '${row.author} · ${row.version}',
      state,
      (expected, token) async {
        if (expected == QuickSourceState.disabled) {
          await ExtensionUtils.setEnabled(row.package, true);
          return;
        }
        final review = await row.prepare(read: read);
        token.throwIfCancelled();
        if (review.previous != null || state() != QuickSourceState.available) {
          throw StateError('Cannot replace installed sources during setup');
        }
        await review.install(cancellation: token);
      },
    );
  }
}

class SetupSourcePicker extends StatelessWidget {
  const SetupSourcePicker({
    super.key,
    required this.es,
    required this.rows,
    required this.selected,
    required this.busy,
    required this.onChange,
  });
  final bool es, busy;
  final List<SetupSource> rows;
  final Map<SetupSource, QuickSourceState> selected;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    String t(String a, String b) => es ? a : b;
    final available = rows
        .where((r) => r.state == QuickSourceState.available)
        .toList();
    final all = available.isNotEmpty && available.every(selected.containsKey);
    const limit = UserRepository.maxSelection;
    final canSelectAll =
        !isStoreEdition || {...available, ...selected.keys}.length <= limit;
    final full = isStoreEdition && selected.length >= limit;
    final primary = Theme.of(context).colorScheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          t(
            'Elige solo fuentes de confianza. Al instalar, autorizas su código JavaScript a conectarse a Internet.',
            'Choose trusted sources only. Installing allows their JavaScript code to access the internet.',
          ),
          style: const TextStyle(fontSize: 13, color: Color(0xffc8cce1)),
        ),
        if (!canSelectAll)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text(
              t(
                'Puedes instalar hasta $limit fuentes a la vez.',
                'You can install up to $limit sources at a time.',
              ),
            ),
          )
        else if (available.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('setup-select-all'),
              onPressed: busy
                  ? null
                  : () {
                      for (final row in available) {
                        if (all) {
                          selected.remove(row);
                        } else {
                          selected[row] = QuickSourceState.available;
                        }
                      }
                      onChange();
                    },
              icon: Icon(all ? Icons.deselect : Icons.select_all, size: 18),
              label: Text(
                all
                    ? t('Quitar selección', 'Deselect all')
                    : t(
                        'Seleccionar todas las nuevas (${available.length})',
                        'Select all new sources (${available.length})',
                      ),
              ),
            ),
          ),
        for (final row in rows)
          Builder(
            builder: (context) {
              final state = row.state;
              final active = state == QuickSourceState.active;
              final selectable =
                  state == QuickSourceState.available ||
                  state == QuickSourceState.disabled;
              final kind = switch (row.type) {
                ExtensionType.bangumi => 'Anime',
                ExtensionType.manga => 'Manga',
                ExtensionType.fikushon => t('Novelas', 'Novels'),
              };
              final chosen = selected.containsKey(row);
              final status = switch (state) {
                QuickSourceState.available => row.detail,
                QuickSourceState.active => t('Activa', 'Active'),
                QuickSourceState.disabled => t(
                  'Desactivada · marca para activar',
                  'Disabled · select to enable',
                ),
                QuickSourceState.manage => t(
                  'Ya instalada · revisar en Extensiones',
                  'Installed · review in Extensions',
                ),
              };
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Material(
                  borderRadius: BorderRadius.circular(13),
                  color: chosen
                      ? primary.withValues(alpha: .13)
                      : const Color(0xff20263c),
                  child: CheckboxListTile(
                    key: ValueKey('setup-source-${row.id}'),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 1,
                    ),
                    title: Text(
                      row.name,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    subtitle: Text(
                      '$kind · $status',
                      style: TextStyle(
                        fontFamilyFallback: const [
                          'Yu Gothic',
                          'Noto Sans CJK JP',
                        ],
                        fontSize: 12,
                        color: active
                            ? const Color(0xff88ebce)
                            : const Color(0xffbfc6db),
                      ),
                    ),
                    value: active || chosen,
                    onChanged: busy || !selectable || (full && !chosen)
                        ? null
                        : (checked) {
                            if (checked == true) {
                              selected[row] = state;
                            } else {
                              selected.remove(row);
                            }
                            onChange();
                          },
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

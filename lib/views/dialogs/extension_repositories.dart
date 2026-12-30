import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/public_source_page.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/repository_link.dart';
import 'package:jiruhub/services/user_repository.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/dialogs/review_extension_import.dart';
import 'package:jiruhub/views/widgets/extension/store_catalog.dart';

Future<void> showExtensionRepositories(
  BuildContext context, {
  RepositoryLink? link,
  bool suggested = false,
}) async {
  if (!isStoreEdition) {
    final es = JiruHubStorage.getSetting(SettingKey.language) == 'es';
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Microsoft Store'),
        content: Text(
          es
              ? 'Windows abrió la edición de escritorio. Elige la versión de Microsoft Store para abrir este enlace o usa el repositorio integrado en Extensiones.'
              : 'Windows opened the desktop edition. Select the Microsoft Store app for this link or use the built-in repository under Extensions.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(es ? 'Cerrar' : 'Close'),
          ),
        ],
      ),
    );
    return;
  }
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ExtensionRepositories(link: link, suggested: suggested),
  );
}

class ExtensionRepositories extends StatefulWidget {
  const ExtensionRepositories({
    super.key,
    this.link,
    this.suggested = false,
    this.readIndex = PublicSourcePage.readIndex,
    this.readScript = PublicSourcePage.readScript,
  }) : assert(!suggested || link == null);
  final bool suggested;
  final RepositoryLink? link;
  final RepositoryReader readIndex, readScript;

  @override
  State<ExtensionRepositories> createState() => _ExtensionRepositoriesState();
}

class _ExtensionRepositoriesState extends State<ExtensionRepositories> {
  final _url = TextEditingController();
  final _query = TextEditingController();
  final _selected = <RepositoryEntry>{};
  UserRepository? _repo;
  List<RepositoryReview>? _review;
  ExtensionType? _category;
  bool _updates = false, _confirmed = false, _writing = false;
  String? _busy, _error, _notice;
  bool get _direct => widget.link?.package != null;
  bool get _es => JiruHubStorage.getSetting(SettingKey.language) == 'es';
  String t(String a, String b) => _es ? a : b;

  @override
  void initState() {
    super.initState();
    final link = widget.link;
    if (link != null || widget.suggested) {
      _url.text = link?.index.toString() ?? UserRepository.suggested;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }
  }

  @override
  void dispose() {
    _url.dispose();
    _query.dispose();
    super.dispose();
  }

  void _reset() {
    _review = null;
    _confirmed = false;
    _selected.clear();
    _query.clear();
    _category = null;
    _updates = false;
    _error = _notice = null;
  }

  Future<void> _load() async {
    if (_busy != null) return;
    setState(() {
      _reset();
      _repo = null;
      _busy = t('Consultando el repositorio…', 'Checking repository…');
    });
    try {
      final repo = await UserRepository.load(_url.text, read: widget.readIndex);
      if (!mounted) return;
      _repo = repo;
      _url.text = repo.index.toString();
      if (_direct) {
        final row = repo.pinned(widget.link!);
        if (!row.selectable) {
          _notice = '${row.name} · ${_status(row)}';
          return;
        }
        _selected.add(row);
        await _prepare();
      }
    } catch (error) {
      if (!mounted) return;
      if (error is SourcePageException ||
          error is IOException ||
          error is TimeoutException) {
        _error = t(
          'No se pudo leer el índice público. Comprueba la dirección y la conexión.',
          'Could not fetch the public index. Check the address and connection.',
        );
      } else {
        _error = _direct
            ? t(
                'El enlace ya no coincide con el repositorio. Actualiza la página de la tienda.',
                'This link no longer matches the repository. Refresh the store page.',
              )
            : t(
                'Utiliza un repositorio público HTTPS con un index.json compatible.',
                'Use a public HTTPS repository with a compatible index.json.',
              );
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _choose(RepositoryEntry row, {required bool install}) async {
    if (_busy != null ||
        !row.selectable ||
        _repo?.index != UserRepository.address(UserRepository.suggested)) {
      return;
    }
    _selected
      ..clear()
      ..add(row);
    await _prepare();
    if (!mounted || !install || ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final item = _review?.singleOrNull;
    // A new local copy may have appeared while downloading. Never replace
    // one without the normal review and explicit update confirmation.
    if (item != null &&
        item.entry == row &&
        item.previous == null &&
        row.status == RepositoryStatus.available) {
      await _install();
    }
  }

  Future<void> _prepare() async {
    final ready = <RepositoryReview>[];
    _error = _notice = null;
    var size = 0;
    for (final row in _selected) {
      setState(
        () => _busy = t('Comprobando ${row.name}…', 'Checking ${row.name}…'),
      );
      try {
        final item = await row.prepare(read: widget.readScript);
        if (!mounted) return;
        size += item.script.length;
        if (size > 8 * 1024 * 1024) {
          setState(() {
            _error = t(
              'Selecciona menos archivos por su tamaño.',
              'Select fewer files due to their size.',
            );
            _busy = null;
          });
          return;
        }
        ready.add(item);
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _error = t(
            'No se pudo comprobar ${row.name}. Actualiza el repositorio y vuelve a intentarlo.',
            'Could not verify ${row.name}. Refresh the repository and try again.',
          );
          _busy = null;
        });
        return;
      }
    }
    setState(() {
      _busy = null;
      _confirmed = false;
      _review = ready;
    });
  }

  Future<void> _install() async {
    final items = _review!;
    if (_writing ||
        items.isEmpty ||
        (items.any((e) => e.previous != null) && !_confirmed)) {
      return;
    }
    setState(() {
      _writing = true;
      _busy = t('Instalando…', 'Installing…');
    });
    final failed = <String>[];
    for (final item in items) {
      if (!mounted) return;
      try {
        await item.install();
      } catch (_) {
        failed.add(item.entry.name);
      }
    }
    if (!mounted) return;
    setState(() {
      if (widget.suggested) {
        _review = null;
        _selected.clear();
        _confirmed = false;
      } else {
        _reset();
      }
      _busy = null;
      _writing = false;
      final n = items.length - failed.length;
      if (n > 0) {
        _notice = widget.suggested
            ? t(
                'Se instaló ${items.single.entry.name}.',
                '${items.single.entry.name} installed.',
              )
            : t('Instaladas · $n', 'Installed · $n');
      }
      if (failed.isNotEmpty) {
        _error =
            t('No se instalaron · ', 'Could not install · ') +
            failed.take(2).join(', ') +
            (failed.length > 2 ? ' (+${failed.length - 2})' : '');
      }
    });
  }

  Future<void> _save(String url, bool remove) async {
    try {
      if (remove) {
        await UserRepository.forget(url);
      } else {
        await _repo!.save();
      }
      if (!mounted) return;
      setState(() {
        _error = null;
        _notice = remove
            ? t(
                'Repositorio olvidado. Conservas tus extensiones.',
                'Repository removed. Your extensions are unchanged.',
              )
            : t('Guardado en Repositorios.', 'Saved in Repositories.');
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = t(
            'No se pudo guardar el cambio.',
            'Could not save the change.',
          ),
        );
      }
    }
  }

  String _type(ExtensionType type) => switch (type) {
    ExtensionType.bangumi => 'Anime',
    ExtensionType.manga => 'Manga',
    ExtensionType.fikushon => t('Novela', 'Novel'),
  };

  String _status(RepositoryEntry row) => switch (row.status) {
    RepositoryStatus.available => row.version,
    RepositoryStatus.current => t('Instalada', 'Installed'),
    RepositoryStatus.conflict => t(
      'Copia local diferente o más reciente',
      'Different or newer local copy',
    ),
    RepositoryStatus.update =>
      '${t('Actualizar', 'Update')} · ${ExtensionUtils.installedExtensions[row.package]?.version} → ${row.version}',
  };

  Widget _start() => ListView(
    children: [
      Text(
        t(
          'Pega el enlace de un repositorio de GitHub o de su index.json.',
          'Paste a GitHub repository link or a link to its index.json.',
        ),
      ),
      const SizedBox(height: 14),
      TextField(
        controller: _url,
        autofocus: true,
        onSubmitted: (_) => _load(),
        decoration: const InputDecoration(
          hintText: 'https://…/index.json',
          prefixIcon: Icon(Icons.link),
        ),
      ),
      const SizedBox(height: 12),
      Align(
        alignment: Alignment.centerRight,
        child: FilledButton(
          onPressed: _load,
          child: Text(t('Abrir repositorio', 'Open repository')),
        ),
      ),
      const Divider(height: 32),
      Text(
        t('Guardados', 'Saved'),
        style: Theme.of(context).textTheme.titleMedium,
      ),
      if (UserRepository.saved.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            t(
              'Guarda un repositorio para volver a consultar sus actualizaciones.',
              'Save a repository to check for updates later.',
            ),
          ),
        ),
      for (final url in UserRepository.saved)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.inventory_2_outlined),
          title: Text(url, textDirection: TextDirection.ltr),
          onTap: () {
            _url.text = url;
            _load();
          },
          trailing: IconButton(
            tooltip: t('Olvidar repositorio', 'Remove repository'),
            icon: const Icon(Icons.delete_outline),
            onPressed: () => _save(url, true),
          ),
        ),
    ],
  );

  Widget _catalog(UserRepository repo) {
    final saved = UserRepository.saved.contains(repo.index.toString());
    final term = _query.text.trim().toLowerCase();
    final rows = repo.entries
        .where(
          (row) =>
              (_category == null || row.type == _category) &&
              (!_updates || row.status == RepositoryStatus.update) &&
              '${row.name} ${row.package} ${row.author}'.toLowerCase().contains(
                term,
              ),
        )
        .toList();
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _query,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: t('Buscar extensiones', 'Search extensions'),
                  prefixIcon: const Icon(Icons.search),
                ),
              ),
            ),
            const SizedBox(width: 12),
            IconButton(
              tooltip: t('Consultar actualizaciones', 'Check for updates'),
              onPressed: _load,
              icon: const Icon(Icons.refresh),
            ),
            TextButton.icon(
              onPressed: () => _save(repo.index.toString(), saved),
              icon: Icon(saved ? Icons.bookmark : Icons.bookmark_border),
              label: Text(
                saved ? t('Olvidar', 'Remove') : t('Guardar', 'Save'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: Wrap(
            spacing: 7,
            children: [
              for (final type in <ExtensionType?>[
                null,
                ...repo.entries.map((e) => e.type).toSet(),
              ])
                ChoiceChip(
                  label: Text(type == null ? t('Todas', 'All') : _type(type)),
                  selected: _category == type,
                  onSelected: (_) => setState(() => _category = type),
                ),
              FilterChip(
                label: Text(t('Actualizaciones', 'Updates')),
                selected: _updates,
                onSelected: (v) => setState(() => _updates = v),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: rows.isEmpty
              ? Center(child: Text(t('Sin resultados', 'No matches')))
              : ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, i) {
                    final row = rows[i];
                    final checked = _selected.contains(row);
                    return CheckboxListTile(
                      key: ValueKey(row.package),
                      value: checked,
                      contentPadding: EdgeInsets.zero,
                      secondary: Icon(
                        row.type == ExtensionType.bangumi
                            ? Icons.live_tv_outlined
                            : Icons.menu_book_outlined,
                      ),
                      title: Text(row.name),
                      subtitle: Text(
                        '${row.author} · ${_type(row.type)} · ${_status(row)}',
                      ),
                      onChanged:
                          !row.selectable ||
                              (!checked &&
                                  _selected.length >=
                                      UserRepository.maxSelection)
                          ? null
                          : (v) => setState(() {
                              if (v == true) {
                                _selected.add(row);
                              } else {
                                _selected.remove(row);
                              }
                            }),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _preview(List<RepositoryReview> items) => ListView(
    children: [
      Text(
        t(
          'Estas extensiones ejecutan JavaScript y pueden enviar datos por Internet o bloquear Eri. Revisa el código y confirma que confías en el origen. La huella solo comprueba que el archivo coincide con el índice.',
          'Extensions run JavaScript and can send data online or freeze Eri. Review the code and check the source. A matching digest only checks the file against the index.',
        ),
      ),
      for (final item in items) ...[
        const Divider(height: 26),
        Text(
          '${item.entry.name} · ${_status(item.entry)}',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        Text('${item.entry.author} · ${item.entry.package}'),
        SelectableText(
          item.entry.source.toString(),
          textDirection: TextDirection.ltr,
        ),
        const SizedBox(height: 6),
        SelectableText(
          'SHA-256  ${item.entry.digest}',
          textDirection: TextDirection.ltr,
          style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
        ),
        ExtensionCodePreview(
          key: ValueKey(item.entry.digest),
          script: item.script,
          es: _es,
        ),
      ],
      if (items.any((e) => e.previous != null))
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _confirmed,
          title: Text(
            t(
              'Revisé el código y acepto reemplazar las copias instaladas.',
              'I reviewed the code and agree to replace installed copies.',
            ),
          ),
          onChanged: (v) => setState(() => _confirmed = v == true),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final review = _review;
    final repo = _repo;
    final catalog = !_direct && repo != null && review == null && _busy == null;
    return PopScope(
      canPop: !_writing,
      child: Dialog(
        child: SizedBox(
          width: 650,
          height: 590,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 16, 22, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (!_direct &&
                        repo != null &&
                        _busy == null &&
                        (!widget.suggested || review != null))
                      BackButton(
                        onPressed: () => setState(() {
                          if (review == null) {
                            _reset();
                            _repo = null;
                          } else {
                            _review = null;
                          }
                        }),
                      ),
                    Expanded(
                      child: Text(
                        review != null
                            ? t('Revisar instalación', 'Review installation')
                            : widget.suggested
                            ? t('Catálogo de Sameeri', 'Sameeri catalog')
                            : _direct
                            ? t('Añadir a Eri', 'Add to Eri')
                            : t('Repositorios', 'Repositories'),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    CloseButton(
                      onPressed: _writing
                          ? () {}
                          : () => Navigator.pop(context),
                    ),
                  ],
                ),
                if (widget.suggested)
                  SelectableText(
                    UserRepository.suggested,
                    textDirection: TextDirection.ltr,
                    style: Theme.of(context).textTheme.bodySmall,
                  )
                else if (repo != null || widget.link != null)
                  SelectableText(
                    (repo?.index ?? widget.link!.index).toString(),
                    maxLines: 3,
                    textDirection: TextDirection.ltr,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                const SizedBox(height: 12),
                if (_notice != null)
                  Text(
                    _notice!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                if (_error != null)
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                Expanded(
                  child: _busy != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const CircularProgressIndicator(),
                              const SizedBox(height: 14),
                              Text(_busy!),
                            ],
                          ),
                        )
                      : review != null
                      ? _preview(review)
                      : _direct || widget.suggested && repo == null
                      ? Center(
                          child: Icon(
                            _error != null
                                ? Icons.error_outline
                                : Icons.check_circle_outline,
                            size: 54,
                          ),
                        )
                      : repo == null
                      ? _start()
                      : widget.suggested
                      ? StoreCatalogList(
                          es: _es,
                          repo: repo,
                          search: _query,
                          refresh: _load,
                          choose: _choose,
                        )
                      : _catalog(repo),
                ),
                if (_busy == null)
                  OverflowBar(
                    alignment: MainAxisAlignment.end,
                    spacing: 12,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: Text(t('Cerrar', 'Close')),
                      ),
                      if (catalog && !widget.suggested)
                        FilledButton(
                          onPressed: _selected.isEmpty ? null : _prepare,
                          child: Text(
                            '${t("Revisar", "Review")} (${_selected.length})',
                          ),
                        ),
                      if ((_direct || widget.suggested && repo == null) &&
                          _error != null)
                        FilledButton(
                          onPressed: _load,
                          child: Text(t('Reintentar', 'Retry')),
                        ),
                      if (review != null)
                        FilledButton(
                          key: const Key('install-repository-selection'),
                          onPressed:
                              review.any((e) => e.previous != null) &&
                                  !_confirmed
                              ? null
                              : _install,
                          child: Text(
                            '${t("Instalar", "Install")} (${review.length})',
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'tv_navigation.dart';

/// Browsing results must not open the keyboard. Only OK on this button starts
/// text entry. Both the IME action and the dialog button submit the same query.
class TvSearch extends StatelessWidget {
  const TvSearch({
    super.key,
    required this.controller,
    required this.onSearch,
    this.autofocus = false,
  });
  final bool autofocus;
  final TextEditingController controller;
  final ValueChanged<String> onSearch;
  void submit(String query) {
    final value = query.trim();
    controller.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    onSearch(value);
  }

  Future<void> edit(BuildContext context) async {
    final answer = await showDialog<String>(
      context: context,
      builder: (_) => _Query(initial: controller.text),
    );
    if (context.mounted && answer != null) submit(answer);
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: controller,
        builder: (context, value, _) {
          final empty = value.text.trim().isEmpty;
          return Row(
            children: [
              Expanded(
                child: TvButton(
                  key: const ValueKey('tv-search-edit'),
                  row: 0,
                  autofocus: autofocus,
                  onTap: () => edit(context),
                  child: Row(
                    children: [
                      const Icon(Icons.search_rounded),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          empty ? 'Buscar por título' : value.text,
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (!empty) ...[
                const SizedBox(width: 6),
                TvButton(
                  row: 0,
                  column: 1,
                  label: 'Borrar búsqueda',
                  onTap: () {
                    TvPad.of(context)?.go(0);
                    submit('');
                  },
                  child: const Tooltip(
                    message: 'Borrar búsqueda',
                    excludeFromSemantics: true,
                    child: Icon(Icons.close_rounded),
                  ),
                ),
              ],
            ],
          );
        },
      );
}

class _Query extends StatefulWidget {
  const _Query({required this.initial});
  final String initial;
  @override
  State<_Query> createState() => _QueryState();
}

class _QueryState extends State<_Query> {
  late final input = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TvPad(
    child: AlertDialog(
      scrollable: true,
      title: const Text('Buscar en Eri'),
      content: SizedBox(
        width: 480,
        child: TvCell(
          0, 0,
          textEntry: true,
          child: TextField(
            key: const ValueKey('tv-query'),
            controller: input,
            autofocus: true,
            autocorrect: false,
            textInputAction: TextInputAction.search,
            onSubmitted: (s) => Navigator.pop(context, s),
            decoration: const InputDecoration(
              hintText: 'Escribe un título',
              prefixIcon: Icon(Icons.search_rounded),
            ),
          ),
        ),
      ),
      actions: [
        TvButton(
          row: 1,
          column: -1,
          onTap: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        TvButton(
          row: 1,
          onTap: () => Navigator.pop(context, input.text),
          child: const Text('Buscar'),
        ),
      ],
    ),
  );
}

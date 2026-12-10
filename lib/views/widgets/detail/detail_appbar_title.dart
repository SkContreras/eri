import 'package:flutter/material.dart';

class DetailAppbarTitle extends StatefulWidget {
  const DetailAppbarTitle(this.text, {super.key, required this.controller});
  final String text;
  final ScrollController controller;

  @override
  State<DetailAppbarTitle> createState() => _DetailAppbarTitleState();
}

class _DetailAppbarTitleState extends State<DetailAppbarTitle> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _visible = widget.controller.hasClients && widget.controller.offset > 300;
    widget.controller.addListener(_onScroll);
  }

  void _onScroll() {
    final visible =
        widget.controller.hasClients && widget.controller.offset > 300;
    if (visible != _visible) setState(() => _visible = visible);
  }

  @override
  void didUpdateWidget(covariant DetailAppbarTitle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onScroll);
      widget.controller.addListener(_onScroll);
      _visible = widget.controller.hasClients && widget.controller.offset > 300;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onScroll);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Text(
      widget.text,
      style: TextStyle(
        color: Theme.of(context).textTheme.bodyMedium?.color!
            .withOpacity(_visible ? 1 : 0),
      ),
    );
  }
}

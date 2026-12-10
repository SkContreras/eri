import 'package:fluent_ui/fluent_ui.dart';

class DetailBackgroundColor extends StatefulWidget {
  const DetailBackgroundColor({super.key, required this.controller});
  final ScrollController controller;

  @override
  State<DetailBackgroundColor> createState() => _DetailBackgroundColorState();
}

class _DetailBackgroundColorState extends State<DetailBackgroundColor> {
  double scrollOffset = 0;

  double get _offset => widget.controller.hasClients
      ? widget.controller.offset.clamp(0.0, 255.0)
      : 0;

  @override
  void initState() {
    super.initState();
    scrollOffset = _offset;
    widget.controller.addListener(_onScroll);
  }

  void _onScroll() {
    final offset = _offset;
    if (scrollOffset != offset) setState(() => scrollOffset = offset);
  }

  @override
  void didUpdateWidget(covariant DetailBackgroundColor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onScroll);
      widget.controller.addListener(_onScroll);
      scrollOffset = _offset;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onScroll);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            FluentTheme.of(context).micaBackgroundColor
                .withOpacity(scrollOffset / 255),
            FluentTheme.of(context).micaBackgroundColor,
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/detail_controller.dart';
import 'package:jiruhub/views/widgets/detail/detail_continue_play.dart';
import 'package:jiruhub/views/widgets/detail/detail_extension_tile.dart';
import 'package:jiruhub/views/widgets/detail/detail_favorite_button.dart';
import 'package:jiruhub/views/widgets/cache_network_image.dart';
import 'package:jiruhub/views/widgets/cover.dart';

class DetailAppbarflexibleSpace extends StatefulWidget {
  const DetailAppbarflexibleSpace({super.key, this.tag});

  final String? tag;

  @override
  State<DetailAppbarflexibleSpace> createState() =>
      _DetailAppbarflexibleSpaceState();
}

class _DetailAppbarflexibleSpaceState extends State<DetailAppbarflexibleSpace> {
  late DetailPageController c = Get.find(tag: widget.tag);

  final _opacity = ValueNotifier<double>(299 / 300);

  @override
  void initState() {
    super.initState();
    c.scrollController.addListener(_onScroll);
    _onScroll();
  }

  void _onScroll() {
    if (c.scrollController.hasClients) {
      _opacity.value = (1 - c.scrollController.offset / 300).clamp(0.0, 1.0);
    }
  }

  @override
  void didUpdateWidget(covariant DetailAppbarflexibleSpace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tag != widget.tag) {
      c.scrollController.removeListener(_onScroll);
      c = Get.find(tag: widget.tag);
      c.scrollController.addListener(_onScroll);
      _onScroll();
    }
  }

  @override
  void dispose() {
    c.scrollController.removeListener(_onScroll);
    _opacity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    bool needShowCover() {
      if (c.isLoading.value) {
        return true;
      }
      if (c.data.value?.cover != null) {
        return true;
      }
      return false;
    }

    return ValueListenableBuilder<double>(
      valueListenable: _opacity,
      builder: (context, opacity, child) =>
          Opacity(opacity: opacity, child: child),
      child: Obx(
        () => Stack(
          children: [
            SizedBox(
              height: 400,
              width: double.infinity,
              child: c.isLoading.value
                  ? const SizedBox.shrink()
                  : Cover(
                      alt: c.data.value?.title ?? '',
                      url: c.backgorund,
                      noText: true,
                      headers: c.detail?.headers,
                    ),
            ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      // 主题背景色
                      Theme.of(context).colorScheme.background.withOpacity(0.3),
                      Theme.of(context).colorScheme.background.withOpacity(0.9),
                      Theme.of(context).colorScheme.background,
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              left: 20,
              bottom: 105,
              right: 20,
              child: Row(
                children: [
                  if (needShowCover())
                    Hero(
                      tag: c.heroTag ?? '',
                      child: Card(
                        clipBehavior: Clip.antiAlias,
                        child: SizedBox(
                          height: 150,
                          width: 100,
                          child: c.isLoading.value
                              ? const Center(child: CircularProgressIndicator())
                              : CacheNetWorkImagePic(
                                  c.data.value?.cover ?? '',
                                  fit: BoxFit.cover,
                                  headers: c.detail?.headers,
                                  canFullScreen: true,
                                ),
                        ),
                      ),
                    ),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.only(left: 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            c.isLoading.value ? "" : c.data.value!.title,
                            softWrap: true,
                            style: Get.theme.textTheme.titleLarge,
                          ),
                          const SizedBox(height: 10),
                          DetailExtensionTile(tag: widget.tag),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              top: null,
              left: 20,
              right: 20,
              bottom: 40,
              child: Row(
                children: [
                  Expanded(child: DetailContinuePlay(tag: widget.tag)),
                  const SizedBox(width: 20),
                  Expanded(child: DetailFavoriteButton(tag: widget.tag)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

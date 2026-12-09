import 'package:flutter/material.dart';
import 'package:jiruhub/utils/color.dart';
import 'package:jiruhub/utils/public_cover_request.dart';
import 'package:jiruhub/views/widgets/cache_network_image.dart';
import 'package:jiruhub/views/widgets/discover_thumbnail.dart';

class Cover extends StatelessWidget {
  const Cover({
    super.key,
    required this.alt,
    this.url,
    this.noText = false,
    this.thumbnail = false,
    required this.headers,
  });
  final String? url;
  final String alt;
  final bool noText, thumbnail;
  final Map<String, String>? headers;

  @override
  Widget build(BuildContext context) {
    final address = PublicCoverRequest.url(url);
    if (address != null) {
      final safeHeaders = PublicCoverRequest.headers(address, headers);
      if (thumbnail) return DiscoverThumbnail(url: address, headers: safeHeaders);
      return CacheNetWorkImagePic(
        address,
        width: double.infinity,
        height: double.infinity,
        headers: safeHeaders,
      );
    }

    return Container(
      padding: const EdgeInsets.all(8),
      color: ColorUtils.getColorByText(alt),
      child: noText
          ? const SizedBox.expand()
          : Center(
              child: Text(
                alt,
                style: const TextStyle(
                  color: Colors.white,
                ),
                overflow: TextOverflow.ellipsis,
                maxLines: 6,
              ),
            ),
    );
  }
}

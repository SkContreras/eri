import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Conservative Flutter geometry check. Ancestor paint clips are intersected
/// with the window bounds; native stacking/OS occlusion is not observable here.
class PreviewVisibility {
  static double fraction(Rect bounds, Iterable<Rect> clips) {
    if (bounds.isEmpty || !bounds.isFinite) return 0;
    var visible = bounds;
    for (final clip in clips) {
      if (!clip.isFinite || !visible.overlaps(clip)) return 0;
      visible = visible.intersect(clip);
    }
    return (visible.width * visible.height / (bounds.width * bounds.height))
        .clamp(0.0, 1.0).toDouble();
  }

  static bool sufficient(Rect bounds, Iterable<Rect> clips, {bool youtube = false}) =>
      (!youtube || (bounds.width >= 200 && bounds.height >= 200)) &&
      fraction(bounds, clips) > .5;

  static bool check(BuildContext? context, {bool youtube = false}) {
    if (context == null || !context.mounted) return false;
    final object = context.findRenderObject();
    if (object is! RenderBox || !object.attached || !object.hasSize) return false;
    try {
      final view = View.of(context);
      final logical = view.physicalSize / view.devicePixelRatio;
      final bounds = MatrixUtils.transformRect(object.getTransformTo(null), Offset.zero & object.size);
      final clips = <Rect>[Offset.zero & logical];
      RenderObject child = object;
      while (child.parent is RenderObject) {
        final parent = child.parent! as RenderObject;
        if (parent is RenderOffstage && parent.offstage) return false;
        // The render tree's actual clip, including scroll viewports.
        // ignore: invalid_use_of_protected_member
        final clip = parent.describeApproximatePaintClip(child);
        if (clip != null) clips.add(MatrixUtils.transformRect(parent.getTransformTo(null), clip));
        child = parent;
      }
      return sufficient(bounds, clips, youtube: youtube);
    } catch (_) {
      return false;
    }
  }
}

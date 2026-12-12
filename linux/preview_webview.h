#pragma once

#include <webkit2/webkit2.h>

namespace sameeri {

// The channel list and navigation delegate are supplied by the Dart host
// before any HTML is loaded. Never infer this permission from a page's URL.
inline GtkWidget* CreateWebView(WebKitUserContentManager* manager,
                                const char* only_channel,
                                bool navigation_guard) {
  if (!navigation_guard || g_strcmp0(only_channel, "SameeriPreview") != 0) {
    return webkit_web_view_new_with_user_content_manager(manager);
  }

  // WebKit's website-policies property is construct-only. This permits
  // audible playback; the player still controls autoplay, mute and volume.
  WebKitWebsitePolicies* policies = webkit_website_policies_new_with_policies(
      "autoplay", WEBKIT_AUTOPLAY_ALLOW, nullptr);
  GtkWidget* view = GTK_WIDGET(g_object_new(
      WEBKIT_TYPE_WEB_VIEW, "user-content-manager", manager,
      "website-policies", policies, nullptr));
  g_object_unref(policies);
  return view;
}

}  // namespace sameeri

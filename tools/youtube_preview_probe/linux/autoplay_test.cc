// Test a local audio track in a nested player. No YouTube or account needed.
#include "preview_webview.h"

#include <cstdio>

namespace {
WebKitAutoplayPolicy Policy(GtkWidget* widget) {
  return webkit_website_policies_get_autoplay_policy(
      webkit_web_view_get_website_policies(WEBKIT_WEB_VIEW(widget)));
}

void CheckUnchanged(GtkWidget* widget, WebKitAutoplayPolicy expected) {
  g_object_ref_sink(widget);
  g_assert_cmpint(Policy(widget), ==, expected);
  gtk_widget_destroy(widget);
  g_object_unref(widget);
}

gboolean CheckPlayback(gpointer data) {
  auto* view = WEBKIT_WEB_VIEW(data);
  const char* title = webkit_web_view_get_title(view);
  if (!title || g_str_equal(title, "waiting")) return G_SOURCE_CONTINUE;
  g_print("Iframe status: %s\n", title);
  gtk_main_quit();
  return G_SOURCE_REMOVE;
}
}  // namespace

int main(int argc, char** argv) {
  gtk_init(&argc, &argv);
  if (argc != 3) return 2;
  auto* manager = webkit_user_content_manager_new();
  auto* normal = webkit_web_view_new_with_user_content_manager(manager);
  const auto standard = Policy(normal);
  CheckUnchanged(normal, standard);
  CheckUnchanged(sameeri::CreateWebView(manager, nullptr, true), standard);
  CheckUnchanged(sameeri::CreateWebView(manager, "Other", true), standard);
  CheckUnchanged(sameeri::CreateWebView(manager, "SameeriPreview", false), standard);

  GtkWidget* widget = sameeri::CreateWebView(manager, "SameeriPreview", true);
  g_object_unref(manager);
  g_assert_cmpint(Policy(widget), ==, WEBKIT_AUTOPLAY_ALLOW);
  auto* view = WEBKIT_WEB_VIEW(widget);
  auto* window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  gtk_window_set_default_size(GTK_WINDOW(window), 640, 360);
  gtk_container_add(GTK_CONTAINER(window), widget);
  gtk_widget_show_all(window);

  gchar* html = nullptr;
  if (!g_file_get_contents(argv[1], &html, nullptr, nullptr)) return 2;
  webkit_web_view_load_html(view, html, "https://com.skcontreras.sameeri/");
  g_free(html);
  g_timeout_add(100, CheckPlayback, view);
  g_timeout_add_seconds(20, [](gpointer) -> gboolean {
    g_printerr("Timed out waiting for autoplay\n");
    gtk_main_quit();
    return G_SOURCE_REMOVE;
  }, nullptr);
  gtk_main();
  bool success = g_strcmp0(webkit_web_view_get_title(view), argv[2]) == 0;
  gtk_widget_destroy(window);
  return success ? 0 : 1;
}

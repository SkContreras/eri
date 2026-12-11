#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

#include <cstring>

#include "flutter_terminal_shutdown.h"

namespace {

unsigned int engine_thread_count() {
  unsigned int count = 0;
  g_autoptr(GDir) tasks = g_dir_open("/proc/self/task", 0, nullptr);
  g_assert_nonnull(tasks);
  const gchar* task;
  while ((task = g_dir_read_name(tasks)) != nullptr) {
    g_autofree gchar* path = g_build_filename("/proc/self/task", task, "comm", nullptr);
    g_autofree gchar* name = nullptr;
    if (g_file_get_contents(path, &name, nullptr, nullptr) &&
        (g_str_has_prefix(name, "io.flutter.rast") ||
         g_str_has_prefix(name, "io.flutter.ui") ||
         g_str_has_prefix(name, "io.flutter.io"))) {
      ++count;
    }
  }
  return count;
}

void activate(GApplication* application, gpointer) {
  eri_flutter_shutdown_observe_views();
  GtkWidget* window = gtk_application_window_new(GTK_APPLICATION(application));
  gtk_window_set_default_size(GTK_WINDOW(window), 640, 360);
  g_autoptr(FlDartProject) project = fl_dart_project_new();
  FlView* view = fl_view_new(project);
  // Do not explicitly track this fixture view: exercising the public realize
  // observer proves coverage for views made by a secondary-window plugin.
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  gtk_widget_show_all(window);
}

gboolean forbidden_idle(gpointer) {
  g_error("Fixture dispatched a GTK idle after g_application_run returned");
  return G_SOURCE_REMOVE;
}

}  // namespace

int main(int argc, char** argv) {
  GtkApplication* application = gtk_application_new(
      "com.skcontreras.eri_shutdown_fixture", G_APPLICATION_NON_UNIQUE);
  g_signal_connect(application, "activate", G_CALLBACK(activate), nullptr);
  const int status = g_application_run(G_APPLICATION(application), argc, argv);
  g_assert_cmpint(status, ==, 0);
  // This is the problematic normal Flutter quit path: its view survives after
  // windows have been detached from GtkApplication and the main loop returned.
  g_assert_null(gtk_application_get_windows(application));
  const unsigned int before = engine_thread_count();
  g_assert_cmpuint(before, >, 0);
  g_message("ERI fixture: live engine threads before barrier=%u", before);

  eri_flutter_shutdown_prepare();
  g_object_unref(application);
  g_idle_add(forbidden_idle, nullptr);
  eri_flutter_shutdown_finish();

  // Reading /proc does not dispatch events or touch a disposed GTK object.
  const unsigned int after = engine_thread_count();
  g_message("ERI fixture: live engine threads after barrier=%u", after);
  g_assert_cmpuint(after, ==, 0);
  return status;
}

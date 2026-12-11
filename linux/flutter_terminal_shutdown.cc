#include "flutter_terminal_shutdown.h"

#include "terminal_shutdown_registry.h"

namespace {

TerminalShutdownRegistry& registry() {
  // The final strong references are process-lifetime references. In particular
  // a static destructor must not unref views after their engines were disposed.
  static auto* instance = new TerminalShutdownRegistry();
  return *instance;
}

guint realize_signal_id = 0;
gulong realize_hook_id = 0;

gboolean observe_realize(GSignalInvocationHint*,
                         guint n_param_values,
                         const GValue* param_values,
                         gpointer) {
  if (n_param_values > 0) {
    GObject* object = G_OBJECT(g_value_get_object(&param_values[0]));
    if (FL_IS_VIEW(object)) {
      eri_flutter_shutdown_track_view(FL_VIEW(object));
    }
  }
  return TRUE;
}

}  // namespace

void eri_flutter_shutdown_observe_views() {
  if (realize_hook_id != 0) {
    return;
  }
  // Initialize the registry on the GTK thread, even if no view is created.
  (void)registry();
  gpointer widget_class = g_type_class_ref(GTK_TYPE_WIDGET);
  // The RUN_FIRST class closure may already have started the renderer. The
  // hook still records the view before gtk_widget_realize returns to GTK.
  realize_signal_id = g_signal_lookup("realize", GTK_TYPE_WIDGET);
  realize_hook_id = g_signal_add_emission_hook(
      realize_signal_id, 0, observe_realize, nullptr, nullptr);
  g_type_class_unref(widget_class);
  if (realize_hook_id == 0) {
    g_error("ERI: failed to observe Flutter views for terminal shutdown");
  }
}

void eri_flutter_shutdown_track_view(FlView* view) {
  if (!FL_IS_VIEW(view) ||
      !registry().Track(G_OBJECT(fl_view_get_engine(view)), G_OBJECT(view))) {
    g_error("ERI: Flutter view registered outside the running GTK phase");
  }
}

void eri_flutter_shutdown_prepare() {
  if (realize_hook_id != 0) {
    g_signal_remove_emission_hook(realize_signal_id, realize_hook_id);
    realize_hook_id = 0;
  }
  if (!registry().Prepare()) {
    g_error("ERI: terminal shutdown snapshot must run on the GTK thread");
  }
}

void eri_flutter_shutdown_finish() {
  g_message("ERI Linux shutdown: stopping %zu Flutter engine(s)",
            registry().engine_count());
  if (!registry().Finish()) {
    g_error("ERI: terminal shutdown requires a prepared GTK-thread snapshot");
  }
  g_message("ERI Linux shutdown: Flutter engines stopped before main returns");
}

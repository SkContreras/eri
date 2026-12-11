#include "my_application.h"
#include "flutter_terminal_shutdown.h"

int main(int argc, char** argv) {
  g_set_prgname("sameeri");
  g_set_application_name("サメeri");
  MyApplication* app = my_application_new();
  const int exit_status = g_application_run(G_APPLICATION(app), argc, argv);

  // Flutter's exit handler detaches windows before quitting. They can therefore
  // retain a running engine even after GtkApplication::shutdown has completed.
  // Snapshot those engines while the application still exists, then let normal
  // application cleanup finish before entering the terminal disposal phase.
  eri_flutter_shutdown_prepare();
  g_object_unref(app);
  eri_flutter_shutdown_finish();
  // Do not add GTK iteration, widget destruction or object unrefs here.
  return exit_status;
}

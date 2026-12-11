#ifndef ERI_FLUTTER_TERMINAL_SHUTDOWN_H_
#define ERI_FLUTTER_TERMINAL_SHUTDOWN_H_

#include <flutter_linux/flutter_linux.h>

// Call after GtkApplication::startup, before creating any FlViews. Watches
// public GtkWidget::realize emissions to include plugin-created windows.
void eri_flutter_shutdown_observe_views();

// Also record views at creation, including one that has not been realized yet.
void eri_flutter_shutdown_track_view(FlView* view);

// Call only after g_application_run has returned, before unrefing the app.
void eri_flutter_shutdown_prepare();

// Last operation before returning from main, after releasing the application.
// Does not destroy GTK widgets or iterate a GMainContext. See the registry's
// terminal lifetime contract and tools/linux_shutdown/README.md.
void eri_flutter_shutdown_finish();

#endif  // ERI_FLUTTER_TERMINAL_SHUTDOWN_H_

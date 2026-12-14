// Built inside the desktop_multi_window DLL. Version 0.2.1 keeps window 0
// in a process-wide map. Its WindowChannel destructor uses the registrar's
// messenger, which is only valid while the main Flutter engine is alive.
#include <multi_window_manager.h>

extern "C" __declspec(dllexport) void SameeriDetachMainWindow() {
  MultiWindowManager::Instance()->OnWindowDestroy(0);
}

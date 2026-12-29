#include <algorithm>
#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <appmodel.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  // Detect packaged installations independently of the install path.
  UINT32 package_length = 0;
  const bool packaged = ::GetCurrentPackageFullName(&package_length, nullptr) ==
                        ERROR_INSUFFICIENT_BUFFER;
  ::SetEnvironmentVariableW(L"SAMEERI_MSIX", packaged ? L"1" : nullptr);

  flutter::DartProject project(L"data");
  auto command_line_arguments = GetCommandLineArguments();
  // The Flutter compositor and mpv's decoder/shaders are independent.
  // Allow a one-launch comparison without changing playback preferences.
  const bool hardware = SameeriHasHardwareVideoAdapter() != 0;
  const bool impeller = hardware &&
      std::find(command_line_arguments.begin(), command_line_arguments.end(),
                "--skia") == command_line_arguments.end();
  project.set_impeller_switch(impeller ? flutter::ImpellerSwitch::Enabled
                                       : flutter::ImpellerSwitch::Disabled);
  ::SetEnvironmentVariableW(L"SAMEERI_WINDOWS_RENDERER",
                            impeller ? L"impeller" : L"skia");
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"\u30b5\u30e1eri", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  // System.exitApplication posts WM_QUIT directly when a second instance
  // hands an invitation to the first. Run OnDestroy while COM, the derived
  // window and its plugin registrars are still available on this path too.
  window.Destroy();
  ::CoUninitialize();
  return EXIT_SUCCESS;
}

# Project-level configuration.
cmake_minimum_required(VERSION 3.14)
project(sameeri LANGUAGES CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "sameeri")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(VERSION 3.14...3.25)

# Define build configuration option.
get_property(IS_MULTICONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(IS_MULTICONFIG)
  set(CMAKE_CONFIGURATION_TYPES "Debug;Profile;Release"
    CACHE STRING "" FORCE)
else()
  if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Debug" CACHE
      STRING "Flutter build mode" FORCE)
    set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
      "Debug" "Profile" "Release")
  endif()
endif()
# Define settings for the Profile build mode.
set(CMAKE_EXE_LINKER_FLAGS_PROFILE "${CMAKE_EXE_LINKER_FLAGS_RELEASE}")
set(CMAKE_SHARED_LINKER_FLAGS_PROFILE "${CMAKE_SHARED_LINKER_FLAGS_RELEASE}")
set(CMAKE_C_FLAGS_PROFILE "${CMAKE_C_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_PROFILE "${CMAKE_CXX_FLAGS_RELEASE}")

# Use Unicode for all projects.
add_definitions(-DUNICODE -D_UNICODE)

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  target_compile_options(${TARGET} PRIVATE /W4 /WX /wd4100)
  target_compile_options(${TARGET} PRIVATE /EHsc)
  target_compile_definitions(${TARGET} PRIVATE "_HAS_EXCEPTIONS=0")
  target_compile_definitions(${TARGET} PRIVATE "$<$<CONFIG:Debug>:_DEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)

include(media_kit_video.cmake)

# AnimeThemes uses a native browser window, not an InAppWebView texture.
# Avoid creating the plugin's second Windows compositor / dispatcher queue.
# Adapt the pinned dependency in the build directory, never in the pub cache.
set(themes_plugin flutter_inappwebview_windows_plugin)
get_target_property(themes_dir ${themes_plugin} SOURCE_DIR)
get_target_property(themes_src ${themes_plugin} SOURCES)
set(themes_entry "flutter_inappwebview_windows_plugin.cpp")
file(READ "${themes_dir}/${themes_entry}" themes_code)
set(themes_manager "inAppWebViewManager = std::make_unique<InAppWebViewManager>(this);")
string(FIND "${themes_code}" "${themes_manager}" themes_pos)
if(themes_pos EQUAL -1 OR NOT "${themes_entry}" IN_LIST themes_src)
  message(FATAL_ERROR "Review the InAppBrowser window-only adapter for this plugin version")
endif()
string(REPLACE "${themes_manager}" "" themes_code "${themes_code}")
set(themes_window "${CMAKE_CURRENT_BINARY_DIR}/themes_window_plugin.cpp")
file(WRITE "${themes_window}" "${themes_code}")
list(REMOVE_ITEM themes_src "${themes_entry}")
list(APPEND themes_src "${themes_window}")
set_property(TARGET ${themes_plugin} PROPERTY SOURCES "${themes_src}")
target_include_directories(${themes_plugin} PRIVATE "${themes_dir}")

include(../desktop/preview_health.cmake)
get_target_property(wv_dir webview_core_plugin SOURCE_DIR)
get_target_property(wv_src webview_core_plugin SOURCES)
if(NOT "webview_core_plugin.cpp" IN_LIST wv_src)
  message(FATAL_ERROR "Unexpected webview_core Windows sources")
endif()
sameeri_preview_health("${wv_dir}/webview_core_plugin.cpp" preview_source)
list(REMOVE_ITEM wv_src "webview_core_plugin.cpp")
list(APPEND wv_src "${preview_source}")
set_property(TARGET webview_core_plugin PROPERTY SOURCES "${wv_src}")
target_include_directories(webview_core_plugin PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")

# Release desktop_multi_window 0.2.1's main channel before engine teardown.
get_target_property(MULTI_WINDOW_DIR desktop_multi_window_plugin SOURCE_DIR)
target_sources(desktop_multi_window_plugin PRIVATE
  "${CMAKE_CURRENT_SOURCE_DIR}/runner/detach_main_window.cpp")
target_include_directories(desktop_multi_window_plugin PRIVATE "${MULTI_WINDOW_DIR}")

# Share the single, pinned and hash-verified WebView2 SDK of webview_core.
get_target_property(EPISODE_WEB_INCLUDES webview_core_plugin INCLUDE_DIRECTORIES)
get_target_property(EPISODE_WEB_LINKS webview_core_plugin LINK_LIBRARIES)
list(FILTER EPISODE_WEB_INCLUDES INCLUDE REGEX "build/native/include$")
list(FILTER EPISODE_WEB_LINKS INCLUDE REGEX "WebView2LoaderStatic[.]lib$")
if(NOT EPISODE_WEB_INCLUDES OR NOT EPISODE_WEB_LINKS)
  message(FATAL_ERROR "WebView2 SDK missing from webview_core")
endif()
target_include_directories(${BINARY_NAME} SYSTEM PRIVATE ${EPISODE_WEB_INCLUDES})
target_link_libraries(${BINARY_NAME} PRIVATE ${EPISODE_WEB_LINKS} ole32 shlwapi version)


# === Installation ===
# Support files are copied into place next to the executable, so that it can
# run in place. This is done instead of making a separate bundle (as on Linux)
# so that building and running from within Visual Studio will work.
set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
# Make the "install" step default, as it's required to run.
set(CMAKE_VS_INCLUDE_INSTALL_TO_DEFAULT_BUILD 1)
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}")

# Ship the x64 Visual C++ runtime alongside the executable when available.
set(CMAKE_INSTALL_SYSTEM_RUNTIME_LIBS_SKIP TRUE)
if("$ENV{SAMEERI_BUNDLE_RESTORATION}" STREQUAL "1")
  # The optional VSNCNN plugin links the x64 Visual C++ OpenMP runtime.
  set(CMAKE_INSTALL_OPENMP_LIBRARIES TRUE)
endif()
include(InstallRequiredSystemLibraries)
if(CMAKE_INSTALL_SYSTEM_RUNTIME_LIBS)
  install(PROGRAMS ${CMAKE_INSTALL_SYSTEM_RUNTIME_LIBS}
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}" COMPONENT Runtime)
endif()

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

if(PLUGIN_BUNDLED_LIBRARIES)
  install(FILES "${PLUGIN_BUNDLED_LIBRARIES}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# Copy the native assets provided by the hook/build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/windows/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  CONFIGURATIONS Profile;Release
  COMPONENT Runtime)

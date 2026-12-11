cmake_minimum_required(VERSION 3.10)
project(eri_terminal_shutdown_tests LANGUAGES CXX)

enable_testing()
find_package(PkgConfig REQUIRED)
pkg_check_modules(GOBJECT REQUIRED IMPORTED_TARGET gobject-2.0)

add_executable(terminal_shutdown_registry_test
  terminal_shutdown_registry_test.cc
  ../../linux/terminal_shutdown_registry.cc)
target_compile_features(terminal_shutdown_registry_test PRIVATE cxx_std_14)
target_compile_options(terminal_shutdown_registry_test PRIVATE -Wall -Wextra -Werror)
target_include_directories(terminal_shutdown_registry_test PRIVATE ../../linux)
target_link_libraries(terminal_shutdown_registry_test PRIVATE PkgConfig::GOBJECT)
add_test(NAME terminal_shutdown_registry COMMAND terminal_shutdown_registry_test)

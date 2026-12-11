cmake_minimum_required(VERSION 3.10)
project(runner LANGUAGES CXX)

include("${CMAKE_CURRENT_SOURCE_DIR}/../terminal_shutdown.cmake")
add_executable(${BINARY_NAME}
  main.cc
  flutter_terminal_shutdown.cc
  terminal_shutdown_registry.cc)
apply_standard_settings(${BINARY_NAME})
target_link_libraries(${BINARY_NAME} PRIVATE flutter PkgConfig::GTK)
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
add_dependencies(${BINARY_NAME} flutter_assemble)

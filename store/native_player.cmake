# Windows x64. Pin the official build and validate the extracted DLL too.
# file(DOWNLOAD) reuses existing archives that match EXPECTED_HASH.
cmake_minimum_required(VERSION 3.18)
set(LIBMPV_SRC "${CMAKE_BINARY_DIR}/libmpv")
set(SAMEERI_MPV_ARCHIVE "${CMAKE_BINARY_DIR}/libmpv.7z")
file(DOWNLOAD
  "https://github.com/media-kit/libmpv-win32-video-cmake/releases/download/20261123/mpv-dev-x86_64-20261123-git-b0841e8c4d.7z"
  "${SAMEERI_MPV_ARCHIVE}"
  EXPECTED_HASH "SHA256=437191bc801cd6f9f87c24e79a7f4afd117d07f609d196184a031634bcc1dcd3"
  TLS_VERIFY ON TIMEOUT 300 INACTIVITY_TIMEOUT 45)
file(ARCHIVE_EXTRACT INPUT "${SAMEERI_MPV_ARCHIVE}" DESTINATION "${LIBMPV_SRC}")
file(SHA256 "${LIBMPV_SRC}/libmpv-2.dll" SAMEERI_MPV_SHA256)
if(NOT SAMEERI_MPV_SHA256 STREQUAL "02294dae539c811a4439e6947f057df43fec7efe2386ce84148e91939600520c")
  message(FATAL_ERROR "Unexpected libmpv-2.dll. Check your CMake archive extractor.")
endif()

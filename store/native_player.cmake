# Windows x64 only. The regular media_kit plugin still supplies Flutter's
# registration and library layout. Resolve both archives by immutable hashes
# during configuration, before compilation of the video plugin can start.
cmake_minimum_required(VERSION 3.18)
function(sameeri_extract name url sha256 output)
  set(archive "${CMAKE_BINARY_DIR}/${name}.7z")
  file(DOWNLOAD "${url}" "${archive}" EXPECTED_HASH "SHA256=${sha256}"
       TLS_VERIFY ON TIMEOUT 300 INACTIVITY_TIMEOUT 45)
  file(ARCHIVE_EXTRACT INPUT "${archive}" DESTINATION "${output}")
endfunction()

set(LIBMPV_SRC "${CMAKE_BINARY_DIR}/libmpv")
set(ANGLE_SRC "${CMAKE_BINARY_DIR}/ANGLE")
sameeri_extract(libmpv
  "https://github.com/media-kit/libmpv-win32-video-cmake/releases/download/20261123/mpv-dev-x86_64-20261123-git-b0841e8c4d.7z"
  "437191bc801cd6f9f87c24e79a7f4afd117d07f609d196184a031634bcc1dcd3"
  "${LIBMPV_SRC}")
file(COPY "${LIBMPV_SRC}/include/mpv/" DESTINATION "${LIBMPV_SRC}/include")

sameeri_extract(ANGLE
  "https://github.com/alexmercerind/flutter-windows-ANGLE-OpenGL-ES/releases/download/v1.0.1/ANGLE.7z"
  "cc5911bb15d596fd5a2b362613ad35b7093b427117269a7359054a65746a5f9a"
  "${ANGLE_SRC}")

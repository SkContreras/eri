# media_kit_video 2.0.1 reuses the current DXGI handle in old texture
# callbacks. Patch a private build copy, never the shared Dart package cache.
function(sameeri_video_textures)
  find_package(Git REQUIRED)
  set(target media_kit_video_plugin)
  get_target_property(plugin ${target} SOURCE_DIR)
  set(copy "${CMAKE_CURRENT_BINARY_DIR}/sameeri_video")
  set(patch "${CMAKE_CURRENT_SOURCE_DIR}/media_kit_video.patch")
  file(GLOB_RECURSE files RELATIVE "${plugin}" "${plugin}/*.cc" "${plugin}/*.h")
  foreach(file IN LISTS files)
    configure_file("${plugin}/${file}" "${copy}/${file}" @ONLY NEWLINE_STYLE UNIX)
  endforeach()
  configure_file("${patch}" "${copy}/texture.patch" @ONLY NEWLINE_STYLE UNIX)
  configure_file("${CMAKE_CURRENT_SOURCE_DIR}/media_kit_memory.patch"
                 "${copy}/memory.patch" @ONLY NEWLINE_STYLE UNIX)
  configure_file("${CMAKE_CURRENT_SOURCE_DIR}/sameeri_video_memory.h"
                 "${copy}/sameeri_video_memory.h" COPYONLY)
  configure_file("${CMAKE_CURRENT_SOURCE_DIR}/sameeri_software_upload.h"
                 "${copy}/sameeri_software_upload.h" COPYONLY)
  # Do not let git discover the outer repository and silently skip paths
  # outside the working directory when building under the checkout.
  execute_process(
    COMMAND "${GIT_EXECUTABLE}" --git-dir=. -c core.autocrlf=false apply --no-index texture.patch
    WORKING_DIRECTORY "${copy}" RESULT_VARIABLE status ERROR_VARIABLE details)
  file(STRINGS "${copy}/video_output.cc" marker REGEX "^void VideoOutput::RetireTexture")
  if(NOT status EQUAL 0 OR NOT marker)
    message(FATAL_ERROR "Cannot apply the media_kit_video 2.0.1 texture fix: ${details}")
  endif()
  execute_process(
    COMMAND "${GIT_EXECUTABLE}" --git-dir=. -c core.autocrlf=false apply --no-index memory.patch
    WORKING_DIRECTORY "${copy}" RESULT_VARIABLE status ERROR_VARIABLE details)
  file(STRINGS "${copy}/video_output.cc" memory_marker REGEX "SameeriResizeDeferred")
  if(NOT status EQUAL 0 OR NOT memory_marker)
    message(FATAL_ERROR "Cannot apply the media_kit_video memory fix: ${details}")
  endif()
  # Use the same headers in every translation unit (including the C API).
  get_target_property(sources ${target} SOURCES)
  set(patched "")
  foreach(source IN LISTS sources)
    list(APPEND patched "${copy}/${source}")
  endforeach()
  set_property(TARGET ${target} PROPERTY SOURCES "${patched}")
endfunction()
sameeri_video_textures()

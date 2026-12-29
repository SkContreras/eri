# Patch copies of the pinned MediaKit plugin without modifying the pub cache.
# Keep the software buffer ownership fix and enable isolated EGL on Linux.
function(sameeri_patch_media_kit_linux)
  if(NOT TARGET media_kit_video_plugin)
    return()
  endif()

  get_target_property(plugin_sources media_kit_video_plugin SOURCES)
  if(NOT "texture_sw.cc" IN_LIST plugin_sources)
    # MediaKit builds a stub when the native video libraries are unavailable.
    return()
  endif()

  find_package(Git REQUIRED)
  get_target_property(plugin_dir media_kit_video_plugin SOURCE_DIR)
  set(overlay "${CMAKE_CURRENT_BINARY_DIR}/media_kit_linux")
  set(patches
    "${CMAKE_CURRENT_SOURCE_DIR}/media_kit_software_frames.patch"
    "${CMAKE_CURRENT_SOURCE_DIR}/media_kit_isolated_egl.patch"
    "${CMAKE_CURRENT_SOURCE_DIR}/media_kit_output_status.patch"
  )
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS ${patches})

  file(MAKE_DIRECTORY "${overlay}/include/media_kit_video")
  # The EGL patch adds these files. Reset them before each configure.
  file(REMOVE
    "${overlay}/isolated_egl.cc"
    "${overlay}/include/media_kit_video/isolated_egl.h"
  )
  foreach(file IN ITEMS
      texture_gl.cc texture_sw.cc video_output.cc
      include/media_kit_video/texture_sw.h
      include/media_kit_video/video_output.h)
    configure_file("${plugin_dir}/${file}" "${overlay}/${file}" COPYONLY)
  endforeach()

  foreach(patch IN LISTS patches)
    execute_process(
      COMMAND "${CMAKE_COMMAND}" -E env --unset=GIT_DIR --unset=GIT_WORK_TREE
        "GIT_CEILING_DIRECTORIES=${CMAKE_CURRENT_BINARY_DIR}"
        "${GIT_EXECUTABLE}" apply --whitespace=fix --no-index "${patch}"
      WORKING_DIRECTORY "${overlay}"
      RESULT_VARIABLE patch_result
      ERROR_VARIABLE patch_error
    )
    if(NOT patch_result STREQUAL "0")
      message(FATAL_ERROR "Could not apply ${patch} to the pinned MediaKit Linux plugin: ${patch_error}")
    endif()
  endforeach()

  list(REMOVE_ITEM plugin_sources "texture_gl.cc" "texture_sw.cc" "video_output.cc")
  set_property(TARGET media_kit_video_plugin PROPERTY SOURCES "${plugin_sources}")
  target_sources(media_kit_video_plugin PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/../desktop/video_output_status.cc"
    "${overlay}/isolated_egl.cc"
    "${overlay}/texture_gl.cc"
    "${overlay}/texture_sw.cc"
    "${overlay}/video_output.cc"
  )
  target_include_directories(media_kit_video_plugin PRIVATE
    "${plugin_dir}" "${CMAKE_CURRENT_SOURCE_DIR}/../desktop")
endfunction()

sameeri_patch_media_kit_linux()

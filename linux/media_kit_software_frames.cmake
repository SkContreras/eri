# Keep the pub cache untouched. The pinned MediaKit video plugin hands Flutter
# a single buffer which mpv rewrites from the GTK thread before upload finishes.
# Apply the buffer ownership fix to copies of its Linux software output files.
function(sameeri_fix_software_video_frames)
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
  set(overlay "${CMAKE_CURRENT_BINARY_DIR}/media_kit_software_frames")
  set(frame_patch "${CMAKE_CURRENT_SOURCE_DIR}/media_kit_software_frames.patch")
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${frame_patch}")

  file(MAKE_DIRECTORY "${overlay}/include/media_kit_video")
  foreach(file IN ITEMS
      texture_sw.cc video_output.cc
      include/media_kit_video/texture_sw.h
      include/media_kit_video/video_output.h)
    configure_file("${plugin_dir}/${file}" "${overlay}/${file}" COPYONLY)
  endforeach()

  execute_process(
    COMMAND "${CMAKE_COMMAND}" -E env --unset=GIT_DIR --unset=GIT_WORK_TREE
      "GIT_CEILING_DIRECTORIES=${CMAKE_CURRENT_BINARY_DIR}"
      "${GIT_EXECUTABLE}" apply --no-index "${frame_patch}"
    WORKING_DIRECTORY "${overlay}"
    RESULT_VARIABLE patch_result
    ERROR_VARIABLE patch_error
  )
  if(NOT patch_result STREQUAL "0")
    message(FATAL_ERROR "Could not patch the pinned MediaKit Linux plugin: ${patch_error}")
  endif()

  list(REMOVE_ITEM plugin_sources "texture_sw.cc" "video_output.cc")
  set_property(TARGET media_kit_video_plugin PROPERTY SOURCES "${plugin_sources}")
  target_sources(media_kit_video_plugin PRIVATE
    "${overlay}/texture_sw.cc"
    "${overlay}/video_output.cc"
  )
  target_include_directories(media_kit_video_plugin PRIVATE "${plugin_dir}")
endfunction()

sameeri_fix_software_video_frames()

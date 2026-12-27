# Patch a fresh copy of the pinned webview_core 1.1.0 translation unit.
# Never mutate the pub cache. All desktop configurations use this adapter.
function(sameeri_preview_health original output)
  find_package(Git REQUIRED)
  get_filename_component(name "${original}" NAME)
  set(copy "${CMAKE_CURRENT_BINARY_DIR}/sameeri_preview")
  file(MAKE_DIRECTORY "${copy}")
  configure_file("${original}" "${copy}/${name}" @ONLY NEWLINE_STYLE UNIX)
  configure_file("${CMAKE_CURRENT_SOURCE_DIR}/preview_health.patch"
                 "${copy}/health.patch" @ONLY NEWLINE_STYLE UNIX)
  execute_process(
    COMMAND "${GIT_EXECUTABLE}" --git-dir=. -c core.autocrlf=false apply --no-index health.patch
    WORKING_DIRECTORY "${copy}" RESULT_VARIABLE status ERROR_VARIABLE details)
  file(STRINGS "${copy}/${name}" health REGEX "sameeri/preview_health")
  if(NOT status EQUAL 0 OR NOT health)
    message(FATAL_ERROR "Review the webview_core 1.1.0 preview adapter: ${details}")
  endif()
  set(${output} "${copy}/${name}" PARENT_SCOPE)
endfunction()

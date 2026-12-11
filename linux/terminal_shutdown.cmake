# The terminal GObject disposal contract was audited against this wrapper.
# An SDK update must re-check dispose ordering and the real-engine fixture;
# silently applying the same assumptions to a different wrapper is unsafe.
function(eri_verify_terminal_shutdown_engine)
  include("${FLUTTER_MANAGED_DIR}/ephemeral/generated_config.cmake")
  set(expected_engine "4d35714800b9266b6693a58e1225ecd7e9e45ed7")
  foreach(tool_environment_entry IN LISTS FLUTTER_TOOL_ENVIRONMENT)
    if(tool_environment_entry MATCHES "^(LOCAL_ENGINE|LOCAL_ENGINE_HOST|FLUTTER_ENGINE)=.+")
      message(FATAL_ERROR
        "ERI terminal shutdown requires the audited prebuilt Flutter engine. "
        "A --local-engine override is active; review its wrapper before use.")
    endif()
  endforeach()
  if(DEFINED ENV{FLUTTER_PREBUILT_ENGINE_VERSION} AND
      NOT "$ENV{FLUTTER_PREBUILT_ENGINE_VERSION}" STREQUAL "" AND
      NOT "$ENV{FLUTTER_PREBUILT_ENGINE_VERSION}" STREQUAL expected_engine)
    message(FATAL_ERROR
      "FLUTTER_PREBUILT_ENGINE_VERSION selects an unaudited engine for ERI terminal shutdown")
  endif()
  set(engine_version_file "${FLUTTER_ROOT}/bin/internal/engine.version")
  set(engine_stamp_file "${FLUTTER_ROOT}/bin/cache/engine.stamp")
  if(NOT EXISTS "${engine_version_file}" OR NOT EXISTS "${engine_stamp_file}")
    message(FATAL_ERROR
      "ERI terminal shutdown cannot verify Flutter engine.version and cache/engine.stamp")
  endif()
  file(READ "${engine_version_file}" actual_engine)
  file(READ "${engine_stamp_file}" actual_engine_stamp)
  string(STRIP "${actual_engine}" actual_engine)
  string(STRIP "${actual_engine_stamp}" actual_engine_stamp)
  if(NOT actual_engine STREQUAL expected_engine OR
      NOT actual_engine_stamp STREQUAL expected_engine)
    message(FATAL_ERROR
      "ERI terminal shutdown was audited for Flutter engine ${expected_engine}, "
      "but this SDK declares ${actual_engine} and selects ${actual_engine_stamp}. "
      "Use the pinned Flutter 3.50.1 SDK or "
      "re-audit the wrapper and run tools/linux_shutdown/run_fixture.sh before "
      "updating linux/terminal_shutdown.cmake.")
  endif()
  message(STATUS "ERI: terminal Flutter shutdown enabled for ${actual_engine}")
endfunction()

eri_verify_terminal_shutdown_engine()

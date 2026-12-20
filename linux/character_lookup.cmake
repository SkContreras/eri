# A separate CPU-only executable keeps the main process independent of ONNX.
# The user's optional weights never enter the bundle. For offline builds,
# prepopulate build/eri-ort with the pinned archive or disable this feature.
option(ERI_LOCAL_CHARACTERS "Build the offline character recognizer" ON)
if(NOT ERI_LOCAL_CHARACTERS OR NOT CMAKE_SYSTEM_PROCESSOR MATCHES "^(x86_64|amd64|AMD64)$")
  return()
endif()

set(_ort_version "1.32.0")
set(_ort_name "onnxruntime-linux-x64-${_ort_version}")
set(_ort_cache "${CMAKE_CURRENT_SOURCE_DIR}/../build/eri-ort")
set(_ort_archive "${_ort_cache}/${_ort_name}.tgz")
set(_ort_digest "bb169b7e374731730d2ae406fb39de7be4b315f413a9132efe896261c31bb503")
set(_ort_dir "${CMAKE_CURRENT_BINARY_DIR}/${_ort_name}")
file(MAKE_DIRECTORY "${_ort_cache}")
if(NOT EXISTS "${_ort_archive}")
  set(_ort_tmp "${CMAKE_CURRENT_BINARY_DIR}/${_ort_name}.part")
  file(DOWNLOAD
    "https://github.com/microsoft/onnxruntime/releases/download/v${_ort_version}/${_ort_name}.tgz"
    "${_ort_tmp}" STATUS _ort_status TLS_VERIFY ON
    TIMEOUT 100 INACTIVITY_TIMEOUT 20)
  list(GET _ort_status 0 _ort_code)
  if(NOT _ort_code EQUAL 0)
    file(REMOVE "${_ort_tmp}")
    message(WARNING "ERI: ONNX Runtime unavailable. Building without local character recognition.")
    return()
  endif()
  file(SHA256 "${_ort_tmp}" _ort_download)
  if(NOT _ort_download STREQUAL _ort_digest)
    file(REMOVE "${_ort_tmp}")
    message(FATAL_ERROR "ERI: ONNX Runtime download checksum mismatch")
  endif()
  file(RENAME "${_ort_tmp}" "${_ort_archive}")
endif()
file(SHA256 "${_ort_archive}" _ort_actual)
if(NOT _ort_actual STREQUAL _ort_digest)
  message(FATAL_ERROR "ERI: invalid ONNX Runtime archive. Remove ${_ort_archive} and retry.")
endif()
if(NOT EXISTS "${_ort_dir}/.verified-${_ort_digest}")
  execute_process(COMMAND "${CMAKE_COMMAND}" -E tar xzf "${_ort_archive}"
    WORKING_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}" RESULT_VARIABLE _ort_extraction)
  if(NOT _ort_extraction EQUAL 0)
    message(FATAL_ERROR "ERI: cannot extract ONNX Runtime")
  endif()
  file(WRITE "${_ort_dir}/.verified-${_ort_digest}" "")
endif()

pkg_check_modules(ERI_PIXBUF REQUIRED IMPORTED_TARGET gdk-pixbuf-2.0)
add_executable(eri_character character_lookup.cc)
apply_standard_settings(eri_character)
target_compile_features(eri_character PRIVATE cxx_std_17)
target_include_directories(eri_character SYSTEM PRIVATE "${_ort_dir}/include")
target_link_libraries(eri_character PRIVATE PkgConfig::ERI_PIXBUF
  "${_ort_dir}/lib/libonnxruntime.so")
set_target_properties(eri_character PROPERTIES
  INSTALL_RPATH "$ORIGIN" BUILD_WITH_INSTALL_RPATH TRUE)
install(TARGETS eri_character RUNTIME DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)
install(FILES "${_ort_dir}/lib/libonnxruntime.so.${_ort_version}"
  DESTINATION "${INSTALL_BUNDLE_LIB_DIR}" RENAME libonnxruntime.so.1 COMPONENT Runtime)
install(FILES "${_ort_dir}/LICENSE" "${_ort_dir}/ThirdPartyNotices.txt"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}/licenses/onnxruntime" COMPONENT Runtime)

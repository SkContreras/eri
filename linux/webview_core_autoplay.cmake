# webview_core 1.1.0 has no website-policies option. Compile a local copy
# of its Linux source, leaving the shared pub cache and other targets intact.
include(../desktop/preview_health.cmake)
function(sameeri_webview_autoplay)
  get_target_property(plugin_dir webview_core_plugin SOURCE_DIR)
  get_target_property(sources webview_core_plugin SOURCES)
  set(original "${plugin_dir}/webview_core_plugin.cc")
  set(overlay "${CMAKE_CURRENT_BINARY_DIR}/sameeri_webview_core.cc")
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${original}")
  sameeri_preview_health("${original}" healthy)
  file(READ "${healthy}" source)
  set(factory "inst->webview = webkit_web_view_new_with_user_content_manager(inst->ucm);")
  string(FIND "${source}" "${factory}" index)
  if(index EQUAL -1 OR NOT "webview_core_plugin.cc" IN_LIST sources)
    message(FATAL_ERROR "Review Sameeri's WebKit autoplay adapter for this webview_core version")
  endif()
  string(REPLACE "${factory}" [=[
  FlValue* names = LookupMapValue(args, "channelNames");
  FlValue* only = names && fl_value_get_type(names) == FL_VALUE_TYPE_LIST &&
                          fl_value_get_length(names) == 1
                      ? fl_value_get_list_value(names, 0) : nullptr;
  inst->webview = sameeri::CreateWebView(
      inst->ucm, only && fl_value_get_type(only) == FL_VALUE_TYPE_STRING
                     ? fl_value_get_string(only) : nullptr,
      GetBoolArg(args, "hasNavigationDecision", false));]=] adapted "${source}")
  file(GENERATE OUTPUT "${overlay}"
       CONTENT "#include \"preview_webview.h\"\n${adapted}")
  list(REMOVE_ITEM sources "webview_core_plugin.cc")
  list(APPEND sources "${overlay}")
  set_property(TARGET webview_core_plugin PROPERTY SOURCES "${sources}")
  target_include_directories(webview_core_plugin PRIVATE
      "${plugin_dir}" "${CMAKE_CURRENT_SOURCE_DIR}")
endfunction()

sameeri_webview_autoplay()

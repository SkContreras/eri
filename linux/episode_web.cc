#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>
#include <webkit2/webkit2.h>
#include "../desktop/episode_web_policy.h"

namespace {
struct Host {
  GtkOverlay* overlay;
  FlMethodChannel* channel;
  WebKitWebView* web = nullptr;
  GtkAllocation bounds{0, 0, 1, 1};
  std::string id, prefix;
};

const char* Field(FlValue* args, const char* name) {
  FlValue* v = fl_value_lookup_string(args, name);
  return v && fl_value_get_type(v) == FL_VALUE_TYPE_STRING ? fl_value_get_string(v) : "";
}

int Coord(FlValue* args, const char* name) {
  FlValue* v = fl_value_lookup_string(args, name);
  return v && fl_value_get_type(v) == FL_VALUE_TYPE_INT ?
      static_cast<int>(CLAMP(fl_value_get_int(v), 0, 65535)) : 0;
}

void Notify(Host* h, const char* kind, const char* data = "") {
  g_autoptr(FlValue) event = fl_value_new_map();
  fl_value_set_string_take(event, "id", fl_value_new_string(h->id.c_str()));
  fl_value_set_string_take(event, "kind", fl_value_new_string(kind));
  fl_value_set_string_take(event, "data", fl_value_new_string(data));
  fl_method_channel_invoke_method(h->channel, "event", event, nullptr, nullptr, nullptr);
}

void Close(Host* h) {
  if (!h->web) return;
  auto* web = h->web;
  h->web = nullptr;
  g_object_set_data(G_OBJECT(web), "episode-host", nullptr);
  g_signal_handlers_disconnect_by_data(web, h);
  g_signal_handlers_disconnect_by_data(webkit_web_view_get_context(web), h);
  webkit_web_view_set_is_muted(web, TRUE);
  webkit_web_view_stop_loading(web);
  gtk_widget_destroy(GTK_WIDGET(web));
}

gboolean Position(GtkOverlay*, GtkWidget* child, GtkAllocation* out, Host* h) {
  if (!h->web || child != GTK_WIDGET(h->web)) return FALSE;
  *out = h->bounds;
  return TRUE;
}

gboolean Policy(WebKitWebView*, WebKitPolicyDecision* decision,
                WebKitPolicyDecisionType type, Host* h) {
  bool block = type == WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION;
  if (type == WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION) {
    auto* action = webkit_navigation_policy_decision_get_navigation_action(
        WEBKIT_NAVIGATION_POLICY_DECISION(decision));
    const char* uri = webkit_uri_request_get_uri(webkit_navigation_action_get_request(action));
    // Allow normal subframes but never hand a custom protocol to the OS.
    block = !uri || !(g_str_has_prefix(uri, "https://") || g_str_has_prefix(uri, "about:") ||
                      g_str_has_prefix(uri, "blob:") || episode_web::Allowed(h->prefix, std::string(uri)));
  }
  if (type == WEBKIT_POLICY_DECISION_TYPE_RESPONSE) {
    auto* response = WEBKIT_RESPONSE_POLICY_DECISION(decision);
    if (webkit_response_policy_decision_is_main_frame_main_resource(response)) {
      const char* uri = webkit_uri_request_get_uri(webkit_response_policy_decision_get_request(response));
      block = !uri || !episode_web::Allowed(h->prefix, std::string(uri)) ||
              !webkit_response_policy_decision_is_mime_type_supported(response);
      if (block) Notify(h, "blocked");
    }
  }
  if (!block) return FALSE;
  webkit_policy_decision_ignore(decision);
  return TRUE;
}

void Load(WebKitWebView* view, WebKitLoadEvent state, Host* h) {
  if (state == WEBKIT_LOAD_STARTED) Notify(h, "navigation");
  if (state != WEBKIT_LOAD_FINISHED) return;
  const char* uri = webkit_web_view_get_uri(view);
  if (uri && episode_web::Allowed(h->prefix, std::string(uri))) {
    auto* resource = webkit_web_view_get_main_resource(view);
    auto* response = resource ? webkit_web_resource_get_response(resource) : nullptr;
    const int status = response ? webkit_uri_response_get_status_code(response) : 0;
    Notify(h, "ready", std::to_string(status).c_str());
  }
}

gboolean Failed(WebKitWebView*, WebKitLoadEvent, const char*, GError* error, Host* h) {
  if (!g_error_matches(error, WEBKIT_NETWORK_ERROR, WEBKIT_NETWORK_ERROR_CANCELLED)) {
    Notify(h, "failed");
  }
  return TRUE;
}

gboolean Deny(WebKitWebView*, WebKitPermissionRequest* request, Host*) {
  webkit_permission_request_deny(request);
  return TRUE;
}

gboolean CancelChooser(WebKitWebView*, WebKitFileChooserRequest* request, Host*) {
  webkit_file_chooser_request_cancel(request);
  return TRUE;
}
gboolean CancelDialog(WebKitWebView*, WebKitScriptDialog*, Host*) { return TRUE; }
WebKitWebView* Popup(WebKitWebView*, WebKitNavigationAction*, Host*) { return nullptr; }
void Download(WebKitWebContext*, WebKitDownload* download, Host*) { webkit_download_cancel(download); }
void AudioChanged(WebKitWebView* view, GParamSpec*, Host* h) {
  if (view == h->web && webkit_web_view_is_playing_audio(view)) Notify(h, "audio");
}
void Terminated(WebKitWebView*, WebKitWebProcessTerminationReason, Host* h) { Notify(h, "failed"); }
void Destroyed(GtkWidget* view, Host* h) {
  g_object_set_data(G_OBJECT(view), "episode-host", nullptr);
  g_signal_handlers_disconnect_by_data(webkit_web_view_get_context(WEBKIT_WEB_VIEW(view)), h);
  h->web = nullptr;
}

void Sampled(GObject* source, GAsyncResult* result, gpointer) {
  // The widget can be gone while the web process finishes the request.
  g_autoptr(JSCValue) value = webkit_web_view_evaluate_javascript_finish(
      WEBKIT_WEB_VIEW(source), result, nullptr);
  auto* h = static_cast<Host*>(g_object_get_data(source, "episode-host"));
  if (!h || h->web != WEBKIT_WEB_VIEW(source) || !value || !jsc_value_is_array(value)) return;
  g_autofree gchar* json = jsc_value_to_json(value, 0);
  if (json && strlen(json) <= 128) Notify(h, "sample", json);
}

bool Open(Host* h, FlValue* args) {
  const std::string prefix = Field(args, "prefix"), url = Field(args, "url");
  const char* path = Field(args, "profile");
  if (!episode_web::Allowed(prefix, url) || !g_path_is_absolute(path)) return false;
  Close(h);
  h->id = Field(args, "id");
  h->prefix = prefix;
  g_autoptr(WebKitWebContext) context = nullptr;
  if (g_str_equal(Field(args, "mode"), "persistent")) {
    g_autofree gchar* cache = g_build_filename(path, "cache", nullptr);
    g_autofree gchar* data = g_build_filename(path, "data", nullptr);
    g_autofree gchar* cookies = g_build_filename(path, "cookies.sqlite", nullptr);
    if (g_mkdir_with_parents(path, 0700) != 0) return false;
    g_autoptr(WebKitWebsiteDataManager) manager = webkit_website_data_manager_new(
        "base-data-directory", data, "base-cache-directory", cache, nullptr);
    context = webkit_web_context_new_with_website_data_manager(manager);
    webkit_cookie_manager_set_persistent_storage(webkit_web_context_get_cookie_manager(context),
        cookies, WEBKIT_COOKIE_PERSISTENT_STORAGE_SQLITE);
  } else {
    context = webkit_web_context_new_ephemeral();
  }
  auto* cookies = webkit_web_context_get_cookie_manager(context);
  webkit_cookie_manager_set_accept_policy(cookies,
      g_str_equal(Field(args, "mode"), "disabled") ? WEBKIT_COOKIE_POLICY_ACCEPT_NEVER
      : WEBKIT_COOKIE_POLICY_ACCEPT_NO_THIRD_PARTY);
  g_signal_connect(context, "download-started", G_CALLBACK(Download), h);
  h->web = WEBKIT_WEB_VIEW(webkit_web_view_new_with_context(context));
  auto* web = h->web;
  g_object_set_data(G_OBJECT(web), "episode-host", h);
  if (prefix == "https://animeyt.cc/" || prefix.rfind("http://127.0.0.1:", 0) == 0) {
    auto* script = webkit_user_script_new(episode_web::FrameScript().c_str(),
        WEBKIT_USER_CONTENT_INJECT_ALL_FRAMES, WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START,
        nullptr, nullptr);
    webkit_user_content_manager_add_script(webkit_web_view_get_user_content_manager(web), script);
    webkit_user_script_unref(script);
  }
  auto* settings = webkit_web_view_get_settings(web);
  webkit_settings_set_javascript_can_open_windows_automatically(settings, FALSE);
  webkit_settings_set_enable_fullscreen(settings, TRUE);
  webkit_settings_set_media_playback_requires_user_gesture(settings, FALSE);
  webkit_settings_set_enable_developer_extras(settings, FALSE);
  g_signal_connect(web, "decide-policy", G_CALLBACK(Policy), h);
  g_signal_connect(web, "load-changed", G_CALLBACK(Load), h);
  g_signal_connect(web, "load-failed", G_CALLBACK(Failed), h);
  g_signal_connect(web, "permission-request", G_CALLBACK(Deny), h);
  g_signal_connect(web, "run-file-chooser", G_CALLBACK(CancelChooser), h);
  g_signal_connect(web, "script-dialog", G_CALLBACK(CancelDialog), h);
  g_signal_connect(web, "create", G_CALLBACK(Popup), h);
  g_signal_connect(web, "notify::is-playing-audio", G_CALLBACK(AudioChanged), h);
  g_signal_connect(web, "web-process-terminated", G_CALLBACK(Terminated), h);
  g_signal_connect(web, "destroy", G_CALLBACK(Destroyed), h);
  gtk_overlay_add_overlay(h->overlay, GTK_WIDGET(web));
  gtk_widget_show(GTK_WIDGET(web));
  webkit_web_view_load_uri(web, url.c_str());
  return true;
}

void Call(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  auto* h = static_cast<Host*>(data);
  FlValue* args = fl_method_call_get_args(call);
  const std::string method = fl_method_call_get_name(call);
  bool ok = args && fl_value_get_type(args) == FL_VALUE_TYPE_MAP;
  if (ok && method == "open") {
    ok = Open(h, args);
  } else if (ok && h->id == Field(args, "id") && h->web) {
    if (method == "close") {
      Close(h);
    } else if (method == "bounds") {
      const int scale = MAX(1, gtk_widget_get_scale_factor(GTK_WIDGET(h->overlay)));
      h->bounds = {Coord(args, "x") / scale, Coord(args, "y") / scale,
                   MAX(1, Coord(args, "w") / scale), MAX(1, Coord(args, "h") / scale)};
      gtk_widget_queue_resize(GTK_WIDGET(h->overlay));
    } else if (method == "back") {
      ok = webkit_web_view_can_go_back(h->web);
      if (ok) webkit_web_view_go_back(h->web);
    } else if (method == "reload") {
      webkit_web_view_reload(h->web);
    } else if (method == "server") {
      const auto code = episode_web::PickServer(Coord(args, "server"));
      webkit_web_view_evaluate_javascript(h->web, code.c_str(), -1,
          nullptr, nullptr, nullptr, nullptr, nullptr);
    } else if (method == "sample") {
      webkit_web_view_evaluate_javascript(h->web, episode_web::kSample, -1,
          nullptr, nullptr, nullptr, Sampled, nullptr);
    } else if (method == "hide" || method == "show") {
      const bool hidden = method == "hide";
      webkit_web_view_set_is_muted(h->web, hidden);
      if (!hidden) gtk_widget_show(GTK_WIDGET(h->web));
      webkit_web_view_evaluate_javascript(h->web,
          hidden ? episode_web::kHide : episode_web::kShow, -1,
          nullptr, nullptr, nullptr, nullptr, nullptr);
      if (hidden) gtk_widget_hide(GTK_WIDGET(h->web));
    } else {
      ok = false;
    }
  } else {
    ok = false;
  }
  g_autoptr(FlValue) value = fl_value_new_bool(ok);
  fl_method_call_respond_success(call, value, nullptr);
}
}  // namespace

void RegisterEpisodeWeb(FlView* view, GtkOverlay* overlay) {
  auto* h = new Host();
  h->overlay = overlay;
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  h->channel = fl_method_channel_new(fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "sameeri/episode_web", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(h->channel, Call, h, nullptr);
  g_signal_connect(overlay, "get-child-position", G_CALLBACK(Position), h);
  g_object_set_data_full(G_OBJECT(overlay), "episode-host", h, [](gpointer ptr) {
    auto* state = static_cast<Host*>(ptr);
    Close(state);
    g_object_unref(state->channel);
    delete state;
  });
}

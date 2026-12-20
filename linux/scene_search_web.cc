#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>
#include <webkit2/webkit2.h>

#include <cstring>

namespace {
// The viewer only provides a public, interactive form. Never accept a URL,
// script or redirect destination from a search result or the method channel.
struct Provider {
  const char* name;
  const char* label;
  const char* home;
  const char* origin;
};
constexpr Provider kSites[] = {
    {"sauce", "SauceNAO", "https://saucenao.com/", "https://saucenao.com"},
    {"yandex", "Yandex Visual Search", "https://yandex.com/images/", "https://yandex.com"},
    {"iqdb", "IQDB", "https://iqdb.org/", "https://iqdb.org"},
};

struct Viewer {
  GtkOverlay* overlay;
  FlView* flutter;
  FlMethodChannel* channel;
  FlMethodCall* pending = nullptr;
  const Provider* site = nullptr;
  WebKitWebView* web = nullptr;
  GtkWidget *box = nullptr, *send = nullptr, *status = nullptr, *title = nullptr;
  bool spanish = false;
  GtkCssProvider* theme = nullptr;

  const char* T(const char* es, const char* en) const { return spanish ? es : en; }
  void Status(const char* es, const char* en) const {
    gtk_label_set_text(GTK_LABEL(status), T(es, en));
  }
};

bool Allowed(const Provider& site, const char* url) {
  return url && g_str_has_prefix(url, site.origin) && url[strlen(site.origin)] == '/';
}

void Detach(GtkWidget* web, Viewer* v) {
  g_object_set_data(G_OBJECT(web), "scene-viewer", nullptr);
  g_clear_object(&v->theme);
  g_signal_handlers_disconnect_by_data(web, v);
  v->web = nullptr;
}

void Finish(Viewer* v, FlValue* result = nullptr) {
  if (!v->pending) return;
  auto* pending = v->pending;
  v->pending = nullptr;
  if (v->web) {
    webkit_web_view_stop_loading(v->web);
    gtk_widget_destroy(v->box);
    gtk_widget_grab_focus(GTK_WIDGET(v->flutter));
  }
  fl_method_call_respond_success(pending, result, nullptr);
  g_object_unref(pending);
}

void Back(GtkWidget*, Viewer* v) { Finish(v); }

void Search(GtkWidget*, Viewer* v) {
  g_autofree gchar* text = g_strdup(gtk_entry_get_text(GTK_ENTRY(v->title)));
  if (!*g_strstrip(text)) {
    v->Status("Escribe el título de la serie para buscarla.", "Enter the show title to search.");
    gtk_widget_grab_focus(v->title);
    return;
  }
  g_autoptr(FlValue) title = fl_value_new_string(text);
  Finish(v, title);
}

gboolean Key(GtkWidget*, GdkEventKey* event, Viewer* v) {
  if (event->keyval != GDK_KEY_Escape) return FALSE;
  Finish(v);
  return TRUE;
}

void Home(GtkWidget*, Viewer* v) { webkit_web_view_load_uri(v->web, v->site->home); }

gboolean Policy(WebKitWebView*, WebKitPolicyDecision* decision, WebKitPolicyDecisionType type,
                Viewer* v) {
  bool block = type == WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION;
  bool explain = block;
  if (type == WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION) {
    auto* action = webkit_navigation_policy_decision_get_navigation_action(
        WEBKIT_NAVIGATION_POLICY_DECISION(decision));
    const char* uri = webkit_uri_request_get_uri(webkit_navigation_action_get_request(action));
    block = !Allowed(*v->site, uri) && g_strcmp0(uri, "about:blank") != 0;
    explain = webkit_navigation_action_is_user_gesture(action);
  } else if (type == WEBKIT_POLICY_DECISION_TYPE_RESPONSE) {
    auto* response = WEBKIT_RESPONSE_POLICY_DECISION(decision);
    if (webkit_response_policy_decision_is_main_frame_main_resource(response)) {
      const char* uri =
          webkit_uri_response_get_uri(webkit_response_policy_decision_get_response(response));
      explain = true;
      block = !Allowed(*v->site, uri) ||
              !webkit_response_policy_decision_is_mime_type_supported(response);
    }
  }
  if (!block) return FALSE;
  webkit_policy_decision_ignore(decision);
  if (explain) {
    v->Status("El visor solo abre páginas de este buscador.",
              "Only pages from this search provider can open here.");
  }
  return TRUE;
}

void Loading(WebKitWebView* web, WebKitLoadEvent state, Viewer* v) {
  if (state == WEBKIT_LOAD_STARTED) {
    gtk_widget_set_sensitive(v->send, FALSE);
    v->Status("Abriendo el buscador…", "Opening search…");
  }
  if (state != WEBKIT_LOAD_COMMITTED || !Allowed(*v->site, webkit_web_view_get_uri(web))) return;
  auto* resource = webkit_web_view_get_main_resource(web);
  auto* response = resource ? webkit_web_resource_get_response(resource) : nullptr;
  if (!response || webkit_uri_response_get_status_code(response) >= 400) {
    v->Status("El servicio no está disponible. Prueba con Inicio u otro buscador.",
              "Service unavailable. Try Home or another search provider.");
    return;
  }
  gtk_widget_set_sensitive(v->send, TRUE);
  if (g_str_equal(v->site->name, "yandex")) {
    v->Status("Abre el icono de cámara de Yandex y pulsa «Adjuntar captura» para buscar.",
              "Open the camera icon on Yandex and press Attach frame to search.");
  } else {
    v->Status("Al adjuntar, la web recibe la imagen y puede iniciar la búsqueda.",
              "Attaching shares the frame with the website and may start the search.");
  }
}

gboolean Failed(WebKitWebView*, WebKitLoadEvent, const char*, GError* error, Viewer* v) {
  if (!g_error_matches(error, WEBKIT_NETWORK_ERROR, WEBKIT_NETWORK_ERROR_CANCELLED)) {
    gtk_widget_set_sensitive(v->send, FALSE);
    v->Status("No se pudo cargar la página. Vuelve a intentarlo con Inicio.",
              "Could not load this page. Select Home to retry.");
  }
  return TRUE;
}

gboolean Deny(WebKitWebView*, WebKitPermissionRequest* request, Viewer*) {
  webkit_permission_request_deny(request);
  return TRUE;
}

gboolean Chooser(WebKitWebView*, WebKitFileChooserRequest* request, Viewer* v) {
  webkit_file_chooser_request_cancel(request);
  v->Status("Pulsa «Adjuntar captura» en la barra de Eri para usar esta imagen.",
            "Use Attach frame in the Eri toolbar to choose this image.");
  return TRUE;
}

void Attached(GObject* source, GAsyncResult* result, gpointer) {
  g_autoptr(JSCValue) value = webkit_web_view_call_async_javascript_function_finish(
      WEBKIT_WEB_VIEW(source), result, nullptr);
  auto* v = static_cast<Viewer*>(g_object_get_data(source, "scene-viewer"));
  if (!v || !Allowed(*v->site, webkit_web_view_get_uri(v->web))) return;
  gtk_widget_set_sensitive(v->send, TRUE);
  if (value && jsc_value_to_boolean(value)) {
    v->Status("Captura adjunta. Pulsa Buscar en la página si hace falta.",
              "Frame attached. Press Search on the page if needed.");
  } else {
    v->Status("Abre la cámara o el formulario de imágenes de la web y vuelve a pulsar Adjuntar.",
              "Open the website's camera or image form, then press Attach again.");
  }
}

// Runs only from the native Attach button. Pass a single in-memory PNG as a
// named argument in an isolated world, never through a URL, disk or clipboard.
// Recheck the origin inside the main document in case navigation raced the tap.
constexpr char kAttach[] = R"JS(
  if (self !== top || location.origin !== originAllowed) return false;
  const input = document.querySelector('input[type="file"][accept*="image"]:enabled')
             || document.querySelector('input[type="file"]:enabled');
  if (!input) return false;
  const bytes = Uint8Array.from(atob(payload), c => c.charCodeAt(0));
  const selection = new DataTransfer();
  selection.items.add(new File([bytes], "frame.png", {type: "image/png"}));
  input.files = selection.files;
  input.dispatchEvent(new Event("input", {bubbles: true}));
  input.dispatchEvent(new Event("change", {bubbles: true}));
  return true;
)JS";

void Attach(GtkWidget*, Viewer* v) {
  if (!v->web || !Allowed(*v->site, webkit_web_view_get_uri(v->web))) return;
  auto* frame = fl_value_lookup_string(fl_method_call_get_args(v->pending), "frame");
  g_autofree gchar* payload =
      g_base64_encode(fl_value_get_uint8_list(frame), fl_value_get_length(frame));
  GVariantBuilder builder;
  g_variant_builder_init(&builder, G_VARIANT_TYPE_VARDICT);
  g_variant_builder_add(&builder, "{sv}", "payload", g_variant_new_string(payload));
  g_variant_builder_add(&builder, "{sv}", "originAllowed", g_variant_new_string(v->site->origin));
  g_autoptr(GVariant) args = g_variant_ref_sink(g_variant_builder_end(&builder));
  gtk_widget_set_sensitive(v->send, FALSE);
  webkit_web_view_call_async_javascript_function(v->web, kAttach, -1, args, "eri-attach", nullptr,
                                                 nullptr, Attached, nullptr);
}

// Only a deliberate text selection can fill the entry. The user can edit the
// result before pressing Search. Don't inspect results or the system clipboard.
void SelectionReady(GObject* source, GAsyncResult* result, gpointer) {
  g_autoptr(JSCValue) value =
      webkit_web_view_evaluate_javascript_finish(WEBKIT_WEB_VIEW(source), result, nullptr);
  auto* v = static_cast<Viewer*>(g_object_get_data(source, "scene-viewer"));
  if (!v || !Allowed(*v->site, webkit_web_view_get_uri(v->web))) return;
  g_autofree gchar* text =
      value && jsc_value_is_string(value) ? jsc_value_to_string(value) : nullptr;
  if (!text || !*text) {
    v->Status("Selecciona el título en la página o escríbelo en el campo de abajo.",
              "Select a title on the page or type it in the field below.");
    return;
  }
  gtk_entry_set_text(GTK_ENTRY(v->title), text);
  gtk_widget_grab_focus(v->title);
  v->Status("Revisa el título y pulsa «Buscar en Eri».",
            "Check the title, then press Search in Eri.");
}

void Selection(GtkWidget*, Viewer* v) {
  if (!v->web || !Allowed(*v->site, webkit_web_view_get_uri(v->web))) return;
  webkit_web_view_evaluate_javascript(
      v->web, R"JS(String(window.getSelection() || '').trim().replace(/\s+/g, ' ').slice(0,180))JS",
      -1, "eri-selected-title", nullptr, nullptr, SelectionReady, nullptr);
}

void Style(Viewer* v, GtkWidget* widget) {
  gtk_style_context_add_provider(gtk_widget_get_style_context(widget), GTK_STYLE_PROVIDER(v->theme),
                                 GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
}

GtkWidget* Bar(Viewer* v) {
  auto* bar = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 10);
  gtk_container_set_border_width(GTK_CONTAINER(bar), 10);
  gtk_box_pack_start(GTK_BOX(v->box), bar, FALSE, FALSE, 0);
  return bar;
}

GtkWidget* Button(GtkWidget* bar, const char* label, GCallback callback, Viewer* v) {
  auto* button = gtk_button_new_with_label(label);
  Style(v, button);
  g_signal_connect(button, "clicked", callback, v);
  gtk_box_pack_start(GTK_BOX(bar), button, FALSE, FALSE, 0);
  return button;
}

void Open(Viewer* v) {
  g_autoptr(WebKitWebContext) context = webkit_web_context_new_ephemeral();
  webkit_cookie_manager_set_accept_policy(webkit_web_context_get_cookie_manager(context),
                                          WEBKIT_COOKIE_POLICY_ACCEPT_NO_THIRD_PARTY);
  g_signal_connect(context, "download-started",
                   G_CALLBACK(+[](WebKitWebContext*, WebKitDownload* item, gpointer) {
                     webkit_download_cancel(item);
                   }),
                   nullptr);
  auto* web = WEBKIT_WEB_VIEW(webkit_web_view_new_with_context(context));
  v->web = web;
  g_object_set_data(G_OBJECT(web), "scene-viewer", v);
  webkit_web_view_set_is_muted(web, TRUE);
  auto* settings = webkit_web_view_get_settings(web);
  webkit_settings_set_enable_fullscreen(settings, FALSE);
  webkit_settings_set_media_playback_requires_user_gesture(settings, TRUE);
  webkit_settings_set_javascript_can_open_windows_automatically(settings, FALSE);
  webkit_settings_set_javascript_can_access_clipboard(settings, FALSE);
  g_signal_connect(web, "decide-policy", G_CALLBACK(Policy), v);
  g_signal_connect(web, "load-changed", G_CALLBACK(Loading), v);
  g_signal_connect(web, "load-failed", G_CALLBACK(Failed), v);
  g_signal_connect(web, "permission-request", G_CALLBACK(Deny), v);
  g_signal_connect(web, "run-file-chooser", G_CALLBACK(Chooser), v);
  g_signal_connect(web, "context-menu", G_CALLBACK(gtk_true), nullptr);
  g_signal_connect(web, "destroy", G_CALLBACK(Detach), v);

  v->theme = gtk_css_provider_new();
  gtk_css_provider_load_from_data(v->theme, R"CSS(
    .background { background-color: #171829; }
    label { color: #e1e1f2; }
    label.heading { font-size: 16px; font-weight: bold; }
    button, entry {
      background: #25273b; color: #f5f3ff; border: 1px solid #50546e;
      border-radius: 14px; padding: 5px 14px; box-shadow: none; text-shadow: none;
    }
    entry:focus { border-color: #7de2df; }
    button:hover { background: #414361; }
    button.suggested-action { background: #fa91b7; color: #2d1022; border-color: #ffa7ce; }
    button.suggested-action:hover { background: #ffc3db; }
    button:disabled { background: #34364b; color: #bbbccc; border-color: #484a62; }
  )CSS",
                                  -1, nullptr);
  v->box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
  Style(v, v->box);
  gtk_style_context_add_class(gtk_widget_get_style_context(v->box), GTK_STYLE_CLASS_BACKGROUND);
  gtk_overlay_add_overlay(v->overlay, v->box);
  g_signal_connect(v->box, "key-press-event", G_CALLBACK(Key), v);
  GtkWidget* top = Bar(v);
  Button(top, "← Eri", G_CALLBACK(Back), v);
  auto* label = gtk_label_new(v->site->label);
  Style(v, label);
  gtk_style_context_add_class(gtk_widget_get_style_context(label), "heading");
  gtk_label_set_ellipsize(GTK_LABEL(label), PANGO_ELLIPSIZE_END);
  gtk_box_pack_start(GTK_BOX(top), label, TRUE, TRUE, 0);
  Button(top, v->T("Inicio", "Home"), G_CALLBACK(Home), v);
  v->send = Button(top, v->T("Adjuntar captura", "Attach frame"), G_CALLBACK(Attach), v);
  gtk_widget_set_sensitive(v->send, FALSE);
  gtk_style_context_add_class(gtk_widget_get_style_context(v->send),
                              GTK_STYLE_CLASS_SUGGESTED_ACTION);
  v->status = gtk_label_new("");
  Style(v, v->status);
  gtk_label_set_line_wrap(GTK_LABEL(v->status), TRUE);
  gtk_widget_set_margin_bottom(v->status, 8);
  gtk_box_pack_start(GTK_BOX(v->box), v->status, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(v->box), GTK_WIDGET(web), TRUE, TRUE, 0);
  GtkWidget* bottom = Bar(v);
  auto* select = Button(bottom, v->T("Usar selección", "Use selection"), G_CALLBACK(Selection), v);
  gtk_widget_set_focus_on_click(select, FALSE);
  v->title = gtk_entry_new();
  Style(v, v->title);
  gtk_entry_set_max_length(GTK_ENTRY(v->title), 180);
  gtk_entry_set_placeholder_text(GTK_ENTRY(v->title),
                                 v->T("Título encontrado en la página", "Title found on the page"));
  gtk_box_pack_start(GTK_BOX(bottom), v->title, TRUE, TRUE, 0);
  g_signal_connect(v->title, "activate", G_CALLBACK(Search), v);
  auto* search = Button(bottom, v->T("Buscar en Eri", "Search in Eri"), G_CALLBACK(Search), v);
  gtk_style_context_add_class(gtk_widget_get_style_context(search),
                              GTK_STYLE_CLASS_SUGGESTED_ACTION);
  gtk_widget_show_all(v->box);
  gtk_widget_grab_focus(GTK_WIDGET(web));
  Home(nullptr, v);
}

void Call(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  auto* v = static_cast<Viewer*>(data);
  if (g_strcmp0(fl_method_call_get_name(call), "open") != 0) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  auto* args = fl_method_call_get_args(call);
  if (args && fl_value_get_type(args) == FL_VALUE_TYPE_MAP && !v->pending) {
    auto* source = fl_value_lookup_string(args, "source");
    auto* frame = fl_value_lookup_string(args, "frame");
    auto* spanish = fl_value_lookup_string(args, "spanish");
    if (source && fl_value_get_type(source) == FL_VALUE_TYPE_STRING && frame &&
        fl_value_get_type(frame) == FL_VALUE_TYPE_UINT8_LIST && fl_value_get_length(frame) >= 8 &&
        fl_value_get_length(frame) <= 4 * 1024 * 1024 &&
        memcmp(fl_value_get_uint8_list(frame), "\x89PNG\r\n\x1a\n", 8) == 0) {
      for (const auto& site : kSites) {
        if (g_strcmp0(fl_value_get_string(source), site.name) != 0) continue;
        v->site = &site;
        v->spanish = spanish && fl_value_get_type(spanish) == FL_VALUE_TYPE_BOOL &&
                     fl_value_get_bool(spanish);
        v->pending = FL_METHOD_CALL(g_object_ref(call));
        Open(v);
        return;
      }
    }
  }
  fl_method_call_respond_error(call, "unavailable", nullptr, nullptr, nullptr);
}
}  // namespace

void RegisterSceneSearch(FlView* view, GtkOverlay* overlay) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  auto* channel = fl_method_channel_new(fl_engine_get_binary_messenger(fl_view_get_engine(view)),
                                        "sameeri/scene_search_web", FL_METHOD_CODEC(codec));
  auto* v = new Viewer{overlay, view, channel};
  fl_method_channel_set_method_call_handler(channel, Call, v, nullptr);
  g_object_set_data_full(G_OBJECT(overlay), "scene-viewer", v, [](gpointer ptr) {
    auto* state = static_cast<Viewer*>(ptr);
    fl_method_channel_set_method_call_handler(state->channel, nullptr, nullptr, nullptr);
    g_clear_object(&state->pending);
    g_object_unref(state->channel);
    delete state;
  });
}

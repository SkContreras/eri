#include "my_application.h"
#include "flutter_terminal_shutdown.h"

#include <algorithm>
#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"

void RegisterEpisodeWeb(FlView* view, GtkOverlay* overlay);
void RegisterSceneSearch(FlView* view, GtkOverlay* overlay);

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Explicit read-only clipboard action. GTK negotiates the native image
// format; no text, URLs, files or other clipboard data are requested.
static void scene_clipboard_received(GtkClipboard* clipboard,
                                     GdkPixbuf* pixbuf, gpointer data) {
  // Own the reference retained until GTK completes the asynchronous request.
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(data);
  if (pixbuf == nullptr) {
    fl_method_call_respond_success(call, nullptr, nullptr);
    return;
  }

  const gint64 width = gdk_pixbuf_get_width(pixbuf);
  const gint64 height = gdk_pixbuf_get_height(pixbuf);
  if (width <= 0 || height <= 0 || width > 16384 || height > 16384 ||
      width * height > 32000000) {
    fl_method_call_respond_error(call, "image_size", nullptr, nullptr, nullptr);
    return;
  }

  // Bound the encoded transfer, including high-resolution screenshots. The
  // original pixbuf belongs to GTK; only the resized copy is owned here.
  g_autoptr(GdkPixbuf) scaled = nullptr;
  GdkPixbuf* image = pixbuf;
  const gint64 longest = std::max(width, height);
  if (longest > 960) {
    const gint target_width =
        static_cast<gint>(std::max<gint64>(1, width * 960 / longest));
    const gint target_height =
        static_cast<gint>(std::max<gint64>(1, height * 960 / longest));
    scaled = gdk_pixbuf_scale_simple(pixbuf, target_width, target_height,
                                    GDK_INTERP_BILINEAR);
    if (scaled == nullptr) {
      fl_method_call_respond_error(call, "clipboard_unavailable", nullptr,
                                   nullptr, nullptr);
      return;
    }
    image = scaled;
  }

  g_autofree gchar* bytes = nullptr;
  gsize length = 0;
  g_autoptr(GError) error = nullptr;
  if (!gdk_pixbuf_save_to_buffer(image, &bytes, &length, "png", &error,
                                 nullptr) || length == 0) {
    fl_method_call_respond_error(call, "clipboard_unavailable", nullptr,
                                 nullptr, nullptr);
    return;
  }
  if (length > 24u * 1024u * 1024u) {
    fl_method_call_respond_error(call, "image_size", nullptr, nullptr, nullptr);
    return;
  }

  g_autoptr(FlValue) result = fl_value_new_uint8_list(
      reinterpret_cast<const uint8_t*>(bytes), length);
  fl_method_call_respond_success(call, result, nullptr);
}

static void scene_picker_destroyed(GtkWidget* dialog, gpointer user_data) {
  // Destroying the parent can close the chooser without a response signal.
  // Taking the stored reference guarantees that a call is answered only once.
  g_autoptr(FlMethodCall) call = static_cast<FlMethodCall*>(
      g_object_steal_data(G_OBJECT(dialog), "eri-scene-picker-call"));
  if (call != nullptr) {
    fl_method_call_respond_success(call, nullptr, nullptr);
  }
}

static void scene_picker_response(GtkDialog* dialog, gint response,
                                  gpointer user_data) {
  g_autoptr(FlMethodCall) call = static_cast<FlMethodCall*>(
      g_object_steal_data(G_OBJECT(dialog), "eri-scene-picker-call"));
  if (call != nullptr) {
    if (response == GTK_RESPONSE_ACCEPT) {
      g_autofree gchar* filename =
          gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(dialog));
      if (filename == nullptr || !g_path_is_absolute(filename) ||
          !g_utf8_validate(filename, -1, nullptr) ||
          !g_file_test(filename, G_FILE_TEST_IS_REGULAR)) {
        fl_method_call_respond_error(call, "picker_unavailable", nullptr,
                                     nullptr, nullptr);
      } else {
        g_autoptr(FlValue) result = fl_value_new_string(filename);
        fl_method_call_respond_success(call, result, nullptr);
      }
    } else {
      fl_method_call_respond_success(call, nullptr, nullptr);
    }
  }
  gtk_widget_destroy(GTK_WIDGET(dialog));
}

// A GTK fallback for Linux installations without zenity, kdialog or qarma.
// Signals keep Flutter's main loop running while the user chooses a file.
static void scene_pick_file(FlMethodCall* call, GWeakRef* parent_ref,
                            bool is_clip) {
  g_autoptr(GtkWindow) parent = GTK_WINDOW(g_weak_ref_get(parent_ref));
  if (parent == nullptr || gtk_widget_in_destruction(GTK_WIDGET(parent))) {
    fl_method_call_respond_error(call, "picker_unavailable", nullptr,
                                 nullptr, nullptr);
    return;
  }
  GtkWidget* dialog = gtk_file_chooser_dialog_new(
      is_clip ? "Seleccionar clip" : "Seleccionar imagen", parent,
      GTK_FILE_CHOOSER_ACTION_OPEN, "_Cancelar", GTK_RESPONSE_CANCEL,
      "_Abrir", GTK_RESPONSE_ACCEPT, nullptr);
  if (dialog == nullptr) {
    fl_method_call_respond_error(call, "picker_unavailable", nullptr,
                                 nullptr, nullptr);
    return;
  }
  gtk_window_set_modal(GTK_WINDOW(dialog), TRUE);
  gtk_window_set_destroy_with_parent(GTK_WINDOW(dialog), TRUE);
  GtkFileChooser* chooser = GTK_FILE_CHOOSER(dialog);
  gtk_file_chooser_set_local_only(chooser, TRUE);
  gtk_file_chooser_set_select_multiple(chooser, FALSE);
  GtkFileFilter* filter = gtk_file_filter_new();
  gtk_file_filter_set_name(filter, is_clip ? "Clips de video" : "Imágenes");
  const char* image_patterns[] = {"*.jpg", "*.jpeg", "*.png", "*.webp",
                                  "*.gif", "*.bmp", nullptr};
  const char* clip_patterns[] = {"*.mp4", "*.mov", "*.m4v", "*.webm",
                                 "*.mkv", nullptr};
  const char** patterns = is_clip ? clip_patterns : image_patterns;
  for (const char** pattern = patterns; *pattern != nullptr; ++pattern) {
    gtk_file_filter_add_pattern(filter, *pattern);
    g_autofree gchar* uppercase = g_ascii_strup(*pattern, -1);
    gtk_file_filter_add_pattern(filter, uppercase);
  }
  // The chooser owns the initially floating filter reference.
  gtk_file_chooser_add_filter(chooser, filter);
  gtk_dialog_set_default_response(GTK_DIALOG(dialog), GTK_RESPONSE_ACCEPT);
  g_object_set_data_full(G_OBJECT(dialog), "eri-scene-picker-call",
                         g_object_ref(call), g_object_unref);
  g_signal_connect(dialog, "response", G_CALLBACK(scene_picker_response),
                    nullptr);
  g_signal_connect(dialog, "destroy", G_CALLBACK(scene_picker_destroyed),
                    nullptr);
  gtk_widget_show_all(dialog);
}

static void scene_parent_ref_free(gpointer data) {
  GWeakRef* parent_ref = static_cast<GWeakRef*>(data);
  g_weak_ref_clear(parent_ref);
  g_free(parent_ref);
}

static void scene_clipboard_call(FlMethodChannel* channel,
                                 FlMethodCall* call, gpointer user_data) {
  const gchar* method = fl_method_call_get_name(call);
  if (g_strcmp0(method, "pickImage") == 0 ||
      g_strcmp0(method, "pickClip") == 0) {
    scene_pick_file(call, static_cast<GWeakRef*>(user_data),
                    g_strcmp0(method, "pickClip") == 0);
    return;
  }
  if (g_strcmp0(method, "copyFrame") == 0) {
    FlValue* frame = fl_method_call_get_args(call);
    GtkClipboard* target = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
    if (target == nullptr || frame == nullptr ||
        fl_value_get_type(frame) != FL_VALUE_TYPE_UINT8_LIST ||
        fl_value_get_length(frame) == 0 ||
        fl_value_get_length(frame) > 4u * 1024u * 1024u) {
      fl_method_call_respond_error(call, "clipboard_unavailable", nullptr,
                                   nullptr, nullptr);
      return;
    }
    // The Dart side passes a single normalized PNG without original metadata.
    g_autoptr(GInputStream) input = g_memory_input_stream_new_from_data(
        fl_value_get_uint8_list(frame), fl_value_get_length(frame), nullptr);
    g_autoptr(GdkPixbuf) image = gdk_pixbuf_new_from_stream_at_scale(
        input, 960, 960, TRUE, nullptr, nullptr);
    if (image == nullptr) {
      fl_method_call_respond_error(call, "clipboard_unavailable", nullptr,
                                   nullptr, nullptr);
      return;
    }
    gtk_clipboard_set_image(target, image);
    fl_method_call_respond_success(call, nullptr, nullptr);
    return;
  }
  if (g_strcmp0(method, "readImage") != 0) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  GtkClipboard* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  if (clipboard == nullptr) {
    fl_method_call_respond_error(call, "clipboard_unavailable", nullptr,
                                 nullptr, nullptr);
    return;
  }
  gtk_clipboard_request_image(clipboard, scene_clipboard_received,
                              g_object_ref(call));
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
  eri_flutter_shutdown_observe_views();
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Flutter supplies its own title bar. Configure the native decoration
  // before the window is first mapped, including on Wayland and X11.
  gtk_window_set_title(window, "サメeri");
  gtk_window_set_decorated(window, FALSE);

  gtk_window_set_default_size(window, 1280, 720);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
#ifdef GDK_WINDOWING_X11
  if (GDK_IS_X11_DISPLAY(gtk_widget_get_display(GTK_WIDGET(window)))) {
    // X11 and XWayland use GTK to present Flutter's frames. Keep Dart UI
    // work off that thread and allow either change to be reverted separately.
    const bool impeller =
        g_strcmp0(g_getenv("SAMEERI_X11_RENDERER"), "impeller") == 0;
    const bool shared =
        g_strcmp0(g_getenv("SAMEERI_X11_UI_THREAD"), "shared") == 0;
    fl_dart_project_set_enable_impeller(project, impeller);
    fl_dart_project_set_ui_thread_policy(
        project, shared ? FL_UI_THREAD_POLICY_RUN_ON_PLATFORM_THREAD
                        : FL_UI_THREAD_POLICY_RUN_ON_SEPARATE_THREAD);
    g_message("ERI X11 renderer: %s", impeller ? "Impeller" : "Skia");
    g_message("ERI X11 UI: %s thread", shared ? "shared" : "separate");
  }
#endif
  fl_dart_project_set_dart_entrypoint_arguments(project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  eri_flutter_shutdown_track_view(view);
  gtk_widget_show(GTK_WIDGET(view));
  GtkWidget* overlay = gtk_overlay_new();
  gtk_container_add(GTK_CONTAINER(overlay), GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), overlay);
  gtk_widget_show(overlay);
  RegisterEpisodeWeb(view, GTK_OVERLAY(overlay));
  RegisterSceneSearch(view, GTK_OVERLAY(overlay));

  // Keep the normal GTK mapping lifecycle so the Flutter engine can render.
  // Do not wait for a Dart frame from an unmapped GTK window.
  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* clipboard_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "sameeri/anime_scene_clipboard", FL_METHOD_CODEC(codec));
  GWeakRef* scene_parent_ref = g_new0(GWeakRef, 1);
  g_weak_ref_init(scene_parent_ref, G_OBJECT(window));
  fl_method_channel_set_method_call_handler(clipboard_channel,
      scene_clipboard_call, scene_parent_ref, scene_parent_ref_free);
  g_object_set_data_full(G_OBJECT(view), "eri-scene-clipboard", clipboard_channel,
                         g_object_unref);
  gtk_widget_show(GTK_WIDGET(window));

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application, gchar*** arguments, int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
     g_warning("Failed to register: %s", error->message);
     *exit_status = 1;
     return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line = my_application_local_command_line;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID,
                                     "flags", G_APPLICATION_NON_UNIQUE,
                                     nullptr));
}

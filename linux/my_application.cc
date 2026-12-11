#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Explicit read-only clipboard action. GTK negotiates the native image
// format; no text, URLs, files or other clipboard data are requested.
static void scene_clipboard_received(GtkClipboard* clipboard,
                                     GdkPixbuf* pixbuf, gpointer data) {
  FlMethodCall* call = FL_METHOD_CALL(data);
  g_autoptr(FlValue) result = nullptr;
  if (pixbuf != nullptr) {
    const gint64 width = gdk_pixbuf_get_width(pixbuf);
    const gint64 height = gdk_pixbuf_get_height(pixbuf);
    if (width > 0 && height > 0 && width <= 16384 && height <= 16384 &&
        width * height <= 32000000) {
      gchar* bytes = nullptr;
      gsize length = 0;
      g_autoptr(GError) error = nullptr;
      if (gdk_pixbuf_save_to_buffer(pixbuf, &bytes, &length, "png", &error,
                                    nullptr) &&
          length > 0 && length <= 24u * 1024u * 1024u) {
        result = fl_value_new_uint8_list(
            reinterpret_cast<const uint8_t*>(bytes), length);
      }
      g_free(bytes);
    }
  }
  if (result == nullptr) result = fl_value_new_null();
  fl_method_call_respond_success(call, result, nullptr);
  g_object_unref(call);
}

static void scene_clipboard_call(FlMethodChannel* channel,
                                 FlMethodCall* call, gpointer user_data) {
  if (g_strcmp0(fl_method_call_get_name(call), "readImage") != 0) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  GtkClipboard* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  if (clipboard == nullptr) {
    fl_method_call_respond_success(call, nullptr, nullptr);
    return;
  }
  gtk_clipboard_request_image(clipboard, scene_clipboard_received,
                              g_object_ref(call));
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
  fl_dart_project_set_dart_entrypoint_arguments(project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Keep the normal GTK mapping lifecycle so the Flutter engine can render.
  // Do not wait for a Dart frame from an unmapped GTK window.
  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* clipboard_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "sameeri/anime_scene_clipboard", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(clipboard_channel,
      scene_clipboard_call, nullptr, nullptr);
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

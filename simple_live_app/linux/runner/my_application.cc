#include "my_application.h"

#include <cstring>
#include <string>

#include <flutter_linux/flutter_linux.h>
// After the C++ headers: Xlib defines macros such as None and Status.
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"
#include "web_login.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  // simple_live/open_link: links dropped onto the window go to Dart
  // (lib/services/open_link_service.dart, method "open").
  FlMethodChannel* link_channel;
  // simple_live/desktop_shortcuts: the quick-mute global hot key
  // (lib/app/desktop_shortcuts.dart: registerHotKey / unregisterHotKey, and
  // "hotKey" back to Dart when it is pressed).
  FlMethodChannel* shortcut_channel;
  // simple_live/web_login: web logins in a WebKitGTK window (web_login.cc).
  FlMethodChannel* web_login_channel;
  // The grabbed X11 key code, 0 when none.
  int hot_key_code;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// The folder the executable is in, or an empty string.
static std::string executable_dir() {
  g_autofree gchar* exe = g_file_read_link("/proc/self/exe", nullptr);
  if (exe == nullptr) {
    return std::string();
  }
  g_autofree gchar* dir = g_path_get_dirname(exe);
  return std::string(dir);
}

// The window icon: the logo in the bundled Flutter assets. The desktop entry
// written by lib/app/linux_desktop_entry.dart points at the same file.
static void set_window_icon(GtkWindow* window) {
  std::string dir = executable_dir();
  if (dir.empty()) {
    return;
  }
  g_autofree gchar* icon =
      g_build_filename(dir.c_str(), "data", "flutter_assets", "assets",
                       "images", "logo.png", nullptr);
  if (g_file_test(icon, G_FILE_TEST_EXISTS)) {
    gtk_window_set_icon_from_file(window, icon, nullptr);
  }
}

// Text or links dropped onto the window: handed to Dart, which opens the room
// in a link (or says it does not know the link).
static void drag_data_received_cb(GtkWidget* widget, GdkDragContext* context,
                                  gint x, gint y, GtkSelectionData* data,
                                  guint info, guint time, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (self->link_channel == nullptr || data == nullptr) {
    return;
  }
  std::string text;
  gchar** uris = gtk_selection_data_get_uris(data);
  if (uris != nullptr) {
    for (gchar** uri = uris; *uri != nullptr; uri++) {
      if (!text.empty()) {
        text += "\n";
      }
      text += *uri;
    }
    g_strfreev(uris);
  } else {
    guchar* plain = gtk_selection_data_get_text(data);
    if (plain != nullptr) {
      text = reinterpret_cast<const char*>(plain);
      g_free(plain);
    }
  }
  if (text.empty() || text.size() > 32 * 1024) {
    return;
  }
  g_autoptr(FlValue) value = fl_value_new_string(text.c_str());
  fl_method_channel_invoke_method(self->link_channel, "open", value, nullptr,
                                  nullptr, nullptr);
}

static void set_up_drop(MyApplication* self, GtkWindow* window) {
  static const GtkTargetEntry kDropTargets[] = {
      {const_cast<gchar*>("text/uri-list"), 0, 0},
      {const_cast<gchar*>("UTF8_STRING"), 0, 1},
      {const_cast<gchar*>("text/plain;charset=utf-8"), 0, 1},
      {const_cast<gchar*>("text/plain"), 0, 1},
  };
  gtk_drag_dest_set(GTK_WIDGET(window), GTK_DEST_DEFAULT_ALL, kDropTargets,
                    G_N_ELEMENTS(kDropTargets),
                    static_cast<GdkDragAction>(GDK_ACTION_COPY |
                                               GDK_ACTION_LINK |
                                               GDK_ACTION_MOVE));
  g_signal_connect(window, "drag-data-received",
                   G_CALLBACK(drag_data_received_cb), self);
}

#ifdef GDK_WINDOWING_X11
// Grab the key with Caps Lock and Num Lock on or off as well.
static const unsigned int kLockMasks[] = {0, LockMask, Mod2Mask,
                                          LockMask | Mod2Mask};

static GdkFilterReturn hot_key_filter(GdkXEvent* xevent, GdkEvent* event,
                                      gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  XEvent* ev = static_cast<XEvent*>(xevent);
  if (ev->type == KeyPress && self->hot_key_code != 0 &&
      static_cast<int>(ev->xkey.keycode) == self->hot_key_code) {
    if (self->shortcut_channel != nullptr) {
      fl_method_channel_invoke_method(self->shortcut_channel, "hotKey",
                                      nullptr, nullptr, nullptr, nullptr);
    }
    return GDK_FILTER_REMOVE;
  }
  return GDK_FILTER_CONTINUE;
}
#endif

static void unregister_hot_key(MyApplication* self) {
#ifdef GDK_WINDOWING_X11
  if (self->hot_key_code == 0) {
    return;
  }
  GdkDisplay* display = gdk_display_get_default();
  if (display != nullptr && GDK_IS_X11_DISPLAY(display)) {
    Display* xdisplay = GDK_DISPLAY_XDISPLAY(display);
    Window root = DefaultRootWindow(xdisplay);
    gdk_x11_display_error_trap_push(display);
    for (unsigned int mask : kLockMasks) {
      XUngrabKey(xdisplay, self->hot_key_code, mask, root);
    }
    gdk_display_flush(display);
    gdk_x11_display_error_trap_pop_ignored(display);
    gdk_window_remove_filter(gdk_get_default_root_window(), hot_key_filter,
                             self);
  }
  self->hot_key_code = 0;
#endif
}

// keysym: the X11 key symbol (a GDK key value). TRUE when the key is grabbed.
// Only on X11: Wayland has no global hot keys for applications (the windows
// still come back when the program is opened again).
static gboolean register_hot_key(MyApplication* self, gint64 keysym) {
  unregister_hot_key(self);
#ifdef GDK_WINDOWING_X11
  GdkDisplay* display = gdk_display_get_default();
  if (keysym <= 0 || display == nullptr || !GDK_IS_X11_DISPLAY(display)) {
    return FALSE;
  }
  Display* xdisplay = GDK_DISPLAY_XDISPLAY(display);
  KeyCode code = XKeysymToKeycode(xdisplay, static_cast<KeySym>(keysym));
  if (code == 0) {
    return FALSE;
  }
  Window root = DefaultRootWindow(xdisplay);
  gdk_x11_display_error_trap_push(display);
  for (unsigned int mask : kLockMasks) {
    XGrabKey(xdisplay, code, mask, root, False, GrabModeAsync, GrabModeAsync);
  }
  gdk_display_flush(display);
  if (gdk_x11_display_error_trap_pop(display) != 0) {
    // Another program holds the key.
    gdk_x11_display_error_trap_push(display);
    for (unsigned int mask : kLockMasks) {
      XUngrabKey(xdisplay, code, mask, root);
    }
    gdk_display_flush(display);
    gdk_x11_display_error_trap_pop_ignored(display);
    return FALSE;
  }
  self->hot_key_code = code;
  gdk_window_add_filter(gdk_get_default_root_window(), hot_key_filter, self);
  return TRUE;
#else
  return FALSE;
#endif
}

static void shortcut_method_cb(FlMethodChannel* channel,
                               FlMethodCall* method_call, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (strcmp(method, "registerHotKey") == 0) {
    // Arguments: {"vk": X11 key symbol}. Answers whether it got grabbed.
    FlValue* args = fl_method_call_get_args(method_call);
    gint64 key = 0;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* vk = fl_value_lookup_string(args, "vk");
      if (vk != nullptr && fl_value_get_type(vk) == FL_VALUE_TYPE_INT) {
        key = fl_value_get_int(vk);
      }
    }
    g_autoptr(FlValue) result = fl_value_new_bool(register_hot_key(self, key));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (strcmp(method, "unregisterHotKey") == 0) {
    unregister_hot_key(self);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (strcmp(method, "setCapture") == 0) {
    // The Windows runner takes keys away from the input method here; GTK
    // already hands the keys to Flutter when no text field has focus.
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}

static void set_up_channels(MyApplication* self, FlView* view) {
  FlBinaryMessenger* messenger =
      fl_engine_get_binary_messenger(fl_view_get_engine(view));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->link_channel = fl_method_channel_new(messenger, "simple_live/open_link",
                                             FL_METHOD_CODEC(codec));
  self->shortcut_channel = fl_method_channel_new(
      messenger, "simple_live/desktop_shortcuts", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->shortcut_channel, shortcut_method_cb, self, nullptr);
  self->web_login_channel = web_login_channel_new(
      messenger, GTK_WINDOW(gtk_widget_get_toplevel(GTK_WIDGET(view))));
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Use a header bar when running in GNOME as this is the common style used
  // by applications and is the setup most users will be using (e.g. Ubuntu
  // desktop).
  // If running on X and not using GNOME then just use a traditional title bar
  // in case the window manager does more exotic layout, e.g. tiling.
  // If running on Wayland assume the header bar will work (may need changing
  // if future cases occur).
  gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      use_header_bar = FALSE;
    }
  }
#endif
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "Simple Live N");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "Simple Live N");
  }

  gtk_window_set_default_size(window, 1280, 720);
  set_window_icon(window);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  set_up_channels(self, view);
  set_up_drop(self, window);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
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

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  unregister_hot_key(self);
  web_login_close();

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_object(&self->link_channel);
  g_clear_object(&self->shortcut_channel);
  g_clear_object(&self->web_login_channel);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  // NON_UNIQUE: every start is its own process. A second start hands its link
  // to the running main window and exits (Dart: OpenLinkService), and the
  // multi-window feature starts one process per window.
  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}

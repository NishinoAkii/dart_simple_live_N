#include "web_login.h"

#include <dlfcn.h>

#include <cstring>

namespace {

// The few WebKitGTK and libsoup functions used, looked up at run time.
// WebKit objects are passed around as plain pointers.
typedef GtkWidget* (*WebViewNewFn)();
typedef void (*LoadUriFn)(gpointer web_view, const gchar* uri);
typedef gpointer (*GetSettingsFn)(gpointer web_view);
typedef void (*SetUserAgentFn)(gpointer settings, const gchar* user_agent);
typedef gpointer (*GetContextFn)(gpointer web_view);
typedef gpointer (*GetCookieManagerFn)(gpointer context);
typedef void (*GetCookiesFn)(gpointer manager, const gchar* uri,
                             GCancellable* cancellable,
                             GAsyncReadyCallback callback, gpointer user_data);
typedef GList* (*GetCookiesFinishFn)(gpointer manager, GAsyncResult* result,
                                     GError** error);
typedef const char* (*CookieTextFn)(gpointer cookie);
typedef void (*CookieFreeFn)(gpointer cookie);

struct WebKit {
  bool tried = false;
  bool ok = false;
  WebViewNewFn web_view_new = nullptr;
  LoadUriFn load_uri = nullptr;
  GetSettingsFn get_settings = nullptr;
  SetUserAgentFn set_user_agent = nullptr;
  GetContextFn get_context = nullptr;
  GetCookieManagerFn get_cookie_manager = nullptr;
  GetCookiesFn get_cookies = nullptr;
  GetCookiesFinishFn get_cookies_finish = nullptr;
  CookieTextFn cookie_name = nullptr;
  CookieTextFn cookie_value = nullptr;
  CookieFreeFn cookie_free = nullptr;
};

WebKit webkit;

struct LoginWindow {
  FlMethodChannel* channel = nullptr;  // not owned
  GtkWindow* parent = nullptr;         // not owned
  GtkWidget* window = nullptr;
  GtkWidget* view = nullptr;
  // Closed from Dart: do not report "closed" back.
  bool closing_from_dart = false;
};

LoginWindow login;

template <typename T>
T lookup(void* handle, const char* name) {
  return reinterpret_cast<T>(dlsym(handle, name));
}

bool load_webkit() {
  if (webkit.tried) {
    return webkit.ok;
  }
  webkit.tried = true;
  // Only the GTK 3 builds: the runner is GTK 3 (webkitgtk-6.0 is GTK 4).
  // libsoup comes with it (3.0 for 4.1, 2.4 for 4.0); dlsym on the WebKit
  // handle also searches its dependencies.
  const char* names[] = {"libwebkit2gtk-4.1.so.0", "libwebkit2gtk-4.0.so.37"};
  void* handle = nullptr;
  for (const char* name : names) {
    handle = dlopen(name, RTLD_NOW | RTLD_LOCAL);
    if (handle != nullptr) {
      break;
    }
  }
  if (handle == nullptr) {
    return false;
  }
  webkit.web_view_new = lookup<WebViewNewFn>(handle, "webkit_web_view_new");
  webkit.load_uri = lookup<LoadUriFn>(handle, "webkit_web_view_load_uri");
  webkit.get_settings =
      lookup<GetSettingsFn>(handle, "webkit_web_view_get_settings");
  webkit.set_user_agent =
      lookup<SetUserAgentFn>(handle, "webkit_settings_set_user_agent");
  webkit.get_context =
      lookup<GetContextFn>(handle, "webkit_web_view_get_context");
  webkit.get_cookie_manager = lookup<GetCookieManagerFn>(
      handle, "webkit_web_context_get_cookie_manager");
  webkit.get_cookies =
      lookup<GetCookiesFn>(handle, "webkit_cookie_manager_get_cookies");
  webkit.get_cookies_finish = lookup<GetCookiesFinishFn>(
      handle, "webkit_cookie_manager_get_cookies_finish");
  webkit.cookie_name = lookup<CookieTextFn>(handle, "soup_cookie_get_name");
  webkit.cookie_value = lookup<CookieTextFn>(handle, "soup_cookie_get_value");
  webkit.cookie_free = lookup<CookieFreeFn>(handle, "soup_cookie_free");
  webkit.ok = webkit.web_view_new != nullptr && webkit.load_uri != nullptr &&
              webkit.get_settings != nullptr &&
              webkit.set_user_agent != nullptr &&
              webkit.get_context != nullptr &&
              webkit.get_cookie_manager != nullptr &&
              webkit.get_cookies != nullptr &&
              webkit.get_cookies_finish != nullptr &&
              webkit.cookie_name != nullptr && webkit.cookie_value != nullptr &&
              webkit.cookie_free != nullptr;
  return webkit.ok;
}

const gchar* string_arg(FlValue* args, const char* key) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return nullptr;
  }
  FlValue* value = fl_value_lookup_string(args, key);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) {
    return nullptr;
  }
  return fl_value_get_string(value);
}

void window_destroyed_cb(GtkWidget* widget, gpointer user_data) {
  if (login.window != widget) {
    return;
  }
  login.window = nullptr;
  login.view = nullptr;
  if (!login.closing_from_dart && login.channel != nullptr) {
    fl_method_channel_invoke_method(login.channel, "closed", nullptr, nullptr,
                                    nullptr, nullptr);
  }
}

void close_window(bool from_dart) {
  if (login.window == nullptr) {
    return;
  }
  login.closing_from_dart = from_dart;
  gtk_widget_destroy(login.window);
  login.closing_from_dart = false;
}

bool open_window(const gchar* url, const gchar* user_agent,
                 const gchar* title) {
  if (url == nullptr || !load_webkit()) {
    return false;
  }
  close_window(true);
  GtkWidget* window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  gtk_window_set_title(GTK_WINDOW(window),
                       title != nullptr ? title : "Simple Live N");
  gtk_window_set_default_size(GTK_WINDOW(window), 1000, 760);
  if (login.parent != nullptr) {
    gtk_window_set_transient_for(GTK_WINDOW(window), login.parent);
  }
  GtkWidget* view = webkit.web_view_new();
  if (view == nullptr) {
    gtk_widget_destroy(window);
    return false;
  }
  if (user_agent != nullptr && user_agent[0] != '\0') {
    webkit.set_user_agent(webkit.get_settings(view), user_agent);
  }
  gtk_container_add(GTK_CONTAINER(window), view);
  login.window = window;
  login.view = view;
  g_signal_connect(window, "destroy", G_CALLBACK(window_destroyed_cb),
                   nullptr);
  webkit.load_uri(view, url);
  gtk_widget_show_all(window);
  gtk_window_present(GTK_WINDOW(window));
  return true;
}

struct CookieRequest {
  FlMethodCall* call;
  gpointer manager;
};

void cookies_ready_cb(GObject* source, GAsyncResult* result,
                      gpointer user_data) {
  CookieRequest* request = static_cast<CookieRequest*>(user_data);
  g_autoptr(FlValue) list = fl_value_new_list();
  GError* error = nullptr;
  GList* cookies =
      webkit.get_cookies_finish(request->manager, result, &error);
  for (GList* item = cookies; item != nullptr; item = item->next) {
    const char* name = webkit.cookie_name(item->data);
    const char* value = webkit.cookie_value(item->data);
    FlValue* entry = fl_value_new_map();
    fl_value_set_string_take(entry, "name",
                             fl_value_new_string(name != nullptr ? name : ""));
    fl_value_set_string_take(
        entry, "value", fl_value_new_string(value != nullptr ? value : ""));
    fl_value_append_take(list, entry);
    webkit.cookie_free(item->data);
  }
  g_list_free(cookies);
  g_clear_error(&error);
  fl_method_call_respond_success(request->call, list, nullptr);
  g_object_unref(request->call);
  g_object_unref(G_OBJECT(request->manager));
  g_free(request);
}

void read_cookies(FlMethodCall* method_call, const gchar* url) {
  if (url == nullptr || login.view == nullptr || !webkit.ok) {
    g_autoptr(FlValue) empty = fl_value_new_list();
    fl_method_call_respond_success(method_call, empty, nullptr);
    return;
  }
  gpointer manager =
      webkit.get_cookie_manager(webkit.get_context(login.view));
  CookieRequest* request = g_new0(CookieRequest, 1);
  request->call = FL_METHOD_CALL(g_object_ref(method_call));
  // Kept alive until the answer comes, even if the window closes meanwhile.
  request->manager = g_object_ref(G_OBJECT(manager));
  webkit.get_cookies(manager, url, nullptr, cookies_ready_cb, request);
}

void method_call_cb(FlMethodChannel* channel, FlMethodCall* method_call,
                    gpointer user_data) {
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  if (strcmp(method, "available") == 0) {
    g_autoptr(FlValue) result = fl_value_new_bool(load_webkit());
    fl_method_call_respond_success(method_call, result, nullptr);
  } else if (strcmp(method, "open") == 0) {
    g_autoptr(FlValue) result = fl_value_new_bool(
        open_window(string_arg(args, "url"), string_arg(args, "userAgent"),
                    string_arg(args, "title")));
    fl_method_call_respond_success(method_call, result, nullptr);
  } else if (strcmp(method, "cookies") == 0) {
    read_cookies(method_call, string_arg(args, "url"));
  } else if (strcmp(method, "close") == 0) {
    close_window(true);
    fl_method_call_respond_success(method_call, nullptr, nullptr);
  } else {
    fl_method_call_respond_not_implemented(method_call, nullptr);
  }
}

}  // namespace

FlMethodChannel* web_login_channel_new(FlBinaryMessenger* messenger,
                                       GtkWindow* parent) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* channel = fl_method_channel_new(
      messenger, "simple_live/web_login", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, method_call_cb, nullptr,
                                            nullptr);
  login.channel = channel;
  login.parent = parent;
  return channel;
}

void web_login_close() {
  close_window(true);
  login.channel = nullptr;
}

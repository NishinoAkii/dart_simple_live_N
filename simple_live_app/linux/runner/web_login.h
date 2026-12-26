#ifndef RUNNER_WEB_LOGIN_H_
#define RUNNER_WEB_LOGIN_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// simple_live/web_login (lib/app/linux_web_login.dart). flutter_inappwebview
// has no Linux build, so the web logins (Huya, Twitch, Kick, YouTube, live
// sources) open the page in a separate window with the system WebKitGTK and
// read the cookies from WebKit's cookie manager.
//
// WebKitGTK is loaded at run time (dlopen), so the app still starts and works
// without it; only the web logins are unavailable then. Methods:
// - available -> bool: the GTK 3 WebKitGTK (4.1 or 4.0) can be loaded;
// - open {url, userAgent, title} -> bool: opens (or replaces) the login window;
// - cookies {url} -> [{name, value}]: the cookies WebKit would send to url,
//   HttpOnly ones included; an empty list when no window is open;
// - close: closes the login window.
// When the user closes the window, "closed" is sent to Dart.
FlMethodChannel* web_login_channel_new(FlBinaryMessenger* messenger,
                                       GtkWindow* parent);

// Closes the login window, if open (on shutdown).
void web_login_close();

#endif  // RUNNER_WEB_LOGIN_H_

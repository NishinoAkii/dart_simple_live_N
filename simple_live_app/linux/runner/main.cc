#include "my_application.h"

// The GPU preference in the desktop settings page (GpuPreferenceSetting in
// Dart) is written to gpu_preference.txt in the app data folder
// (~/.local/share/<APPLICATION_ID>, the folder path_provider uses) and read
// here, before GTK opens the display, so it takes effect on the next start.
// "high_performance" asks Mesa (DRI_PRIME) and, when the NVIDIA driver is
// loaded, NVIDIA's PRIME render offload for the discrete GPU; "low_power"
// keeps Mesa on the default one. Variables the user set already win.
// The app data folder the way path_provider_linux picks it: <data>/<APPLICATION_ID>,
// or the older <data>/<executable name> when only that one exists.
static gchar* app_data_dir() {
  gchar* dir = g_build_filename(g_get_user_data_dir(), APPLICATION_ID, nullptr);
  if (g_file_test(dir, G_FILE_TEST_IS_DIR)) {
    return dir;
  }
  g_autofree gchar* exe = g_file_read_link("/proc/self/exe", nullptr);
  if (exe != nullptr) {
    g_autofree gchar* name = g_path_get_basename(exe);
    g_autofree gchar* legacy =
        g_build_filename(g_get_user_data_dir(), name, nullptr);
    if (g_file_test(legacy, G_FILE_TEST_IS_DIR)) {
      g_free(dir);
      return g_steal_pointer(&legacy);
    }
  }
  return dir;
}

static void apply_gpu_preference() {
  g_autofree gchar* dir = app_data_dir();
  g_autofree gchar* path =
      g_build_filename(dir, "gpu_preference.txt", nullptr);
  g_autofree gchar* text = nullptr;
  if (!g_file_get_contents(path, &text, nullptr, nullptr) || text == nullptr) {
    return;
  }
  g_strstrip(text);
  if (g_strcmp0(text, "high_performance") == 0) {
    g_setenv("DRI_PRIME", "1", FALSE);
    if (g_file_test("/proc/driver/nvidia/version", G_FILE_TEST_EXISTS)) {
      g_setenv("__NV_PRIME_RENDER_OFFLOAD", "1", FALSE);
      g_setenv("__GLX_VENDOR_LIBRARY_NAME", "nvidia", FALSE);
      g_setenv("__VK_LAYER_NV_optimus", "NVIDIA_only", FALSE);
    }
  } else if (g_strcmp0(text, "low_power") == 0) {
    g_setenv("DRI_PRIME", "0", FALSE);
  }
}

int main(int argc, char** argv) {
  // Prefer X11 (XWayland under a Wayland session): placing windows (multi-window,
  // remembered positions), keeping a window on top and the quick-mute hot key
  // only work there. SIMPLE_LIVE_WAYLAND=1 keeps GTK's own choice.
  if (g_getenv("SIMPLE_LIVE_WAYLAND") == nullptr) {
    gdk_set_allowed_backends("x11,wayland");
  }
  apply_gpu_preference();

  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}

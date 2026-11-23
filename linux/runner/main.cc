#include "my_application.h"

int main(int argc, char** argv) {
  // GTK 3's Wayland backend reads the 'antialiasing' key from
  // org.gnome.settings-daemon.plugins.xsettings, which GNOME 50 removed,
  // so GLib aborts at startup. Default to the X11 backend (XWayland) unless
  // the user has explicitly chosen a backend.
  g_setenv("GDK_BACKEND", "x11", FALSE);

  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}

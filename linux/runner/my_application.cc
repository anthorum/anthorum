#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Sets the window icon from data/tylog.png next to the binary (the bundle
// layout), falling back to the themed icon named after the application ID,
// which an installed .desktop entry provides.
static void set_window_icon(GtkWindow* window) {
  gtk_window_set_default_icon_name(APPLICATION_ID);
  g_autofree gchar* exe = g_file_read_link("/proc/self/exe", nullptr);
  if (exe == nullptr) return;
  g_autofree gchar* dir = g_path_get_dirname(exe);
  g_autofree gchar* icon = g_build_filename(dir, "data", "tylog.png", nullptr);
  g_autoptr(GError) error = nullptr;
  if (!gtk_window_set_icon_from_file(window, icon, &error)) {
    g_warning("No window icon at %s: %s", icon, error->message);
  }
}

// Prints what GTK gives the Flutter view (TYLOG_GTK lines on stdout), to set
// against Dart's TYLOG_STARTUP view-metrics lines. MX Linux 25 / Xfce drew the
// UI into the bottom-left quarter while GTK allocated the whole window.
static void log_view_geometry(const char* reason, GtkWidget* view) {
  static int left = 40;
  if (left <= 0) return;
  left--;
  GtkAllocation allocation;
  gtk_widget_get_allocation(view, &allocation);
  GtkWidget* toplevel = gtk_widget_get_toplevel(view);
  GdkWindow* gdk_window = gtk_widget_get_window(toplevel);
  int window_width = -1, window_height = -1;
  if (gdk_window != nullptr) {
    window_width = gdk_window_get_width(gdk_window);
    window_height = gdk_window_get_height(gdk_window);
  }
  GdkMonitor* monitor =
      gdk_window != nullptr
          ? gdk_display_get_monitor_at_window(gtk_widget_get_display(view),
                                              gdk_window)
          : nullptr;
  GdkRectangle geometry = {0, 0, -1, -1};
  int monitor_scale = -1;
  if (monitor != nullptr) {
    gdk_monitor_get_geometry(monitor, &geometry);
    monitor_scale = gdk_monitor_get_scale_factor(monitor);
  }
  g_print(
      "TYLOG_GTK %s view=%dx%d scale=%d window=%dx%d mapped=%d "
      "monitor=%dx%d monitor_scale=%d GDK_SCALE=%s GDK_DPI_SCALE=%s\n",
      reason, allocation.width, allocation.height,
      gtk_widget_get_scale_factor(view), window_width, window_height,
      gtk_widget_get_mapped(toplevel), geometry.width, geometry.height,
      monitor_scale, g_getenv("GDK_SCALE"), g_getenv("GDK_DPI_SCALE"));
  fflush(stdout);
}

static void size_allocate_cb(GtkWidget* view, GdkRectangle*, gpointer) {
  log_view_geometry("size-allocate", view);
}

static void map_cb(GtkWidget* window, gpointer view) {
  log_view_geometry("map", GTK_WIDGET(view));
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  log_view_geometry("first-frame", GTK_WIDGET(view));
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
    gtk_header_bar_set_title(header_bar, "TyLog");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "TyLog");
  }

  gtk_window_set_default_size(window, 1280, 720);
  set_window_icon(window);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);
  // Impeller's OpenGL backend (Flutter 3.50) drew into the bottom-left
  // quarter of the window on MX Linux 23 / Xfce / X11, with NVIDIA and with
  // software GL alike: Dart got half the window's size. Use Skia unless
  // TYLOG_IMPELLER=1 asks for Impeller (to re-test after a Flutter upgrade).
  fl_dart_project_set_enable_impeller(
      project, g_strcmp0(g_getenv("TYLOG_IMPELLER"), "1") == 0);

#ifdef GDK_WINDOWING_X11
  // On X11 the OpenGL renderer (Skia and Impeller alike, Flutter 3.50) drew
  // only the bottom-left quarter of the window on MX Linux / Xfce, with NVIDIA
  // and with Mesa software GL. Flutter's software renderer fills the window,
  // so use it on X11 unless FLUTTER_LINUX_RENDERER is already set
  // (FLUTTER_LINUX_RENDERER=opengl re-tests the GL path). Wayland keeps the
  // GL subsurface renderer, which this bug does not affect.
  if (GDK_IS_X11_DISPLAY(gtk_widget_get_display(GTK_WIDGET(window))) &&
      g_getenv("FLUTTER_LINUX_RENDERER") == nullptr) {
    g_setenv("FLUTTER_LINUX_RENDERER", "software", FALSE);
  }
#endif

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  g_signal_connect(view, "size-allocate", G_CALLBACK(size_allocate_cb),
                   nullptr);
  g_signal_connect(window, "map", G_CALLBACK(map_cb), view);
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);

  // Show the window now, as Flutter's template did before 3.24, rather than
  // realizing it hidden and showing it on the first frame: on MX Linux 25 /
  // Xfce the hidden realize left Flutter drawing into the bottom-left quarter.
  // TYLOG_SHOW_ON_FIRST_FRAME=1 restores the template's order to compare.
  if (g_strcmp0(g_getenv("TYLOG_SHOW_ON_FIRST_FRAME"), "1") == 0) {
    // Requires the view to be realized so we can start rendering.
    gtk_widget_realize(GTK_WIDGET(view));
  } else {
    gtk_widget_show(GTK_WIDGET(window));
  }

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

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
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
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

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}

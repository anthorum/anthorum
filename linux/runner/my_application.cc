#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <string.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  // Tray icon (Xfce's status tray and other XEmbed trays): closing the window
  // hides it and Anthorum keeps syncing and processing in the background.
  GtkStatusIcon* tray;
  GtkWidget* tray_menu;
  // Set by the tray's Quit item so the next close really exits.
  gboolean quitting;
  // Started at login (--hidden, lib/login_start.dart): stay in the tray.
  gboolean start_hidden;
  guint tray_wait_seconds;
  // Paths a second start handed over (a double-clicked .anthorumshare), kept
  // until Dart drains them over `org.anthorum.app/open` (lib/open_requests.dart).
  GPtrArray* pending_files;
  FlMethodChannel* open_channel;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// data/anthorum.png next to the binary (the bundle layout), or nullptr.
static gchar* bundle_icon_path() {
  g_autofree gchar* exe = g_file_read_link("/proc/self/exe", nullptr);
  if (exe == nullptr) return nullptr;
  g_autofree gchar* dir = g_path_get_dirname(exe);
  return g_build_filename(dir, "data", "anthorum.png", nullptr);
}

// Sets the window icon from the bundle's anthorum.png, falling back to the
// themed icon named after the application ID, which an installed .desktop
// entry provides.
static void set_window_icon(GtkWindow* window) {
  gtk_window_set_default_icon_name(APPLICATION_ID);
  g_autofree gchar* icon = bundle_icon_path();
  if (icon == nullptr) return;
  g_autoptr(GError) error = nullptr;
  if (!gtk_window_set_icon_from_file(window, icon, &error)) {
    g_warning("No window icon at %s: %s", icon, error->message);
  }
}

static void show_main_window(MyApplication* self) {
  if (self->window == nullptr) return;
  gtk_widget_show(GTK_WIDGET(self->window));
  gtk_window_present(self->window);
}

static void tray_open_cb(GtkMenuItem*, gpointer user_data) {
  show_main_window(MY_APPLICATION(user_data));
}

static void tray_quit_cb(GtkMenuItem*, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  self->quitting = TRUE;
  // Through the close request so Flutter asks Dart to shut down first.
  if (self->window != nullptr) gtk_window_close(self->window);
}

// GtkStatusIcon is deprecated in GTK 3 but is what Xfce's status tray (and
// other XEmbed trays) shows without an extra library such as
// libayatana-appindicator. Where no tray takes it (GNOME, Wayland), closing
// the window quits as before.
G_GNUC_BEGIN_IGNORE_DEPRECATIONS
static void tray_activate_cb(GtkStatusIcon*, gpointer user_data) {
  show_main_window(MY_APPLICATION(user_data));
}

static void tray_popup_cb(GtkStatusIcon* icon, guint button, guint time,
                          gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  gtk_menu_popup(GTK_MENU(self->tray_menu), nullptr, nullptr,
                 gtk_status_icon_position_menu, icon, button, time);
}

static void add_tray_icon(MyApplication* self) {
  g_autofree gchar* icon = bundle_icon_path();
  if (icon != nullptr && g_file_test(icon, G_FILE_TEST_EXISTS)) {
    self->tray = gtk_status_icon_new_from_file(icon);
  } else {
    self->tray = gtk_status_icon_new_from_icon_name(APPLICATION_ID);
  }
  gtk_status_icon_set_tooltip_text(self->tray, "Anthorum");
  gtk_status_icon_set_title(self->tray, "Anthorum");

  self->tray_menu = gtk_menu_new();
  g_object_ref_sink(self->tray_menu);
  GtkWidget* open = gtk_menu_item_new_with_label("Open Anthorum");
  g_signal_connect(open, "activate", G_CALLBACK(tray_open_cb), self);
  GtkWidget* quit = gtk_menu_item_new_with_label("Quit Anthorum");
  g_signal_connect(quit, "activate", G_CALLBACK(tray_quit_cb), self);
  gtk_menu_shell_append(GTK_MENU_SHELL(self->tray_menu), open);
  gtk_menu_shell_append(GTK_MENU_SHELL(self->tray_menu),
                        gtk_separator_menu_item_new());
  gtk_menu_shell_append(GTK_MENU_SHELL(self->tray_menu), quit);
  gtk_widget_show_all(self->tray_menu);

  g_signal_connect(self->tray, "activate", G_CALLBACK(tray_activate_cb), self);
  g_signal_connect(self->tray, "popup-menu", G_CALLBACK(tray_popup_cb), self);
}

static gboolean tray_is_shown(MyApplication* self) {
  return self->tray != nullptr && gtk_status_icon_is_embedded(self->tray);
}
G_GNUC_END_IGNORE_DEPRECATIONS

// Closing the window hides it while a tray shows the icon; connected before
// the view is realized so it runs ahead of Flutter's own close handler.
static gboolean window_delete_cb(GtkWidget* window, GdkEvent*,
                                 gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (!self->quitting && tray_is_shown(self)) {
    gtk_widget_hide(window);
    return TRUE;
  }
  return FALSE;
}

static void open_method_cb(FlMethodChannel*, FlMethodCall* call,
                           gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (strcmp(fl_method_call_get_name(call), "pendingFiles") == 0) {
    g_autoptr(FlValue) list = fl_value_new_list();
    for (guint i = 0; i < self->pending_files->len; i++) {
      fl_value_append_take(
          list, fl_value_new_string(static_cast<const gchar*>(
                    g_ptr_array_index(self->pending_files, i))));
    }
    g_ptr_array_set_size(self->pending_files, 0);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(list));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(call, response, nullptr);
}

// Prints what GTK gives the Flutter view (ANTHORUM_GTK lines on stdout), to set
// against Dart's ANTHORUM_STARTUP view-metrics lines. MX Linux 25 / Xfce drew the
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
      "ANTHORUM_GTK %s view=%dx%d scale=%d window=%dx%d mapped=%d "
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

// A login start waits for the panel's tray to take the icon (the panel may
// start after Anthorum). No tray within 15 s: show the window after all.
static gboolean tray_wait_cb(gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (tray_is_shown(self)) return G_SOURCE_REMOVE;
  if (++self->tray_wait_seconds >= 15) {
    show_main_window(self);
    return G_SOURCE_REMOVE;
  }
  return G_SOURCE_CONTINUE;
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  log_view_geometry("first-frame", GTK_WIDGET(view));
  if (self->start_hidden) {
    if (!tray_is_shown(self)) g_timeout_add_seconds(1, tray_wait_cb, self);
    return;
  }
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  // A second start while Anthorum runs (often hidden in the tray) lands here in
  // the running copy: bring its window back instead of opening another.
  if (self->window != nullptr) {
    show_main_window(self);
    return;
  }
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->window = window;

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
    gtk_header_bar_set_title(header_bar, "Anthorum");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "Anthorum");
  }

  gtk_window_set_default_size(window, 1280, 720);
  set_window_icon(window);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);
#ifdef GDK_WINDOWING_X11
  // On X11 the OpenGL renderer (Skia and Impeller alike, Flutter 3.50) drew
  // only the bottom-left quarter of the window on MX Linux / Xfce, with NVIDIA
  // and with Mesa software GL; a stock `flutter create` app does the same.
  // Flutter's software renderer fills the window, so use it on X11 unless
  // FLUTTER_LINUX_RENDERER is already set (FLUTTER_LINUX_RENDERER=opengl
  // re-tests the GL path). Wayland keeps the GL subsurface renderer, which
  // this bug does not affect.
  if (GDK_IS_X11_DISPLAY(gtk_widget_get_display(GTK_WIDGET(window))) &&
      g_getenv("FLUTTER_LINUX_RENDERER") == nullptr) {
    g_setenv("FLUTTER_LINUX_RENDERER", "software", FALSE);
  }
#endif

  // Skia unless ANTHORUM_IMPELLER=1 asks for Impeller (to re-test after a
  // Flutter upgrade). The software renderer always needs Skia: with Impeller
  // on it aborts at the first text ("Impeller DlText cannot be drawn to a
  // Skia canvas"), so ANTHORUM_IMPELLER=1 only applies to the GL renderer.
  gboolean software =
      g_strcmp0(g_getenv("FLUTTER_LINUX_RENDERER"), "software") == 0;
  fl_dart_project_set_enable_impeller(
      project,
      !software && g_strcmp0(g_getenv("ANTHORUM_IMPELLER"), "1") == 0);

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

  add_tray_icon(self);
  g_signal_connect(window, "delete-event", G_CALLBACK(window_delete_cb), self);

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  g_autoptr(FlPluginRegistrar) registrar =
      fl_plugin_registry_get_registrar_for_plugin(FL_PLUGIN_REGISTRY(view),
                                                  "AnthorumOpenRequests");
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->open_channel = fl_method_channel_new(
      fl_plugin_registrar_get_messenger(registrar), "org.anthorum.app/open",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->open_channel,
                                            open_method_cb, self, nullptr);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);
  self->start_hidden = g_strv_contains(
      const_cast<const gchar* const*>(self->dart_entrypoint_arguments),
      "--hidden");

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  // Anthorum already runs: hand a double-clicked .anthorumshare to it, or just
  // bring its window forward, and exit.
  if (g_application_get_is_remote(application)) {
    g_autoptr(GPtrArray) files = g_ptr_array_new_with_free_func(g_object_unref);
    for (gchar** arg = self->dart_entrypoint_arguments; *arg != nullptr;
         arg++) {
      if (g_str_has_suffix(*arg, ".anthorumshare") ||
          g_str_has_suffix(*arg, ".ANTHORUMSHARE") ||
          g_str_has_suffix(*arg, ".tylogshare") ||
          g_str_has_suffix(*arg, ".TYLOGSHARE")) {
        g_ptr_array_add(files, g_file_new_for_commandline_arg(*arg));
      }
    }
    if (self->start_hidden && files->len == 0) {
      // A login start while Anthorum already runs has nothing to do.
    } else if (files->len > 0) {
      g_application_open(application,
                         reinterpret_cast<GFile**>(files->pdata), files->len,
                         "");
    } else {
      g_application_activate(application);
    }
    *exit_status = 0;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::open: paths from a second start.
static void my_application_open(GApplication* application, GFile** files,
                                gint n_files, const gchar*) {
  MyApplication* self = MY_APPLICATION(application);
  for (gint i = 0; i < n_files; i++) {
    gchar* path = g_file_get_path(files[i]);
    if (path != nullptr) g_ptr_array_add(self->pending_files, path);
  }
  if (self->window == nullptr) {
    g_application_activate(application);
  } else {
    show_main_window(self);
  }
  if (self->open_channel != nullptr) {
    fl_method_channel_invoke_method(self->open_channel, "filesAvailable",
                                    nullptr, nullptr, nullptr, nullptr);
  }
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
  g_clear_pointer(&self->pending_files, g_ptr_array_unref);
  g_clear_object(&self->open_channel);
  g_clear_object(&self->tray_menu);
  g_clear_object(&self->tray);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_APPLICATION_CLASS(klass)->open = my_application_open;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {
  self->pending_files = g_ptr_array_new_with_free_func(g_free);
}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  // One copy per user session (as on Windows): two copies would sync and
  // index the same vault side by side, and a copy hidden in the tray would
  // be easy to start twice. ANTHORUM_MULTI_INSTANCE=1 lifts it for development.
  // Without a session bus GLib runs it as a plain non-unique app.
  GApplicationFlags flags = G_APPLICATION_HANDLES_OPEN;
  if (g_strcmp0(g_getenv("ANTHORUM_MULTI_INSTANCE"), "1") == 0) {
    flags = static_cast<GApplicationFlags>(flags | G_APPLICATION_NON_UNIQUE);
  }
  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     flags, nullptr));
}

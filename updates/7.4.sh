#!/usr/bin/bash
# eshOS 7.4
# - Open GTK apps such as Files now change color as soon as you switch themes. Close and reopen apps that are open during this update once.
# - A new Everforest theme, with its forest wallpaper.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/themes/everforest/colors.toml
put 644 /usr/share/eshos/themes/everforest/colors.toml <<'ESHOS_FILE'
mode = "dark"

accent = "#a7c080"
splash_accent = "#a7c080"
selection = "#475258"
muted = "#56635f"

background = "#2d353b"
dark_background = "#272e33"
darker_background = "#1e2326"
lighter_background = "#3d484d"

foreground = "#d3c6aa"
dark_foreground = "#859289"
light_foreground = "#9da9a0"
bright_foreground = "#d3c6aa"

red = "#e67e80"
yellow = "#dbbc7f"
orange = "#e69875"
green = "#a7c080"
cyan = "#83c092"
blue = "#7fbbb3"
magenta = "#d699b6"
brown = "#8f6f56"

bright_red = "#e67e80"
bright_yellow = "#dbbc7f"
bright_green = "#a7c080"
bright_cyan = "#83c092"
bright_blue = "#7fbbb3"
bright_magenta = "#d699b6"
ESHOS_FILE

# Everforest's wallpaper, from Omarchy, pinned to one commit.
curl --disable -fsSL --retry 3 --max-time 120 -o wallpaper.jpg \
  https://raw.githubusercontent.com/omacom/omarchy/c254f890aa3c1ff7082d46d6de964589a0e3ca1d/themes/everforest/backgrounds/1-tree-tops.jpg
echo "0f00a5e2d0f78d5e75c7a2f48101f6dee69179c6d94e9f4ebc6fb7c0f39462bf  wallpaper.jpg" | sha256sum --check --quiet
put 644 /usr/share/eshos/themes/everforest/backgrounds/1-tree-tops.jpg <wallpaper.jpg

# Open GTK apps take a new theme's colors through this GIO module.
pacman -Syu --needed --noconfirm gcc pkgconf
cat >gtk-reload.c <<'ESHOS_C'
/* eshOS: makes open GTK apps take a new theme's colors. GTK reads the user's
 * gtk.css once, at start. This GIO module, loaded into GLib programs, reads it
 * again whenever the theme changes. In a program without GTK it does nothing.
 *
 * GTK is looked up at run time, so one module serves GTK 3 and GTK 4. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <gio/gio.h>
#include <unistd.h>

static void *provider;

static void *symbol(const char *name) { return dlsym(RTLD_DEFAULT, name); }

static void reload(void)
{
  guint (*major)(void) = symbol("gtk_get_major_version");
  void *(*new_provider)(void) = symbol("gtk_css_provider_new");
  if (!major || !new_provider)
    return;

  int gtk4 = major() == 4;
  void *(*default_target)(void) = symbol(gtk4 ? "gdk_display_get_default" : "gdk_screen_get_default");
  void (*add)(void *, void *, guint) =
      symbol(gtk4 ? "gtk_style_context_add_provider_for_display" : "gtk_style_context_add_provider_for_screen");
  void (*remove)(void *, void *) =
      symbol(gtk4 ? "gtk_style_context_remove_provider_for_display" : "gtk_style_context_remove_provider_for_screen");
  void *target = default_target ? default_target() : NULL;
  if (!target || !add || !remove)
    return;

  char *path = g_build_filename(g_get_user_config_dir(), gtk4 ? "gtk-4.0" : "gtk-3.0", "gtk.css", NULL);
  if (g_file_test(path, G_FILE_TEST_EXISTS)) {
    void *next = new_provider();
    if (gtk4) {
      void (*load)(void *, const char *) = symbol("gtk_css_provider_load_from_path");
      if (load)
        load(next, path);
    } else {
      gboolean (*load)(void *, const char *, GError **) = symbol("gtk_css_provider_load_from_path");
      if (load)
        load(next, path, NULL);
    }
    /* The priority of the user's own gtk.css; added later, so this one wins. */
    add(target, next, 800);
    if (provider) {
      remove(target, provider);
      g_object_unref(provider);
    }
    provider = next;
  }
  g_free(path);
}

static void changed(GFileMonitor *monitor, GFile *file, GFile *other, GFileMonitorEvent event, gpointer data)
{
  if (event == G_FILE_MONITOR_EVENT_CHANGES_DONE_HINT)
    reload();
}

static gboolean watch(gpointer data)
{
  if (!symbol("gtk_get_major_version"))
    return G_SOURCE_REMOVE;
  /* Written last on every theme switch, once the new colors are in place. */
  char *path = g_build_filename(g_get_home_dir(), ".local/state/eshos/current/theme.name", NULL);
  GFile *file = g_file_new_for_path(path);
  GFileMonitor *monitor = g_file_monitor_file(file, G_FILE_MONITOR_NONE, NULL, NULL);
  if (monitor)
    g_signal_connect(monitor, "changed", G_CALLBACK(changed), NULL);
  g_object_unref(file);
  g_free(path);
  return G_SOURCE_REMOVE;
}

void g_io_module_load(GIOModule *module)
{
  if (getuid() != geteuid())
    return;
  /* Stay loaded: the watch outlives the scan that loaded us. */
  g_type_module_use(G_TYPE_MODULE(module));
  g_idle_add(watch, NULL);
}

void g_io_module_unload(GIOModule *module) {}
ESHOS_C
gcc -O2 -shared -fPIC gtk-reload.c -o gtk-reload.so $(pkg-config --cflags --libs gio-2.0)
# Running programs may hold the old file: put the new one in place by renaming.
module=/usr/lib/gio/modules/libeshos-gtk-reload.so
install -Dm755 gtk-reload.so "$module.new"
mv -f "$module.new" "$module"

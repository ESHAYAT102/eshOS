// Observe jobs on Nautilus's main loop without publishing names or paths.
#include <glib-object.h>

static GSList *jobs;
static guint tick;
static char *path;

static gboolean publish(gpointer unused) {
    guint count = g_slist_length(jobs);
    double fraction = -1;
    if (count == 1) g_object_get(jobs->data, "progress", &fraction, NULL);
    // A heartbeat lets the shell clear the pill even after a crash.
    g_autofree char *state = g_strdup_printf(
        "{\"jobs\":%u,\"percent\":%d,\"at\":%" G_GINT64_FORMAT "}\n",
        count, count == 1 && fraction >= 0 ? (int)(fraction * 100) : -1,
        g_get_real_time() / 1000);
    g_file_set_contents(path, state, -1, NULL);
    return G_SOURCE_CONTINUE;
}

static void finished(GObject *job, gpointer unused) {
    if (!g_slist_find(jobs, job)) return;
    jobs = g_slist_remove(jobs, job);
    g_object_unref(job);
    if (!jobs) g_clear_handle_id(&tick, g_source_remove);
    publish(NULL);
}

static void added(GObject *manager, GObject *job, gpointer unused) {
    // Internal properties can change between Nautilus versions.
    GObjectClass *cls = G_OBJECT_GET_CLASS(job);
    if (!G_IS_PARAM_SPEC_DOUBLE(g_object_class_find_property(cls, "progress")) ||
        !g_signal_lookup("finished", G_OBJECT_TYPE(job))) return;
    jobs = g_slist_prepend(jobs, g_object_ref(job));
    g_signal_connect(job, "finished", G_CALLBACK(finished), NULL);
    if (g_signal_lookup("cancelled", G_OBJECT_TYPE(job)))
        g_signal_connect(job, "cancelled", G_CALLBACK(finished), NULL);
    // Avoid flashing the island for instantaneous operations.
    if (!tick) tick = g_timeout_add(300, publish, NULL);
}

static gboolean attach(gpointer unused) {
    GType type = g_type_from_name("NautilusProgressInfoManager");
    if (!type || !g_signal_lookup("new-progress-info", type)) return G_SOURCE_REMOVE;
    g_autoptr(GObject) manager = g_object_new(type, NULL);
    g_signal_connect(manager, "new-progress-info", G_CALLBACK(added), NULL);
    return G_SOURCE_REMOVE;
}

void nautilus_module_initialize(GTypeModule *module) {
    path = g_build_filename(g_get_user_runtime_dir(), "eshos-files.json", NULL);
    g_idle_add(attach, NULL);
}

void nautilus_module_list_types(const GType **types, int *count) {
    *types = NULL;
    *count = 0;
}

void nautilus_module_shutdown(void) {
    g_clear_handle_id(&tick, g_source_remove);
    g_slist_free_full(jobs, g_object_unref);
    g_free(path);
}

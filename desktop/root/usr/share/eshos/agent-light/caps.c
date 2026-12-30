// Only the compositor's LED output changes. Key events and lock state are untouched.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <fcntl.h>
#include <libinput.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

static char path[4096];

__attribute__((constructor)) static void init(void) {
    char exe[4096];
    ssize_t n = readlink("/proc/self/exe", exe, sizeof exe - 1);
    if (n < 0) return;
    exe[n] = 0;
    if (strcmp(exe, "/usr/bin/Hyprland")) return;
    // Do not propagate this service's preload to desktop applications.
    unsetenv("LD_PRELOAD");
    const char *runtime = getenv("XDG_RUNTIME_DIR");
    if (runtime)
        snprintf(path, sizeof path, "%s/eshos-agent-light/caps.override", runtime);
}

static unsigned int adjusted(unsigned int leds) {
    if (!path[0]) return leds;
    int fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) return leds;
    struct stat st;
    char c;
    // Ignore a stale override if the indicator stopped unexpectedly.
    if (!fstat(fd, &st) && S_ISREG(st.st_mode) && st.st_uid == getuid()
        && difftime(time(NULL), st.st_mtime) <= 3 && read(fd, &c, 1) == 1) {
        if (c == '1') leds |= LIBINPUT_LED_CAPS_LOCK;
        if (c == '0') leds &= ~LIBINPUT_LED_CAPS_LOCK;
    }
    close(fd);
    return leds;
}

void libinput_device_led_update(struct libinput_device *device, enum libinput_led leds) {
    static void (*update)(struct libinput_device *, enum libinput_led);
    if (!update) update = dlsym(RTLD_NEXT, "libinput_device_led_update");
    if (update) update(device, adjusted(leds));
}

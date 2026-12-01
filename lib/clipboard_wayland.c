/* Native ext-data-control transport for clipboardd.py. Python owns all I/O
 * on the transfer fds handed to it; this module only speaks Wayland. */
#define _GNU_SOURCE
#include <fcntl.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <wayland-client.h>
#include "ext-data-control-v1.h"

struct clip {
    struct wl_display *display;
    struct wl_registry *registry;
    struct wl_seat *seat;
    struct ext_data_control_manager_v1 *manager;
    struct ext_data_control_device_v1 *device;
    struct ext_data_control_offer_v1 *selection, *primary, *pending;
    struct ext_data_control_source_v1 *source;
    uint32_t seat_name;
    char *marker;
    int failed;
    void (*receive)(const char *, int);
    void (*send)(int);
    void (*cancel)(void);
};

static const char *const types[] = {
    "image/png", "image/webp", "image/jpeg", "image/gif", "image/bmp",
    "text/plain;charset=utf-8", "text/plain", "UTF8_STRING", "STRING", "TEXT", NULL,
};

struct offer {
    struct clip *clip;
    const char *mime;
    unsigned rank;
    int ignored, own;
};

static void drop_offer(struct ext_data_control_offer_v1 *proxy) {
    if (!proxy) return;
    free(ext_data_control_offer_v1_get_user_data(proxy));
    ext_data_control_offer_v1_destroy(proxy);
}

static void offered(void *data, struct ext_data_control_offer_v1 *proxy, const char *mime) {
    (void)proxy;
    struct offer *offer = data;
    if (strcasestr(mime, "passwordmanagerhint")) offer->ignored = 1;
    if (!strcmp(mime, offer->clip->marker)) offer->own = 1;
    for (unsigned i = 0; types[i] && i < offer->rank; ++i) {
        if (!strcmp(types[i], mime)) {
            offer->rank = i;
            offer->mime = types[i];
            break;
        }
    }
}
static const struct ext_data_control_offer_v1_listener offers = { .offer = offered };

static void data_offer(void *data, struct ext_data_control_device_v1 *device,
                       struct ext_data_control_offer_v1 *proxy) {
    (void)device;
    struct clip *clip = data;
    struct offer *offer = calloc(1, sizeof(*offer));
    if (!offer) { ext_data_control_offer_v1_destroy(proxy); clip->failed = 1; return; }
    offer->clip = clip;
    offer->rank = UINT32_MAX;
    clip->pending = proxy;
    ext_data_control_offer_v1_add_listener(proxy, &offers, offer);
}

static void selection(void *data, struct ext_data_control_device_v1 *device,
                      struct ext_data_control_offer_v1 *proxy) {
    (void)device;
    struct clip *clip = data;
    drop_offer(clip->selection);
    clip->selection = proxy;
    clip->pending = NULL;
    if (clip->failed) return;
    struct offer *offer = proxy ? ext_data_control_offer_v1_get_user_data(proxy) : NULL;
    if (offer && offer->own) { clip->receive(NULL, -2); return; }
    if (!offer || offer->ignored || !offer->mime) { clip->receive(NULL, -1); return; }
    int fds[2];
    if (pipe2(fds, O_CLOEXEC) == -1) return;
    ext_data_control_offer_v1_receive(proxy, offer->mime, fds[1]);
    close(fds[1]);
    clip->receive(offer->mime, fds[0]);
}

static void primary(void *data, struct ext_data_control_device_v1 *device,
                    struct ext_data_control_offer_v1 *proxy) {
    (void)device;
    struct clip *clip = data;
    drop_offer(clip->primary);
    clip->primary = proxy;
    clip->pending = NULL;
}

static void finished(void *data, struct ext_data_control_device_v1 *device) {
    struct clip *clip = data;
    ext_data_control_device_v1_destroy(device);
    clip->device = NULL;
    clip->failed = 1;
}
static const struct ext_data_control_device_v1_listener devices = {
    .data_offer = data_offer, .selection = selection, .finished = finished, .primary_selection = primary,
};

static void send_data(void *data, struct ext_data_control_source_v1 *source, const char *mime, int fd) {
    (void)source;
    struct clip *clip = data;
    if (!strcmp(mime, clip->marker)) close(fd);
    else clip->send(fd);
}

static void cancelled(void *data, struct ext_data_control_source_v1 *source) {
    struct clip *clip = data;
    ext_data_control_source_v1_destroy(source);
    clip->source = NULL;
    clip->cancel();
}
static const struct ext_data_control_source_v1_listener sources = { .send = send_data, .cancelled = cancelled };

static void global(void *data, struct wl_registry *registry, uint32_t name, const char *iface, uint32_t version) {
    (void)version;
    struct clip *clip = data;
    if (!strcmp(iface, "wl_seat") && !clip->seat) {
        clip->seat = wl_registry_bind(registry, name, &wl_seat_interface, 1);
        clip->seat_name = name;
    } else if (!strcmp(iface, "ext_data_control_manager_v1") && !clip->manager) {
        clip->manager = wl_registry_bind(registry, name, &ext_data_control_manager_v1_interface, 1);
    }
}

static void removed(void *data, struct wl_registry *registry, uint32_t name) {
    (void)registry;
    struct clip *clip = data;
    if (name == clip->seat_name) clip->failed = 1;
}
static const struct wl_registry_listener globals = { .global = global, .global_remove = removed };

void ht_clip_close(struct clip *clip) {
    if (clip->display) {
        drop_offer(clip->selection);
        drop_offer(clip->primary);
        drop_offer(clip->pending);
        if (clip->source) ext_data_control_source_v1_destroy(clip->source);
        if (clip->device) ext_data_control_device_v1_destroy(clip->device);
        if (clip->manager) ext_data_control_manager_v1_destroy(clip->manager);
        if (clip->seat) wl_seat_destroy(clip->seat);
        if (clip->registry) wl_registry_destroy(clip->registry);
        wl_display_disconnect(clip->display);
    }
    free(clip->marker);
    free(clip);
}

struct clip *ht_clip_open(const char *marker, void (*receive)(const char *, int), void (*send)(int), void (*cancel)(void)) {
    struct clip *clip = calloc(1, sizeof(*clip));
    if (!clip) return NULL;
    clip->marker = strdup(marker);
    clip->receive = receive;
    clip->send = send;
    clip->cancel = cancel;
    if (!clip->marker || !(clip->display = wl_display_connect(NULL))) goto fail;
    clip->registry = wl_display_get_registry(clip->display);
    wl_registry_add_listener(clip->registry, &globals, clip);
    if (wl_display_roundtrip(clip->display) == -1 || !clip->seat || !clip->manager || clip->failed) goto fail;
    clip->device = ext_data_control_manager_v1_get_data_device(clip->manager, clip->seat);
    ext_data_control_device_v1_add_listener(clip->device, &devices, clip);
    return clip;
fail:
    ht_clip_close(clip);
    return NULL;
}

int ht_clip_fd(struct clip *clip) { return wl_display_get_fd(clip->display); }
int ht_clip_flush(struct clip *clip) { return wl_display_flush(clip->display); }
int ht_clip_dispatch(struct clip *clip) {
    return wl_display_dispatch(clip->display) < 0 || clip->failed ? -1 : 0;
}

int ht_clip_copy(struct clip *clip, const char *mime) {
    if (clip->failed) return -1;
    struct ext_data_control_source_v1 *source = ext_data_control_manager_v1_create_data_source(clip->manager);
    if (!source) return -1;
    ext_data_control_source_v1_add_listener(source, &sources, clip);
    ext_data_control_source_v1_offer(source, mime);
    // These three MIME names all carry UTF-8. Offer the aliases used by
    // Wayland and XWayland clients without transcoding the stored bytes.
    if (!strcmp(mime, "text/plain;charset=utf-8") || !strcmp(mime, "UTF8_STRING")) {
        if (strcmp(mime, "text/plain;charset=utf-8"))
            ext_data_control_source_v1_offer(source, "text/plain;charset=utf-8");
        if (strcmp(mime, "UTF8_STRING")) ext_data_control_source_v1_offer(source, "UTF8_STRING");
        ext_data_control_source_v1_offer(source, "text/plain");
    }
    ext_data_control_source_v1_offer(source, clip->marker);
    ext_data_control_device_v1_set_selection(clip->device, source);
    if (clip->source) ext_data_control_source_v1_destroy(clip->source);
    clip->source = source;
    return 0;
}

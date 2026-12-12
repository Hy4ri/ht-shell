/* Session clipboard history daemon for ht-shell (pure C replacement for
 * clipboardd.py). Only this process writes the store. Links the ext-data-
 * control transport from clipboard_wayland.c directly; no Python, no OpenSSL.
 * Store format is byte-compatible with the Python daemon:
 *   index.tsv  id \t kind \t mime \t size \t ts \t sha256 \t w \t h \t preview
 *   seq, current.hash, items/<id>.<ext>, thumbs/<id>.png
 * Usage: clipboardd <store-dir> <unused-legacy-lib-arg> <max-items> <max-bytes>
 */
#define _GNU_SOURCE
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/types.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

struct clip *ht_clip_open(const char *marker, void (*receive)(const char *, int),
                          void (*send)(int), void (*cancel)(void));
void ht_clip_close(struct clip *clip);
int ht_clip_fd(struct clip *clip);
int ht_clip_flush(struct clip *clip);
int ht_clip_dispatch(struct clip *clip);
int ht_clip_copy(struct clip *clip, const char *mime);

extern char **environ;

static volatile sig_atomic_t g_stop;
static char g_root[4096];
static long long g_max_items = 100, g_max_bytes = 20LL * 1024 * 1024;
static long long g_seq;
static char g_current[65];
static struct clip *g_clip;
static unsigned char *g_source;
static size_t g_source_len;
static char *g_magick;
/* Async transfers: never block inside a Wayland dispatch callback.
 * Hyprland pumps source->receiver outside our process, but blocking in
 * the callback stalls our own dispatch and the transfer never starts. */
static int g_cap_fd = -1;
static char g_cap_mime[64];
static unsigned char *g_cap_data;
static size_t g_cap_len, g_cap_cap;
static struct timespec g_cap_start;
#define MAX_SENDS 8
static int g_send_fds[MAX_SENDS];
static size_t g_send_offs[MAX_SENDS];
static struct timespec g_send_starts[MAX_SENDS];

static const char *const IMAGE_MIMES[] = {"image/png", "image/webp", "image/jpeg", "image/gif", "image/bmp", NULL};
static const char *const IMAGE_EXTS[] = {"png", "webp", "jpg", "gif", "bmp", NULL};
static const char *const TEXT_MIMES[] = {"text/plain;charset=utf-8", "text/plain", "UTF8_STRING", "STRING", "TEXT", NULL};

typedef struct {
    char id[64], kind[8], mime[64], digest[65];
    long long size, ts;
    int w, h;
    char *preview;
} Item;

static Item *g_items;
static size_t g_count, g_cap;

/* ---------- small helpers ---------- */

static void die_oom(void) { fprintf(stderr, "ht-clipboardd: out of memory\n"); exit(1); }

static void *xmalloc(size_t n) { void *p = malloc(n ? n : 1); if (!p) die_oom(); return p; }
static void *xrealloc(void *p, size_t n) { p = realloc(p, n ? n : 1); if (!p) die_oom(); return p; }
static char *xstrdup(const char *s) { char *p = strdup(s ? s : ""); if (!p) die_oom(); return p; }

static void path_join(char *out, size_t cap, const char *a, const char *b) {
    snprintf(out, cap, "%s/%s", a, b);
}

static int mkdir_p(const char *path) {
    char tmp[4096];
    snprintf(tmp, sizeof tmp, "%s", path);
    for (char *p = tmp + 1; *p; p++) {
        if (*p == '/') { *p = 0; mkdir(tmp, 0700); *p = '/'; }
    }
    return mkdir(tmp, 0700) == 0 || errno == EEXIST;
}

static int write_all_poll(int fd, const unsigned char *data, size_t len, int timeout_ms) {
    size_t off = 0;
    struct timespec start;
    clock_gettime(CLOCK_MONOTONIC, &start);
    while (off < len) {
        struct pollfd pfd = {.fd = fd, .events = POLLOUT};
        int remain = timeout_ms;
        if (timeout_ms >= 0) {
            struct timespec now; clock_gettime(CLOCK_MONOTONIC, &now);
            long elapsed = (long)(now.tv_sec - start.tv_sec) * 1000 + (now.tv_nsec - start.tv_nsec) / 1000000;
            remain = timeout_ms - (int)elapsed;
            if (remain <= 0) return -1;
        }
        if (poll(&pfd, 1, remain) <= 0) return -1;
        ssize_t n = write(fd, data + off, len - off);
        if (n < 0) { if (errno == EINTR && !g_stop) continue; return -1; }
        off += (size_t)n;
    }
    return 0;
}

static int atomic_write(const char *path, const void *data, size_t len) {
    char tmpl[4352];
    snprintf(tmpl, sizeof tmpl, "%s", path);
    char *slash = strrchr(tmpl, '/');
    if (!slash) return -1;
    strcpy(slash + 1, ".clipboard-XXXXXX");
    int fd = mkstemp(tmpl);
    if (fd < 0) return -1;
    const unsigned char *p = data;
    size_t off = 0;
    while (off < len) {
        ssize_t n = write(fd, p + off, len - off);
        if (n < 0) { if (errno == EINTR) continue; close(fd); unlink(tmpl); return -1; }
        off += (size_t)n;
    }
    fchmod(fd, 0600);
    if (close(fd) < 0) { unlink(tmpl); return -1; }
    if (rename(tmpl, path) < 0) { unlink(tmpl); return -1; }
    return 0;
}

static unsigned char *read_file(const char *path, size_t *len_out) {
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return NULL;
    struct stat st;
    if (fstat(fd, &st) < 0 || st.st_size < 0) { close(fd); return NULL; }
    size_t len = (size_t)st.st_size;
    unsigned char *buf = xmalloc(len ? len : 1);
    size_t off = 0;
    while (off < len) {
        ssize_t n = read(fd, buf + off, len - off);
        if (n < 0) { if (errno == EINTR) continue; free(buf); close(fd); return NULL; }
        if (n == 0) break;
        off += (size_t)n;
    }
    close(fd);
    *len_out = off;
    return buf;
}

static long long read_number_file(const char *name) {
    char path[4352]; path_join(path, sizeof path, g_root, name);
    size_t len; unsigned char *buf = read_file(path, &len);
    if (!buf) return 0;
    long long v = strtoll((char *)buf, NULL, 10);
    free(buf);
    return v;
}

/* ---------- SHA-256 (self-contained, no OpenSSL) ---------- */

#define ROTR(x, n) (((x) >> (n)) | ((x) << (32 - (n))))
static const uint32_t K256[64] = {
    0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
    0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
    0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
    0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
    0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
    0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
    0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
    0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2};

static void sha256_hex(const unsigned char *data, size_t len, char out[65]) {
    uint32_t h[8] = {0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19};
    unsigned char block[128];
    size_t total = ((len + 9 + 63) / 64) * 64;
    unsigned char *msg = xmalloc(total);
    memcpy(msg, data, len);
    msg[len] = 0x80;
    memset(msg + len + 1, 0, total - len - 1);
    uint64_t bits = (uint64_t)len * 8;
    for (int i = 0; i < 8; i++) msg[total - 1 - i] = (unsigned char)(bits >> (8 * i));
    for (size_t off = 0; off < total; off += 64) {
        uint32_t w[64];
        for (int i = 0; i < 16; i++)
            w[i] = (uint32_t)msg[off + 4*i] << 24 | (uint32_t)msg[off + 4*i+1] << 16
                 | (uint32_t)msg[off + 4*i+2] << 8 | msg[off + 4*i+3];
        for (int i = 16; i < 64; i++) {
            uint32_t s0 = ROTR(w[i-15],7) ^ ROTR(w[i-15],18) ^ (w[i-15] >> 3);
            uint32_t s1 = ROTR(w[i-2],17) ^ ROTR(w[i-2],19) ^ (w[i-2] >> 10);
            w[i] = w[i-16] + s0 + w[i-7] + s1;
        }
        uint32_t a=h[0],b=h[1],c=h[2],d=h[3],e=h[4],f=h[5],g=h[6],hh=h[7];
        for (int i = 0; i < 64; i++) {
            uint32_t S1 = ROTR(e,6) ^ ROTR(e,11) ^ ROTR(e,25);
            uint32_t ch = (e & f) ^ (~e & g);
            uint32_t t1 = hh + S1 + ch + K256[i] + w[i];
            uint32_t S0 = ROTR(a,2) ^ ROTR(a,13) ^ ROTR(a,22);
            uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
            uint32_t t2 = S0 + maj;
            hh=g; g=f; f=e; e=d+t1; d=c; c=b; b=a; a=t1+t2;
        }
        h[0]+=a; h[1]+=b; h[2]+=c; h[3]+=d; h[4]+=e; h[5]+=f; h[6]+=g; h[7]+=hh;
    }
    free(msg);
    (void)block;
    for (int i = 0; i < 8; i++) sprintf(out + i * 8, "%08x", h[i]);
    out[64] = 0;
}

static void random_hex(char *out, size_t outlen) {
    unsigned char bytes[16];
    size_t need = outlen / 2;
    int fd = open("/dev/urandom", O_RDONLY | O_CLOEXEC);
    if (fd >= 0) {
        size_t off = 0;
        while (off < need) { ssize_t n = read(fd, bytes + off, need - off); if (n <= 0) break; off += (size_t)n; }
        close(fd);
        if (off < need) { uint64_t v = (uint64_t)time(NULL) ^ ((uint64_t)getpid() << 32); memcpy(bytes, &v, need < 8 ? need : 8); }
    }
    static const char hexd[] = "0123456789abcdef";
    for (size_t i = 0; i < need; i++) { out[i*2] = hexd[bytes[i] >> 4]; out[i*2+1] = hexd[bytes[i] & 15]; }
    out[need * 2] = 0;
}

/* ---------- MIME / item helpers ---------- */

static const char *mime_ext(const char *mime) {
    for (int i = 0; IMAGE_MIMES[i]; i++) if (!strcmp(mime, IMAGE_MIMES[i])) return IMAGE_EXTS[i];
    return NULL;
}
static int is_image_mime(const char *m) { return mime_ext(m) != NULL; }
static int is_text_mime(const char *m) {
    for (int i = 0; TEXT_MIMES[i]; i++) if (!strcmp(m, TEXT_MIMES[i])) return 1;
    return 0;
}
static int valid_id(const char *s) {
    const char *p = s;
    if (!isdigit((unsigned char)*p)) return 0;
    while (isdigit((unsigned char)*p)) p++;
    if (*p != '_') return 0;
    p++;
    if (!*p) return 0;
    for (; *p; p++) if (!isxdigit((unsigned char)*p) || (*p >= 'A' && *p <= 'F')) return 0;
    return 1;
}
static int valid_hash(const char *s) {
    if (strlen(s) != 64) return 0;
    for (int i = 0; i < 64; i++) if (!isxdigit((unsigned char)s[i]) || (s[i] >= 'A' && s[i] <= 'F')) return 0;
    return 1;
}

static void item_payload_path(const Item *it, char *out, size_t cap) {
    char sub[4300];
    const char *ext = !strcmp(it->kind, "image") ? mime_ext(it->mime) : "txt";
    snprintf(sub, sizeof sub, "items/%s.%s", it->id, ext ? ext : "txt");
    path_join(out, cap, g_root, sub);
}
static void item_thumb_path(const Item *it, char *out, size_t cap) {
    char sub[4300];
    snprintf(sub, sizeof sub, "thumbs/%s.png", it->id);
    path_join(out, cap, g_root, sub);
}

static Item *find_item(const char *id) {
    for (size_t i = 0; i < g_count; i++) if (!strcmp(g_items[i].id, id)) return &g_items[i];
    return NULL;
}

static void items_reserve(size_t need) {
    if (need <= g_cap) return;
    size_t nc = g_cap ? g_cap * 2 : 16;
    while (nc < need) nc *= 2;
    g_items = xrealloc(g_items, nc * sizeof(Item));
    g_cap = nc;
}

static void mark_current(const char *digest) {
    snprintf(g_current, sizeof g_current, "%s", digest);
    char path[4352]; path_join(path, sizeof path, g_root, "current.hash");
    char line[80]; snprintf(line, sizeof line, "%s\n", digest);
    atomic_write(path, line, strlen(line));
}

/* Write index for the current in-memory list (already truncated), bump seq. */
static void commit(void) {
    if ((long long)g_count > g_max_items) {
        for (size_t i = (size_t)g_max_items; i < g_count; i++) {
            char path[4352];
            item_payload_path(&g_items[i], path, sizeof path); unlink(path);
            item_thumb_path(&g_items[i], path, sizeof path); unlink(path);
            free(g_items[i].preview);
        }
        g_count = (size_t)g_max_items;
    }
    size_t cap = 4096, len = 0;
    char *buf = xmalloc(cap);
    for (size_t i = 0; i < g_count; i++) {
        Item *it = &g_items[i];
        char line[1024];
        int n = snprintf(line, sizeof line, "%s\t%s\t%s\t%lld\t%lld\t%s\t%d\t%d\t",
                         it->id, it->kind, it->mime, it->size, it->ts, it->digest, it->w, it->h);
        size_t plen = strlen(it->preview);
        size_t need = len + (size_t)n + plen + 2;
        if (need > cap) { while (cap < need) cap *= 2; buf = xrealloc(buf, cap); }
        memcpy(buf + len, line, (size_t)n); len += (size_t)n;
        memcpy(buf + len, it->preview, plen); len += plen;
        buf[len++] = '\n';
    }
    char path[4352]; path_join(path, sizeof path, g_root, "index.tsv");
    atomic_write(path, buf, len);
    free(buf);
    int cur_kept = 0;
    for (size_t i = 0; i < g_count; i++) if (!strcmp(g_items[i].digest, g_current)) { cur_kept = 1; break; }
    mark_current(cur_kept ? g_current : "");
    g_seq++;
    char seqbuf[32]; int sn = snprintf(seqbuf, sizeof seqbuf, "%lld\n", g_seq);
    path_join(path, sizeof path, g_root, "seq");
    atomic_write(path, seqbuf, (size_t)sn);
}

static void load_index(void) {
    g_seq = read_number_file("seq");
    char path[4352]; path_join(path, sizeof path, g_root, "current.hash");
    size_t len; unsigned char *cur = read_file(path, &len);
    g_current[0] = 0;
    if (cur) {
        while (len && (cur[len-1] == '\n' || cur[len-1] == '\r')) len--;
        if (len < sizeof g_current) { memcpy(g_current, cur, len); g_current[len] = 0; }
        free(cur);
    }
    path_join(path, sizeof path, g_root, "index.tsv");
    size_t ilen; unsigned char *data = read_file(path, &ilen);
    if (!data) return;
    char *text = xmalloc(ilen + 1); memcpy(text, data, ilen); text[ilen] = 0; free(data);
    char *save = NULL;
    for (char *line = strtok_r(text, "\n", &save); line; line = strtok_r(NULL, "\n", &save)) {
        /* split into 9 tab fields, preview is the remainder */
        char *fields[9]; int nf = 0;
        char *p = line;
        while (nf < 8) {
            char *tab = strchr(p, '\t');
            if (!tab) break;
            *tab = 0; fields[nf++] = p; p = tab + 1;
        }
        if (nf < 8) continue;
        fields[8] = p;
        Item it; memset(&it, 0, sizeof it);
        snprintf(it.id, sizeof it.id, "%s", fields[0]);
        snprintf(it.kind, sizeof it.kind, "%s", fields[1]);
        snprintf(it.mime, sizeof it.mime, "%s", fields[2]);
        it.size = strtoll(fields[3], NULL, 10);
        it.ts = strtoll(fields[4], NULL, 10);
        snprintf(it.digest, sizeof it.digest, "%s", fields[5]);
        it.w = atoi(fields[6]); it.h = atoi(fields[7]);
        it.preview = xstrdup(fields[8]);
        int kind_ok = (!strcmp(it.kind, "text") && is_text_mime(it.mime))
                   || (!strcmp(it.kind, "image") && is_image_mime(it.mime));
        char pbuf[4352]; item_payload_path(&it, pbuf, sizeof pbuf);
        if (!valid_id(it.id) || !valid_hash(it.digest) || !kind_ok || access(pbuf, F_OK) < 0) {
            free(it.preview); continue;
        }
        items_reserve(g_count + 1);
        g_items[g_count++] = it;
    }
    free(text);
}

static char *make_text_preview(const unsigned char *data, size_t len) {
    size_t take = len < 2048 ? len : 2048;
    char *out = xmalloc(take + 1);
    size_t o = 0; int pending_space = 0;
    for (size_t i = 0; i < take; i++) {
        unsigned char c = data[i];
        if (c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\v' || c == '\f' || c < 0x20) {
            if (o) pending_space = 1;
            continue;
        }
        if (pending_space && o < 180) out[o++] = ' ';
        pending_space = 0;
        if (o >= 180) break;
        out[o++] = (char)c;
    }
    while (o && ((unsigned char)out[o-1] & 0xC0) == 0x80) o--; /* don't split UTF-8 */
    if (o && pending_space) { /* trailing space trimmed by loop logic above */ }
    out[o] = 0;
    return out;
}

/* Returns index into g_items or -1. */
static int capture(const char *mime, const unsigned char *data, size_t len) {
    int image = is_image_mime(mime);
    if (!len || (long long)len > g_max_bytes || (!image && !is_text_mime(mime))) return -1;
    if (!image) {
        int any = 0;
        for (size_t i = 0; i < len; i++) {
            unsigned char c = data[i];
            if (!(c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\v' || c == '\f' || c < 0x20)) { any = 1; break; }
        }
        if (!any) return -1;
    }
    char digest[65]; sha256_hex(data, len, digest);
    long long now = (long long)time(NULL);
    for (size_t i = 0; i < g_count; i++) {
        if (!strcmp(g_items[i].digest, digest) && !strcmp(g_items[i].mime, mime)) {
            Item it = g_items[i];
            it.ts = now;
            memmove(&g_items[1], &g_items[0], i * sizeof(Item));
            g_items[0] = it;
            snprintf(g_current, sizeof g_current, "%s", digest);
            commit();
            return 0;
        }
    }
    Item it; memset(&it, 0, sizeof it);
    char hex[17]; random_hex(hex, sizeof hex);
    snprintf(it.id, sizeof it.id, "%lld_%s", now, hex);
    snprintf(it.kind, sizeof it.kind, "%s", image ? "image" : "text");
    snprintf(it.mime, sizeof it.mime, "%s", mime);
    it.size = (long long)len; it.ts = now;
    snprintf(it.digest, sizeof it.digest, "%s", digest);
    if (image) {
        const char *ext = mime_ext(mime);
        char prev[64]; snprintf(prev, sizeof prev, "%s image", ext);
        for (char *p = prev; *p; p++) *p = (char)toupper((unsigned char)*p);
        /* keep extension upper-cased but the word 'image' lower per Python */
        snprintf(prev, sizeof prev, "%s image", ext);
        for (size_t i = 0; ext[i] && prev[i]; i++) prev[i] = (char)toupper((unsigned char)prev[i]);
        it.preview = xstrdup(prev);
    } else {
        it.preview = make_text_preview(data, len);
    }
    char path[4352]; item_payload_path(&it, path, sizeof path);
    if (atomic_write(path, data, len) < 0) { free(it.preview); return -1; }
    items_reserve(g_count + 1);
    memmove(&g_items[1], &g_items[0], g_count * sizeof(Item));
    g_items[0] = it;
    g_count++;
    snprintf(g_current, sizeof g_current, "%s", digest);
    commit();
    return 0;
}

static int delete_item(const char *id) {
    for (size_t i = 0; i < g_count; i++) {
        if (!strcmp(g_items[i].id, id)) {
            char path[4352];
            item_payload_path(&g_items[i], path, sizeof path); unlink(path);
            item_thumb_path(&g_items[i], path, sizeof path); unlink(path);
            free(g_items[i].preview);
            memmove(&g_items[i], &g_items[i+1], (g_count - i - 1) * sizeof(Item));
            g_count--;
            commit();
            return 1;
        }
    }
    return 0;
}

static void clear_items(void) {
    for (size_t i = 0; i < g_count; i++) {
        char path[4352];
        item_payload_path(&g_items[i], path, sizeof path); unlink(path);
        item_thumb_path(&g_items[i], path, sizeof path); unlink(path);
        free(g_items[i].preview);
    }
    g_count = 0;
    commit();
}

/* ---------- thumbnails (async magick, max 2) ---------- */

typedef struct {
    pid_t pid;
    int outfd;
    char item_id[64];
    char tmpdir[4200];
    char buf[128];
    int len;
} Thumb;

static Thumb g_thumbs[2];
static int g_thumb_count;

static void thumb_cleanup(Thumb *t) {
    char path[4352];
    snprintf(path, sizeof path, "%s/thumb.png", t->tmpdir); unlink(path);
    rmdir(t->tmpdir);
    if (t->outfd >= 0) close(t->outfd);
}

static void maybe_spawn_thumb(int idx) {
    if (idx < 0 || g_thumb_count >= 2 || !g_magick) return;
    Item *it = &g_items[idx];
    if (strcmp(it->kind, "image") || it->w != 0) return;
    Thumb *t = &g_thumbs[g_thumb_count];
    memset(t, 0, sizeof *t);
    t->outfd = -1; t->pid = -1;
    snprintf(t->tmpdir, sizeof t->tmpdir, "%s/thumbs/.work-XXXXXX", g_root);
    if (!mkdtemp(t->tmpdir)) return;
    snprintf(t->item_id, sizeof t->item_id, "%s", it->id);
    int fds[2];
    if (pipe2(fds, O_CLOEXEC) < 0) { rmdir(t->tmpdir); return; }
    char payload[4352]; item_payload_path(it, payload, sizeof payload);
    char src[4400], dst[4352];
    const char *codec = !strcmp(it->mime, "image/jpeg") ? "jpeg" : mime_ext(it->mime);
    snprintf(src, sizeof src, "%s:%s[0]", codec, payload);
    snprintf(dst, sizeof dst, "png:%s/thumb.png", t->tmpdir);
    char *argv[] = { g_magick, "-limit", "memory", "64MiB", "-limit", "map", "128MiB",
        "-limit", "disk", "0", "-limit", "width", "16384", "-limit", "height", "16384",
        "-limit", "thread", "2", src, "-format", "%w %h", "-write", "info:-",
        "-auto-orient", "-thumbnail", "180x110>", dst, NULL };
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, fds[1], STDOUT_FILENO);
    posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addclosefrom_np(&actions, 3);
    pid_t pid;
    int err = posix_spawnp(&pid, g_magick, &actions, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&actions);
    close(fds[1]);
    if (err) { close(fds[0]); rmdir(t->tmpdir); return; }
    t->pid = pid; t->outfd = fds[0];
    g_thumb_count++;
}

static void reap_thumbs(void) {
    for (int i = 0; i < g_thumb_count; i++) {
        Thumb *t = &g_thumbs[i];
        int status;
        pid_t r = waitpid(t->pid, &status, WNOHANG);
        if (r <= 0 && !(r < 0 && errno == ECHILD)) continue;
        /* drain remaining stdout */
        if (t->outfd >= 0) {
            ssize_t n;
            while ((n = read(t->outfd, t->buf + t->len, sizeof t->buf - 1 - t->len)) > 0) {
                t->len += (int)n;
                if (t->len >= (int)sizeof t->buf - 1) break;
            }
        }
        t->buf[t->len] = 0;
        int w = 0, h = 0;
        int ok = (r > 0 && WIFEXITED(status) && WEXITSTATUS(status) == 0
                  && sscanf(t->buf, "%d %d", &w, &h) == 2 && w > 0 && h > 0);
        char src[4352], dst[4352];
        snprintf(src, sizeof src, "%s/thumb.png", t->tmpdir);
        Item *it = find_item(t->item_id);
        if (ok && it) {
            item_thumb_path(it, dst, sizeof dst);
            if (rename(src, dst) == 0) {
                const char *ext = mime_ext(it->mime); if (!ext) ext = "png";
                char prev[96];
                snprintf(prev, sizeof prev, "%s %dx%d", ext, w, h);
                for (size_t k = 0; ext[k] && prev[k]; k++) prev[k] = (char)toupper((unsigned char)prev[k]);
                free(it->preview); it->preview = xstrdup(prev);
                it->w = w; it->h = h;
                commit();
            }
        }
        thumb_cleanup(t);
        g_thumbs[i] = g_thumbs[g_thumb_count - 1];
        g_thumb_count--;
        i--;
    }
}

/* ---------- Wayland callbacks ---------- */

static void flush_clip(void) {
    if (!g_clip) return;
    while (ht_clip_flush(g_clip) < 0 && errno == EAGAIN && !g_stop) {
        struct pollfd pfd = {.fd = ht_clip_fd(g_clip), .events = POLLOUT};
        if (poll(&pfd, 1, 1000) <= 0) break;
    }
}

static void cap_reset(void) {
    if (g_cap_fd >= 0) close(g_cap_fd);
    g_cap_fd = -1;
    free(g_cap_data); g_cap_data = NULL;
    g_cap_len = g_cap_cap = 0;
    g_cap_mime[0] = 0;
}

static void send_reset_all(void) {
    for (int i = 0; i < MAX_SENDS; i++) {
        if (g_send_fds[i] >= 0) close(g_send_fds[i]);
        g_send_fds[i] = -1;
        g_send_offs[i] = 0;
    }
}
static int any_send_pending(void) {
    for (int i = 0; i < MAX_SENDS; i++) if (g_send_fds[i] >= 0) return 1;
    return 0;
}

static long elapsed_ms(const struct timespec *start) {
    struct timespec now; clock_gettime(CLOCK_MONOTONIC, &now);
    return (long)(now.tv_sec - start->tv_sec) * 1000 + (now.tv_nsec - start->tv_nsec) / 1000000;
}

static void on_receive(const char *mime, int fd) {
    if (fd == -2) return;
    if (fd < 0) { if (g_current[0]) mark_current(""); return; }
    if (!mime) { close(fd); return; }
    cap_reset();
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags >= 0) fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    g_cap_fd = fd;
    snprintf(g_cap_mime, sizeof g_cap_mime, "%s", mime);
    clock_gettime(CLOCK_MONOTONIC, &g_cap_start);
}

static void service_capture(void) {
    if (g_cap_fd < 0) return;
    if (elapsed_ms(&g_cap_start) >= 3000) { cap_reset(); return; }
    for (;;) {
        if (g_cap_len + 65536 > g_cap_cap) {
            size_t nc = g_cap_cap ? g_cap_cap * 2 : 65536;
            while (nc < g_cap_len + 65536) nc *= 2;
            g_cap_data = xrealloc(g_cap_data, nc);
            g_cap_cap = nc;
        }
        if ((long long)g_cap_len > g_max_bytes) { cap_reset(); return; }
        size_t want = 65536;
        if ((long long)g_cap_len + (long long)want > g_max_bytes + 1)
            want = (size_t)(g_max_bytes + 1 - (long long)g_cap_len);
        if (!want) { cap_reset(); return; }
        ssize_t n = read(g_cap_fd, g_cap_data + g_cap_len, want);
        if (n < 0) {
            if (errno == EINTR) continue;
            if (errno == EAGAIN || errno == EWOULDBLOCK) return;
            cap_reset(); return;
        }
        if (n == 0) {
            char mime[64]; snprintf(mime, sizeof mime, "%s", g_cap_mime);
            unsigned char *data = g_cap_data; size_t len = g_cap_len;
            g_cap_fd = -1; g_cap_data = NULL; g_cap_len = g_cap_cap = 0;
            int idx = capture(mime, data, len);
            free(data);
            if (idx >= 0) maybe_spawn_thumb(idx);
            return;
        }
        g_cap_len += (size_t)n;
    }
}

static void on_send(int fd) {
    if (!g_source) { close(fd); return; }
    int slot = -1;
    for (int i = 0; i < MAX_SENDS; i++) if (g_send_fds[i] < 0) { slot = i; break; }
    if (slot < 0) { close(fd); return; }
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags >= 0) fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    g_send_fds[slot] = fd;
    g_send_offs[slot] = 0;
    clock_gettime(CLOCK_MONOTONIC, &g_send_starts[slot]);
}

static void service_sends(void) {
    if (!g_source) { send_reset_all(); return; }
    for (int i = 0; i < MAX_SENDS; i++) {
        int fd = g_send_fds[i];
        if (fd < 0) continue;
        if (elapsed_ms(&g_send_starts[i]) >= 3000) { close(fd); g_send_fds[i] = -1; continue; }
        int dead = 0;
        while (g_send_offs[i] < g_source_len) {
            ssize_t n = write(fd, g_source + g_send_offs[i], g_source_len - g_send_offs[i]);
            if (n < 0) {
                if (errno == EINTR) continue;
                if (errno == EAGAIN || errno == EWOULDBLOCK) break;
                dead = 1; break;
            }
            g_send_offs[i] += (size_t)n;
        }
        if (dead || g_send_offs[i] >= g_source_len) { close(fd); g_send_fds[i] = -1; }
    }
}

static void on_cancel(void) {
    send_reset_all();
    free(g_source); g_source = NULL; g_source_len = 0;
}

static int do_copy(Item *it) {
    if (!g_clip || it->size <= 0 || it->size > 100LL * 1024 * 1024) return 0;
    char path[4352]; item_payload_path(it, path, sizeof path);
    size_t len; unsigned char *data = read_file(path, &len);
    if (!data || (long long)len != it->size) { free(data); return 0; }
    if (ht_clip_copy(g_clip, it->mime) < 0) { free(data); return 0; }
    free(g_source);
    g_source = data; g_source_len = len;
    flush_clip();
    mark_current(it->digest);
    return 1;
}

/* ---------- legacy wl-paste watcher retirement ---------- */

static void stop_legacy_watcher(void) {
    char pidpath[4352]; path_join(pidpath, sizeof pidpath, g_root, "watcher.pid");
    size_t len; unsigned char *buf = read_file(pidpath, &len);
    if (!buf) return;
    long pid = strtol((char *)buf, NULL, 10);
    free(buf);
    if (pid <= 1) return;
#ifdef SYS_pidfd_open
    int pfd = syscall(SYS_pidfd_open, pid, 0);
    if (pfd < 0) return;
    char cmdpath[64]; snprintf(cmdpath, sizeof cmdpath, "/proc/%ld/cmdline", pid);
    size_t clen; unsigned char *cmd = read_file(cmdpath, &clen);
    int match = 0;
    if (cmd) {
        /* split NULs in place by scanning */
        char *args[8]; int na = 0;
        char *start = (char *)cmd;
        for (size_t i = 0; i <= clen && na < 8; i++) {
            if (i == clen || cmd[i] == 0) {
                if (i > 0) args[na++] = start;
                start = (char *)cmd + i + 1;
            }
        }
        if (na > 3) {
            const char *a0 = strrchr(args[0], '/'); a0 = a0 ? a0 + 1 : args[0];
            const char *a2 = strrchr(args[2], '/'); a2 = a2 ? a2 + 1 : args[2];
            char rootbuf[4200];
            if (!strcmp(a0, "wl-paste") && !strcmp(args[1], "--watch")
                && !strcmp(a2, "clipboard_watch.sh")) {
                snprintf(rootbuf, sizeof rootbuf, "%s", args[3]);
                if (!strcmp(rootbuf, g_root)) match = 1;
            }
        }
        free(cmd);
    }
    if (match) {
#ifdef SYS_pidfd_send_signal
        syscall(SYS_pidfd_send_signal, pfd, SIGTERM, NULL, 0);
#endif
        unlink(pidpath);
    }
    close(pfd);
#endif
}

/* ---------- unix command server ---------- */

static int handle_client(int fd) {
    char line[1024]; size_t len = 0;
    struct timespec start; clock_gettime(CLOCK_MONOTONIC, &start);
    while (len < sizeof line - 1) {
        struct timespec now; clock_gettime(CLOCK_MONOTONIC, &now);
        long elapsed = (long)(now.tv_sec - start.tv_sec) * 1000 + (now.tv_nsec - start.tv_nsec) / 1000000;
        if (elapsed >= 1000) break;
        struct pollfd pfd = {.fd = fd, .events = POLLIN};
        if (poll(&pfd, 1, (int)(1000 - elapsed)) <= 0) break;
        ssize_t n = read(fd, line + len, sizeof line - 1 - len);
        if (n <= 0) break;
        len += (size_t)n;
        if (memchr(line, '\n', len)) break;
    }
    if (!len) return 0;
    line[len] = 0;
    char cmd[128] = "", arg1[128] = "", arg2[128] = "";
    sscanf(line, "%127s %127s %127s", cmd, arg1, arg2);
    int ok = 0;
    if (!strcmp(cmd, "ping")) ok = 1;
    else if (!strcmp(cmd, "clear")) { clear_items(); ok = 1; }
    else if (!strcmp(cmd, "copy") && valid_id(arg1)) {
        Item *it = find_item(arg1);
        ok = it && do_copy(it);
    } else if (!strcmp(cmd, "delete") && valid_id(arg1)) {
        ok = delete_item(arg1);
    } else if (!strcmp(cmd, "limits")) {
        long long a = strtoll(arg1, NULL, 10), b = strtoll(arg2, NULL, 10);
        if (a >= 1 && b >= 1) {
            g_max_items = a; g_max_bytes = b;
            if ((long long)g_count > g_max_items) commit();
            ok = 1;
        }
    }
    const char *reply = ok ? "ok\n" : "error\n";
    write_all_poll(fd, (const unsigned char *)reply, strlen(reply), 1000);
    return ok;
}

static char *find_on_path(const char *name) {
    const char *path = getenv("PATH");
    if (!path) return NULL;
    char buf[4096];
    snprintf(buf, sizeof buf, "%s", path);
    for (char *dir = strtok(buf, ":"); dir; dir = strtok(NULL, ":")) {
        char cand[4352];
        snprintf(cand, sizeof cand, "%s/%s", dir, name);
        if (access(cand, X_OK) == 0) return xstrdup(cand);
    }
    return NULL;
}

/* ---------- main ---------- */

static void on_signal(int sig) { (void)sig; g_stop = 1; }

int main(int argc, char **argv) {
    if (argc < 5) {
        fprintf(stderr, "usage: clipboardd <store> <lib> <items> <bytes>\n");
        return 2;
    }
    umask(0077);
    snprintf(g_root, sizeof g_root, "%s", argv[1]);
    g_max_items = strtoll(argv[3], NULL, 10);
    g_max_bytes = strtoll(argv[4], NULL, 10);
    if (g_max_items < 1 || g_max_bytes < 1) return 2;

    signal(SIGPIPE, SIG_IGN);
    struct sigaction sa; memset(&sa, 0, sizeof sa);
    sa.sa_handler = on_signal;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGINT, &sa, NULL);
    sigaction(SIGTERM, &sa, NULL);

    char sub[4352];
    mkdir_p(g_root);
    snprintf(sub, sizeof sub, "%s/items", g_root); mkdir_p(sub);
    snprintf(sub, sizeof sub, "%s/thumbs", g_root); mkdir_p(sub);

    char lockpath[4352]; path_join(lockpath, sizeof lockpath, g_root, "daemon.lock");
    int lockfd = open(lockpath, O_CREAT | O_RDWR | O_CLOEXEC, 0600);
    if (lockfd < 0) { perror("ht-clipboardd: daemon.lock"); return 1; }
    if (flock(lockfd, LOCK_EX | LOCK_NB) < 0) return 0; /* another daemon owns it */

    char marker[80], hex[25];
    random_hex(hex, sizeof hex);
    snprintf(marker, sizeof marker, "application/x-ht-shell-clipboard-%s", hex);
    g_clip = ht_clip_open(marker, on_receive, on_send, on_cancel);
    if (!g_clip) {
        fprintf(stderr, "ht-clipboardd: compositor does not expose ext-data-control-v1 or a seat\n");
        return 1;
    }
    flush_clip();
    g_magick = find_on_path("magick");

    stop_legacy_watcher();

    char storelock[4352]; path_join(storelock, sizeof storelock, g_root, "store.lock");
    int sfd = open(storelock, O_CREAT | O_RDWR | O_CLOEXEC, 0600);
    if (sfd >= 0) flock(sfd, LOCK_EX);
    load_index();
    commit();
    if (sfd >= 0) close(sfd);

    char sockpath[4352]; path_join(sockpath, sizeof sockpath, g_root, "daemon.sock");
    unlink(sockpath);
    int listenfd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (listenfd < 0) { perror("ht-clipboardd: socket"); return 1; }
    struct sockaddr_un addr; memset(&addr, 0, sizeof addr);
    addr.sun_family = AF_UNIX;
    snprintf(addr.sun_path, sizeof addr.sun_path, "%s", sockpath);
    if (bind(listenfd, (struct sockaddr *)&addr, sizeof addr) < 0) {
        perror("ht-clipboardd: bind");
        return 1;
    }
    if (listen(listenfd, 128) < 0) { perror("ht-clipboardd: listen"); return 1; }

    for (int i = 0; i < MAX_SENDS; i++) g_send_fds[i] = -1;
    int wl_fd = ht_clip_fd(g_clip);
    while (!g_stop) {
        struct pollfd pfds[16];
        int nfd = 0;
        pfds[nfd++] = (struct pollfd){.fd = wl_fd, .events = POLLIN};
        pfds[nfd++] = (struct pollfd){.fd = listenfd, .events = POLLIN};
        int cap_idx = -1;
        if (g_cap_fd >= 0) { cap_idx = nfd; pfds[nfd++] = (struct pollfd){.fd = g_cap_fd, .events = POLLIN}; }
        int send_pending = any_send_pending();
        if (send_pending) {
            for (int i = 0; i < MAX_SENDS; i++)
                if (g_send_fds[i] >= 0) pfds[nfd++] = (struct pollfd){.fd = g_send_fds[i], .events = POLLOUT};
        }
        for (int i = 0; i < g_thumb_count; i++)
            pfds[nfd++] = (struct pollfd){.fd = g_thumbs[i].outfd, .events = POLLIN};
        int timeout = (g_thumb_count || g_cap_fd >= 0 || send_pending) ? 100 : -1;
        int r = poll(pfds, nfd, timeout);
        if (r < 0) { if (errno == EINTR) continue; break; }
        if (r == 0) { reap_thumbs(); continue; }
        if (pfds[0].revents & POLLIN) {
            if (ht_clip_dispatch(g_clip) < 0) break;
            flush_clip();
        }
        if (pfds[1].revents & POLLIN) {
            int cfd = accept4(listenfd, NULL, NULL, SOCK_CLOEXEC);
            if (cfd >= 0) { handle_client(cfd); close(cfd); }
        }
        if (cap_idx >= 0 && pfds[cap_idx].revents) service_capture();
        else if (g_cap_fd >= 0 && elapsed_ms(&g_cap_start) >= 3000) service_capture();
        if (send_pending) service_sends();
        reap_thumbs();
    }

    cap_reset();
    send_reset_all();
    for (int i = 0; i < g_thumb_count; i++) if (g_thumbs[i].pid > 0) kill(g_thumbs[i].pid, SIGKILL);
    unlink(sockpath);
    ht_clip_close(g_clip);
    free(g_source);
    return 0;
}

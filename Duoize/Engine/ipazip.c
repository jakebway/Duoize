// ZIP reading and copying, with ZIP64 for apps over 4 GB. Needs only zlib, which iOS includes.
#define _FILE_OFFSET_BITS 64
#include "ipazip.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

const char *const ipazip_stopped = "Stopped.";
static const char *BROKEN = "This IPA is damaged or didn't finish downloading.";
static const char *FULL = "The new IPA couldn't be saved. Is your iPhone out of space?";
static const char *MEMORY = "There isn't enough memory for this app.";

enum { LOCAL = 0x04034b50, CENTRAL = 0x02014b50, END = 0x06054b50, END64 = 0x06064b50, LOCATOR64 = 0x07064b50, CHUNK = 1 << 18 };
#define MAX32 0xffffffffull

typedef struct {
    char *name;
    const uint8_t *raw;             // its record in the directory
    uint16_t flags, method, nameLen, extraLen, commentLen;
    uint32_t crc;
    uint64_t csize, size, offset;
} entry;

struct ipazip { FILE *f; uint64_t fileSize; uint8_t *dir; entry *e; int count; };

static uint16_t g16(const uint8_t *p) { return (uint16_t)(p[0] | p[1] << 8); }
static uint32_t g32(const uint8_t *p) { return g16(p) | (uint32_t)g16(p + 2) << 16; }
static uint64_t g64(const uint8_t *p) { return g32(p) | (uint64_t)g32(p + 4) << 32; }
static uint8_t *p16(uint8_t *p, uint32_t v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); return p + 2; }
static uint8_t *p32(uint8_t *p, uint32_t v) { return p16(p16(p, v & 0xffff), v >> 16); }
static uint8_t *p64(uint8_t *p, uint64_t v) { return p32(p32(p, (uint32_t)v), (uint32_t)(v >> 32)); }
static bool read_at(FILE *f, uint64_t at, void *to, size_t n) { return fseeko(f, (off_t)at, SEEK_SET) == 0 && fread(to, 1, n, f) == n; }

// MARK: Reading

static const char *read_directory(ipazip *z) {
    if (z->fileSize < 22) return "This isn't an IPA file.";
    size_t n = z->fileSize < 65557 ? (size_t)z->fileSize : 65557;
    uint8_t *tail = malloc(n);
    if (!tail) return MEMORY;
    if (!read_at(z->f, z->fileSize - n, tail, n)) { free(tail); return BROKEN; }
    long at = (long)n - 22;
    while (at >= 0 && g32(tail + at) != END) at--;
    if (at < 0) { free(tail); return BROKEN; }
    uint64_t count = g16(tail + at + 10), size = g32(tail + at + 12), offset = g32(tail + at + 16);
    if (at >= 20 && g32(tail + at - 20) == LOCATOR64) {
        uint8_t r[56];
        if (!read_at(z->f, g64(tail + at - 12), r, 56) || g32(r) != END64) { free(tail); return BROKEN; }
        count = g64(r + 32); size = g64(r + 40); offset = g64(r + 48);
    }
    free(tail);
    if (offset > z->fileSize || size > z->fileSize - offset || size > (1u << 30) || count > size / 46) return BROKEN;

    z->dir = malloc((size_t)size + 1);
    z->e = calloc((size_t)count + 1, sizeof(entry));
    if (!z->dir || !z->e) return MEMORY;
    if (!read_at(z->f, offset, z->dir, (size_t)size)) return BROKEN;
    const uint8_t *p = z->dir, *stop = z->dir + size;
    for (uint64_t i = 0; i < count; i++) {
        if (stop - p < 46 || g32(p) != CENTRAL) return BROKEN;
        entry *e = &z->e[z->count];
        *e = (entry){.raw = p, .flags = g16(p + 8), .method = g16(p + 10), .crc = g32(p + 16), .csize = g32(p + 20), .size = g32(p + 24),
                     .nameLen = g16(p + 28), .extraLen = g16(p + 30), .commentLen = g16(p + 32), .offset = g32(p + 42)};
        size_t len = 46u + e->nameLen + e->extraLen + e->commentLen;
        if ((size_t)(stop - p) < len) return BROKEN;
        // Sizes over 4 GB live in an extra field, in this order, only for the values that overflowed.
        const uint8_t *x = p + 46 + e->nameLen, *xe = x + e->extraLen;
        while (xe - x >= 4) {
            uint16_t id = g16(x), l = g16(x + 2);
            const uint8_t *q = x + 4;
            if (xe - q < l) break;
            const uint8_t *qe = q + l;
            if (id == 1) {
                if (e->size == MAX32 && qe - q >= 8) { e->size = g64(q); q += 8; }
                if (e->csize == MAX32 && qe - q >= 8) { e->csize = g64(q); q += 8; }
                if (e->offset == MAX32 && qe - q >= 8) e->offset = g64(q);
            }
            x = qe;
        }
        if (e->offset > z->fileSize || e->csize > z->fileSize - e->offset) return BROKEN;
        e->name = malloc(e->nameLen + 1u);
        if (!e->name) return MEMORY;
        memcpy(e->name, p + 46, e->nameLen);
        e->name[e->nameLen] = 0;
        z->count++;
        p += len;
    }
    return NULL;
}

const char *ipazip_open(const char *path, ipazip **out) {
    *out = NULL;
    ipazip *z = calloc(1, sizeof *z);
    if (!z) return MEMORY;
    z->f = fopen(path, "rb");
    if (!z->f) { free(z); return "The IPA couldn't be opened."; }
    fseeko(z->f, 0, SEEK_END);
    z->fileSize = (uint64_t)ftello(z->f);
    const char *err = read_directory(z);
    if (err) { ipazip_close(z); return err; }
    *out = z;
    return NULL;
}

void ipazip_close(ipazip *z) {
    if (!z) return;
    for (int i = 0; z->e && i < z->count; i++) free(z->e[i].name);
    free(z->e); free(z->dir);
    fclose(z->f);
    free(z);
}

int ipazip_count(const ipazip *z) { return z->count; }
const char *ipazip_name(const ipazip *z, int i) { return z->e[i].name; }
uint64_t ipazip_size(const ipazip *z, int i) { return z->e[i].size; }
int ipazip_find(const ipazip *z, const char *name) {
    for (int i = 0; i < z->count; i++) if (strcmp(z->e[i].name, name) == 0) return i;
    return -1;
}

/// Where an entry's compressed bytes start (0 when its header is wrong).
static uint64_t data_start(ipazip *z, const entry *e) {
    uint8_t h[30];
    if (!read_at(z->f, e->offset, h, 30) || g32(h) != LOCAL) return 0;
    uint64_t at = e->offset + 30 + g16(h + 26) + g16(h + 28);
    return at > z->fileSize || e->csize > z->fileSize - at ? 0 : at;
}

const char *ipazip_extract(ipazip *z, int index, const char *to) {
    const entry *e = &z->e[index];
    if (e->flags & 1) return "This IPA is password protected.";
    if (e->method != 0 && e->method != 8) return "This IPA uses a compression type Duoize can't read.";
    uint64_t at = data_start(z, e);
    if (!at) return BROKEN;
    FILE *out = fopen(to, "wb");
    uint8_t *in = malloc(CHUNK), *buf = malloc(CHUNK);
    z_stream s = {0};
    const char *err = !out ? FULL : !in || !buf || inflateInit2(&s, -15) != Z_OK ? MEMORY : NULL;
    bool started = !err;
    uint64_t left = e->csize, made = 0;
    uLong crc = crc32(0, NULL, 0);
    if (!err && fseeko(z->f, (off_t)at, SEEK_SET) != 0) err = BROKEN;
    int state = Z_OK;
    while (!err && left > 0 && state != Z_STREAM_END) {
        size_t n = left < CHUNK ? (size_t)left : CHUNK;
        if (fread(in, 1, n, z->f) != n) { err = BROKEN; break; }
        left -= n;
        if (e->method == 0) {
            crc = crc32(crc, in, (uInt)n); made += n;
            if (fwrite(in, 1, n, out) != n) err = FULL;
            continue;
        }
        s.next_in = in; s.avail_in = (uInt)n;
        do {
            s.next_out = buf; s.avail_out = CHUNK;
            state = inflate(&s, Z_NO_FLUSH);
            if (state != Z_OK && state != Z_STREAM_END && state != Z_BUF_ERROR) { err = BROKEN; break; }
            size_t got = CHUNK - s.avail_out;
            crc = crc32(crc, buf, (uInt)got); made += got;
            if (made > e->size) { err = BROKEN; break; }
            if (got && fwrite(buf, 1, got, out) != got) { err = FULL; break; }
        } while (s.avail_out == 0 && state != Z_STREAM_END);
    }
    if (started) inflateEnd(&s);
    if (!err && (made != e->size || (uint32_t)crc != e->crc)) err = BROKEN;
    if (out && fclose(out) != 0 && !err) err = FULL;
    free(in); free(buf);
    return err;
}

// MARK: Copying

typedef struct {
    FILE *f; uint64_t at;
    uint8_t *dir; size_t dirLen, dirCap; uint64_t count;
    uint8_t *in, *buf;
    ipazip_progress progress; void *ctx; uint64_t done, total;
} writer;

static bool put(writer *w, const void *p, size_t n) { w->at += n; return fwrite(p, 1, n, w->f) == n; }
static bool step(writer *w, uint64_t n) { w->done += n; return !w->progress || w->progress(w->done, w->total, w->ctx); }

static uint8_t *room(writer *w, size_t n) {
    if (w->dirLen + n > w->dirCap) {
        size_t cap = (w->dirLen + n) * 2 + 65536;
        uint8_t *d = realloc(w->dir, cap);
        if (!d) return NULL;
        w->dir = d; w->dirCap = cap;
    }
    uint8_t *p = w->dir + w->dirLen;
    w->dirLen += n;
    return p;
}

/// The small header in front of each file's data. Sizes over 4 GB go in an extra field.
static bool put_local(writer *w, uint16_t flags, uint16_t method, uint32_t when, uint32_t crc, uint64_t csize, uint64_t size, const char *name, uint16_t nameLen) {
    bool big = csize >= MAX32 || size >= MAX32;
    uint8_t h[50], *p = h;
    p = p32(p, LOCAL); p = p16(p, big ? 45 : 20); p = p16(p, flags); p = p16(p, method); p = p32(p, when); p = p32(p, crc);
    p = p32(p, big ? (uint32_t)MAX32 : (uint32_t)csize); p = p32(p, big ? (uint32_t)MAX32 : (uint32_t)size);
    p = p16(p, nameLen); p = p16(p, big ? 20 : 0);
    if (!put(w, h, 30) || !put(w, name, nameLen)) return false;
    if (!big) return true;
    p = p16(p, 1); p = p16(p, 16); p = p64(p, size); p64(p, csize);
    return put(w, h + 30, 20);
}

/// Adds one record to the new directory. `from` is the record it had before (permissions and dates are kept), or NULL for an added file.
static const char *put_record(writer *w, const entry *from, const char *name, uint16_t nameLen, bool executable,
                              uint16_t flags, uint16_t method, uint32_t when, uint32_t crc, uint64_t csize, uint64_t size, uint64_t offset) {
    uint8_t big[28], *b = big + 4;
    if (size >= MAX32) b = p64(b, size);
    if (csize >= MAX32) b = p64(b, csize);
    if (offset >= MAX32) b = p64(b, offset);
    size_t bigLen = b == big + 4 ? 0 : (size_t)(b - big);
    p16(p16(big, 1), (uint32_t)(b - big - 4));

    uint16_t extra = from ? from->extraLen : 0, comment = from ? from->commentLen : 0;
    uint8_t *start = room(w, 46u + nameLen + bigLen + extra + comment);
    if (!start) return MEMORY;
    uint8_t *p = start;
    uint16_t madeBy = from ? g16(from->raw + 4) : 0x031e;                              // 3 = Unix, so permissions count
    uint32_t attributes = from ? g32(from->raw + 38) : (uint32_t)(executable ? 0100755 : 0100644) << 16;
    p = p32(p, CENTRAL); p = p16(p, madeBy); p = p16(p, bigLen ? 45 : 20); p = p16(p, flags); p = p16(p, method); p = p32(p, when); p = p32(p, crc);
    p = p32(p, csize >= MAX32 ? (uint32_t)MAX32 : (uint32_t)csize); p = p32(p, size >= MAX32 ? (uint32_t)MAX32 : (uint32_t)size);
    p = p16(p, nameLen);
    uint8_t *extraLenAt = p;
    p = p16(p, 0); p = p16(p, comment); p = p16(p, 0); p = p16(p, from ? g16(from->raw + 36) : 0); p = p32(p, attributes);
    p = p32(p, offset >= MAX32 ? (uint32_t)MAX32 : (uint32_t)offset);
    memcpy(p, name, nameLen); p += nameLen;
    uint8_t *extras = p;
    memcpy(p, big, bigLen); p += bigLen;
    if (from) {
        const uint8_t *x = from->raw + 46 + from->nameLen, *xe = x + extra;
        while (xe - x >= 4) {                                                           // keep every extra field except the old sizes
            size_t l = 4u + g16(x + 2);
            if ((size_t)(xe - x) < l) break;
            if (g16(x) != 1) { memcpy(p, x, l); p += l; }
            x += l;
        }
    }
    if (p - extras > 0xffff) return BROKEN;
    p16(extraLenAt, (uint32_t)(p - extras));
    if (comment) { memcpy(p, from->raw + 46 + from->nameLen + extra, comment); p += comment; }
    w->dirLen = (size_t)(p - w->dir);
    w->count++;
    return NULL;
}

static const char *copy_entry(writer *w, ipazip *z, const entry *e) {
    uint64_t from = data_start(z, e), offset = w->at;
    if (!from) return BROKEN;
    uint16_t flags = e->flags & (uint16_t)~8;                       // sizes go in the header, not after the data
    uint32_t when = g32(e->raw + 12);
    if (!put_local(w, flags, e->method, when, e->crc, e->csize, e->size, e->name, e->nameLen)) return FULL;
    if (fseeko(z->f, (off_t)from, SEEK_SET) != 0) return BROKEN;
    for (uint64_t left = e->csize; left > 0;) {
        size_t n = left < CHUNK ? (size_t)left : CHUNK;
        if (fread(w->in, 1, n, z->f) != n) return BROKEN;
        if (!put(w, w->in, n)) return FULL;
        if (!step(w, n)) return ipazip_stopped;
        left -= n;
    }
    return put_record(w, e, e->name, e->nameLen, false, flags, e->method, when, e->crc, e->csize, e->size, offset);
}

static const char *add_file(writer *w, const entry *old, const ipazip_edit *edit) {
    FILE *f = fopen(edit->path, "rb");
    if (!f) return "A file for the new IPA is missing.";
    fseeko(f, 0, SEEK_END);
    uint64_t size = (uint64_t)ftello(f), offset = w->at, csize = 0;
    rewind(f);
    uint16_t method = old && old->method == 0 ? 0 : 8, nameLen = (uint16_t)strlen(edit->name);
    uint16_t flags = old ? old->flags & 0x800 : 0x800;
    uint32_t when = old ? g32(old->raw + 12) : (uint32_t)((46 << 9 | 1 << 5 | 1) << 16);   // 1 Jan 2026
    // The packed size and checksum aren't known yet: write a placeholder of the right length, and fill it in afterwards.
    uint64_t guess = size + size / 1000 + 1024;
    bool big = guess >= MAX32;
    uint64_t place = big ? MAX32 : 0;
    const char *err = put_local(w, flags, method, when, 0, place, place, edit->name, nameLen) ? NULL : FULL;
    uLong crc = crc32(0, NULL, 0);
    z_stream s = {0};
    if (!err && deflateInit2(&s, 6, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY) != Z_OK) err = MEMORY;
    uint64_t left = size;
    for (bool last = false; !err && !last;) {
        size_t n = left < CHUNK ? (size_t)left : CHUNK;
        if (n && fread(w->in, 1, n, f) != n) { err = BROKEN; break; }
        left -= n; last = left == 0;
        crc = crc32(crc, w->in, (uInt)n);
        if (method == 0) { csize += n; if (!put(w, w->in, n)) err = FULL; }
        else {
            s.next_in = w->in; s.avail_in = (uInt)n;
            do {
                s.next_out = w->buf; s.avail_out = CHUNK;
                deflate(&s, last ? Z_FINISH : Z_NO_FLUSH);
                size_t got = CHUNK - s.avail_out;
                csize += got;
                if (got && !put(w, w->buf, got)) { err = FULL; break; }
            } while (s.avail_out == 0);
        }
        if (!err && !step(w, n)) err = ipazip_stopped;
    }
    deflateEnd(&s);
    fclose(f);
    if (err) return err;
    uint64_t end = w->at;
    if (fseeko(w->f, (off_t)offset + 14, SEEK_SET) != 0) return FULL;
    uint8_t h[20], *p = p32(h, (uint32_t)crc);
    if (!big) { p = p32(p, (uint32_t)csize); p = p32(p, (uint32_t)size); if (fwrite(h, 1, 12, w->f) != 12) return FULL; }
    else {
        if (fwrite(h, 1, 4, w->f) != 4 || fseeko(w->f, (off_t)offset + 30 + nameLen + 4, SEEK_SET) != 0) return FULL;
        p = p64(h, size); p64(p, csize);
        if (fwrite(h, 1, 16, w->f) != 16) return FULL;
    }
    if (fseeko(w->f, (off_t)end, SEEK_SET) != 0) return FULL;
    return put_record(w, old, edit->name, nameLen, edit->executable, flags, method, when, (uint32_t)crc, csize, size, offset);
}

static bool finish(writer *w) {
    uint64_t at = w->at, size = w->dirLen;
    if (!put(w, w->dir, w->dirLen)) return false;
    if (w->count >= 0xffff || at >= MAX32 || size >= MAX32) {
        uint8_t r[76], *p = r;
        uint64_t here = w->at;
        p = p32(p, END64); p = p64(p, 44); p = p16(p, 0x031e); p = p16(p, 45); p = p32(p, 0); p = p32(p, 0);
        p = p64(p, w->count); p = p64(p, w->count); p = p64(p, size); p = p64(p, at);
        p = p32(p, LOCATOR64); p = p32(p, 0); p = p64(p, here); p32(p, 1);
        if (!put(w, r, 76)) return false;
    }
    uint8_t r[22], *p = r;
    uint32_t n = w->count >= 0xffff ? 0xffff : (uint32_t)w->count;
    p = p32(p, END); p = p32(p, 0); p = p16(p, n); p = p16(p, n);
    p = p32(p, size >= MAX32 ? (uint32_t)MAX32 : (uint32_t)size); p = p32(p, at >= MAX32 ? (uint32_t)MAX32 : (uint32_t)at); p16(p, 0);
    return put(w, r, 22);
}

const char *ipazip_copy(ipazip *z, const char *to, const ipazip_edit *edits, int count, ipazip_progress progress, void *ctx) {
    writer w = {.progress = progress, .ctx = ctx, .f = fopen(to, "wb"), .in = malloc(CHUNK), .buf = malloc(CHUNK)};
    bool *used = calloc((size_t)count + 1, sizeof(bool));
    const char *err = !w.f ? FULL : !w.in || !w.buf || !used ? MEMORY : NULL;
    for (int i = 0; i < z->count; i++) w.total += z->e[i].csize;
    for (int pass = 0; pass < 2 && !err; pass++) {
        for (int i = 0; pass == 0 && i < z->count && !err; i++) {
            const entry *e = &z->e[i];
            const ipazip_edit *edit = NULL;
            for (int k = 0; k < count; k++) if (strcmp(edits[k].name, e->name) == 0) { edit = &edits[k]; used[k] = true; }
            err = edit ? add_file(&w, e, edit) : copy_entry(&w, z, e);
        }
        for (int k = 0; pass == 1 && k < count && !err; k++) if (!used[k]) err = add_file(&w, NULL, &edits[k]);
    }
    if (!err && !finish(&w)) err = FULL;
    if (w.f && fclose(w.f) != 0 && !err) err = FULL;
    free(w.in); free(w.buf); free(w.dir); free(used);
    if (err) remove(to);
    return err;
}

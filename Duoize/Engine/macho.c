// Reads and edits the header of an iPhone program (Mach-O). Only the header is ever written; code is never touched.
#include "macho.h"
#include <fcntl.h>
#include <string.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

// The few constants we need, so this also builds on Linux for the tests.
enum {
    MAGIC_64 = 0xfeedfacf, MAGIC_32 = 0xfeedface, FAT = 0xcafebabe, FAT_64 = 0xcafebabf,
    CPU_ARM64 = 0x0100000c, FILE_EXECUTE = 2,
    CMD_SEGMENT_64 = 0x19, CMD_SIGNATURE = 0x1d, CMD_MIN_IPHONE = 0x25, CMD_BUILD = 0x32, CMD_ENCRYPT_64 = 0x2c,
    CMD_SOURCE_VERSION = 0x2a, CMD_FUNCTION_STARTS = 0x26, CMD_DATA_IN_CODE = 0x29,
    HEADER_64 = 32, SECTION_64 = 80, SEGMENT_64 = 72,
    ZEROFILL = 1, GB_ZEROFILL = 12, THREAD_ZEROFILL = 18,
    PLATFORM_IPHONE = 2,
};
static const uint32_t CMD_LOAD = 0xc, CMD_LOAD_WEAK = 0x80000018, CMD_REEXPORT = 0x8000001f;

typedef struct { uint8_t *p; uint64_t size; } bytes;
typedef struct { int fd; bytes all; } mapped;

static uint32_t rd32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static uint64_t rd64(const uint8_t *p) { uint64_t v; memcpy(&v, p, 8); return v; }
static void wr32(uint8_t *p, uint32_t v) { memcpy(p, &v, 4); }
static uint32_t be32(const uint8_t *p) { return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }
static uint64_t be64(const uint8_t *p) { return (uint64_t)be32(p) << 32 | be32(p + 4); }

static const char *map_file(const char *path, bool write, mapped *m) {
    m->fd = open(path, write ? O_RDWR : O_RDONLY);
    if (m->fd < 0) return "The app's program file couldn't be opened.";
    struct stat st;
    if (fstat(m->fd, &st) != 0 || st.st_size < HEADER_64) { close(m->fd); return "The app's program file is empty."; }
    m->all.size = (uint64_t)st.st_size;
    void *p = mmap(NULL, m->all.size, write ? PROT_READ | PROT_WRITE : PROT_READ, MAP_SHARED, m->fd, 0);
    if (p == MAP_FAILED) { close(m->fd); return "There isn't enough memory to open the app's program file."; }
    m->all.p = p;
    return NULL;
}

static const char *unmap(mapped *m, bool wrote) {
    const char *err = wrote && msync(m->all.p, m->all.size, MS_SYNC) != 0 ? "The change couldn't be saved. Is your iPhone out of space?" : NULL;
    munmap(m->all.p, m->all.size);
    close(m->fd);
    return err;
}

/// The load commands of one 64-bit version, checked so that walking them can never leave the file.
typedef struct {
    bytes b;
    uint32_t ncmds, cmdsize;
    uint8_t *build, *min, *crypt;       // the commands we care about, or NULL
    bool signature, helper;
    uint32_t room;                      // free bytes after the commands
    uint32_t spare;                     // bytes used by commands the app runs fine without
} slice;

/// Notes for debuggers and crash reports; iOS doesn't need them to run the app. Only dropped when space is short.
static bool expendable(uint32_t cmd) { return cmd == CMD_SOURCE_VERSION || cmd == CMD_FUNCTION_STARTS || cmd == CMD_DATA_IN_CODE; }

static bool ends_with(const char *s, size_t len, const char *tail) {
    size_t t = strlen(tail);
    return len >= t && memcmp(s + len - t, tail, t) == 0;
}

static const char *read_slice(bytes b, slice *s) {
    static const char *broken = "The app's program file is damaged.";
    memset(s, 0, sizeof *s);
    s->b = b;
    if (b.size < HEADER_64 || rd32(b.p) != MAGIC_64) return broken;
    s->ncmds = rd32(b.p + 16);
    s->cmdsize = rd32(b.p + 20);
    if ((uint64_t)HEADER_64 + s->cmdsize > b.size) return broken;
    uint64_t end = HEADER_64 + s->cmdsize, first = b.size, at = HEADER_64;
    for (uint32_t i = 0; i < s->ncmds; i++) {
        if (at + 8 > end) return broken;
        uint8_t *c = b.p + at;
        uint32_t cmd = rd32(c), size = rd32(c + 4);
        if (size < 8 || at + size > end) return broken;
        if (expendable(cmd)) s->spare += size;
        if (cmd == CMD_BUILD && size >= 24) {
            // An app can carry one per platform; the iPhone one is what counts.
            if (!s->build || rd32(c + 8) == PLATFORM_IPHONE) s->build = c;
        } else if (cmd == CMD_MIN_IPHONE && size >= 16) s->min = c;
        else if (cmd == CMD_ENCRYPT_64 && size >= 20) s->crypt = c;
        else if (cmd == CMD_SIGNATURE) s->signature = true;
        else if ((cmd == CMD_LOAD || cmd == CMD_LOAD_WEAK || cmd == CMD_REEXPORT) && size > 24) {
            uint32_t off = rd32(c + 8);
            if (off < size) {
                const char *name = (const char *)c + off;
                if (ends_with(name, strnlen(name, size - off), "/Frameworks/Duo.dylib")) s->helper = true;
            }
        } else if (cmd == CMD_SEGMENT_64 && size >= SEGMENT_64) {
            uint64_t fileoff = rd64(c + 40), filesize = rd64(c + 48);
            uint32_t n = rd32(c + 64);
            if ((uint64_t)SEGMENT_64 + (uint64_t)n * SECTION_64 > size) return broken;
            if (fileoff > 0 && filesize > 0 && fileoff < first) first = fileoff;
            for (uint32_t k = 0; k < n; k++) {
                uint8_t *sec = c + SEGMENT_64 + k * SECTION_64;
                uint32_t off = rd32(sec + 48), type = rd32(sec + 64) & 0xff;
                if (off && rd64(sec + 40) && type != ZEROFILL && type != GB_ZEROFILL && type != THREAD_ZEROFILL && off < first) first = off;
            }
        }
        at += size;
    }
    // Free space only counts while it is really empty.
    uint64_t q = end;
    while (q < first && q - end < 65536 && b.p[q] == 0) q++;
    s->room = (uint32_t)(q - end);
    return NULL;
}

typedef const char *(*visit)(bytes one, void *ctx);

/// Calls `fn` for every version in the file that is 64-bit iPhone code. `count` gets the number of versions in total.
static const char *each_arm64(bytes all, int *count, int *found, visit fn, void *ctx) {
    static const char *broken = "The app's program file is damaged.";
    *count = 0; *found = 0;
    uint32_t magic = be32(all.p);
    if (magic != FAT && magic != FAT_64) {
        *count = 1;
        if (rd32(all.p) == MAGIC_32) return NULL;
        if (rd32(all.p) != MAGIC_64) return "This isn't an iPhone app.";
        if (rd32(all.p + 4) != CPU_ARM64) return NULL;
        *found = 1;
        return fn(all, ctx);
    }
    uint32_t n = be32(all.p + 4), step = magic == FAT ? 20 : 32;
    if (n > 64 || 8 + (uint64_t)n * step > all.size) return broken;
    *count = (int)n;
    for (uint32_t i = 0; i < n; i++) {
        const uint8_t *a = all.p + 8 + i * step;
        uint64_t off = magic == FAT ? be32(a + 8) : be64(a + 8), size = magic == FAT ? be32(a + 12) : be64(a + 16);
        if (be32(a) != CPU_ARM64) continue;
        if (off > all.size || size > all.size - off || size < HEADER_64) return broken;
        ++*found;
        const char *err = fn((bytes){all.p + off, size}, ctx);
        if (err) return err;
    }
    return NULL;
}

static bool contains(bytes b, const char *text) { return memmem(b.p, b.size, text, strlen(text)) != NULL; }

static uint32_t sdk_of(const slice *s) { return s->build ? rd32(s->build + 16) : s->min ? rd32(s->min + 12) : 0; }

static const char *inspect_one(bytes b, void *ctx) {
    macho_info *o = ctx;
    slice s;
    const char *err = read_slice(b, &s);
    if (err) return err;
    if (rd32(b.p + 12) != FILE_EXECUTE) return "This isn't an app's program file.";
    bool firstOne = !o->arm64;
    uint32_t sdk = sdk_of(&s);
    o->arm64 = true;
    o->encrypted |= s.crypt && rd32(s.crypt + 16) != 0;
    if (firstOne || sdk < o->sdk) o->sdk = sdk;
    if (firstOne || s.room + s.spare < o->room) o->room = s.room + s.spare;
    o->helper = (firstOne || o->helper) && s.helper;
    o->minos = s.build ? rd32(s.build + 12) : s.min ? rd32(s.min + 8) : 0;
    o->platform = s.build ? rd32(s.build + 8) : s.min ? PLATFORM_IPHONE : 0;
    o->swiftui |= contains(b, "_$s7SwiftUI3AppPAAE4mainyyFZ");
    return NULL;
}

const char *macho_inspect(const char *path, macho_info *out) {
    memset(out, 0, sizeof *out);
    mapped m;
    const char *err = map_file(path, false, &m);
    if (err) return err;
    int found;
    err = each_arm64(m.all, &out->slices, &found, inspect_one, out);
    unmap(&m, false);
    return err;
}

/// Removes the expendable commands and closes the gaps.
static void make_room(slice *s) {
    uint8_t *from = s->b.p + HEADER_64, *to = from, *end = from + s->cmdsize;
    uint32_t left = 0;
    while (from < end) {
        uint32_t size = rd32(from + 4);
        if (!expendable(rd32(from))) { memmove(to, from, size); to += size; left++; }
        from += size;
    }
    memset(to, 0, (size_t)(end - to));
    wr32(s->b.p + 16, left);
    wr32(s->b.p + 20, (uint32_t)(to - s->b.p) - HEADER_64);
}

typedef struct { uint32_t sdk; bool exact; const char *helper; bool dry; } job;

static const char *patch_one(bytes b, void *ctx) {
    const job *j = ctx;
    slice s;
    const char *err = read_slice(b, &s);
    if (err) return err;
    if (s.crypt && rd32(s.crypt + 16) != 0) return "This app is still locked by the App Store.";

    uint32_t stamp = s.build || s.min ? 0 : 24;       // no version recorded at all: one has to be added
    uint32_t load = j->helper && !s.helper ? (uint32_t)((24 + strlen(j->helper) + 1 + 7) & ~7u) : 0;
    // The signing app adds its own 16-byte entry when there isn't one yet; leave it that space.
    uint32_t need = stamp + load + (stamp + load && !s.signature ? 16 : 0);
    if (need > s.room + s.spare) return "This app has no room left in its header for the helper it needs.";
    if (j->dry) return NULL;
    if (need > s.room) { make_room(&s); if ((err = read_slice(b, &s))) return err; }

    if (!stamp && (j->exact || sdk_of(&s) < j->sdk)) wr32(s.build ? s.build + 16 : s.min + 12, j->sdk);

    uint8_t *end = b.p + HEADER_64 + s.cmdsize;
    if (stamp) {
        const uint32_t cmd[6] = {CMD_BUILD, 24, PLATFORM_IPHONE, MACHO_SDK(11, 0), j->sdk, 0};
        memcpy(end, cmd, 24);
        end += 24;
    }
    if (load) {
        const uint32_t cmd[6] = {CMD_LOAD, load, 24, 2, 0x10000, 0x10000};     // name offset, timestamp, versions
        memcpy(end, cmd, 24);
        memcpy(end + 24, j->helper, strlen(j->helper));                       // the rest is already zero
    }
    wr32(b.p + 16, s.ncmds + (stamp ? 1 : 0) + (load ? 1 : 0));
    wr32(b.p + 20, s.cmdsize + stamp + load);
    return NULL;
}

const char *macho_patch(const char *path, uint32_t sdk, bool exact, const char *helper) {
    mapped m;
    const char *err = map_file(path, true, &m);
    if (err) return err;
    int count, found;
    job j = {sdk, exact, helper, true};
    err = each_arm64(m.all, &count, &found, patch_one, &j);       // first check everything, then write
    if (!err && !found) err = "This app is 32-bit only, and iOS can't run those any more.";
    if (!err) { j.dry = false; err = each_arm64(m.all, &count, &found, patch_one, &j); }
    const char *saved = unmap(&m, !err);
    return err ? err : saved;
}

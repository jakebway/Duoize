#ifndef DUOIZE_IPAZIP_H
#define DUOIZE_IPAZIP_H
#include <stdint.h>
#include <stdbool.h>

/// An IPA is a ZIP file. This reads one, and writes a copy in which only the files you name are different:
/// everything else is copied across still compressed, byte for byte.
typedef struct ipazip ipazip;

/// A file to replace (same `name`) or to add (new `name`) in the copy.
typedef struct {
    const char *name;       // path inside the IPA
    const char *path;       // the new contents, on disk
    bool executable;        // only used for added files
} ipazip_edit;

/// Called now and then with bytes done and bytes in total. Return false to stop.
typedef bool (*ipazip_progress)(uint64_t done, uint64_t total, void *ctx);

/// Functions returning text return NULL when they worked, or a short reason.
const char *ipazip_open(const char *path, ipazip **out);
void ipazip_close(ipazip *z);
int ipazip_count(const ipazip *z);
const char *ipazip_name(const ipazip *z, int index);
uint64_t ipazip_size(const ipazip *z, int index);
int ipazip_find(const ipazip *z, const char *name);        // -1 when it isn't there
const char *ipazip_extract(ipazip *z, int index, const char *to);
const char *ipazip_copy(ipazip *z, const char *to, const ipazip_edit *edits, int count, ipazip_progress progress, void *ctx);

extern const char *const ipazip_stopped;                   // what ipazip_copy returns when progress said stop
#endif

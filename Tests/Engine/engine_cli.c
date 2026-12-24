// Small command-line front for the engine, used by run.py.
#include "../../Duoize/Engine/macho.h"
#include "../../Duoize/Engine/ipazip.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int done(const char *err) { if (err) printf("error: %s\n", err); return err ? 1 : 0; }

int main(int c, char **v) {
    if (c == 3 && !strcmp(v[1], "inspect")) {
        macho_info i;
        const char *err = macho_inspect(v[2], &i);
        if (!err) printf("slices=%d arm64=%d encrypted=%d helper=%d swiftui=%d sdk=%x minos=%x platform=%u room=%u\n",
                         i.slices, i.arm64, i.encrypted, i.helper, i.swiftui, i.sdk, i.minos, i.platform, i.room);
        return done(err);
    }
    bool exact = !strcmp(v[1], "exact");
    if (c >= 4 && (exact || !strcmp(v[1], "patch"))) return done(macho_patch(v[2], (uint32_t)strtoul(v[3], NULL, 16), exact, c > 4 ? v[4] : NULL));
    ipazip *z;
    if (c == 5 && !strcmp(v[1], "extract")) {
        const char *err = ipazip_open(v[2], &z);
        if (err) return done(err);
        int i = ipazip_find(z, v[3]);
        err = i < 0 ? "not found" : ipazip_extract(z, i, v[4]);
        ipazip_close(z);
        return done(err);
    }
    if (c >= 4 && !strcmp(v[1], "copy")) {                       // copy in.ipa out.ipa [name file]...
        const char *err = ipazip_open(v[2], &z);
        if (err) return done(err);
        ipazip_edit e[8]; int n = 0;
        for (int i = 4; i + 1 < c && n < 8; i += 2) e[n++] = (ipazip_edit){v[i], v[i + 1], true};
        err = ipazip_copy(z, v[3], e, n, NULL, NULL);
        ipazip_close(z);
        return done(err);
    }
    return 2;
}

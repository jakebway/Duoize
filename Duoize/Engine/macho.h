#ifndef DUOIZE_MACHO_H
#define DUOIZE_MACHO_H
#include <stdint.h>
#include <stdbool.h>

/// What we need to know about an app's main program before changing anything.
typedef struct {
    int slices;             // number of CPU versions inside (1 for a normal app)
    bool arm64;             // has a 64-bit version (older 32-bit apps can't run on iOS 11+)
    bool encrypted;         // still locked by the App Store (FairPlay); can't be patched
    bool helper;            // already loads the Duoize helper
    bool swiftui;           // SwiftUI app: brings its own scene support
    uint32_t sdk;           // SDK it says it was built with, as 0xMMMMmmpp (lowest of its 64-bit versions)
    uint32_t minos;         // oldest iOS it runs on
    uint32_t platform;      // 2 = iPhone, 7 = simulator, 0 = not recorded
    uint32_t room;          // free bytes after the load commands (room to add the helper)
} macho_info;

#define MACHO_SDK(major, minor) ((uint32_t)(((major) << 16) | ((minor) << 8)))

/// All functions return NULL when they worked, or a short reason.
const char *macho_inspect(const char *path, macho_info *out);

/// Changes the file in place: raises the SDK version (with `exact`, also lowers it), and (if `helper` isn't NULL) makes the app load that library at launch.
/// Nothing is written unless every 64-bit version in the file can be changed.
const char *macho_patch(const char *path, uint32_t sdk, bool exact, const char *helper);
#endif

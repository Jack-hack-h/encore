#pragma once
#import "../AppStoreConnect.h"
#include <fcntl.h>
#include <mach-o/loader.h>
#include <string.h>
#include <unistd.h>

// Look at the main image's required libraries, including those with no symbol
// imports. A weak load, an embedded namesake or a malformed header is not proof.
static inline BOOL ELRequiresSymbols(const void *commands, size_t length, uint32_t count) {
    const char expected[] = "/System/Library/Frameworks/Symbols.framework/Symbols";
    const uint8_t *p = commands;
    BOOL found = NO;
    for (uint32_t i = 0; i < count; i++) {
        struct load_command cmd;
        if (length < sizeof cmd) return NO;
        memcpy(&cmd, p, sizeof cmd);
        if (cmd.cmdsize < sizeof cmd || cmd.cmdsize > length || cmd.cmdsize % 8) return NO;
        if (cmd.cmd == LC_LOAD_DYLIB || cmd.cmd == LC_REEXPORT_DYLIB) {
            struct dylib_command load;
            if (cmd.cmdsize < sizeof load) return NO;
            memcpy(&load, p, sizeof load);
            uint32_t offset = load.dylib.name.offset;
            if (offset < sizeof load || offset >= cmd.cmdsize) return NO;
            if (cmd.cmdsize - offset >= sizeof expected && !memcmp(p + offset, expected, sizeof expected)) found = YES;
        }
        length -= cmd.cmdsize;
        p += cmd.cmdsize;
    }
    return !length && found;
}

static inline BOOL ELConnectNeedsSymbols(NSString *path, NSDictionary *info, NSInteger major) {
    if (major != 16 || ![info[@"CFBundleIdentifier"] isEqual:ELConnectBundle]) return NO;
    NSString *name = info[@"CFBundleExecutable"];
    if (![name isKindOfClass:NSString.class] || !name.length || [name hasPrefix:@"."] || [name containsString:@"/"]) return NO;
    int fd = open([path stringByAppendingPathComponent:name].fileSystemRepresentation, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) return NO;
    struct mach_header_64 h;
    BOOL found = NO;
    if (pread(fd, &h, sizeof h, 0) == sizeof h && h.magic == MH_MAGIC_64 && h.filetype == MH_EXECUTE &&
        h.sizeofcmds && h.sizeofcmds < (1 << 20)) {
        NSMutableData *data = [NSMutableData dataWithLength:h.sizeofcmds];
        if (pread(fd, data.mutableBytes, h.sizeofcmds, sizeof h) == h.sizeofcmds)
            found = ELRequiresSymbols(data.bytes, data.length, h.ncmds);
    }
    close(fd);
    return found;
}

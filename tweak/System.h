// Which iOS this phone has, for the parts that differ: 16, 17, or 0 for one that Encore Lite does not support. One package serves both, and
// each part asks here when it runs. What apps get is separate all the way: a set of libraries for iOS 16, and one for each of 17.0 to 17.3.
#pragma once
#include <TargetConditionals.h>
#import <Foundation/Foundation.h>

static inline int ELSystemOf(NSOperatingSystemVersion v) {
    return v.majorVersion == 16 ? 16 : v.majorVersion == 17 && v.minorVersion <= 3 ? 17 : 0;
}
static inline int ELSystem(void) {
#if TARGET_OS_OSX
    return 16;              // the tests
#else
    return ELSystemOf(NSProcessInfo.processInfo.operatingSystemVersion);
#endif
}

// EncoreInstaller: let iOS 16 download and install apps that require iOS 17 or 18.
//
// Loaded into installd and its helpers, where the installer compares an app's minimum version with the system's, and
// into appstored, where the App Store tells Apple which version to send. App Store Connect follows the compatibility switch. Also loaded into
// the App Store itself, whose pages compare an app's minimum version with the system's.
// Create /private/var/tmp/encore-installer.off to get the system's own behaviour back.
#import "../AppStoreConnect.h"
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <os/log.h>
#include <unistd.h>

// The newest version whose apps iOS 16 can decrypt: apps that require iOS 26 come only with newer FairPlay data.
static NSString *const kVersion = @"18.7", *const kBuild = @"22H20";

static BOOL enabled(void) { return access("/private/var/tmp/encore-installer.off", F_OK) != 0; }

// Apps from decrypt.day (tweak/store) are installed with the version spoof off.
static BOOL installs(void) { return enabled() || access("/private/var/tmp/encore-decryptday.on", F_OK) == 0; }

static IMP hook(Class cls, const char *name, id block) {
    Method m = cls ? class_getInstanceMethod(cls, sel_registerName(name)) : NULL;
    return m ? method_setImplementation(m, imp_implementationWithBlock(block)) : NULL;
}

// ------------------------------------------------------------------------------------------------- installing

static NSString *bundleID(id bundle) {
    SEL s = @selector(identifier);
    NSString *identifier = [bundle respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(bundle, s) : nil;
    return [identifier isKindOfClass:NSString.class] ? identifier : nil;
}

static BOOL thirdParty(id bundle) {
    NSString *identifier = bundleID(bundle);
    return identifier.length && !ELAppleIdentifier(identifier);
}

// The installer also compares with 2.9.9 to recognize old Apple Watch layouts. That answer has to stay as it is.
static BOOL watchLayoutTest(id version) { return [[version description] isEqual:@"2.9.9"]; }

static BOOL allow(BOOL answer, id bundle, id version, NSError *__autoreleasing *error) {
    if (answer || watchLayoutTest(version) || !installs() || !thirdParty(bundle)) return answer;
    if (error) *error = nil;
    return YES;
}

// Only the OS comparison can return MIInstallerErrorDomain 9 here. All
// metadata, identity and signature validation remains with the installer.
static BOOL connectVersionError(NSString *identifier, NSError *error, BOOL compatibility, BOOL native) {
    return compatibility && !native && [identifier isEqual:ELConnectBundle] &&
           [error.domain isEqual:@"MIInstallerErrorDomain"] && error.code == 9;
}

static BOOL versionResult(BOOL answer, id bundle, id version, NSError *why, NSError *__autoreleasing *error) {
    if (answer) return YES;
    if (error) *error = why;
    NSString *identifier = bundleID(bundle);
    if ([identifier isEqual:ELConnectBundle]) {
        const BOOL compatible = !watchLayoutTest(version) && connectVersionError(identifier, why, enabled(), ELConnectActive());
        os_log(OS_LOG_DEFAULT, "EncoreInstaller: Connect OS comparison, error %ld, compatibility %d", (long)why.code, compatible);
        if (!compatible) return NO;
        if (error) *error = nil;
        return YES;
    }
    return allow(NO, bundle, version, error);
}

// Whether no app has the identifier of this extension.
static BOOL leftBehind(id bundle) {
    SEL parent = sel_registerName("parentBundleID"), find = sel_registerName("appBundleContainerWithIdentifier:createIfNeeded:created:error:");
    Class containers = objc_getClass("MIBundleContainer");
    if (![containers respondsToSelector:find] || !thirdParty(bundle)) return NO;
    if (![bundle respondsToSelector:parent] || ![((id (*)(id, SEL))objc_msgSend)(bundle, parent) length]) return NO;
    NSMutableArray *names = [NSMutableArray arrayWithObject:((id (*)(id, SEL))objc_msgSend)(bundle, @selector(identifier))];
    SEL signedAs = sel_registerName("codeInfoIdentifier");
    NSString *other = [bundle respondsToSelector:signedAs] ? ((id (*)(id, SEL))objc_msgSend)(bundle, signedAs) : nil;
    if (other.length) [names addObject:other];
    for (NSString *name in names)
        if (((id (*)(id, SEL, id, BOOL, BOOL *, NSError **))objc_msgSend)(containers, find, name, NO, NULL, NULL)) return NO;
    return YES;
}

static void hookInstaller(void) {
    dlopen("/System/Library/PrivateFrameworks/InstalledContentLibrary.framework/InstalledContentLibrary", RTLD_LAZY);
    Class bundle = objc_getClass("MIBundle");
    typedef NSError *__autoreleasing *Error;
    {
        SEL s = sel_registerName("isApplicableToOSVersion:error:");
        __block IMP old = NULL;
        old = hook(bundle, sel_getName(s), ^BOOL(id self, id os, Error error) {
            NSError *why = nil;
            BOOL ok = ((BOOL (*)(id, SEL, id, Error))old)(self, s, os, &why);
            return versionResult(ok, self, os, why, error);
        });
    }
    {
        SEL s = sel_registerName("isMinimumOSVersion:applicableToOSVersion:error:");
        __block IMP old = NULL;
        old = hook(bundle, sel_getName(s), ^BOOL(id self, id minimum, id os, Error error) {
            NSError *why = nil;
            BOOL ok = ((BOOL (*)(id, SEL, id, id, Error))old)(self, s, minimum, os, &why);
            return versionResult(ok, self, os, why, error);
        });
    }
    {
        SEL s = sel_registerName("_isMinimumOSVersion:applicableToOSVersion:requiredOS:error:");
        __block IMP old = NULL;
        old = hook(bundle, sel_getName(s), ^BOOL(id self, id minimum, id os, unsigned long long required, Error error) {
            NSError *why = nil;
            BOOL ok = ((BOOL (*)(id, SEL, id, id, unsigned long long, Error))old)(self, s, minimum, os, required, &why);
            return versionResult(ok, self, os, why, error);
        });
    }
    {   // Extension points that iOS 16 does not know.
        SEL s = sel_registerName("validateBundleMetadataWithError:");
        __block IMP old = NULL;
        old = hook(objc_getClass("MIExtensionKitBundle"), sel_getName(s), ^BOOL(id self, Error error) {
            return allow(((BOOL (*)(id, SEL, Error))old)(self, s, error), self, nil, error);
        });
    }
    {   // An extension whose identifier "is already installed" as an app. The system asks for a data folder of that name, and a program of the
        // extension that was once started by itself leaves one behind: then the app could not be installed again (ChatGPT, issue 5). Only an
        // app that is really there counts.
        SEL s = sel_registerName("hasNoConflictsWithOtherInstalledEntitiesForSigningInfo:error:");
        __block IMP old = NULL;
        old = hook(objc_getClass("MIExecutableBundle"), sel_getName(s), ^BOOL(id self, id signing, Error error) {
            NSError *why = nil;
            if (((BOOL (*)(id, SEL, id, Error))old)(self, s, signing, &why)) return YES;
            if (error) *error = why;
            if (why.code != 81 || ![why.domain isEqual:@"MIInstallerErrorDomain"]) return NO;
            return leftBehind(self) ? allow(NO, self, nil, error) : NO;
        });
    }
}

// ----------------------------------------------------------------------------------------------- downloading

// The request that asks for an app names the system version in its body.
static NSURLRequest *storeVersionRequest(NSURLRequest *request, NSDictionary *system, BOOL paused) {
    NSPropertyListFormat format = NSPropertyListXMLFormat_v1_0;
    NSMutableDictionary *body = [NSPropertyListSerialization propertyListWithData:request.HTTPBody options:NSPropertyListMutableContainers format:&format error:nil];
    if (![body isKindOfClass:NSDictionary.class]) return request;
    NSString *version = kVersion, *build = kBuild;
    // Direct product-page and Purchased taps have no temporary trial file.
    // Only an explicit request for an older build selects the native route.
    BOOL apple = ELApplePurchase(body) && (paused || !ELConnectPurchase(body));
    if (paused && !apple) return request;
    if (apple) {
        // A cloud redownload may reuse metadata prepared before the pause.
        // AMSDevice can now report the real OS while the request still
        // contains Encore's previous version or build.
        if (!system) system = [NSDictionary dictionaryWithContentsOfFile:@"/System/Library/CoreServices/SystemVersion.plist"];
        version = system[@"ProductVersion"];
        build = system[@"ProductBuildVersion"];
        if (![version isKindOfClass:NSString.class] || ![build isKindOfClass:NSString.class] ||
            !version.length || !build.length) return request;
    }
    BOOL changed = NO;
    for (NSString *key in @[@"osVersion", @"mtOsVersion"]) {
        if (!body[key] || [body[key] isEqual:version] || (apple && ![body[key] isEqual:kVersion])) continue;
        body[key] = version;
        changed = YES;
    }
    for (NSString *key in @[@"osBuildNumber", @"mtOsBuildNumber"]) {
        if (!body[key] || [body[key] isEqual:build] || (apple && ![body[key] isEqual:kBuild])) continue;
        body[key] = build;
        changed = YES;
    }
    NSData *data = changed ? [NSPropertyListSerialization dataWithPropertyList:body format:format options:0 error:nil] : nil;
    if (!data) return request;
    NSMutableURLRequest *copy = [request mutableCopy];
    copy.HTTPBody = data;
    [copy setValue:[NSString stringWithFormat:@"%lu", (unsigned long)data.length] forHTTPHeaderField:@"Content-Length"];
    return copy;
}

static BOOL overrideStoreVersion(void) { return enabled() && !ELConnectActive(); }

static NSURLRequest *withStoreVersion(NSURLRequest *request) {
    NSURL *url = request.URL;
    NSString *host = url.host.lowercaseString;
    if (!enabled() || ![url.scheme.lowercaseString isEqual:@"https"] || ![url.lastPathComponent isEqual:@"buyProduct"] ||
        !([host isEqual:@"buy.itunes.apple.com"] || [host hasSuffix:@".buy.itunes.apple.com"]) || !request.HTTPBody.length) return request;
    return storeVersionRequest(request, nil, ELConnectActive());
}

static void hookStore(void) {
    dlopen("/System/Library/PrivateFrameworks/AppleMediaServices.framework/AppleMediaServices", RTLD_LAZY);
    Class device = object_getClass(objc_getClass("AMSDevice")), session = objc_getClass("AMSURLSession");
    for (NSArray *pair in @[@[@"productVersion", kVersion], @[@"buildVersion", kBuild]]) {
        SEL s = NSSelectorFromString(pair[0]); NSString *newer = pair[1];
        __block IMP old = NULL;
        old = hook(device, sel_getName(s), ^id(id self) { return overrideStoreVersion() ? newer : ((id (*)(id, SEL))old)(self, s); });
    }
    {
        SEL s = sel_registerName("dataTaskWithRequest:completionHandler:");
        __block IMP old = NULL;
        old = hook(session, sel_getName(s), ^id(id self, NSURLRequest *request, id handler) {
            return ((id (*)(id, SEL, id, id))old)(self, s, withStoreVersion(request), handler);
        });
    }
    {
        SEL s = sel_registerName("dataTaskWithRequest:");
        __block IMP old = NULL;
        old = hook(session, sel_getName(s), ^id(id self, NSURLRequest *request) {
            return ((id (*)(id, SEL, id))old)(self, s, withStoreVersion(request));
        });
    }
}

// ------------------------------------------------------------------------------------------------- store pages

static NSInteger number(id value) {     // a JSValue
    SEL s = sel_registerName("toInt32");
    if ([value respondsToSelector:s]) return ((int32_t (*)(id, SEL))objc_msgSend)(value, s);
    return [value respondsToSelector:@selector(integerValue)] ? [value integerValue] : NSIntegerMax;
}

// The scripts behind the store's pages ask the host whether the system is new enough for an app, and put a banner on its
// page when it is not. Only they get the newer answer: the App Store's own code goes on seeing the real version.
static void hookPages(void) {
    dlopen("/System/Library/PrivateFrameworks/JetEngine.framework/JetEngine", RTLD_LAZY);
    NSArray<NSString *> *newest = [kVersion componentsSeparatedByString:@"."];
    const NSInteger newestMajor = newest[0].integerValue, newestMinor = newest[1].integerValue;
    SEL s = sel_registerName("isOSAtLeast:::");
    __block IMP old = NULL;
    old = hook(objc_getClass("JetEngine.JSHostObject"), sel_getName(s), ^BOOL(id self, id major, id minor, id patch) {
        if (((BOOL (*)(id, SEL, id, id, id))old)(self, s, major, minor, patch)) return YES;
        const NSInteger wanted = number(major);
        return overrideStoreVersion() && (wanted < newestMajor || (wanted == newestMajor && number(minor) <= newestMinor));
    });
}

__attribute__((constructor)) static void start(void) {
    // Nothing at all while the App Store is still being loaded: EncoreStore.m says why.
    if (!strcmp(getprogname(), "AppStore")) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion == 16) hookPages(); });
        return;
    }
    @autoreleasepool {
        if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion != 16) return;
        hookInstaller();
        if (!strcmp(getprogname(), "appstored")) hookStore();
        os_log(OS_LOG_DEFAULT, "EncoreInstaller: loaded in %{public}s", getprogname());
    }
}

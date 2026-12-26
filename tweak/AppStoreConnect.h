#pragma once
#import <Foundation/Foundation.h>
#include <sys/stat.h>
#include <time.h>

// Apple distributes App Store Connect separately from the built-in App Store.
// Keep its downloads on Apple's own path, including cloud redownloads.
static NSString *const ELConnectBundle = @"com.apple.AppStoreConnect";
static NSString *const ELConnectItem = @"1234793120";
static NSString *const ELConnectListing = @"https://apps.apple.com/app/id1234793120";
static NSString *const ELConnectWebsite = @"https://appstoreconnect.apple.com/";
// appstored asks for the system version before it has an item ID. Only
// suspend the store override, never change the user's installer switch.
static NSString *const ELConnectWindow = @"/private/var/tmp/encore-connect-native";

static inline BOOL ELConnectRecent(time_t started, time_t now) {
    return started > 0 && now >= started && now - started < 120;
}

static inline BOOL ELConnectActive(void) {
    struct stat st;
    return !lstat(ELConnectWindow.fileSystemRepresentation, &st) && S_ISREG(st.st_mode) &&
        st.st_uid == 501 && ELConnectRecent(st.st_mtime, time(NULL));
}

// Only user applications under the container root are enumerated by encore-patch.
static inline BOOL ELAppleIdentifier(id value) {
    return [value isKindOfClass:NSString.class] && [value length] > 10 &&
           [value rangeOfString:@"com.apple." options:NSAnchoredSearch | NSCaseInsensitiveSearch].location == 0;
}

// Conflicting item IDs or bundle metadata must not select Connect compatibility.
static inline BOOL ELConnectPurchase(NSDictionary *body) {
    BOOL found = NO;
    for (NSString *key in @[@"salableAdamId", @"adamId", @"itemId", @"appAdamId"]) {
        id value = body[key];
        if (!value) continue;
        if ([value isKindOfClass:NSNumber.class]) value = [value stringValue];
        if (![value isEqual:ELConnectItem]) return NO;
        found = YES;
    }
    for (NSString *key in @[@"bundleId", @"bundleIdentifier", @"softwareVersionBundleId"]) {
        if (!body[key]) continue;
        if (![body[key] isEqual:ELConnectBundle]) return NO;
        found = YES;
    }
    return found;
}

static inline BOOL ELApplePurchase(NSDictionary *body) {
    for (NSString *key in @[@"salableAdamId", @"adamId", @"itemId", @"appAdamId"]) {
        id value = body[key];
        if ([value isKindOfClass:NSNumber.class]) value = [value stringValue];
        if ([value isEqual:ELConnectItem]) return YES;
    }
    for (NSString *key in @[@"bundleId", @"bundleIdentifier", @"softwareVersionBundleId"])
        if (ELAppleIdentifier(body[key])) return YES;
    return NO;
}

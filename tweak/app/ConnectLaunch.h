#pragma once
#import "../AppStoreConnect.h"
#import <dlfcn.h>
#import <os/log.h>

// The system looks for the framework before any UIKit plug-in can run.
// Request fallbacks on this one foreground launch only. Never replace a
// system framework, set the caller's environment or change the app bundle.
static inline BOOL ELConnectTrial(NSDictionary *info, NSInteger major) {
    return major == 16 && [info[@"CFBundleIdentifier"] isEqual:ELConnectBundle] &&
        [info[@"CFBundleShortVersionString"] isEqual:@"3.3.1"] && [info[@"CFBundleVersion"] isEqual:@"1367.1"];
}

static inline NSDictionary *ELConnectPaths(void) {
    return @{@"DYLD_FALLBACK_FRAMEWORK_PATH": @"/var/jb/usr/lib/encore-lite/connect",
             @"DYLD_FALLBACK_LIBRARY_PATH": @"/var/jb/usr/lib/encore-lite"};
}

static inline BOOL ELConnectProviders(NSFileManager *files) {
    NSDictionary *paths = ELConnectPaths();
    NSString *frameworks = paths[@"DYLD_FALLBACK_FRAMEWORK_PATH"], *libraries = paths[@"DYLD_FALLBACK_LIBRARY_PATH"];
    for (NSString *name in @[@"Symbols.framework/Symbols", @"TipKit.framework/TipKit"])
        if (![files isReadableFileAtPath:[frameworks stringByAppendingPathComponent:name]]) return NO;
    for (NSString *name in @[@"libswiftObservation.dylib", @"EncoreApps16.dylib"])
        if (![files isReadableFileAtPath:[libraries stringByAppendingPathComponent:name]]) return NO;
    return YES;
}

@protocol ELConnectService
+ (instancetype)serviceWithDefaultShellEndpoint;
+ (instancetype)optionsWithDictionary:(NSDictionary *)dictionary;
- (void)openApplication:(NSString *)identifier withOptions:(id)options completion:(void (^)(id, NSError *))completion;
@end

// FrontBoard may reject a launch or ignore launch options on this device.
// An accepted request alone does not imply that dyld completed successfully.
static inline BOOL ELConnectLaunch(void (^completion)(NSError *)) {
    static void *framework;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        framework = dlopen("/System/Library/PrivateFrameworks/FrontBoardServices.framework/FrontBoardServices", RTLD_LAZY | RTLD_LOCAL);
    });
    if (!framework || !ELConnectProviders(NSFileManager.defaultManager)) return NO;
    NSString *const __unsafe_unretained *debug = (NSString *const __unsafe_unretained *)dlsym(framework, "FBSOpenApplicationOptionKeyDebuggingOptions");
    NSString *const __unsafe_unretained *environment = (NSString *const __unsafe_unretained *)dlsym(framework, "FBSDebugOptionKeyEnvironment");
    Class service = NSClassFromString(@"FBSOpenApplicationService"), options = NSClassFromString(@"FBSOpenApplicationOptions");
    if (!debug || !*debug || !environment || !*environment ||
        ![service respondsToSelector:@selector(serviceWithDefaultShellEndpoint)] ||
        ![options respondsToSelector:@selector(optionsWithDictionary:)]) return NO;
    id client = [(Class<ELConnectService>)service serviceWithDefaultShellEndpoint];
    id request = [(Class<ELConnectService>)options optionsWithDictionary:@{*debug: @{*environment: ELConnectPaths()}}];
    if (!request || ![client respondsToSelector:@selector(openApplication:withOptions:completion:)]) return NO;
    os_log(OS_LOG_DEFAULT, "EncoreLite: requesting Connect framework fallbacks");
    [(id<ELConnectService>)client openApplication:ELConnectBundle withOptions:request completion:^(id process, NSError *error) {
        os_log(OS_LOG_DEFAULT, "EncoreLite: Connect launch request error %ld", (long)error.code);
        dispatch_async(dispatch_get_main_queue(), ^{ completion(error); });
    }];
    return YES;
}

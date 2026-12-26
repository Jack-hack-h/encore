// clang -fobjc-arc -Wall -Werror -framework Foundation tweak/tests/AppStoreConnect.m -o /tmp/connect-test && /tmp/connect-test
// Offline download metadata and placeholder checks. No Apple account, device or network required.
#import "../installer/EncoreInstaller.m"
#include <assert.h>
#import "../app/ConnectDependencies.h"
#import "../../shims/common/SystemVersion.h"

static void check(NSDictionary *item, BOOL apple, NSPropertyListFormat format) {
    NSMutableDictionary *body = [item mutableCopy];
    [body addEntriesFromDictionary:@{@"osVersion": @"18.7", @"mtOsVersion": @"18.7",
                                     @"osBuildNumber": @"22H20", @"mtOsBuildNumber": @"22H20",
                                     @"unchanged": @123}];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://example.invalid/"]];
    request.HTTPBody = [NSPropertyListSerialization dataWithPropertyList:body format:format options:0 error:nil];
    NSDictionary *system = @{@"ProductVersion": @"16.3.1", @"ProductBuildVersion": @"20D67"};
    BOOL connect = ELConnectPurchase(item);
    NSURLRequest *result = storeVersionRequest(request, system, NO);
    NSPropertyListFormat actual;
    NSDictionary *parsed = [NSPropertyListSerialization propertyListWithData:result.HTTPBody options:0 format:&actual error:nil];
    assert(actual == format);
    assert([parsed[@"unchanged"] isEqual:@123]);
    assert([parsed[@"osVersion"] isEqual:apple && !connect ? @"16.3.1" : kVersion]);
    assert([parsed[@"mtOsVersion"] isEqual:parsed[@"osVersion"]]);
    assert([parsed[@"osBuildNumber"] isEqual:apple && !connect ? @"20D67" : kBuild]);
    assert([parsed[@"mtOsBuildNumber"] isEqual:parsed[@"osBuildNumber"]]);
    NSURLRequest *paused = storeVersionRequest(request, system, YES);
    if (connect) {
        // A direct cloud tap with no temporary marker must keep compatibility.
        assert(result == request);
        NSDictionary *native = [NSPropertyListSerialization propertyListWithData:paused.HTTPBody options:0 format:NULL error:nil];
        assert([native[@"osVersion"] isEqual:@"16.3.1"] && [native[@"osBuildNumber"] isEqual:@"20D67"]);
        NSURLRequest *direct = storeVersionRequest(paused, system, NO);
        NSDictionary *updated = [NSPropertyListSerialization propertyListWithData:direct.HTTPBody options:0 format:NULL error:nil];
        assert([updated isEqual:body]);
        assert(storeVersionRequest(paused, system, YES) == paused);
        return;
    }
    if (apple) {
        assert([result valueForHTTPHeaderField:@"Content-Length"].integerValue == (NSInteger)result.HTTPBody.length);
        assert(storeVersionRequest(request, @{}, YES) == request);
        assert(storeVersionRequest(request, @{}, NO) == request);
        NSDictionary *restored = [NSPropertyListSerialization propertyListWithData:paused.HTTPBody options:0 format:NULL error:nil];
        assert([restored isEqual:parsed]);
        assert(storeVersionRequest(request, @{@"ProductVersion": @17, @"ProductBuildVersion": @"test"}, YES) == request);
        assert(storeVersionRequest(paused, system, YES) == paused);
        assert(storeVersionRequest(paused, system, NO) == paused);

        // A partial cache hit must not overwrite unrelated or absent fields.
        [body removeObjectForKey:@"osBuildNumber"];
        body[@"mtOsVersion"] = @"16.3.1";
        body[@"mtOsBuildNumber"] = @"other";
        request.HTTPBody = [NSPropertyListSerialization dataWithPropertyList:body format:format options:0 error:nil];
        NSURLRequest *mixed = storeVersionRequest(request, system, YES);
        body[@"osVersion"] = @"16.3.1";
        assert([[NSPropertyListSerialization propertyListWithData:mixed.HTTPBody options:0 format:NULL error:nil] isEqual:body]);
    } else {
        assert(result == request && paused == request);
        body[@"osVersion"] = @"16.3.1";
        request.HTTPBody = [NSPropertyListSerialization dataWithPropertyList:body format:format options:0 error:nil];
        assert(storeVersionRequest(request, system, YES) == request);
        NSURLRequest *normal = storeVersionRequest(request, system, NO);
        NSDictionary *updated = [NSPropertyListSerialization propertyListWithData:normal.HTTPBody options:0 format:NULL error:nil];
        assert([updated[@"osVersion"] isEqual:kVersion]);
    }
}

static void checkRequiredFramework(void) {
    struct {
        struct dylib_command load;
        char path[64];
    } command = {
        .load = {.cmd = LC_LOAD_DYLIB, .cmdsize = sizeof command, .dylib.name.offset = sizeof(struct dylib_command)},
        .path = "/System/Library/Frameworks/Symbols.framework/Symbols"
    };
    assert(ELRequiresSymbols(&command, sizeof command, 1));
    for (size_t n = 0; n < sizeof command; ++n) assert(!ELRequiresSymbols(&command, n, 1));
    assert(!ELRequiresSymbols(&command, sizeof command, 2));
    command.load.cmd = LC_LOAD_WEAK_DYLIB;
    assert(!ELRequiresSymbols(&command, sizeof command, 1));
    command.load.cmd = LC_REEXPORT_DYLIB;
    assert(ELRequiresSymbols(&command, sizeof command, 1));
    command.load.dylib.name.offset = UINT32_MAX;
    assert(!ELRequiresSymbols(&command, sizeof command, 1));
    command.load.dylib.name.offset = sizeof(struct dylib_command);
    command.path[strlen(command.path)] = '2';
    assert(!ELRequiresSymbols(&command, sizeof command, 1));
    strcpy(command.path, "@rpath/Symbols.framework/Symbols");
    assert(!ELRequiresSymbols(&command, sizeof command, 1));
}

int main(void) {
    @autoreleasepool {
        checkRequiredFramework();
        NSError *minimum = [NSError errorWithDomain:@"MIInstallerErrorDomain" code:9 userInfo:nil];
        // 16.3.1 rejects the 3.3.1 placeholder (required OS 18.0) before downloading.
        assert(connectVersionError(ELConnectBundle, minimum, YES, NO));
        assert(!connectVersionError(ELConnectBundle, minimum, NO, NO));
        assert(!connectVersionError(ELConnectBundle, minimum, YES, YES));
        assert(!connectVersionError(@"com.apple.AppStoreConnect.Widget", minimum, YES, NO));
        assert(!connectVersionError(@"com.apple.TestFlight", minimum, YES, NO));
        assert(!connectVersionError(ELConnectBundle, [NSError errorWithDomain:@"Other" code:9 userInfo:nil], YES, NO));
        assert(!connectVersionError(ELConnectBundle, [NSError errorWithDomain:@"MIInstallerErrorDomain" code:81 userInfo:nil], YES, NO));
        assert(!connectVersionError(ELConnectBundle, nil, YES, NO));
        assert(!ELConnectPurchase(@{@"itemId": @1234793120, @"bundleId": @"com.apple.Other"}));
        assert(!ELConnectPurchase(@{@"adamId": @1, @"bundleIdentifier": ELConnectBundle}));
        assert(ELConnectPurchase(@{@"itemId": @1234793120, @"bundleId": ELConnectBundle}));
        assert(ELConnectRecent(1000, 1000));
        assert(ELConnectRecent(1000, 1119));
        assert(!ELConnectRecent(1000, 1120));
        assert(!ELConnectRecent(1000, 999));
        assert(!ELConnectRecent(0, 1));
        check(@{@"salableAdamId": @1234793120}, YES, NSPropertyListBinaryFormat_v1_0);
        check(@{@"itemId": @1234793120, @"bundleId": @"com.apple.TestFlight"}, YES, NSPropertyListBinaryFormat_v1_0);
        check(@{@"itemId": @"1234793120"}, YES, NSPropertyListXMLFormat_v1_0);
        check(@{@"bundleIdentifier": @"com.apple.AppStoreConnect"}, YES, NSPropertyListBinaryFormat_v1_0);
        check(@{@"bundleId": @"com.apple.TestFlight"}, YES, NSPropertyListXMLFormat_v1_0);
        check(@{@"softwareVersionBundleId": @"com.apple.iMovie"}, YES, NSPropertyListBinaryFormat_v1_0);
        check(@{@"bundleId": @"org.example.com.apple.AppStoreConnect"}, NO, NSPropertyListXMLFormat_v1_0);
        check(@{@"bundleId": @"com.apples.reader"}, NO, NSPropertyListBinaryFormat_v1_0);
        check(@{@"bundleId": @1}, NO, NSPropertyListBinaryFormat_v1_0);
        check(@{@"adamId": @"12347931201"}, NO, NSPropertyListBinaryFormat_v1_0);
        check(@{@"itemId": @[]}, NO, NSPropertyListXMLFormat_v1_0);
        assert(!ELMeetsMinimum(@"16.3.1", @"16.4"));
        assert(ELMeetsMinimum(@"16.4", @"16.4.0"));
        assert(!ELMeetsMinimum(@"16.3.1", @"17.0"));
        assert(ELMeetsMinimum(@"16.3.1", @"16.3"));
        assert(!ELMeetsMinimum(@"16.3.1", @"16.3.2"));
        assert(!ELMeetsMinimum(@"16.3.1", @"16.bad"));
        assert(ELMeetsMinimum(@"16.6", @"16.6.0"));
        assert(ELMeetsMinimum(@"16.6.1", @"16.5"));
        assert(!ELMeetsMinimum(@"16.6", @"16.6.1"));
        assert(!ELMeetsMinimum(@"16.7.12", @"17.0"));
        assert(!ELMeetsMinimum(@"16.7", @""));
        puts("App Store Connect version selection passed");
    }
}

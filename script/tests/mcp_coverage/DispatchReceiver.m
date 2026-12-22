// Synthetic plugin entry. No bundle in this fixture invokes a real Helper.
#import <Foundation/Foundation.h>

@interface RECEIVER : NSObject
@end

@implementation RECEIVER
- (void)activate {}
- (void)deactivate {}
- (NSString *)provider {
    return [NSBundle bundleForClass:self.class].bundleIdentifier;
}
- (NSString *)performAction:(NSString *)action payloadJSON:(NSString *)payload {
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center postNotificationName:@"FixtureRoute" object:self.provider
                        userInfo:@{@"action":action, @"payload":payload ?: @""}];
    NSString *mode = [NSUserDefaults.standardUserDefaults stringForKey:@"fixture.reply"];
    NSDictionary *body = nil;
    if ([payload hasPrefix:@"{"]) {
        body = [NSJSONSerialization JSONObjectWithData:[payload dataUsingEncoding:NSUTF8StringEncoding]
                                               options:0 error:NULL];
    }
    BOOL denied = [mode hasSuffix:@"denied"];
    if ([self.provider hasSuffix:@".gateway"]) {
        if ([action hasSuffix:@"Async"]) {
            if ([mode hasPrefix:@"legacy"]) return nil;
            if ([mode isEqualToString:@"mismatch"]) return @"{\"async\":true,\"requestID\":\"other\"}";
            if ([mode isEqualToString:@"malformed"]) return @"[]";
            if ([mode isEqualToString:@"rejected"]) return @"{\"ok\":false,\"error\":\"fixture-denied\"}";
            // An event belonging to a different operation must not complete this one.
            NSString *event = @"OneBoardGatewayHelperOperationDidFinish";
            [center postNotificationName:event object:nil userInfo:@{@"requestID":@"other", @"ok":@NO}];
            [center postNotificationName:event object:nil
                                userInfo:@{@"requestID":body[@"requestID"] ?: @"", @"ok":@(!denied),
                                           @"error":denied ? @"fixture-denied" : @""}];
            return [NSString stringWithFormat:@"{\"ok\":true,\"async\":true,\"requestID\":\"%@\"}",body[@"requestID"]];
        }
        if ([mode isEqualToString:@"legacy-bad"]) return @"{}";
        return denied ? @"{\"ok\":false,\"error\":\"fixture-denied\"}" : @"{\"ok\":true}";
    }
    if ([self.provider hasSuffix:@".app-uninstaller"] && [action hasSuffix:@"Async"]) {
        [center postNotificationName:@"OneBoardUninstallerHelperOperationDidFinish" object:nil
                            userInfo:@{@"error":denied ? @"fixture-denied" : @""}];
    }
    if ([self.provider hasSuffix:@".calendar"] && [mode isEqualToString:@"unavailable"]) return nil;
    if ([action isEqualToString:@"searchPaletteAsync"]) return body[@"id"];
    return @"ok";
}
@end

#ifdef COMBINED_IMAGE
@interface OneBoardScreenMemoryPluginEntry : RECEIVER
@end
@implementation OneBoardScreenMemoryPluginEntry
- (NSString *)provider { return @"com.oneboard.plugin.screen-memory"; }
@end
#endif

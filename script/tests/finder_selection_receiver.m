#import <Foundation/Foundation.h>
@interface FixtureReceiver : NSObject
@property(nonatomic, copy) NSString *paths;
@end
@implementation FixtureReceiver
- (void)activate { self.paths = @"[]"; }
- (void)deactivate { self.paths = @"[]"; }
- (NSString*)performAction:(NSString*)action payloadJSON:(NSString*)payload {
    if([action isEqualToString:@"receive"]) {
        NSDictionary *data=[NSJSONSerialization JSONObjectWithData:[payload dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        self.paths=[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:data[@"paths"] options:0 error:nil] encoding:NSUTF8StringEncoding];
    }
    return self.paths;
}
@end

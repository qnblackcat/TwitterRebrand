#import "TRCommon.h"

// The X app draws the logo at the top of the home timeline (at rest and while
// pulling to refresh) with a Lottie animation of the X, not with an image, so the
// image hooks cannot reach it. Turning the feature off brings back the classic
// header and refresh indicator, like NeoFreeBird does when it is branded Twitter.

static NSString* const kRefreshLogoSwitch = @"ios_home_timeline_logo_pull_to_refresh_enabled";

static BOOL TRIsRefreshLogoSwitch(NSString* key) {
    return [key isKindOfClass:[NSString class]] && [key isEqualToString:kRefreshLogoSwitch];
}

%group FeatureSwitchHooks

%hook TFSFeatureSwitches

- (BOOL)boolForKey:(NSString*)key {
    return TRIsRefreshLogoSwitch(key) ? NO : %orig;
}

- (BOOL)unsafePeekBoolForKey:(NSString*)key {
    return TRIsRefreshLogoSwitch(key) ? NO : %orig;
}

%end

%hook TFSInstrumentedFeatureSwitches

- (BOOL)boolForKey:(NSString*)key {
    return TRIsRefreshLogoSwitch(key) ? NO : %orig;
}

- (BOOL)unsafePeekBoolForKey:(NSString*)key {
    return TRIsRefreshLogoSwitch(key) ? NO : %orig;
}

%end

%end

%ctor {
    if (TRIsProcess(TR_TWITTER_BUNDLE_ID)) {
        %init(FeatureSwitchHooks);
    }
}

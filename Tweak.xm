#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <substrate.h>
#import <string.h>

// Known-working IDS registration protocol version (matches iOS 18.5).
static const NSInteger kFMTTargetProtocolVersion = 1850;

static Class FMTRegistrationMessageClass;
static id (*FMTAdditionalMessageHeadersOriginal)(id, SEL);

static id FMTAdditionalMessageHeaders(id self, SEL _cmd) {
    id headers = FMTAdditionalMessageHeadersOriginal(self, _cmd);
    if (!FMTRegistrationMessageClass || ![self isKindOfClass:FMTRegistrationMessageClass]) {
        return headers;
    }
    if (![headers isKindOfClass:NSDictionary.class]) {
        return headers;
    }
    id protocolValue = headers[@"x-protocol-version"];
    BOOL isString = [protocolValue isKindOfClass:NSString.class];
    BOOL isNumber = [protocolValue isKindOfClass:NSNumber.class];
    if (!isString && !isNumber) {
        return headers;
    }
    NSInteger currentVersion = [protocolValue integerValue];
    if (currentVersion <= 0 || currentVersion >= kFMTTargetProtocolVersion) {
        return headers;
    }
    NSMutableDictionary *updated = [headers mutableCopy];
    updated[@"x-protocol-version"] = isNumber
        ? @(kFMTTargetProtocolVersion)
        : [NSString stringWithFormat:@"%ld", (long)kFMTTargetProtocolVersion];
    return updated;
}

__attribute__((constructor))
static void FMTInit(void) {
    @autoreleasepool {
        NSOperatingSystemVersion osVersion = NSProcessInfo.processInfo.operatingSystemVersion;
        if (osVersion.majorVersion != 17) {
            return;
        }
        FMTRegistrationMessageClass = objc_getClass("IDSRegistrationMessage");
        if (!FMTRegistrationMessageClass) {
            return;
        }
        SEL selector = sel_registerName("additionalMessageHeaders");
        Method method = class_getInstanceMethod(FMTRegistrationMessageClass, selector);
        if (!method) {
            return;
        }
        const char *encoding = method_getTypeEncoding(method);
        if (!encoding || strcmp(encoding, "@16@0:8") != 0) {
            return;
        }
        MSHookMessageEx(FMTRegistrationMessageClass,
                        selector,
                        (IMP)FMTAdditionalMessageHeaders,
                        (IMP *)&FMTAdditionalMessageHeadersOriginal);
    }
}

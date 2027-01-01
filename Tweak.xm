#import <Foundation/Foundation.h>
#import <Network/Network.h>
#import <UserNotifications/UserNotifications.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <substrate.h>
#import <dlfcn.h>
#import <notify.h>
#import <string.h>
#import <sys/stat.h>
#import <sys/sysctl.h>

// Known-working IDS registration protocol version (matches iOS 18.5).
static const NSInteger kFMTTargetProtocolVersion = 1850;

static Class FMTRegistrationMessageClass;
static id (*FMTAdditionalMessageHeadersOriginal)(id, SEL);
static BOOL FMTSentTargetVersion;

static id FMTAdditionalMessageHeaders(id self, SEL _cmd) {
    id headers = FMTAdditionalMessageHeadersOriginal(self, _cmd);
    if (![self isKindOfClass:FMTRegistrationMessageClass]) {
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
    if (currentVersion <= 0) {
        return headers;
    }
    __atomic_store_n(&FMTSentTargetVersion, YES, __ATOMIC_RELAXED);
    if (currentVersion >= kFMTTargetProtocolVersion) {
        return headers;
    }
    NSMutableDictionary *updated = [headers mutableCopy];
    updated[@"x-protocol-version"] = isNumber
        ? @(kFMTTargetProtocolVersion)
        : [NSString stringWithFormat:@"%ld", (long)kFMTTargetProtocolVersion];
    return updated;
}

// after a reboot ios can register before the jailbreak loads this tweak, which
// puts the old version back, so ask for one new registration per boot, using the
// same call ios makes itself. facetime stays on and no settings change

static NSString *const kFMTGroupService = @"com.apple.private.alloy.facetime.multi";
static CFStringRef const kFMTRegisteredKey = CFSTR("FixMyFaceTimeRegistered");
static const int64_t kFMTFirstDelay = 2;
static const int64_t kFMTSettledDelay = 16;
static const int64_t kFMTLastDelay = 5 * 60;
static const int64_t kFMTAnswerDelay = 2 * 60;
static const NSInteger kFMTMostTries = 3;

static BOOL FMTHasMethod(Class owner, SEL selector, const char *encoding) {
    const char *actual = method_getTypeEncoding(class_getInstanceMethod(owner, selector));
    return actual && strcmp(actual, encoding) == 0;
}

static BOOL FMTResponds(id object, SEL selector, const char *encoding) {
    return FMTHasMethod(object_getClass(object), selector, encoding);
}

static id FMTGet(id object, const char *name) {
    SEL selector = sel_registerName(name);
    if (!FMTResponds(object, selector, "@16@0:8")) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}

static id FMTGetWith(id object, const char *name, id argument) {
    SEL selector = sel_registerName(name);
    if (!FMTResponds(object, selector, "@24@0:8@16")) return nil;
    return ((id (*)(id, SEL, id))objc_msgSend)(object, selector, argument);
}

static BOOL FMTIs(id object, const char *name, BOOL expected) {
    SEL selector = sel_registerName(name);
    if (!FMTResponds(object, selector, "B16@0:8")) return NO;
    return ((BOOL (*)(id, SEL))objc_msgSend)(object, selector) == expected;
}

// this boot plus this copy of the tweak, so a reinstall registers again too
static NSString *FMTCurrentRegistration(void) {
    char boot[64] = {0};
    size_t size = sizeof(boot) - 1;
    Dl_info info;
    struct stat file;
    if (sysctlbyname("kern.bootsessionuuid", boot, &size, NULL, 0) != 0 || !boot[0]) return nil;
    if (!dladdr(&FMTRegistrationMessageClass, &info) || stat(info.dli_fname, &file) != 0) return nil;
    return [NSString stringWithFormat:@"%s-%llu", boot, (unsigned long long)file.st_ino];
}

// the try is saved before registering, so a crash can't make it repeat forever
// once it has worked, the plain value is saved and nothing happens until next time
static BOOL FMTSaveRegistration(NSString *registration) {
    CFPreferencesSetAppValue(kFMTRegisteredKey, (__bridge CFStringRef)registration, kCFPreferencesCurrentApplication);
    return CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication);
}

// the accounts that are switched on for group calls, none means facetime is off
static NSArray *FMTGroupAccounts(void) {
    id services = FMTGet(objc_getClass("IDSDServiceController"), "sharedInstance");
    id controller = FMTGet(objc_getClass("IDSDAccountController"), "sharedInstance");
    id service = FMTGetWith(services, "serviceWithIdentifier:", kFMTGroupService);
    id accounts = service ? FMTGetWith(controller, "accountsOnService:", service) : nil;
    if (!FMTIs(controller, "isLoading", NO)) return nil;
    if (![accounts isKindOfClass:NSArray.class]) return nil;
    NSMutableArray *enabled = [NSMutableArray array];
    for (id account in accounts) {
        if (FMTIs(account, "isEnabled", YES) && FMTIs(account, "isAdHocAccount", NO)) [enabled addObject:account];
    }
    return enabled;
}

// ids drops a registration without a word if there is no push token or sim yet
static BOOL FMTIsReady(id account) {
    id registration = FMTGet(account, "registration");
    id push = FMTGet(account, "pushHandler");
    if (FMTResponds(push, sel_registerName("pushToken"), "@16@0:8") && !FMTGet(push, "pushToken")) return NO;
    SEL type = sel_registerName("registrationType");
    BOOL isPhoneNumber = FMTResponds(registration, type, "i16@0:8") && ((int (*)(id, SEL))objc_msgSend)(registration, type) == 0;
    if (isPhoneNumber && FMTIs(registration, "canSendRegistration", NO)) return NO;
    return FMTIs(account, "isRegistrationActive", YES) &&
        [FMTGet(registration, "registrationCert") isKindOfClass:NSData.class] &&
        FMTResponds(account, sel_registerName("reregister"), "v16@0:8");
}

// ids remembers for a day that someone can't be group called. turning facetime
// off and on clears that for this service, so do the same
static void FMTForgetGroupStatus(void) {
    id statuses = FMTGet(objc_getClass("IDSIDStatusQueryController"), "sharedInstance");
    SEL selector = sel_registerName("removeCachedEntriesForService:");
    if (!FMTResponds(statuses, selector, "v24@0:8@16")) return;
    ((void (*)(id, SEL, id))objc_msgSend)(statuses, selector, kFMTGroupService);
}

// says how it went with the facetime icon, through the notification center ios
// already has in this process

static NSString *const kFMTNotification = @"com.shalamand3r.fixmyfacetime";

@interface UNNotificationIcon : NSObject
+ (instancetype)iconForApplicationIdentifier:(NSString *)identifier;
@end

@interface UNMutableNotificationContent (FixMyFaceTime)
- (void)setIcon:(UNNotificationIcon *)icon;
- (void)setHasDefaultAction:(BOOL)hasDefaultAction;
- (void)setShouldBackgroundDefaultAction:(BOOL)shouldBackground;
- (void)setShouldAuthenticateDefaultAction:(BOOL)shouldAuthenticate;
@end

static void FMTNotify(NSString *title, NSString *body, NSString *problem) {
    id daemon = FMTGet(objc_getClass("IDSDaemon"), "sharedInstance");
    UNUserNotificationCenter *center = FMTGet(FMTGet(daemon, "firewallNotificationCenter"), "notificationCenter");
    UNMutableNotificationContent *content = [[objc_getClass("UNMutableNotificationContent") alloc] init];
    Class icons = objc_getClass("UNNotificationIcon");
    if (!center || !content) return;
    content.title = title;
    content.body = body;
    content.sound = [objc_getClass("UNNotificationSound") defaultSound];
    if ([icons respondsToSelector:@selector(iconForApplicationIdentifier:)] && [content respondsToSelector:@selector(setIcon:)]) {
        [content setIcon:[icons iconForApplicationIdentifier:@"com.apple.facetime"]];
    }
    if ([content respondsToSelector:@selector(setHasDefaultAction:)]) [content setHasDefaultAction:problem != nil];
    if (problem) {
        // send the tap here (after unlocking) instead of trying to open an app
        if ([content respondsToSelector:@selector(setShouldBackgroundDefaultAction:)]) [content setShouldBackgroundDefaultAction:YES];
        if ([content respondsToSelector:@selector(setShouldAuthenticateDefaultAction:)]) [content setShouldAuthenticateDefaultAction:YES];
        content.userInfo = @{kFMTNotification: [problem stringByAppendingString:@"\n\nIf group calls don’t work, turn FaceTime off and on in Settings."]};
    }
    [center addNotificationRequest:[objc_getClass("UNNotificationRequest") requestWithIdentifier:kFMTNotification content:content trigger:nil]
             withCompletionHandler:nil];
}

// tapping the failed one shows what went wrong
static void (*FMTTappedOriginal)(id, SEL, id, UNNotificationResponse *, id);

static void FMTTapped(id self, SEL _cmd, id center, UNNotificationResponse *response, id completion) {
    UNNotificationContent *content = response.notification.request.content;
    NSString *problem = content.userInfo[kFMTNotification];
    if ([problem isKindOfClass:NSString.class]) {
        CFUserNotificationDisplayNotice(0, 0, NULL, NULL, NULL, (__bridge CFStringRef)content.title, (__bridge CFStringRef)problem, CFSTR("OK"));
    }
    FMTTappedOriginal(self, _cmd, center, response, completion);
}

static void FMTHookTaps(void) {
    Class center = objc_getClass("IDSFirewallNotificationCenter");
    SEL selector = sel_registerName("userNotificationCenter:didReceiveNotificationResponse:withCompletionHandler:");
    if (!FMTHasMethod(center, selector, "v40@0:8@16@24@?32")) return;
    MSHookMessageEx(center, selector, (IMP)FMTTapped, (IMP *)&FMTTappedOriginal);
}

// hears back from ios about the registrations below, only used on ids's own queue
@interface FMTListener : NSObject
@property (nonatomic, strong) NSMutableArray *waiting;
@property (nonatomic, copy) NSString *registration;
@property (nonatomic, copy) NSString *problem;
@property (nonatomic) BOOL worked;
@end

@implementation FMTListener

- (id)accountFor:(id)registration {
    for (id account in self.waiting) {
        if (registration && FMTGet(account, "registration") == registration) return account;
    }
    return nil;
}

- (void)registrationController:(id)controller registrationSucceeded:(id)registration {
    id account = [self accountFor:registration];
    if (!account) return;
    if (!__atomic_load_n(&FMTSentTargetVersion, __ATOMIC_RELAXED)) {
        self.problem = @"iOS registered without the patch.";
        return;
    }
    self.worked = YES;
    [self.waiting removeObjectIdenticalTo:account];
    if (self.waiting.count > 0) return;
    FMTSaveRegistration(self.registration);
    FMTNotify(@"FaceTime Patched", @"Group calls, SharePlay, and Live Captions all work now.", nil);
}

- (void)registrationController:(id)controller registrationFailed:(id)registration error:(long long)error info:(id)info {
    // by now ios may have taken the registration off the account, so go by the service
    if ([FMTGet(registration, "serviceIdentifier") isEqual:kFMTGroupService]) self.problem = [NSString stringWithFormat:@"Apple didn’t accept it (error %lld).", error];
}

// give it some time before calling it failed
// if it still works out later, the patched notification replaces this one
- (void)checkForProblem {
    BOOL turnedOff = YES;
    for (id account in self.waiting) {
        if (FMTIs(account, "isRegistrationActive", YES)) turnedOff = NO;
    }
    if (self.waiting.count == 0 || (turnedOff && !self.problem)) return;
    NSString *problem = self.problem ?: @"Apple didn’t answer. Check your internet.";
    if (self.worked) {
        FMTSaveRegistration(self.registration);
        FMTNotify(@"FaceTime Partly Patched", @"One of your numbers or emails didn’t work. Tap to see why.", problem);
        return;
    }
    FMTNotify(@"FaceTime Not Patched", @"Tap to see why.", problem);
}

@end

static void FMTListen(NSArray *accounts, NSString *registration, dispatch_queue_t queue) {
    static FMTListener *listener;
    id controller = FMTGet(objc_getClass("IDSRegistrationController"), "sharedInstance");
    SEL selector = sel_registerName("addListener:");
    if (!FMTResponds(controller, selector, "v24@0:8@16")) return;
    listener = [FMTListener new];
    listener.waiting = [accounts mutableCopy];
    listener.registration = registration;
    ((void (*)(id, SEL, id))objc_msgSend)(controller, selector, listener);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kFMTAnswerDelay * NSEC_PER_SEC), queue, ^{
        [listener checkForProblem];
    });
}

// goes ahead right away if there is internet, otherwise as soon as there is
static void FMTWhenOnline(dispatch_queue_t queue, dispatch_block_t block) {
    nw_path_monitor_t monitor = nw_path_monitor_create();
    __block BOOL done = NO;
    nw_path_monitor_set_queue(monitor, queue);
    nw_path_monitor_set_update_handler(monitor, ^(nw_path_t path) {
        if (done || nw_path_get_status(path) != nw_path_status_satisfied) return;
        done = YES;
        nw_path_monitor_cancel(monitor);
        block();
    });
    nw_path_monitor_start(monitor);
}

static void FMTRegister(NSArray *accounts, NSString *registration, dispatch_queue_t queue) {
    FMTForgetGroupStatus();
    FMTListen(accounts, registration, queue);
    for (id account in accounts) {
        ((void (*)(id, SEL))objc_msgSend)(account, sel_registerName("reregister"));
    }
}

static void FMTRegisterAfter(int64_t delay, NSString *registration, NSString *thisTry) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        // ids aborts if anyone asks for this queue before it has been set up. that
        // happens before the main queue runs, so it is safe to ask from here
        dispatch_queue_t (*primaryQueue)(void) = (dispatch_queue_t (*)(void))dlsym(RTLD_DEFAULT, "im_primary_base_queue");
        dispatch_queue_t queue = primaryQueue ? primaryQueue() : nil;
        if (!queue) return;
        dispatch_async(queue, ^{
            // before the first unlock ids would only put it off, so wait for the unlock
            if (FMTIs(FMTGet(objc_getClass("IMSystemMonitor"), "sharedInstance"), "isUnderFirstDataProtectionLock", YES)) {
                int token = 0;
                notify_register_dispatch("com.apple.mobile.keybagd.lock_status", &token, dispatch_get_main_queue(), ^(int current) {
                    notify_cancel(current);
                    FMTRegisterAfter(kFMTFirstDelay, registration, thisTry);
                });
                return;
            }
            // the first 30 seconds can be early, so until then look again if facetime
            // seems to be off or anything is missing
            BOOL settled = delay >= kFMTSettledDelay;
            NSArray *enabled = FMTGroupAccounts();
            if (settled && enabled && enabled.count == 0) return;
            NSMutableArray *accounts = [NSMutableArray array];
            for (id account in enabled) {
                if (FMTIsReady(account)) [accounts addObject:account];
            }
            BOOL allThere = accounts.count > 0 && (settled || accounts.count == enabled.count);
            if (!allThere) {
                if (delay * 2 > kFMTLastDelay) {
                    FMTNotify(@"FaceTime Not Patched", @"Tap to see why.", @"FaceTime didn’t finish starting up.");
                    return;
                }
                FMTRegisterAfter(delay * 2, registration, thisTry);
                return;
            }
            FMTWhenOnline(queue, ^{
                // facetime may have been turned off while waiting
                NSMutableArray *ready = [NSMutableArray array];
                for (id account in accounts) {
                    if (FMTIsReady(account)) [ready addObject:account];
                }
                if (ready.count > 0 && FMTSaveRegistration(thisTry)) FMTRegister(ready, registration, queue);
            });
        });
    });
}

static void FMTRegisterOncePerBoot(void) {
    NSString *registration = FMTCurrentRegistration();
    if (!registration) return;
    id saved = CFBridgingRelease(CFPreferencesCopyAppValue(kFMTRegisteredKey, kCFPreferencesCurrentApplication));
    NSString *tryPrefix = [registration stringByAppendingString:@" try "];
    NSInteger tries = 0;
    if ([saved isKindOfClass:NSString.class] && [saved hasPrefix:tryPrefix]) {
        tries = [[saved substringFromIndex:tryPrefix.length] integerValue];
    }
    if ([saved isEqual:registration] || tries >= kFMTMostTries) return;
    FMTRegisterAfter(kFMTFirstDelay, registration, [tryPrefix stringByAppendingFormat:@"%ld", (long)tries + 1]);
}

__attribute__((constructor))
static void FMTInit(void) {
    @autoreleasepool {
        NSOperatingSystemVersion osVersion = NSProcessInfo.processInfo.operatingSystemVersion;
        if (osVersion.majorVersion != 17) {
            return;
        }
        FMTRegistrationMessageClass = objc_getClass("IDSRegistrationMessage");
        SEL selector = sel_registerName("additionalMessageHeaders");
        if (!FMTHasMethod(FMTRegistrationMessageClass, selector, "@16@0:8")) {
            return;
        }
        MSHookMessageEx(FMTRegistrationMessageClass,
                        selector,
                        (IMP)FMTAdditionalMessageHeaders,
                        (IMP *)&FMTAdditionalMessageHeadersOriginal);
        if (FMTAdditionalMessageHeadersOriginal) {
            FMTHookTaps();
            FMTRegisterOncePerBoot();
        }
    }
}

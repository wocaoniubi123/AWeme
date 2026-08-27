#import "DYYYVoiceDurationHooks.h"

#import "AwemeHeaders.h"

#import <UIKit/UIKit.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>
#import <stdatomic.h>
#import <stdint.h>

static NSString *const kDYYYVoiceDurationKey = @"DYYYVoiceDuration";

static NSInteger DYYYVoiceDurationConfigured(void) {
    return DYYYGetInteger(kDYYYVoiceDurationKey);
}

static BOOL DYYYVoiceDurationEnabled(void) {
    return DYYYVoiceDurationConfigured() > 0;
}

#pragma mark - 自己消息判断

static BOOL DYYYVoiceMessageIsSelf(id message) {
    if (!message) {
        return NO;
    }
    NSArray<NSString *> *selfKeys = @[
        @"isSelf", @"isOutgoing", @"isMine", @"self", @"isMineMessage", @"isMyMessage"
    ];
    for (NSString *key in selfKeys) {
        if (![message respondsToSelector:NSSelectorFromString(key)]) {
            continue;
        }
        id value = nil;
        @try {
            value = [message valueForKey:key];
        } @catch (NSException *exception) {
            continue;
        }
        if ([value respondsToSelector:@selector(boolValue)]) {
            return [value boolValue];
        }
    }
    return NO;
}

#pragma mark - 语音消息模型 duration 伪造（仅自己发送的语音）

typedef struct {
    Class cls;
    SEL getter;
    IMP original;
    BOOL isMilliseconds;
} DYYYVoiceDurationHookEntry;

static DYYYVoiceDurationHookEntry gDYYYVoiceDurationHooks[16];
static int gDYYYVoiceDurationHookCount = 0;

static DYYYVoiceDurationHookEntry *DYYYVoiceDurationEntryFor(id self, SEL _cmd) {
    for (int index = 0; index < gDYYYVoiceDurationHookCount; index++) {
        DYYYVoiceDurationHookEntry *entry = &gDYYYVoiceDurationHooks[index];
        if (entry->getter == _cmd && [self isKindOfClass:entry->cls]) {
            return entry;
        }
    }
    return NULL;
}

static NSInteger DYYYVoiceDurationGetterHook(id self, SEL _cmd) {
    NSInteger configured = DYYYVoiceDurationConfigured();
    DYYYVoiceDurationHookEntry *entry = DYYYVoiceDurationEntryFor(self, _cmd);
    if (configured > 0 && entry && DYYYVoiceMessageIsSelf(self)) {
        return entry->isMilliseconds ? configured * 1000 : configured;
    }
    if (entry) {
        return ((NSInteger (*)(id, SEL))entry->original)(self, _cmd);
    }
    return 0;
}

static BOOL DYYYIsIntegerGetter(Class cls, SEL getter) {
    Method method = class_getInstanceMethod(cls, getter);
    if (!method) {
        return NO;
    }
    const char *encoding = method_getTypeEncoding(method);
    if (!encoding) {
        return NO;
    }
    return encoding[0] == 'i' || encoding[0] == 'l' || encoding[0] == 'q' ||
           encoding[0] == 's' || encoding[0] == 'c' || encoding[0] == 'C';
}

static void DYYYProbeAndInstallDurationHooks(void) {
    NSArray<NSString *> *candidateClasses = @[
        @"AWEIMVoiceMessage", @"AWEIMAudioMessage", @"AWECommentAudioMessage",
        @"AWECommentVoiceModel", @"IESMMessageVoice", @"AWEIMVoice", @"AWEIMVoiceContent"
    ];
    NSArray<NSString *> *candidateKeys = @[
        @"duration", @"durationInMs", @"voiceDuration", @"second", @"voiceSecond"
    ];

    BOOL installedAny = NO;
    for (NSString *className in candidateClasses) {
        Class cls = objc_lookUpClass(className.UTF8String);
        if (!cls) {
            continue;
        }
        for (NSString *key in candidateKeys) {
            SEL getter = NSSelectorFromString(key);
            Method method = class_getInstanceMethod(cls, getter);
            if (!method || !DYYYIsIntegerGetter(cls, getter)) {
                continue;
            }
            BOOL alreadyInstalled = NO;
            for (int index = 0; index < gDYYYVoiceDurationHookCount; index++) {
                if (gDYYYVoiceDurationHooks[index].cls == cls &&
                    gDYYYVoiceDurationHooks[index].getter == getter) {
                    alreadyInstalled = YES;
                    break;
                }
            }
            if (alreadyInstalled) {
                continue;
            }
            if (gDYYYVoiceDurationHookCount >= 16) {
                return;
            }
            DYYYVoiceDurationHookEntry *entry = &gDYYYVoiceDurationHooks[gDYYYVoiceDurationHookCount];
            IMP originalIMP = method_setImplementation(method, (IMP)DYYYVoiceDurationGetterHook);
            if (!originalIMP || originalIMP == (IMP)DYYYVoiceDurationGetterHook) {
                continue;
            }
            entry->cls = cls;
            entry->getter = getter;
            entry->original = originalIMP;
            entry->isMilliseconds = [key hasSuffix:@"InMs"] || [key hasPrefix:@"durationMs"] ||
                                    [key hasPrefix:@"voiceDurationMs"];
            gDYYYVoiceDurationHookCount++;
            installedAny = YES;
            NSLog(@"[DYYY][VoiceDuration] 已 hook %@.%@ %@",
                  className, key, entry->isMilliseconds ? @"(毫秒)" : @"(秒)");
        }
    }
    if (installedAny) {
        NSLog(@"[DYYY][VoiceDuration] 数据层 Hook 安装完成，共 %d 个",
              gDYYYVoiceDurationHookCount);
    }
}

#pragma mark - 安装与框架延迟加载

static void DYYYInstallVoiceDurationHooks(void) {
    DYYYProbeAndInstallDurationHooks();
}

static void DYYYFrameworkImageAdded(const struct mach_header *header, intptr_t slide) {
    (void)slide;
    (void)header;
    dispatch_async(dispatch_get_main_queue(), ^{
      DYYYInstallVoiceDurationHooks();
    });
}

void DYYYStartVoiceDurationHooks(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
      _dyld_register_func_for_add_image(DYYYFrameworkImageAdded);

      DYYYProbeAndInstallDurationHooks();

      for (NSNumber *delayNumber in @[@0.5, @2.0, @5.0, @10.0]) {
          NSTimeInterval delay = delayNumber.doubleValue;
          dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                         dispatch_get_main_queue(), ^{
                           DYYYInstallVoiceDurationHooks();
                         });
      }
    });
}

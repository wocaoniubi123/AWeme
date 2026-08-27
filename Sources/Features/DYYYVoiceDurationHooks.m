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

#pragma mark - 显示层：UILabel 秒数文本统一替换

static IMP gOrigLabelSetText = NULL;

static BOOL DYYYIsVoiceSecondsText(NSString *text) {
    NSUInteger length = text.length;
    if (length < 2 || length > 5) {
        return NO;
    }
    if ([text characterAtIndex:length - 1] != '"') {
        return NO;
    }
    for (NSUInteger index = 0; index < length - 1; index++) {
        unichar c = [text characterAtIndex:index];
        if (c < '0' || c > '9') {
            return NO;
        }
    }
    return YES;
}

static void DYYYVoiceLabelSetText(id self, SEL _cmd, NSString *text) {
    NSString *effectiveText = text;
    if (DYYYVoiceDurationEnabled() && DYYYIsVoiceSecondsText(text)) {
        effectiveText = [NSString stringWithFormat:@"%ld\"", (long)DYYYVoiceDurationConfigured()];
    }
    ((void (*)(id, SEL, NSString *))gOrigLabelSetText)(self, _cmd, effectiveText);
}

static void DYYYInstallUILabelHook(void) {
    Method method = class_getInstanceMethod([UILabel class], @selector(setText:));
    if (!method) {
        return;
    }
    IMP currentIMP = method_getImplementation(method);
    if (currentIMP == (IMP)DYYYVoiceLabelSetText) {
        return;
    }
    if (gOrigLabelSetText) {
        return;
    }
    IMP originalIMP = method_setImplementation(method, (IMP)DYYYVoiceLabelSetText);
    if (originalIMP && originalIMP != (IMP)DYYYVoiceLabelSetText) {
        gOrigLabelSetText = originalIMP;
        NSLog(@"[DYYY][VoiceDuration] UILabel setText: Hook 已安装");
    }
}

#pragma mark - 数据层：语音消息模型 duration 伪造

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
    if (configured > 0) {
        return entry && entry->isMilliseconds ? configured * 1000 : configured;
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
    DYYYInstallUILabelHook();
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

      DYYYInstallUILabelHook();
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

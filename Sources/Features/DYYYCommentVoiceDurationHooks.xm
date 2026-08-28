#import <UIKit/UIKit.h>
#import <objc/runtime.h>

// 评论区语音秒数：双层实现。
// 1) hook 录音器 currentTime：在时长源头伪造，消息携带的 duration 即为配置值，
//    自己与对方（无需插件）surface 显示一致。留空则透传。
// 2) hook UILabel setText:：点开播放时 App 用音频真实时长刷新 _timeLabel，
//    此处把"自己的语音"的秒数文本替换为配置值（对方点开播放受其设备限制无法控制）。
//    归属通过运行时向上探测 isSelf/isMine 信号，探测不到打日志，绝不误伤他人语音。

static NSInteger DYYY_voiceDurationValue(void) {
    return [NSUserDefaults.standardUserDefaults integerForKey:@"DYYYCommentVoiceDuration"];
}

static void DYYY_collectObjectIvars(id obj, NSMutableArray *outArray) {
    Class cls = [obj class];
    while (cls && cls != [NSObject class]) {
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(cls, &count);
        for (unsigned int i = 0; i < count; i++) {
            const char *type = ivar_getTypeEncoding(ivars[i]);
            if (type && type[0] == '@') {
                id value = object_getIvar(obj, ivars[i]);
                if (value) [outArray addObject:value];
            }
        }
        free(ivars);
        cls = class_getSuperclass(cls);
    }
}

// 递归探测对象树：0=未知 1=自己的。candidates 用于收集候选字段（日志）。
static NSInteger DYYY_probeObjectTree(id obj, int depth, NSMutableArray<NSString *> *candidates) {
    if (depth <= 0 || obj == nil) return 0;
    for (NSString *name in @[@"isSelf", @"isMine", @"isOwner", @"isOwn"]) {
        if ([obj respondsToSelector:NSSelectorFromString(name)]) {
            id value = [obj valueForKey:name];
            if (candidates) {
                [candidates addObject:[NSString stringWithFormat:@"%@.%@=%@", NSStringFromClass([obj class]), name, value]];
            }
            if ([value boolValue]) return 1;
        }
    }
    NSMutableArray *subObjects = [NSMutableArray array];
    DYYY_collectObjectIvars(obj, subObjects);
    for (id sub in subObjects) {
        if (DYYY_probeObjectTree(sub, depth - 1, candidates)) return 1;
    }
    return 0;
}

// 探测单层视图：1=自己的语音 0=未知。递归该层 ivar 直接持有的 model 对象树。
static NSInteger DYYY_probeOwnerStateInView(UIView *view, NSMutableArray<NSString *> *candidates) {
    NSMutableArray *objects = [NSMutableArray array];
    DYYY_collectObjectIvars(view, objects);
    for (id obj in objects) {
        if (DYYY_probeObjectTree(obj, 2, candidates)) return 1;
    }
    return 0;
}

static NSInteger DYYY_ownerState(UILabel *label) {
    UIView *view = label;
    for (int i = 0; i < 7 && view; i++) {
        NSInteger state = DYYY_probeOwnerStateInView(view, nil);
        if (state) return state;
        view = view.superview;
    }
    return 0;
}

static void DYYYVoiceLog(NSString *format, ...) {
    @try {
        va_list args;
        va_start(args, format);
        NSString *msg = [[NSString alloc] initWithFormat:format arguments:args];
        va_end(args);
        NSLog(@"[DYYY] %@", msg);
        NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/DYYYShare.log"];
        NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [NSDate date], msg];
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
        if (!fh) {
            [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
        } else {
            [fh seekToEndOfFile];
            [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
            [fh closeFile];
        }
    } @catch (NSException *e) {}
}

static void DYYY_logProbeFailure(UILabel *label) {
    static BOOL logged = NO;
    if (logged) return;
    logged = YES;
    UIView *view = label;
    NSMutableString *report = [NSMutableString string];
    for (int i = 0; i < 7 && view; i++) {
        NSMutableArray *candidates = [NSMutableArray array];
        DYYY_probeOwnerStateInView(view, candidates);
        [report appendFormat:@"[%d %@ isSelf:%@]", i, NSStringFromClass(view.class),
         candidates.count ? [candidates componentsJoinedByString:@","] : @"(无)"];
        view = view.superview;
    }
    DYYYVoiceLog(@"评论语音归属探测未命中，层级：%@", report);
}

static BOOL DYYY_isOwnVoiceTimeLabel(UILabel *label) {
    UIView *view = label.superview;
    BOOL found = NO;
    for (int i = 0; i < 8 && view; i++) {
        if ([view isKindOfClass:NSClassFromString(@"AWECommentAudioContentView")]) {
            found = YES;
        }
        // 评论输入框（录音/发送前预览）内：必然是自己的语音
        if (found && [NSStringFromClass(view.class) containsString:@"CommentInput"]) {
            return YES;
        }
        view = view.superview;
    }
    if (!found) return NO;
    NSInteger state = DYYY_ownerState(label);
    if (state == 0) DYYY_logProbeFailure(label);
    return state == 1;
}

%group DYYYCommentVoiceDurationGroup

%hook AWECommentAudioRecorder

- (NSTimeInterval)currentTime {
    NSInteger configuredSeconds = DYYY_voiceDurationValue();
    if (configuredSeconds > 0) {
        return (NSTimeInterval)configuredSeconds;
    }
    return %orig;
}

%end

%hook UILabel

- (void)setText:(NSString *)text {
    NSInteger configuredSeconds = DYYY_voiceDurationValue();
    if (configuredSeconds > 0 && text.length >= 2 && [text characterAtIndex:text.length - 1] == '"') {
        BOOL numeric = YES;
        for (NSUInteger i = 0; i < text.length - 1; i++) {
            unichar c = [text characterAtIndex:i];
            if (c < '0' || c > '9') { numeric = NO; break; }
        }
        if (numeric && DYYY_isOwnVoiceTimeLabel(self)) {
            text = [NSString stringWithFormat:@"%ld\"", (long)configuredSeconds];
        }
    }
    %orig(text);
}

%end

%end

%ctor {
    %init(DYYYCommentVoiceDurationGroup);
}

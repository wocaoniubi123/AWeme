#import <UIKit/UIKit.h>
#import <objc/runtime.h>

// 评论区语音秒数：双层实现。
// 1) hook 录音器 currentTime：在时长源头伪造，消息携带的 duration 即为配置值，
//    自己与对方（无需插件）surface 显示一致。留空则透传。
// 2) hook UILabel setText:：点开播放时 App 用音频真实时长刷新 _timeLabel，
//    此处把"自己的语音"的秒数文本替换为配置值（对方点开播放受其设备限制无法控制）。
//    归属判断只走强持有链（CommentNewCell.viewmodel → model），全程异常保护，绝不遍历不可控对象。

static NSInteger DYYY_voiceDurationValue(void) {
    return [NSUserDefaults.standardUserDefaults integerForKey:@"DYYYCommentVoiceDuration"];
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

// 安全读取对象指定名 ivar（异常保护，失败返回 nil）。
static id DYYY_safeIvarValue(id obj, const char *name) {
    if (!obj || !name) return nil;
    @try {
        Ivar ivar = class_getInstanceVariable([obj class], name);
        return ivar ? object_getIvar(obj, ivar) : nil;
    } @catch (NSException *e) {
        return nil;
    }
}

// 安全读取 BOOL/整型 ivar（offset 读内存，异常保护，失败返回 NO）。
static BOOL DYYY_safeIvarBool(id obj, const char *name) {
    if (!obj || !name) return NO;
    @try {
        Ivar ivar = class_getInstanceVariable([obj class], name);
        if (!ivar) return NO;
        const char *t = ivar_getTypeEncoding(ivar);
        if (!t) return NO;
        const char *base = (const char *)(__bridge void *)obj;
        if (t[0] == 'B' || t[0] == 'c') {
            return *(BOOL *)(base + ivar_getOffset(ivar)) != 0;
        }
        if (t[0] == 'q' || t[0] == 'Q' || t[0] == 'i' || t[0] == 'l') {
            return *(long long *)(base + ivar_getOffset(ivar)) != 0;
        }
    } @catch (NSException *e) {}
    return NO;
}

// 检查对象是否命中"自己的"归属：1=命中 0=未命中。
// 只读 ivar（对象 + BOOL），绝不 valueForKey —— valueForKey 会触发 getter，
// 对不可控 Swift 对象一旦内部访问坏内存即 EXC_BAD_ACCESS 硬崩，@try/@catch 兜不住。
static NSInteger DYYY_safeIsSelfScore(id obj) {
    if (!obj) return 0;
    for (NSString *name in @[@"isSelf", @"isMine", @"isOwner", @"isOwn",
                             @"isMyComment", @"isSelfComment", @"isOwnComment", @"isMy",
                             @"_isSelf", @"_isMine", @"_isOwner", @"_isOwn"]) {
        if (DYYY_safeIvarBool(obj, name.UTF8String)) return 1;
        id v = DYYY_safeIvarValue(obj, name.UTF8String);
        if (v && [v boolValue]) return 1;
    }
    return 0;
}

// 打印对象类名+ivar 结构（每个类只打一次，避免刷屏）。仅用于归属定位。
static void DYYY_logModelStructure(id obj, NSString *tag) {
    static NSMutableSet *logged = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ logged = [NSMutableSet set]; });
    if (!obj) return;
    NSString *cls = NSStringFromClass([obj class]);
    if (!cls || [logged containsObject:cls]) return;
    [logged addObject:cls];
    @try {
        NSMutableArray *names = [NSMutableArray array];
        Class c = [obj class];
        while (c && c != [NSObject class]) {
            unsigned int cnt = 0;
            Ivar *ivars = class_copyIvarList(c, &cnt);
            for (unsigned int i = 0; i < cnt; i++) {
                [names addObject:[NSString stringWithFormat:@"%s(%s)",
                                  ivar_getName(ivars[i]), ivar_getTypeEncoding(ivars[i])]];
            }
            free(ivars);
            c = class_getSuperclass(c);
        }
        DYYYVoiceLog(@"%@ class=%@ ivars:%@", tag, cls, [names componentsJoinedByString:@","]);
    } @catch (NSException *e) {}
}

// 从 viewmodel 及其常见 model 字段里找归属（仅定向 ivar，异常保护）。
static NSInteger DYYY_ownerStateFromViewModel(id viewModel) {
    if (!viewModel) return 0;
    if (DYYY_safeIsSelfScore(viewModel)) return 1;
    NSArray *modelKeys = @[@"model", @"commentModel", @"comment", @"dataModel", @"itemModel", @"commentItem", @"awemeModel"];
    for (NSString *key in modelKeys) {
        id model = DYYY_safeIvarValue(viewModel, [key UTF8String]);
        if (model) DYYY_logModelStructure(model, [NSString stringWithFormat:@"viewmodel.%@", key]);
        if (DYYY_safeIsSelfScore(model)) return 1;
    }
    return 0;
}

static void DYYY_logViewModelStructure(id viewModel) {
    static BOOL logged = NO;
    if (logged || !viewModel) return;
    logged = YES;
    @try {
        NSMutableArray *names = [NSMutableArray array];
        Class cls = [viewModel class];
        while (cls && cls != [NSObject class]) {
            unsigned int count = 0;
            Ivar *ivars = class_copyIvarList(cls, &count);
            for (unsigned int i = 0; i < count; i++) {
                [names addObject:[NSString stringWithFormat:@"%s", ivar_getName(ivars[i])]];
            }
            free(ivars);
            cls = class_getSuperclass(cls);
        }
        DYYYVoiceLog(@"评论语音归属未命中，viewmodel=%@ ivars:%@", NSStringFromClass([viewModel class]),
                     [names componentsJoinedByString:@","]);
    } @catch (NSException *e) {}
}

static BOOL DYYY_isOwnVoiceTimeLabel(UILabel *label) {
    UIView *view = label.superview;
    BOOL found = NO;
    for (int i = 0; i < 8 && view; i++) {
        if ([view isKindOfClass:NSClassFromString(@"AWECommentAudioContentView")]) {
            found = YES;
        }
        // 评论输入框（录音/发送前预览）内：必然是自己的语音
        if ([NSStringFromClass(view.class) containsString:@"CommentInput"]) {
            return found;
        }
        // 评论列表 cell：从 viewmodel 定向找归属
        if (found && [view isKindOfClass:NSClassFromString(@"AWECommentPanelListSwiftImpl.CommentNewCell")]) {
            id viewModel = DYYY_safeIvarValue(view, "viewmodel");
            NSInteger state = DYYY_ownerStateFromViewModel(viewModel);
            if (state == 0) DYYY_logViewModelStructure(viewModel);
            return state == 1;
        }
        view = view.superview;
    }
    return NO;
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

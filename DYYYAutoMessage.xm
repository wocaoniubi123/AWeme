//  DYYYAutoMessage.xm
//  DYYY - 自动消息：互关好友抓取 + 选择弹窗 + 保存
//
//  功能：
//   1. 在「设置 → 自动消息 → 互关好友」里弹出互关好友选择窗口；
//   2. 窗口列出已收录的互关好友（昵称 + uid），可多选勾选；
//   3. 底部“保存”写入已选好友，“关闭”关闭窗口；
//   4. 互关好友数据来源（主动拉取为主 + 被动兜底 + 持久化缓存）：
//      a. 主动拉取：弹窗打开时调用抖音 AFDFriendsRelationListDataController 的
//         fetchFriendsRelationListWithCompletion: 直接拉取「朋友/互关」列表
//         （完成块返回 AFDFriendsRelationListModel.relationList，元素为 AWEUserModel，含 uid/secUid/nickname）。
//         已据解密 IPA 静态核对：该方法内部通过编译期稳定的全局 client 发起请求
//         （receiver 为固定的全局引用，非实例属性），裸 [[alloc] init] 后调用安全，不会崩溃。
//      b. 被动兜底：刷「关注/朋友」列表时 AWEFollowListReadResponse / AWEFriendListReadResponse /
//         AWEFollowListDataProvider / AFDFriendsRelationListDataController(handleRelationArraysWithModel:/
//         setInnerFriendsListUids:) 钩子也会收录。
//      c. 持久化：已收录好友写入 NSUserDefaults，App 重启不丢失。
//
//  依赖（项目内已声明）：AwemeHeaders.h / DYYYUtils.h(topView, showToast:)

#import "AwemeHeaders.h"
#import "DYYYUtils.h"
#import "DYYYCustomInputView.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <stdarg.h>

#pragma mark - AWEUserModel 存取器声明（修复 ARC 对未声明选择器的隐式 retain）

// 在 id 上调用未声明选择器时，clang 会默认返回 id 并插入 retain，
// 但 followStatus 等实际返回 NSInteger，retain 非对象会崩溃。
// 显式声明真实签名即可消除该隐患。
@interface AWEUserModel (DYYYAutoMessage)
- (NSInteger)followStatus;
- (NSInteger)followerStatus;
- (NSString *)userID;
- (NSString *)secUserID;
- (NSString *)nickname;
- (id)avatarThumb; // AWEURLModel
- (id)uid; // 部分用户模型用 uid（小写）字段
- (id)secUid; // 互关列表模型（IESIMCodeGenFamiliarUserModel）用小写 secUid
- (id)nickName; // 昵称字段变体
- (id)remarkName; // 备注名（IESIMCodeGenFamiliarUserModel）
- (id)alias; // 备注名/别名（AWEUserModel）
- (id)avatarThumbModel; // IESIMCodeGenUrlModel（互关列表头像）
@end

// 抖音好友列表响应模型（AFDFriendsRelationListDataController 内部经过的对象）。
// hook 中 model 为 id，仅需声明我们用到的方法，避免编译器报 “no known instance method”。
@interface NSObject (DYYYAutoMessageRelationList)
- (id)relationList;
- (id)userList;
- (id)originURLList; // AWEURLModel.originURLList -> NSArray<NSString*>
- (id)uri; // IESIMCodeGenUrlModel.uri -> NSString
- (id)urlArray; // IESIMCodeGenUrlModel.urlArray -> NSArray<NSString*>
@end

// 抖音「朋友/互关」列表数据控制器（主动拉取入口）。
// 仅声明我们用到的方法/属性，避免编译器报 “no known instance method”。
// 注：据 IPA 静态核对，fetchFriendsRelationListWithCompletion: 内部通过编译期稳定的全局
// client 发起请求（receiver 为固定全局引用，非实例属性），裸 [[alloc] init] 后调用安全。
// 该 wrapper 自身会用 arrayWithObjects:count: 构造 typeArray 并转发到
// fetchFriendsRelationListWithTypeArray:completion:，无需外部注入任何状态。
@interface AFDFriendsRelationListDataController : NSObject
- (void)fetchFriendsRelationListWithCompletion:(void (^)(id model, id error))completion;
- (id)friendsListUids;
- (id)innerFriendsListUids;
@end

// 抖音现代「互关列表」数据控制器（AWERelationListDataController）。
// 仅声明我们用到的两个刷新入口（据 IPA 确认签名为 v24@0:8@?16，单 block 参数）。
// 打开弹窗时复用抖音真实持有的实例触发主动拉取；被动钩子 trackResponseWithType:... 负责收录。
@interface AWERelationListDataController : NSObject
- (void)refreshWithCompletion:(void (^)(id, id))completion;
- (void)initFetchWithCompletion:(void (^)(id, id))completion;
@end

// 发送测试结果弹窗：尺寸与「发送消息内容」窗口一致（320x280），
// 每行左侧昵称（备注）、右侧发送状态（右对齐），底部关闭按钮。
@interface DYYYAMSendStatusView : UIView
@property (nonatomic, strong) UIView *contentView;
@property (nonatomic, strong) UIVisualEffectView *blurView;
@property (nonatomic, assign) CGRect originalFrame;
@property (nonatomic, copy) void (^onClose)(void);
- (instancetype)initWithStatuses:(NSArray<NSDictionary *> *)statuses;
- (void)show;
- (void)dismiss;
@end

// 抖音「互关」列表数据控制器（AFDFamiliarFriendsListDataController，互关页真正的主控制器）。
// 据 IPA 确认：fetchFriendsListData: 自包含（provider readFromFile:/readFromNetwork: → setFamiliarResponse: →
// setFriendsUserList: → 最后才拉关系数据），friendsUserList 为互关用户数组（AWEUserModel，含头像）。
@interface AFDFamiliarFriendsListDataController : NSObject
- (void)fetchFriendsListData:(void (^)(void))completion;
- (NSArray *)friendsUserList;
- (void)setFriendsUserList:(NSArray *)list;
@end

// 互关列表数据提供者：friendsList / storageFriendIDList 为互关数据（用户数组 / uid 数组）。
@interface AFDFamiliarFriendsDataProvider : NSObject
- (NSArray *)friendsList;
- (NSArray *)storageFriendIDList;
- (void)setFriendsList:(NSArray *)list;
- (void)setStorageFriendIDList:(NSArray *)uids;
@end

// ===== 快捷分享（分享面板） =====
// 抖音分享面板：标题组件（含关闭 X / 搜索按钮）
@interface AWESharePanelTitleComponent : NSObject
- (UIView *)componentView;
- (UIView *)containerView;
- (UIButton *)closeButton;
- (UIButton *)searchButton;
@end

// 转发选人界面：上下文（可注入默认选中用户）+ 数据源（创建时拿 context）+ IM 渠道 section（模拟点击触发转发）
@interface IESIMContactPickerContext : NSObject
- (void)setDefaultSelectUserIDs:(NSArray *)uids;
@end

@interface IESIMShareSelectionContentDataProvider : NSObject
- (id)initWithDataType:(unsigned long long)dataType context:(id)context;
@end

// ===== 快捷分享一键发送（IPA 逆向确认的接收者模型与发送链） =====
// 接收者模型：shareList 元素（toUserID/toSessionID 为私信目标，secUserID 为用户标识，name/avatarURL 展示用）
@interface AWEIMShareModel : NSObject
@property (nonatomic, copy) NSString *toSessionID;
@property (nonatomic, copy) NSString *toUserID;
@property (nonatomic, copy) NSString *secUserID;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSURL *avatarURL;
@property (nonatomic, assign) long long type;
@property (nonatomic, assign) BOOL isFriend;
@end

// IM 转发请求：shareList=接收者数组（AWEIMShareModel），发送器遍历逐个私信发送
@interface IESIMShareSendMessageRequest : NSObject
- (void)setShareList:(NSArray *)shareList;
- (void)setContainers:(NSArray *)containers;
- (void)setConversationID:(NSString *)conversationID;
- (void)setShareImpl:(id)shareImpl;
- (void)setIsLastSend:(BOOL)v;
- (void)setIsLastTarget:(BOOL)v;
- (void)setIsReusedMsg:(BOOL)v;
- (void)setMessageID:(NSString *)messageID;
@end

@interface IESIMShareAndForwardMessageSender : NSObject
- (void)sendMessageWithRequest:(id)request completion:(void (^)(id result, id error))completion;
@end

// 抖音 Aweme 分享实现（request.shareImpl 的真实类型，学习 hook 捕获），需注入分享上下文；
// forbidToast=YES 可屏蔽分享完成后的「已分享给 XX」提示（快捷分享用，手动分享不受影响）
@interface AWEIMShareAndForwardAwemeImpl : NSObject
- (void)setShareContext:(id)shareContext;
- (void)setForbidToast:(BOOL)forbid;
@end

// 分享面板 VC：initWithShareContext 为构造入口（每次打开面板触发，可拿当前视频分享上下文）
@interface AWESharePanelViewController : UIViewController
- (id)initWithShareContext:(id)shareContext displayType:(unsigned long long)displayType customConfiguration:(id)config;
- (id)currentShareContext;
- (void)dismissSharePanelWithScene:(unsigned long long)scene completion:(id)completion;
- (void)dismissWithScene:(unsigned long long)scene completion:(id)completion;
- (void)dismissAnimated:(BOOL)animated completion:(id)completion;
@end

#pragma mark - 常量 / 全局缓存

static NSString *const kDYYYAutoMessageFriendsKey = @"DYYYAutoMessageFriends";
static NSString *const kDYYYAutoMessageCacheKey = @"DYYYAutoMessageCache";
// 自动续火花：独立的已选好友保存键（与「自动消息」互不污染）
static NSString *const kDYYYAutoSparkFriendsKey = @"DYYYAutoSparkFriends";
// 自动续火花：禁止发送时间段保存键（勾选的时间段内禁止发送续火花私信）
static NSString *const kDYYYAutoSparkForbiddenTimeSlotsKey = @"DYYYAutoSparkForbiddenTimeSlots";
// 自动续火花：发送消息列表保存键（多条消息，发送时随机抽取一条）
static NSString *const kDYYYAutoSparkMessageListKey = @"DYYYAutoSparkMessageList";
// 自动续火花：每个好友上一条发送的消息（uid -> 消息内容），发送时排除避免连续重复
static NSString *const kDYYYAutoSparkLastMessageByUidKey = @"DYYYAutoSparkLastMessageByUid";

// 从续火花消息列表随机抽取一条发送；排除该好友上一条避免连续重复（列表只有 1 条时无法排除，直接发那一条）；
// 列表为空时兼容旧单条键 DYYYAutoSparkMessage，再兜底"续火花"
static NSString *DYYYAMRandomSparkMessage(NSString *uid) {
    NSArray *list = [[NSUserDefaults standardUserDefaults] objectForKey:kDYYYAutoSparkMessageListKey];
    if ([list isKindOfClass:[NSArray class]] && list.count > 0) {
        NSMutableArray<NSString *> *valid = [NSMutableArray array];
        for (id m in list) {
            if ([m isKindOfClass:[NSString class]]) {
                NSString *trimmed = [m stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                if (trimmed.length > 0) {
                    [valid addObject:trimmed];
                }
            }
        }
        if (valid.count > 0) {
            NSString *last = nil;
            if (uid.length > 0 && valid.count > 1) {
                NSDictionary *lastMap = [[NSUserDefaults standardUserDefaults] objectForKey:kDYYYAutoSparkLastMessageByUidKey];
                if ([lastMap isKindOfClass:[NSDictionary class]]) {
                    last = lastMap[uid];
                }
            }
            if (last.length > 0 && valid.count > 1) {
                NSMutableArray<NSString *> *candidates = [NSMutableArray array];
                for (NSString *m in valid) {
                    if (![m isEqualToString:last]) {
                        [candidates addObject:m];
                    }
                }
                if (candidates.count > 0) {
                    return candidates[arc4random_uniform((uint32_t)candidates.count)];
                }
            }
            return valid[arc4random_uniform((uint32_t)valid.count)];
        }
    }
    NSString *old = [[NSUserDefaults standardUserDefaults] stringForKey:@"DYYYAutoSparkMessage"];
    if ([old isKindOfClass:[NSString class]] && old.length > 0) {
        return old;
    }
    return @"续火花";
}

// 记录该好友本次发送的消息（下次发送时排除）
static void DYYYAMRecordSparkMessage(NSString *uid, NSString *text) {
    if (uid.length == 0 || text.length == 0) return;
    NSMutableDictionary *lastMap = [[[NSUserDefaults standardUserDefaults] objectForKey:kDYYYAutoSparkLastMessageByUidKey] mutableCopy];
    if (![lastMap isKindOfClass:[NSMutableDictionary class]]) {
        lastMap = [NSMutableDictionary dictionary];
    }
    lastMap[uid] = text;
    [[NSUserDefaults standardUserDefaults] setObject:lastMap forKey:kDYYYAutoSparkLastMessageByUidKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}
// 数据收录后广播，弹窗刷新列表（异步拉取回来后 UI 实时更新）
static NSString *const kDYYYAMFriendsUpdatedNotification = @"DYYYAMFriendsUpdatedNotification";
// 续火花消息列表变化后广播（设置页刷新"已存 N 条"数量显示）
static NSString *const kDYYYSparkMessageListChangedNotification = @"DYYYSparkMessageListChangedNotification";
// 好友选择弹窗保存后广播（设置页立即刷新对应按钮的"已选 X 人"显示）
static NSString *const kDYYYAMFriendSelectionChangedNotification = @"DYYYAMFriendSelectionChangedNotification";

// 快捷分享（分享面板一键转发）：前向声明（定义在文件末尾 hook 段）
static void DYYYShareLog(NSString *format, ...);
// 续火花诊断文件日志：前向声明（定义见 DYYYShareLog 旁），写抖音沙盒 Documents/DYYY/spark_auto.log
static void DYYYSparkFileLog(NSString *format, ...);
static void DYYYQuickShareInstallButton(id titleComponent);
static NSInteger const kDYYYQuickShareButtonTag = 232324;
static __weak UIButton *gDYYYQuickShareButton = nil; // 已安装按钮（点击时定位分享面板）
// 抖音主题切换通知（hook AWEUIThemeManager 主题方法广播，UI 监听后按 isDarkMode 刷新颜色）
static NSString *const kDYYYThemeChangedNotification = @"DYYYThemeChangedNotification";

// 抖音真实构造的接收者模型缓存（uid -> AWEIMShareModel，学习 hook 积累，发送时优先复用防闪退）
static NSMutableDictionary<NSString *, id> *gDYYYRealShareModels = nil;
// 当前登录用户 uid（从 toSessionID 第 4 段提取，手动构造会话 ID 用）
static NSString *gDYYYSelfUid = nil;
// 当前分享面板的分享上下文（currentShareContext，含 aweme/im/model）——构造 shareImpl 必需
static __strong id gDYYYQuickShareContext = nil;
// 当前分享面板 VC（分享成功后自动关闭面板用）
static __weak id gDYYYQuickSharePanelVC = nil;
// 抖音真实构造的 shareImpl / containers（学习 hook 缓存，一键分享直接复用——格式 100% 正确）
static __strong id gDYYYRealShareImpl = nil;
static __strong id gDYYYRealContainers = nil;
// 发送中常驻持有（防抖音异步处理 request/sender/列表时被释放导致野指针崩溃，completion 后释放）。
// 关键：completion block 不捕获任何局部变量（block 可能未被 copy，捕获的 __strong 局部变量在函数返回后
// 已释放，dispatch_async 里 retain 它即崩溃——崩溃日志 162446/164005/165049 三次完全一致 objc_retain 0x103）。
static __strong id gDYYYActiveShareRequest = nil;
static __strong id gDYYYActiveShareSender = nil;
static __strong id gDYYYActiveShareList = nil;
// 抖音真实持有的私信发送器实例（学习 hook 缓存，发送测试优先复用——裸建可能缺 sdkRoot/token）
static __strong id gDYYYRealMessageSender = nil;
// 进程内自动续火花的「IM 未就绪」重试计数（上限 3 次、10 秒间隔；仅自动发送场景使用）
static NSInteger gDYYYSparkAutoRetryCount = 0;

// 已收录的互关好友：每个元素为 @{@"uid":NSString, @"secUid":NSString, @"nickname":NSString}
static NSMutableArray<NSDictionary *> *gDYYYMutualFriends = nil;
// 去重集合（按 uid）
static NSMutableSet<NSString *> *gDYYYMutualFriendUids = nil;

/// IM 私信通道是否已就绪：IM/AWE 用户服务任一方能拿到当前登录 uid 即视为就绪。
/// 冷启动早期（App 启动后数秒内）这些服务类往往尚未加载或登录态未恢复，此时裸建
/// IESIMMessageSender 发送会静默失败（无异常但消息发不出），且失败也会被记为
/// “今日已发送”卡死当天——因此未就绪时延后重试，不硬发。
static BOOL DYYYAMIMReady(void) {
    @try {
        Class imUserCls = %c(IESIMUserService);
        if (imUserCls) {
            id imUser = [[imUserCls alloc] init];
            if (imUser) {
                id v = [imUser valueForKey:@"currentUserID"];
                if ([v isKindOfClass:[NSString class]] && [v length] > 0) return YES;
            }
        }
        Class userCls = %c(AWEUserService);
        if (userCls) {
            id svc = [[userCls alloc] init];
            if (svc) {
                id v = [svc valueForKey:@"userID"];
                if ([v isKindOfClass:[NSString class]] && [v length] > 0) return YES;
                id cu = [svc valueForKey:@"currentLoginUser"];
                if (cu) {
                    id uv = [cu valueForKey:@"userID"];
                    if ([uv isKindOfClass:[NSString class]] && [uv length] > 0) return YES;
                }
            }
        }
    } @catch (NSException *e) {}
    return NO;
}

/// 自动获取当前登录用户 uid（多级 fallback，不依赖任何手动操作）：
/// 1) 学习 hook 已缓存的 gDYYYSelfUid（toSessionID 第 4 段）
/// 2) IESIMUserService.currentUserID（IM 模块当前登录用户，IPA 确认真实方法）
/// 3) AWEUserService.userID / currentLoginUser.userID（主 App 登录态）
/// 4) NSUserDefaults suite com.aweme.storage 的 lastUserID（抖音持久化登录 uid）
/// 任一途径拿到即返回并缓存；全部失败返回 nil（发送测试给出引导）。
static NSString *DYYYAMSelfUid(void) {
    if ([gDYYYSelfUid isKindOfClass:[NSString class]] && gDYYYSelfUid.length > 0) {
        return gDYYYSelfUid;
    }
    NSString *uid = nil;
    @try {
        // 途径 2：IESIMUserService（IM 侧，最贴近私信场景）
        Class imUserCls = %c(IESIMUserService);
        if (imUserCls) {
            id imUser = [[imUserCls alloc] init];
            if (imUser) {
                id v = [imUser valueForKey:@"currentUserID"];
                if ([v isKindOfClass:[NSString class]] && [v length] > 0) uid = v;
            }
        }
    } @catch (NSException *e) {}
    if (uid.length == 0) {
        @try {
            // 途径 3：AWEUserService
            Class userCls = %c(AWEUserService);
            if (userCls) {
                id svc = [[userCls alloc] init];
                if (svc) {
                    id v = [svc valueForKey:@"userID"];
                    if (![v isKindOfClass:[NSString class]] || [v length] == 0) {
                        id cu = [svc valueForKey:@"currentLoginUser"];
                        if (cu) v = [cu valueForKey:@"userID"];
                    }
                    if ([v isKindOfClass:[NSString class]] && [v length] > 0) uid = v;
                }
            }
        } @catch (NSException *e) {}
    }
    if (uid.length == 0) {
        @try {
            // 途径 4：NSUserDefaults suite（抖音持久化登录 uid）
            NSUserDefaults *storage = [[NSUserDefaults alloc] initWithSuiteName:@"com.aweme.storage"];
            id v = [storage objectForKey:@"lastUserID"];
            if ([v isKindOfClass:[NSString class]] && [v length] > 0) {
                uid = v;
            } else if ([v isKindOfClass:[NSNumber class]]) {
                uid = [v stringValue];
            }
        } @catch (NSException *e) {}
    }
    if (uid.length > 0) {
        gDYYYSelfUid = uid;  // 缓存，下次直接命中
    }
    return uid;
}

static NSMutableArray<NSDictionary *> *DYYYAM_Cache(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gDYYYMutualFriends = [NSMutableArray array];
        gDYYYMutualFriendUids = [NSMutableSet set];
        // 启动时从持久化缓存恢复，避免每次重启丢失已收录好友
        NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:kDYYYAutoMessageCacheKey];
        if ([saved isKindOfClass:[NSArray class]]) {
            for (NSDictionary *d in saved) {
                if (![d isKindOfClass:[NSDictionary class]]) continue;
                NSString *uid = d[@"uid"];
                if ([uid isKindOfClass:[NSString class]] && uid.length > 0 && ![gDYYYMutualFriendUids containsObject:uid]) {
                    [gDYYYMutualFriendUids addObject:uid];
                    [gDYYYMutualFriends addObject:d];
                }
            }
        }
    });
    return gDYYYMutualFriends;
}

/// 将当前内存缓存持久化到 NSUserDefaults（在 @synchronized 外调用亦可，内部自带同步）。
static void DYYYAM_Persist(void) {
    @synchronized(DYYYAM_Cache()) {
        [[NSUserDefaults standardUserDefaults] setObject:[gDYYYMutualFriends copy] forKey:kDYYYAutoMessageCacheKey];
    }
}

#pragma mark - 头像异步加载（带缓存 + 复用防错位）

static NSCache *DYYYAM_AvatarCache(void) {
    static NSCache *c = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        c = [[NSCache alloc] init];
        c.countLimit = 300;
    });
    return c;
}

// 关联键：必须用静态变量的地址（const void *），不能用 NSString *
static char kDYYYAMAvatarURLKey;

static void DYYYAM_SetAvatar(NSString *url, UIImageView *iv) {
    if (!iv) return;
    // 关联当前 url，cell 复用时若已换图则丢弃旧结果，避免错位
    objc_setAssociatedObject(iv, &kDYYYAMAvatarURLKey, (url ?: @""), OBJC_ASSOCIATION_COPY_NONATOMIC);
    if (url.length == 0) {
        // 无头像：留灰色圆底占位，不显示任何图标
        iv.image = nil;
        iv.tintColor = [UIColor clearColor];
        iv.backgroundColor = [UIColor secondarySystemFillColor];
        return;
    }
    UIImage *cached = [DYYYAM_AvatarCache() objectForKey:url];
    if (cached) { iv.image = cached; iv.tintColor = [UIColor clearColor]; iv.backgroundColor = [UIColor secondarySystemFillColor]; return; }
    iv.image = nil;
    iv.tintColor = [UIColor clearColor];
    iv.backgroundColor = [UIColor secondarySystemFillColor];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSData *data = [NSData dataWithContentsOfURL:[NSURL URLWithString:url]];
        UIImage *img = data ? [UIImage imageWithData:data] : nil;
        if (img) [DYYYAM_AvatarCache() setObject:img forKey:url];
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([[objc_getAssociatedObject(iv, &kDYYYAMAvatarURLKey) description] isEqualToString:url] && img) {
                iv.image = img;
                iv.tintColor = [UIColor clearColor];
                iv.backgroundColor = [UIColor secondarySystemFillColor];
            }
        });
    });
}

#pragma mark - 选择弹窗（接口前置：供 Manager 的 presentFriendPicker 调用 alloc/init/present）

@interface DYYYAutoMessageFriendPickerViewController : UIViewController <UITableViewDelegate, UITableViewDataSource>
@property (nonatomic, strong) UIView *cardView;                          // 居中卡片容器
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UILabel *countLabel;
@property (nonatomic, strong) UILabel *emptyLabel;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *friends; // 全部已收录互关好友
@property (nonatomic, strong) NSMutableSet<NSString *> *selectedUids;   // 当前勾选
@property (nonatomic, copy) NSString *saveKey;   // 按用途区分的保存键（续火花 / 自动消息 各自独立）
@property (nonatomic, copy) NSString *titleText; // 弹窗标题（按用途区分）
@end

// 禁止发送时间段选择弹窗（24 个整点时间段，可多选勾选）
@interface DYYYTimeSlotPickerViewController : UIViewController <UITableViewDelegate, UITableViewDataSource>
@property (nonatomic, strong) UIView *cardView;                          // 居中卡片容器
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UILabel *countLabel;
@property (nonatomic, strong) NSMutableArray<NSString *> *timeSlots;     // 24 个时间段
@property (nonatomic, strong) NSMutableSet<NSString *> *selectedSlots;   // 当前勾选
@end

// 续火花发送消息列表弹窗（多条消息，左滑删除，底部"添加"弹出编辑框追加）
@interface DYYYMessageListViewController : UIViewController <UITableViewDelegate, UITableViewDataSource>
@property (nonatomic, strong) UIView *cardView;                          // 居中卡片容器
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UILabel *countLabel;
@property (nonatomic, strong) NSMutableArray<NSString *> *messages;      // 消息列表
@end

#pragma mark - 管理器

@interface DYYYAutoMessageManager : NSObject
+ (NSArray<NSDictionary *> *)mutualFriends;
+ (NSInteger)currentCount;
+ (void)clearCachedFriends;
+ (void)ingestUserModels:(NSArray *)models;
+ (void)ingestUidList:(NSArray *)uids;
+ (NSArray<NSDictionary *> *)savedSelectedFriends;
+ (NSArray<NSDictionary *> *)savedSelectedFriendsForKey:(NSString *)key;
+ (void)autoFetchFriendsWithCompletion:(void (^)(NSInteger added))completion;
+ (void)presentFriendPicker;
+ (void)presentFriendPickerForKey:(NSString *)key title:(NSString *)title;
+ (void)presentSparkFriendPicker;
+ (void)presentTimeSlotPicker;
+ (void)presentMessageListPicker;
+ (BOOL)isInForbiddenTimeSlot;
+ (BOOL)hasSentSparkTodayForFriend:(NSString *)uid;
+ (void)markSparkSentTodayForFriend:(NSString *)uid;
+ (void)scheduleAutoSparkOnLaunch;
+ (void)autoSendSparkToSelectedFriends;
@end

@implementation DYYYAutoMessageManager

+ (NSArray<NSDictionary *> *)mutualFriends {
    @synchronized(DYYYAM_Cache()) {
        return [gDYYYMutualFriends copy];
    }
}

/// 清空已缓存的互关好友（打开好友选择弹窗时调用，清空后再重新拉取当前账号的互关列表）。
+ (void)clearCachedFriends {
    @synchronized(DYYYAM_Cache()) {
        [gDYYYMutualFriends removeAllObjects];
        [gDYYYMutualFriendUids removeAllObjects];
    }
    DYYYAM_Persist();
    // 通知已打开的弹窗刷新为空列表（等待重新拉取）
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:kDYYYAMFriendsUpdatedNotification object:nil];
    });
}

/// 从一批 AWEUserModel 中收录好友并入缓存（按 uid 去重）。
/// 收录“关注列表”里的全部用户，并用 followStatus/followerStatus 标记 isMutual，
/// 这样即便互关编码在不同版本有差异，列表也绝不空，互关项默认勾选。
+ (void)ingestUserModels:(NSArray *)models {
    if (![models isKindOfClass:[NSArray class]] || models.count == 0) {
        return;
    }
    @synchronized(DYYYAM_Cache()) {
        Class userCls = %c(AWEUserModel);
        NSMutableArray<NSDictionary *> *toAdd = [NSMutableArray array];

        for (id model in models) {
            if (userCls && ![model isKindOfClass:userCls]) {
                // 非标准 AWEUserModel：若连 uid/userID 都没有则跳过；否则仍尝试收录，
                // 兼容互关列表（friendsUserList）可能出现的其它用户模型形态。
                if (![model respondsToSelector:@selector(userID)] && ![model respondsToSelector:@selector(uid)]) {
                    continue;
                }
            }
            NSInteger followStatus = 0;
            NSInteger followerStatus = 0;
            if ([model respondsToSelector:@selector(followStatus)]) {
                followStatus = [model followStatus];
            }
            if ([model respondsToSelector:@selector(followerStatus)]) {
                followerStatus = [model followerStatus];
            }

            // 互关判定：抖音互关通常编码为 followStatus == 4（朋友）；
            // 兼容旧版 3，以及（我关注=1 且对方也关注我=1）的兜底写法。
            BOOL mutual = (followStatus == 4) || (followStatus == 3) || (followStatus == 1 && followerStatus == 1);

            NSString *uid = nil;
            if ([model respondsToSelector:@selector(userID)]) {
                uid = [model userID];
            }
            if (![uid isKindOfClass:[NSString class]] || uid.length == 0) {
                // 部分模型用 uid（小写）字段
                if ([model respondsToSelector:@selector(uid)]) {
                    uid = [model uid];
                }
            }
            if (![uid isKindOfClass:[NSString class]] || uid.length == 0) {
                continue;
            }
            NSString *secUid = nil;
            if ([model respondsToSelector:@selector(secUserID)]) {
                secUid = [model secUserID];
            }
            if (![secUid isKindOfClass:[NSString class]] || secUid.length == 0) {
                // 互关列表模型（IESIMCodeGenFamiliarUserModel）用小写 secUid
                if ([model respondsToSelector:@selector(secUid)]) {
                    secUid = [model secUid];
                }
            }
            NSString *nickname = nil;
            if ([model respondsToSelector:@selector(nickname)]) {
                nickname = [model nickname];
            }
            if (![nickname isKindOfClass:[NSString class]] || nickname.length == 0) {
                // 兼容昵称字段变体
                if ([model respondsToSelector:@selector(nickName)]) {
                    nickname = [model nickName];
                }
            }
            if (![nickname isKindOfClass:[NSString class]] || nickname.length == 0) {
                // 备注名可作显示名（AWEUserModel 用 alias，互关列表用 remarkName）
                if ([model respondsToSelector:@selector(alias)]) {
                    id al = [model alias];
                    if ([al isKindOfClass:[NSString class]] && [al length] > 0) {
                        nickname = al;
                    }
                }
                if (![nickname isKindOfClass:[NSString class]] || nickname.length == 0) {
                    if ([model respondsToSelector:@selector(remarkName)]) {
                        nickname = [model remarkName];
                    }
                }
            }
            if (![nickname isKindOfClass:[NSString class]] || nickname.length == 0) {
                nickname = uid;
            }
            // 备注名（与昵称分离存储，用于列表/弹窗显示"昵称（备注）"）
            // 注意：AWEUserModel 用 alias，IESIMCodeGenFamiliarUserModel 用 remarkName，多候选提取
            NSString *remark = nil;
            if ([model respondsToSelector:@selector(alias)]) {
                id al = [model alias];
                if ([al isKindOfClass:[NSString class]] && [al length] > 0) {
                    remark = al;
                }
            }
            if (remark.length == 0 && [model respondsToSelector:@selector(remarkName)]) {
                id rn = [model remarkName];
                if ([rn isKindOfClass:[NSString class]] && [rn length] > 0) {
                    remark = rn;
                }
            }
            // 排除"备注名与昵称相同"的冗余情况（alias 可能回退返回昵称）
            if (remark.length > 0 && [remark isEqualToString:nickname]) {
                remark = nil;
            }
            // 头像：优先 avatarThumb（AWEURLModel.originURLList），其次 avatarThumbModel（IESIMCodeGenUrlModel.uri/urlArray）
            NSString *avatar = @"";
            if ([model respondsToSelector:@selector(avatarThumb)]) {
                id thumb = [model avatarThumb];
                if (thumb && [thumb respondsToSelector:@selector(originURLList)]) {
                    id list = [thumb originURLList];
                    if ([list isKindOfClass:[NSArray class]] && [list count] > 0) {
                        id first = list[0];
                        if ([first isKindOfClass:[NSString class]] && [first length] > 0) {
                            avatar = first;
                        }
                    }
                }
            }
            if (avatar.length == 0 && [model respondsToSelector:@selector(avatarThumbModel)]) {
                id thumbM = [model avatarThumbModel];
                if (thumbM) {
                    if ([thumbM respondsToSelector:@selector(uri)]) {
                        id u = [thumbM uri];
                        if ([u isKindOfClass:[NSString class]] && [u length] > 0) {
                            avatar = u;
                        }
                    }
                    if (avatar.length == 0 && [thumbM respondsToSelector:@selector(urlArray)]) {
                        id arr = [thumbM urlArray];
                        if ([arr isKindOfClass:[NSArray class]] && [arr count] > 0) {
                            id u = arr[0];
                            if ([u isKindOfClass:[NSString class]] && [u length] > 0) {
                                avatar = u;
                            }
                        }
                    }
                }
            }
            // 已收录：若旧记录昵称仍是 uid 占位（来自 uid 列表收录），用本次真实昵称/头像/备注补全
            if ([gDYYYMutualFriendUids containsObject:uid]) {
                NSInteger idx = [gDYYYMutualFriends indexOfObjectPassingTest:^BOOL(NSDictionary *d, NSUInteger i, BOOL *stop) {
                    return [d[@"uid"] isEqualToString:uid];
                }];
                if (idx != NSNotFound) {
                    NSDictionary *old = gDYYYMutualFriends[idx];
                    NSString *oldNick = old[@"nickname"];
                    BOOL needUpdate = NO;
                    NSMutableDictionary *m = [old mutableCopy];
                    if ([oldNick isEqualToString:uid] && nickname.length > 0 && ![nickname isEqualToString:uid]) {
                        m[@"nickname"] = nickname;
                        needUpdate = YES;
                    }
                    if (avatar.length > 0 && [old[@"avatar"] length] == 0) {
                        m[@"avatar"] = avatar;
                        needUpdate = YES;
                    }
                    if (secUid.length > 0 && [old[@"secUid"] length] == 0) {
                        m[@"secUid"] = secUid;
                        needUpdate = YES;
                    }
                    if (remark.length > 0 && [old[@"remark"] length] == 0) {
                        m[@"remark"] = remark;
                        needUpdate = YES;
                    }
                    if (needUpdate) {
                        gDYYYMutualFriends[idx] = m;
                    }
                }
                continue;
            }
            [gDYYYMutualFriendUids addObject:uid];
            // 收录全部关注用户，标记 isMutual；互关项在 UI 中默认勾选
            [toAdd addObject:@{@"uid" : uid, @"secUid" : (secUid ?: @""), @"nickname" : nickname, @"remark" : (remark ?: @""), @"avatar" : avatar, @"isMutual" : @(mutual)}];
        }
        if (toAdd.count > 0) {
            [gDYYYMutualFriends addObjectsFromArray:toAdd];
            DYYYAM_Persist();
        }
    }
    // 数据有更新时广播（可能来自网络线程，回主线程通知弹窗刷新）
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:kDYYYAMFriendsUpdatedNotification object:nil];
    });
}

+ (NSArray<NSDictionary *> *)savedSelectedFriends {
    return [self savedSelectedFriendsForKey:kDYYYAutoMessageFriendsKey];
}

/// 按用途保存键读取已保存的已选好友（续火花 / 自动消息 各自独立）。
+ (NSArray<NSDictionary *> *)savedSelectedFriendsForKey:(NSString *)key {
    if (![key isKindOfClass:[NSString class]] || key.length == 0) {
        key = kDYYYAutoMessageFriendsKey;
    }
    id saved = [[NSUserDefaults standardUserDefaults] objectForKey:key];
    if ([saved isKindOfClass:[NSArray class]]) {
        return saved;
    }
    return @[];
}

/// 从纯 uid 字符串数组收录好友（无昵称时用 uid 兜底），并标记为互关。
+ (void)ingestUidList:(NSArray *)uids {
    if (![uids isKindOfClass:[NSArray class]] || uids.count == 0) {
        return;
    }
    @synchronized(DYYYAM_Cache()) {
        NSMutableArray<NSDictionary *> *toAdd = [NSMutableArray array];
        for (id uidObj in uids) {
            if (![uidObj isKindOfClass:[NSString class]] || [uidObj length] == 0) {
                continue;
            }
            if ([gDYYYMutualFriendUids containsObject:uidObj]) {
                continue;
            }
            [gDYYYMutualFriendUids addObject:uidObj];
            [toAdd addObject:@{@"uid" : uidObj, @"secUid" : @"", @"nickname" : uidObj, @"remark" : @"", @"isMutual" : @YES}];
        }
        if (toAdd.count > 0) {
            [gDYYYMutualFriends addObjectsFromArray:toAdd];
            DYYYAM_Persist();
        }
    }
    // 数据有更新时广播（可能来自网络线程，回主线程通知弹窗刷新）
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:kDYYYAMFriendsUpdatedNotification object:nil];
    });
}

+ (NSInteger)currentCount {
    @synchronized(DYYYAM_Cache()) {
        return gDYYYMutualFriends.count;
    }
}

/// 主动拉取互关好友（每次打开弹窗时触发；in-flight 防并发重入）。
/// 最高优先级：抖音互关主控制器 AFDFamiliarFriendsListDataController（fetchFriendsListData: 自包含，
/// provider 懒加载、先本地缓存后网络，数据经 setFriendsUserList: 钩子收录）；
/// 其次复用抖音真实持有的控制器实例；裸实例兜底。
/// 全程 @try 守护；并将“解析+入库+回调”整体切回主线程，避免在后台网络线程读取响应模型。
/// 关键：dataController 常驻复用（永不被释放），否则请求回调后实例被释放、
///       抖音网络栈清理时访问悬垂指针会触发 EXC_BAD_ACCESS（@try 抓不到）。
static BOOL gDYYYFetchInFlight = NO; // 请求进行中防重入（用户要求每次打开都重新获取，故不用时间节流）
static __strong id gDYYYAMDataController = nil; // 裸实例兜底（部分版本可用）
static __strong id gDYYYAMAWEDataController = nil; // 裸 AWE 实例兜底（常驻避免释放悬垂）
static __strong id gDYYYLiveFamiliar = nil; // 抖音「互关」主控制器 AFDFamiliarFriendsListDataController（hook init 捕获或裸 init，strong 常驻复用）
static __weak id gDYYYLiveAFD = nil;   // 抖音真实持有的 AFDFriendsRelationListDataController（回调在抖音上下文，必触发）
static __weak id gDYYYLiveAWE = nil;   // 抖音真实持有的 AWERelationListDataController

// 解析收录：relationList / userList / friendsListUids / innerFriendsListUids
+ (void)parseRelationResponse:(id)model fromController:(id)dc {
    @try {
        // 主路径：relationList 含 AWEUserModel（uid/secUid/nickname）
        if (model && [model respondsToSelector:@selector(relationList)]) {
            id rl = [model relationList];
            if ([rl isKindOfClass:[NSArray class]] && [rl count] > 0) {
                [self ingestUserModels:rl];
            }
        }
        // 次路径：部分版本 completion 直接回传含 userList 的响应对象
        if (model && [model respondsToSelector:@selector(userList)]) {
            id ul = [model userList];
            if ([ul isKindOfClass:[NSArray class]] && [ul count] > 0) {
                [self ingestUserModels:ul];
            }
        }
        // 兜底：dataController 的 friendsListUids / innerFriendsListUids（仅 uid 字符串）
        for (NSString *sel in @[@"friendsListUids", @"innerFriendsListUids"]) {
            if ([dc respondsToSelector:NSSelectorFromString(sel)]) {
                id uids = [dc performSelector:NSSelectorFromString(sel)];
                if ([uids isKindOfClass:[NSArray class]] && [uids count] > 0) {
                    [self ingestUidList:uids];
                }
            }
        }
    } @catch (NSException *exception) {
        // 单条解析异常忽略
    }
}

+ (void)autoFetchFriendsWithCompletion:(void (^)(NSInteger added))completion {
    // 每次打开弹窗都重新获取互关列表（用户需求）；仅防并发：上一次请求未完成时跳过本次
    if (gDYYYFetchInFlight) {
        if (completion) completion(0);
        return;
    }
    gDYYYFetchInFlight = YES;

    NSInteger before = [self currentCount];
    void (^finish)(void) = ^{
        gDYYYFetchInFlight = NO;
        NSInteger added = [self currentCount] - before;
        if (completion) completion(added);
    };

    @try {
        // 1) 最高优先级：抖音「互关」主控制器 AFDFamiliarFriendsListDataController（互关页真实数据链）。
        //    fetchFriendsListData: 自包含：provider readFromFile:/readFromNetwork: → setFamiliarResponse: →
        //    setFriendsUserList:（最终互关用户数组，含头像），数据经我们的 setFriendsUserList: 钩子收录。
        //    gDYYYLiveFamiliar 优先为抖音真实持有的实例（hook init 捕获），否则为常驻裸实例兜底。
        Class famClass = %c(AFDFamiliarFriendsListDataController);
        if (famClass) {
            if (!gDYYYLiveFamiliar) {
                gDYYYLiveFamiliar = [[famClass alloc] init];
            }
            id fam = gDYYYLiveFamiliar;
            if (fam && [fam respondsToSelector:@selector(fetchFriendsListData:)]) {
                [fam fetchFriendsListData:^{
                    dispatch_async(dispatch_get_main_queue(), ^{ finish(); });
                }];
                return;
            }
        }
    } @catch (NSException *e) {
        // 互关主控制器不可用，继续走下面的路径
    }

    @try {
        // 2) 抖音真实持有的 AFDFriendsRelationListDataController 实例触发拉取：
        //    裸实例因缺少抖音注入的内部状态会同步抛异常（被外层 @try 静默吞掉），永远收不到数据；
        //    真实实例的网络请求在抖音自身上下文发起，回调必触发，被动钩子 handleRelationArraysWithModel: 正常收录。
        id liveAFD = gDYYYLiveAFD;
        if (liveAFD && [liveAFD respondsToSelector:@selector(fetchFriendsRelationListWithCompletion:)]) {
            [liveAFD fetchFriendsRelationListWithCompletion:^(id model, id error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self parseRelationResponse:model fromController:liveAFD];
                    finish();
                });
            }];
            return;
        }
        // 3) 抖音真实持有的现代 AWERelationListDataController 实例（trackResponse 钩子会收录 dataList）
        id liveAWE = gDYYYLiveAWE;
        if (liveAWE && [liveAWE respondsToSelector:@selector(refreshWithCompletion:)]) {
            [liveAWE refreshWithCompletion:^(id model, id error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (model && [model respondsToSelector:@selector(relationList)]) {
                        [self parseRelationResponse:model fromController:liveAWE];
                    }
                    finish();
                });
            }];
            return;
        }
        // 4) 兜底：各自裸实例（部分版本可用）。优先现代 AWE 控制器（更自包含），其次旧 AFD。
        Class aweClass = %c(AWERelationListDataController);
        if (aweClass && [aweClass instancesRespondToSelector:@selector(initFetchWithCompletion:)]) {
            if (!gDYYYAMAWEDataController) {
                gDYYYAMAWEDataController = [[aweClass alloc] init];
            }
            id awe = gDYYYAMAWEDataController;
            if (awe) {
                [awe initFetchWithCompletion:^(id model, id error) {
                    dispatch_async(dispatch_get_main_queue(), ^{ finish(); });
                }];
                return;
            }
        }
        Class dcClass = %c(AFDFriendsRelationListDataController);
        if (!dcClass) {
            gDYYYFetchInFlight = NO;
            if (completion) completion(0);
            return;
        }
        if (!gDYYYAMDataController) {
            gDYYYAMDataController = [[dcClass alloc] init];
        }
        id dc = gDYYYAMDataController;
        if (!dc) {
            gDYYYFetchInFlight = NO;
            if (completion) completion(0);
            return;
        }
        [dc fetchFriendsRelationListWithCompletion:^(id model, id error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self parseRelationResponse:model fromController:dc];
                finish();
            });
        }];
    } @catch (NSException *exception) {
        // 任何同步异常都重置时间戳，下次可重试
        gDYYYFetchInFlight = NO;
        if (completion) completion(0);
    }
}

+ (void)presentFriendPicker {
    [self presentFriendPickerForKey:kDYYYAutoMessageFriendsKey title:@"选择互关好友"];
}

/// 按用途打开好友选择弹窗（续火花 / 自动消息 复用同一弹窗与同一互关好友池，但保存键独立）。
+ (void)presentFriendPickerForKey:(NSString *)key title:(NSString *)title {
    UIViewController *top = topView();
    if (!top) {
        return;
    }

    DYYYAutoMessageFriendPickerViewController *picker = [[DYYYAutoMessageFriendPickerViewController alloc] init];
    picker.saveKey = key;
    picker.titleText = title;
    // 用 OverFullScreen 在 DYYY 自定义 overlay 设置页之上安全呈现，避免与系统 form sheet 冲突
    if (@available(iOS 13.0, *)) {
        picker.modalPresentationStyle = UIModalPresentationOverFullScreen;
    } else {
        picker.modalPresentationStyle = UIModalPresentationFullScreen;
    }
    [top presentViewController:picker animated:YES completion:nil];
}

/// 自动续火花：打开续火花专属的好友选择弹窗（保存键 kDYYYAutoSparkFriendsKey）。
+ (void)presentSparkFriendPicker {
    [self presentFriendPickerForKey:kDYYYAutoSparkFriendsKey title:@"选择续火花好友"];
}

/// 自动续火花：打开禁止发送时间段选择弹窗（24 个整点时间段，可多选勾选）。
+ (void)presentTimeSlotPicker {
    UIViewController *top = topView();
    if (!top) {
        return;
    }
    DYYYTimeSlotPickerViewController *picker = [[DYYYTimeSlotPickerViewController alloc] init];
    if (@available(iOS 13.0, *)) {
        picker.modalPresentationStyle = UIModalPresentationOverFullScreen;
    } else {
        picker.modalPresentationStyle = UIModalPresentationFullScreen;
    }
    [top presentViewController:picker animated:YES completion:nil];
}

/// 自动续火花：打开发送消息列表弹窗（多条消息，左滑删除，底部"添加"追加）。
+ (void)presentMessageListPicker {
    UIViewController *top = topView();
    if (!top) {
        return;
    }
    DYYYMessageListViewController *picker = [[DYYYMessageListViewController alloc] init];
    if (@available(iOS 13.0, *)) {
        picker.modalPresentationStyle = UIModalPresentationOverFullScreen;
    } else {
        picker.modalPresentationStyle = UIModalPresentationFullScreen;
    }
    [top presentViewController:picker animated:YES completion:nil];
}

/// 判断当前时刻是否落在已勾选的禁止发送时间段内（每个时间段覆盖 1 个整点小时）。
+ (BOOL)isInForbiddenTimeSlot {
    NSArray *slots = [[NSUserDefaults standardUserDefaults] objectForKey:kDYYYAutoSparkForbiddenTimeSlotsKey];
    if (![slots isKindOfClass:[NSArray class]] || slots.count == 0) {
        return NO;
    }
    NSCalendar *cal = [NSCalendar currentCalendar];
    NSInteger hour = [cal component:NSCalendarUnitHour fromDate:[NSDate date]];
    for (id slot in slots) {
        if (![slot isKindOfClass:[NSString class]]) {
            continue;
        }
        // 格式 "HH:00-HH:00"，取起始小时判断（如 23:00-00:00 覆盖 23 点整点小时）
        NSArray *parts = [slot componentsSeparatedByString:@"-"];
        if (parts.count != 2) {
            continue;
        }
        NSString *startStr = [parts[0] substringToIndex:MIN(2, [parts[0] length])];
        if (startStr.length == 2 && startStr.integerValue == hour) {
            return YES;
        }
    }
    return NO;
}

/// 指定好友今日是否已发送过（按 uid 记录最后发送日期，隔天 0 点后自动重置）。
+ (BOOL)hasSentSparkTodayForFriend:(NSString *)uid {
    if (uid.length == 0) {
        return NO;
    }
    NSDictionary *sendDates = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYAutoSparkFriendSendDates"];
    NSString *lastDate = [sendDates isKindOfClass:[NSDictionary class]] ? sendDates[uid] : nil;
    if (![lastDate isKindOfClass:[NSString class]] || lastDate.length == 0) {
        return NO;
    }
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"yyyy-MM-dd";
    NSString *today = [fmt stringFromDate:[NSDate date]];
    return [lastDate isEqualToString:today];
}

/// 记录指定好友今日已发送（保存当天日期）。
+ (void)markSparkSentTodayForFriend:(NSString *)uid {
    if (uid.length == 0) {
        return;
    }
    NSMutableDictionary *sendDates = [NSMutableDictionary dictionary];
    NSDictionary *saved = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYAutoSparkFriendSendDates"];
    if ([saved isKindOfClass:[NSDictionary class]]) {
        [sendDates addEntriesFromDictionary:saved];
    }
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"yyyy-MM-dd";
    sendDates[uid] = [fmt stringFromDate:[NSDate date]];
    [[NSUserDefaults standardUserDefaults] setObject:sendDates forKey:@"DYYYAutoSparkFriendSendDates"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

// 快捷分享按钮点击：一键转发当前视频给已保存的互关好友（IM 私信）。
// 关键（崩溃日志 162446/164005 证实）：抖音发送流程会对 shareList 里每个模型调用其方法（updateWithIMUser: 等），
// 裸 [[AWEIMShareModel alloc] init] 缺内部状态必崩（EXC_BAD_ACCESS 0x103，两次完全一致）。
// 因此【只发送抖音真实构造的模型】（学习 hook 按 uid 缓存），无缓存的跳过并提示，绝不手动构造。
+ (void)dyyyQuickShareButtonTapped {
    @try {
        NSArray *savedFriends = [[NSUserDefaults standardUserDefaults] objectForKey:kDYYYAutoMessageFriendsKey];
        if (![savedFriends isKindOfClass:[NSArray class]] || savedFriends.count == 0) {
            [DYYYUtils showToast:@"请先在设置中选择互关好友"];
            return;
        }
        Class reqCls = %c(IESIMShareSendMessageRequest);
        Class senderCls = %c(IESIMShareAndForwardMessageSender);
        if (!reqCls || !senderCls) {
            DYYYShareLog(@"[DYYY] 快捷分享：IM 组件不可用");
            [DYYYUtils showToast:@"IM 组件不可用"];
            return;
        }
        NSMutableArray *shareList = [NSMutableArray array];
        NSMutableArray *skippedUids = [NSMutableArray array];
        for (NSDictionary *f in savedFriends) {
            NSString *uid = f[@"uid"];
            if (![uid isKindOfClass:[NSString class]] || uid.length == 0) {
                uid = f[@"secUid"];
            }
            if (![uid isKindOfClass:[NSString class]] || uid.length == 0) {
                continue;
            }
            id real = nil;
            @synchronized(gDYYYRealShareModels) {
                real = gDYYYRealShareModels[uid];
            }
            if (real) {
                [shareList addObject:real];
            } else {
                [skippedUids addObject:uid];
            }
        }
        if (shareList.count == 0) {
            // 一个真实模型都没有：说明本进程还没加载过联系人模型，需要先打开一次转发/私信界面
            [DYYYUtils showToast:@"请先打开一次抖音转发界面后再试"];
            DYYYShareLog(@"[DYYY] 无可用真实模型（缓存 %lu 个 uid），跳过 %lu 位",
                         (unsigned long)gDYYYRealShareModels.count, (unsigned long)skippedUids.count);
            return;
        }
        id req = [[reqCls alloc] init];
        [req setShareList:shareList];
        // containers/shareImpl：
        // 优先用【当前分享面板上下文】构造新 shareImpl（aweme 为当前视频，避免缓存绑定旧视频）；
        // 无当前上下文时回退到缓存（手动转发时的真实对象），再无则自构造。
        if (gDYYYRealContainers) {
            [req setContainers:gDYYYRealContainers];
        } else {
            [req setContainers:@[]];
        }
        id shareImpl = nil;
        Class implCls = %c(AWEIMShareAndForwardAwemeImpl);
        if (implCls && gDYYYQuickShareContext) {
            shareImpl = [[implCls alloc] init];
            if ([shareImpl respondsToSelector:@selector(setShareContext:)]) {
                [shareImpl setShareContext:gDYYYQuickShareContext];
                DYYYShareLog(@"[DYYY] shareImpl 使用当前上下文构造（当前视频）");
            }
        }
        if (!shareImpl && gDYYYRealShareImpl) {
            shareImpl = gDYYYRealShareImpl;
            DYYYShareLog(@"[DYYY] shareImpl 回退用缓存（可能绑定旧视频）");
        }
        if (shareImpl) {
            // 屏蔽抖音分享完成后的「已分享给 XX 等用户」提示（仅快捷分享生效，手动分享不受影响）
            if ([shareImpl respondsToSelector:@selector(setForbidToast:)]) {
                [shareImpl setForbidToast:YES];
            }
            [req setShareImpl:shareImpl];
        }
        id sender = [[senderCls alloc] init];
        // 常驻持有：抖音异步处理期间保持 request/sender/shareList 存活；completion block 不捕获任何局部变量
        gDYYYActiveShareRequest = req;
        gDYYYActiveShareSender = sender;
        gDYYYActiveShareList = shareList;
        DYYYShareLog(@"[DYYY] 一键分享 %lu 位（全部真实模型），跳过无缓存 %lu 位，缓存总数 %lu",
                     (unsigned long)shareList.count,
                     (unsigned long)skippedUids.count,
                     (unsigned long)gDYYYRealShareModels.count);
        [sender sendMessageWithRequest:req completion:^(id __unsafe_unretained result, id __unsafe_unretained error) {
            // 关键：completion 参数（error/result）可能为未初始化栈值（野指针）——
            // __unsafe_unretained 声明使 block 入口不 retain 参数；绝不 dereference。
            // 实测：实际发送成功但 error 非 nil（抖音该参数不可靠），故【回调即视为成功】，
            // 最终以私信实际收到为准。
            dispatch_async(dispatch_get_main_queue(), ^{
                NSUInteger cnt = [gDYYYActiveShareList isKindOfClass:[NSArray class]] ? [gDYYYActiveShareList count] : 0;
                [DYYYUtils showToastShort:[NSString stringWithFormat:@"已分享给 %lu 位好友", (unsigned long)cnt]];
                DYYYShareLog(@"[DYYY] 分享流程完成（回调触发，以私信实际收到为准）");
                // 分享成功：自动关闭分享面板
                id panel = gDYYYQuickSharePanelVC;
                if (panel) {
                    @try {
                        if ([panel respondsToSelector:@selector(dismissSharePanelWithScene:completion:)]) {
                            [panel dismissSharePanelWithScene:0 completion:nil];
                        } else if ([panel respondsToSelector:@selector(dismissWithScene:completion:)]) {
                            [panel dismissWithScene:0 completion:nil];
                        } else if ([panel respondsToSelector:@selector(dismissAnimated:completion:)]) {
                            [panel dismissAnimated:YES completion:nil];
                        } else if ([panel respondsToSelector:@selector(dismissViewControllerAnimated:completion:)]) {
                            [panel dismissViewControllerAnimated:YES completion:nil];
                        }
                    } @catch (NSException *e) {
                        DYYYShareLog(@"[DYYY] 自动关闭面板异常: %@", e);
                    }
                }
                gDYYYActiveShareRequest = nil;
                gDYYYActiveShareSender = nil;
                gDYYYActiveShareList = nil;
            });
        }];
        // 不再显示「正在分享给 N 位」提示（用户要求：点击后静默发送，只保留结果提示）
    } @catch (NSException *e) {
        DYYYShareLog(@"[DYYY] 快捷分享点击异常: %@", e);
        [DYYYUtils showToast:@"分享异常，请重试"];
    }
}

#pragma mark - 自动续火花：发送测试

/// IM 未就绪时的自动重试（仅自动发送场景；测试模式不重试，直接提示用户稍后再试）。
/// 最多重试 3 次、间隔 10 秒，仍不可用则放弃本次（不写“今日已发送”，隔天可再发）。
+ (void)scheduleAutoSparkRetry {
    if (gDYYYSparkAutoRetryCount >= 3) {
        DYYYSparkFileLog(@"[DYYY] 续火花发送：IM 未就绪，重试次数已达上限，本次放弃（未计入今日已发送）");
        return;
    }
    gDYYYSparkAutoRetryCount++;
    DYYYSparkFileLog(@"[DYYY] 续火花发送：IM 未就绪，10 秒后重试（第 %ld/3 次）", (long)gDYYYSparkAutoRetryCount);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [DYYYAutoMessageManager autoSendSparkToSelectedFriends];
    });
}

/// 自动续火花「发送测试」：将编辑框内容（默认「续火花」）作为文字私信发送给
/// 「选择续火花好友」列表里【所有勾选】的好友。
+ (void)dyyySendSparkTest {
    [self performSparkSendSilent:NO];
}

/// 自动续火花：App 启动后延迟 3 秒自动发送（开关 DYYYSparkEnabled 开启时生效）。
+ (void)scheduleAutoSparkOnLaunch {
    NSNumber *enabled = [[NSUserDefaults standardUserDefaults] objectForKey:@"DYYYSparkEnabled"];
    if (![enabled isKindOfClass:[NSNumber class]] || ![enabled boolValue]) {
        return;
    }
    DYYYSparkFileLog(@"[DYYY] 续火花：App 启动，开关已开启，3 秒后触发自动发送");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self autoSendSparkToSelectedFriends];
    });
}

/// 自动续火花：对勾选的续火花好友执行自动发送（静默，不弹提示；命中禁止时间段则跳过）。
+ (void)autoSendSparkToSelectedFriends {
    [self performSparkSendSilent:YES];
}

/// 续火花私信发送核心（silent=YES 自动发送静默执行，silent=NO 发送测试弹提示）。
///
/// 发送链路（据真机学习日志 2026-08-19 09:48 确认，全部为真实结构）：
///   AWEIMTextMessage（originSendMessage，setContentText: 写入文字）
///     → IESIMSendMessageModel：
///         initWithConversationId:（格式 0:1:<对方uid>:<自己uid>）
///         setMessageType:7（文字）
///         setMessageContentDict:（keys: ai_ext/scene/aweType/related_share_video/mention_users/text/richTextInfos）
///     → IESIMMessageSender sendMessage:（复用学习 hook 缓存的真实实例，裸建缺 sdkRoot/token）
///   若发送器实例尚未捕获（用户没手动发过私信），提示先手动发一条以完成初始化。
+ (void)performSparkSendSilent:(BOOL)silent {
    @try {
        // 禁止发送时间段判断：当前时刻落在已勾选时间段内则停止发送
        if ([DYYYAutoMessageManager isInForbiddenTimeSlot]) {
            if (!silent) {
                [DYYYUtils showToast:@"当前处于禁止发送时间段，已停止发送"];
            }
            DYYYSparkFileLog(@"[DYYY] 续火花发送：当前处于禁止发送时间段，已停止发送");
            return;
        }

        NSArray<NSDictionary *> *friends = [[NSUserDefaults standardUserDefaults] objectForKey:kDYYYAutoSparkFriendsKey];
        if (![friends isKindOfClass:[NSArray class]] || friends.count == 0) {
            if (!silent) {
                [DYYYUtils showToast:@"请先在「选择续火花好友」中选择好友"];
            }
            return;
        }

        // 自己 uid：会话 ID 需要（0:1:<对方>:<自己>），自动获取（IESIMUserService/AWEUserService/UserDefaults 多级 fallback）
        NSString *selfUid = DYYYAMSelfUid();
        if (selfUid.length == 0) {
            if (!silent) {
                [DYYYUtils showToast:@"无法获取当前登录账号\n请确认已登录抖音后重试"];
            }
            DYYYSparkFileLog(@"[DYYY] 续火花发送：DYYYAMSelfUid 全部途径获取失败");
            return;
        }

        Class modelCls = %c(IESIMSendMessageModel);
        Class textMsgCls = %c(AWEIMTextMessage);
        Class senderCls = %c(IESIMMessageSender);
        if (!modelCls || !textMsgCls || !senderCls) {
            DYYYSparkFileLog(@"[DYYY] 续火花发送：IM 组件不可用 model=%@ textMsg=%@ sender=%@",
                         NSStringFromClass(modelCls), NSStringFromClass(textMsgCls), NSStringFromClass(senderCls));
            if (!silent) {
                [DYYYUtils showToast:@"IM 组件不可用"];
            } else {
                // 启动早期 IM 类可能尚未加载，延后重试等类就绪
                [self scheduleAutoSparkRetry];
            }
            return;
        }

        // 发送器实例：优先复用学习 hook 缓存的真实实例（格式 100% 正确）。
        // 无缓存时：仅当 IM 服务已就绪才裸建并自动填充 SDK 属性
        // （IESIMMessageSender 有 p_fillPropertyFromCurrentSDKIfNecessary）。
        // IM 未就绪（冷启动早期服务类未加载/登录态未恢复）不硬发：裸建发送会静默失败
        // 且被记为“今日已发送”卡死当天，改为一律延后重试，等 IM 就绪后由真实通道发送。
        id sender = gDYYYRealMessageSender;
        if (sender) {
            DYYYSparkFileLog(@"[DYYY] 续火花发送：复用真实 sender（学习 hook 缓存）");
        } else {
            DYYYSparkFileLog(@"[DYYY] 续火花发送：无真实 sender 缓存，将裸建（自签冷启动后必走此路径）");
        }
        if (!sender) {
            if (!DYYYAMIMReady()) {
                DYYYSparkFileLog(@"[DYYY] 续火花发送：IM 服务未就绪，跳过本次发送");
                if (!silent) {
                    [DYYYUtils showToast:@"IM 服务未就绪，请稍后重试"];
                } else {
                    [self scheduleAutoSparkRetry];
                }
                return;
            }
            sender = [[senderCls alloc] init];
            if (sender && [sender respondsToSelector:@selector(p_fillPropertyFromCurrentSDKIfNecessary)]) {
                @try {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                    [sender performSelector:NSSelectorFromString(@"p_fillPropertyFromCurrentSDKIfNecessary")];
#pragma clang diagnostic pop
                } @catch (NSException *e) {
                    DYYYSparkFileLog(@"[DYYY] 续火花发送：sender 填充 SDK 属性异常（忽略继续）: %@", e);
                }
            }
            if (sender) {
                DYYYSparkFileLog(@"[DYYY] 续火花发送：裸建 sender 完成（已调 p_fillPropertyFromCurrentSDKIfNecessary）");
            }
            if (!sender) {
                if (!silent) {
                    [DYYYUtils showToast:@"IM 发送器初始化失败"];
                } else {
                    [self scheduleAutoSparkRetry];
                }
                DYYYSparkFileLog(@"[DYYY] 续火花发送：sender 创建失败");
                return;
            }
        }

        // 遍历所有勾选好友，逐个构造并发送
        NSUInteger sentCount = 0;
        NSMutableArray *failNames = [NSMutableArray array];
        NSMutableArray *statusRows = [NSMutableArray array];
        UIColor *successColor = [UIColor colorWithRed:11.0 / 255.0 green:223.0 / 255.0 blue:154.0 / 255.0 alpha:1.0];
        UIColor *failColor = [UIColor colorWithRed:255.0 / 255.0 green:80.0 / 255.0 blue:80.0 / 255.0 alpha:1.0];
        UIColor *skippedColor = successColor;
        for (NSDictionary *f in friends) {
            NSString *uid = f[@"uid"];
            if (![uid isKindOfClass:[NSString class]] || uid.length == 0) {
                uid = f[@"secUid"];
            }
            if (![uid isKindOfClass:[NSString class]] || uid.length == 0) continue;

            NSString *nickname = ([f[@"nickname"] isKindOfClass:[NSString class]] && [f[@"nickname"] length] > 0) ? f[@"nickname"] : uid;

            // 每个好友独立随机抽取，排除该好友上一条避免连续重复
            NSString *text = DYYYAMRandomSparkMessage(uid);

            // 该好友今日已发送过则跳过（隔天 0 点后可继续）
            // 发送测试时若启用「禁用已发送判断」开关则跳过此判断（便于重复发送验证）；自动发送不受影响
            BOOL skipTodayCheck = !silent && [[NSUserDefaults standardUserDefaults] boolForKey:@"DYYYAutoSparkSkipTodayCheck"];
            if (!skipTodayCheck && [DYYYAutoMessageManager hasSentSparkTodayForFriend:uid]) {
                DYYYSparkFileLog(@"[DYYY] 续火花发送：好友 %@(%@) 今日已发送，跳过", f[@"nickname"], uid);
                [statusRows addObject:@{@"nickname" : nickname, @"remark" : ([f[@"remark"] isKindOfClass:[NSString class]] ? f[@"remark"] : @""), @"avatar" : ([f[@"avatar"] isKindOfClass:[NSString class]] ? f[@"avatar"] : @""), @"statusText" : @"今日已发送", @"statusColor" : skippedColor}];
                continue;
            }

            @try {
                NSString *convId = [NSString stringWithFormat:@"0:1:%@:%@", uid, selfUid];

                // 文字消息对象（对照日志：originSendMessage=AWEIMTextMessage）
                id textMsg = [[textMsgCls alloc] init];
                // setContentText:/setContent: 在仓库头文件有声明（setContentText: 已确认），无声明场景用 KVC 兜底
                if ([textMsg respondsToSelector:@selector(setContentText:)]) {
                    [textMsg setContentText:text];
                } else {
                    @try {
                        [textMsg setValue:text forKey:@"contentText"];
                    } @catch (NSException *e) {
                        DYYYSparkFileLog(@"[DYYY] 续火花发送：AWEIMTextMessage 写文本失败 %@", e);
                    }
                }

                // 内容字典（对照日志真实结构：keys=ai_ext/scene/aweType/related_share_video/mention_users/text/richTextInfos）
                NSDictionary *contentDict = @{
                    @"ai_ext" : @"{}",
                    @"scene" : @"",
                    @"aweType" : @(0),
                    @"related_share_video" : @{},
                    @"mention_users" : @[],
                    @"text" : (text ?: @""),
                    @"richTextInfos" : @[]
                };

                // 发送模型（setter 在头文件无声明，统一 KVC 写入，运行时解析）
                id model = [[modelCls alloc] init];
                @try { [model setValue:convId forKey:@"conversationId"]; } @catch (NSException *e) {}
                @try { [model setValue:@(7) forKey:@"messageType"]; } @catch (NSException *e) {}
                @try { [model setValue:contentDict forKey:@"messageContentDict"]; } @catch (NSException *e) {}
                @try { [model setValue:textMsg forKey:@"originSendMessage"]; } @catch (NSException *e) {}

                DYYYSparkFileLog(@"[DYYY] 续火花发送：发送「%@」给 %@(%@) convId=%@", text, nickname, uid, convId);
                // sendMessage: 头文件无声明，用 performSelector 调用（pragma 忽略 ARC 泄漏警告）
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                [sender performSelector:NSSelectorFromString(@"sendMessage:") withObject:model];
#pragma clang diagnostic pop
                sentCount++;
                // 记录该好友本次发送的消息（下次发送时排除避免连续重复）
                DYYYAMRecordSparkMessage(uid, text);
                [statusRows addObject:@{@"nickname" : nickname, @"remark" : ([f[@"remark"] isKindOfClass:[NSString class]] ? f[@"remark"] : @""), @"avatar" : ([f[@"avatar"] isKindOfClass:[NSString class]] ? f[@"avatar"] : @""), @"statusText" : @"发送成功", @"statusColor" : successColor}];
                // 记账延迟 10 秒：sendMessage: 是异步入队的，调用返回 ≠ 送达。立即记账会把
                // “入队后实际发送失败”也记为今日已发送，导致当天无法重发（含发送测试）。
                // 延迟到发送落定后再写；App 提前退出未记账时隔天可再发（续火花场景宁多勿少）。
                NSString *sparkSentUid = [uid copy];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [DYYYAutoMessageManager markSparkSentTodayForFriend:sparkSentUid];
                    DYYYSparkFileLog(@"[DYYY] 续火花：好友 %@ 延迟记账完成（10 秒落定期结束）", sparkSentUid);
                });
            } @catch (NSException *e) {
                [failNames addObject:nickname];
                [statusRows addObject:@{@"nickname" : nickname, @"remark" : ([f[@"remark"] isKindOfClass:[NSString class]] ? f[@"remark"] : @""), @"avatar" : ([f[@"avatar"] isKindOfClass:[NSString class]] ? f[@"avatar"] : @""), @"statusText" : @"发送失败", @"statusColor" : failColor}];
                DYYYSparkFileLog(@"[DYYY] 续火花发送：好友 %@ 发送异常: %@", nickname, e);
            }
        }

        // 发送结束汇总（文件日志，供真机实测排查）
        DYYYSparkFileLog(@"[DYYY] 续火花发送结束：成功 %lu 位，失败 %lu 位", (unsigned long)sentCount, (unsigned long)failNames.count);

        // 发送测试：弹出窗口显示每个好友的发送状态；自动发送仅在「发送成功提示」开启时提示（0.5 秒）
        if (!silent) {
            DYYYAMSendStatusView *statusView = [[DYYYAMSendStatusView alloc] initWithStatuses:statusRows];
            [statusView show];
            return;
        }
        BOOL showResultToast = [[NSUserDefaults standardUserDefaults] boolForKey:@"DYYYAutoSparkSendResultToast"];
        if (showResultToast) {
            if (sentCount > 0) {
                NSString *msg = [NSString stringWithFormat:@"已发送给 %lu 位好友", (unsigned long)sentCount];
                if (failNames.count > 0) {
                    msg = [msg stringByAppendingString:[NSString stringWithFormat:@"\n%lu 位失败", (unsigned long)failNames.count]];
                }
                [DYYYUtils showToast:msg duration:1.0];
            } else if (failNames.count > 0) {
                // 有真实发送失败才提示失败
                [DYYYUtils showToastShort:@"发送失败，请查看日志"];
            }
            // 全部因「今日已发送」跳过：自动发送时不提示
        }
    } @catch (NSException *e) {
        DYYYSparkFileLog(@"[DYYY] 续火花发送异常: %@", e);
        if (!silent) {
            [DYYYUtils showToastShort:@"发送异常，请重试"];
        }
    }
}

@end

#pragma mark - 选择弹窗

#pragma mark 好友 Cell（左侧圆形头像 + 右侧昵称/副标题）
@interface DYYYAMFriendCell : UITableViewCell
@property (nonatomic, strong) UIImageView *avatarView;
@end
@implementation DYYYAMFriendCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        _avatarView = [[UIImageView alloc] init];
        _avatarView.contentMode = UIViewContentModeScaleAspectFill;
        _avatarView.clipsToBounds = YES;
        _avatarView.layer.cornerRadius = 20;
        _avatarView.backgroundColor = [DYYYUtils isDarkMode] ? [UIColor colorWithWhite:1.0 alpha:15.0 / 255.0]
                                                             : [UIColor colorWithWhite:0.0 alpha:8.0 / 255.0];
        [self.contentView addSubview:_avatarView];
        self.tintColor = [UIColor systemBlueColor];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat s = 40;
    self.avatarView.frame = CGRectMake(12, (CGRectGetHeight(self.contentView.bounds) - s) / 2, s, s);
    CGFloat left = 12 + s + 10;
    CGFloat right = 44; // 给右侧勾选留位
    CGRect tf = self.textLabel.frame;
    tf.origin.x = left;
    tf.size.width = CGRectGetWidth(self.contentView.bounds) - left - right;
    self.textLabel.frame = tf;
    CGRect df = self.detailTextLabel.frame;
    df.origin.x = left;
    df.size.width = CGRectGetWidth(self.contentView.bounds) - left - right;
    self.detailTextLabel.frame = df;
}
@end

@implementation DYYYAutoMessageFriendPickerViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];

    // 背景自适应：按抖音主题（isDarkMode）设置卡片/文字/分隔线颜色
    BOOL isDarkMode = [DYYYUtils isDarkMode];
    UIColor *primaryText = isDarkMode ? [UIColor colorWithRed:230.0 / 255.0 green:230.0 / 255.0 blue:235.0 / 255.0 alpha:1.0]
                                      : [UIColor colorWithRed:45.0 / 255.0 green:47.0 / 255.0 blue:56.0 / 255.0 alpha:1.0];
    UIColor *secondaryText = isDarkMode ? [UIColor colorWithRed:160.0 / 255.0 green:160.0 / 255.0 blue:165.0 / 255.0 alpha:1.0]
                                        : [UIColor colorWithRed:124.0 / 255.0 green:124.0 / 255.0 blue:130.0 / 255.0 alpha:1.0];
    UIColor *cardBg = [DYYYUtils douyinPanelBackgroundColor];
    UIColor *sepColor = [DYYYUtils douyinSeparatorColor];

    self.friends = [NSMutableArray arrayWithArray:[DYYYAutoMessageManager mutualFriends]];
    self.selectedUids = [NSMutableSet set];
    // 只恢复之前保存的勾选，不默认勾选任何好友（用户要求：显示之前勾选保存的）
    NSString *restoreKey = (self.saveKey.length > 0) ? self.saveKey : kDYYYAutoMessageFriendsKey;
    for (NSDictionary *f in [DYYYAutoMessageManager savedSelectedFriendsForKey:restoreKey]) {
        NSString *uid = f[@"uid"];
        if ([uid isKindOfClass:[NSString class]] && uid.length > 0) {
            [self.selectedUids addObject:uid];
        }
    }

    // 半透明遮罩（点击空白处关闭）
    UIView *backdrop = [[UIView alloc] init];
    backdrop.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
    backdrop.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:backdrop];
    [backdrop addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onClose)]];

    // 居中卡片
    UIView *card = [[UIView alloc] init];
    card.backgroundColor = cardBg;
    card.layer.cornerRadius = 16;
    card.clipsToBounds = YES;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:card];
    self.cardView = card;

    // 标题
    UILabel *titleLabel = [[UILabel alloc] init];
    titleLabel.text = (self.titleText.length > 0) ? self.titleText : @"选择互关好友";
    titleLabel.font = [UIFont boldSystemFontOfSize:18];
    titleLabel.textAlignment = NSTextAlignmentCenter;
    titleLabel.textColor = primaryText;
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:titleLabel];

    // 计数标签
    self.countLabel = [[UILabel alloc] init];
    self.countLabel.textColor = secondaryText;
    self.countLabel.font = [UIFont systemFontOfSize:13];
    [self updateCountLabel];
    self.countLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:self.countLabel];

    // 表格
    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.tableView.delegate = self;
    self.tableView.dataSource = self;
    self.tableView.tableFooterView = [[UIView alloc] init];
    self.tableView.allowsMultipleSelection = NO;
    self.tableView.rowHeight = 56; // 给圆形头像留高度
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.backgroundColor = cardBg;
    [card addSubview:self.tableView];

    // 空状态提示
    self.emptyLabel = [[UILabel alloc] init];
    self.emptyLabel.numberOfLines = 0;
    self.emptyLabel.textAlignment = NSTextAlignmentCenter;
    self.emptyLabel.textColor = secondaryText;
    self.emptyLabel.font = [UIFont systemFontOfSize:14];
    self.emptyLabel.text = @"正在自动获取互关好友…\n若列表为空，请稍候片刻，或在抖音「朋友」列表停留后重试。";
    self.emptyLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:self.emptyLabel];

    // 底部按钮行（关闭 / 保存）
    UIView *buttonRow = [[UIView alloc] init];
    buttonRow.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:buttonRow];

    UIView *sep = [[UIView alloc] init];
    sep.backgroundColor = sepColor;
    sep.translatesAutoresizingMaskIntoConstraints = NO;
    [buttonRow addSubview:sep];

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [closeBtn setTitle:@"关闭" forState:UIControlStateNormal];
    [closeBtn setTitleColor:secondaryText forState:UIControlStateNormal];
    [closeBtn.titleLabel setFont:[UIFont systemFontOfSize:17]];
    [closeBtn addTarget:self action:@selector(onClose) forControlEvents:UIControlEventTouchUpInside];
    closeBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [buttonRow addSubview:closeBtn];

    UIButton *saveBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [saveBtn setTitle:@"保存" forState:UIControlStateNormal];
    [saveBtn setTitleColor:primaryText forState:UIControlStateNormal];
    [saveBtn.titleLabel setFont:[UIFont boldSystemFontOfSize:17]];
    [saveBtn addTarget:self action:@selector(onSave) forControlEvents:UIControlEventTouchUpInside];
    saveBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [buttonRow addSubview:saveBtn];

    // 入场动画初始态
    card.alpha = 0;
    card.transform = CGAffineTransformMakeScale(0.92, 0.92);

    // 布局
    CGFloat screenW = CGRectGetWidth([UIScreen mainScreen].bounds);
    CGFloat maxW = MIN(340, screenW - 40);
    NSMutableArray *c = [NSMutableArray array];
    [c addObjectsFromArray:@[
        // 遮罩
        [backdrop.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [backdrop.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [backdrop.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [backdrop.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        // 卡片居中
        [card.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [card.widthAnchor constraintEqualToConstant:maxW],
        [card.heightAnchor constraintLessThanOrEqualToAnchor:self.view.heightAnchor multiplier:0.8],
        [card.heightAnchor constraintLessThanOrEqualToConstant:480],

        // 标题
        [titleLabel.topAnchor constraintEqualToAnchor:card.topAnchor constant:16],
        [titleLabel.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],

        // 计数行（标题下方）
        [self.countLabel.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [self.countLabel.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:10],

        // 表格
        [self.tableView.topAnchor constraintEqualToAnchor:self.countLabel.bottomAnchor constant:8],
        [self.tableView.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:buttonRow.topAnchor],

        // 空状态
        [self.emptyLabel.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [self.emptyLabel.centerYAnchor constraintEqualToAnchor:self.tableView.centerYAnchor],
        [self.emptyLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:card.leadingAnchor constant:20],
        [self.emptyLabel.trailingAnchor constraintLessThanOrEqualToAnchor:card.trailingAnchor constant:-20],

        // 按钮行
        [buttonRow.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [buttonRow.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [buttonRow.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
        [buttonRow.heightAnchor constraintEqualToConstant:52],

        // 按钮行分隔线
        [sep.topAnchor constraintEqualToAnchor:buttonRow.topAnchor],
        [sep.leadingAnchor constraintEqualToAnchor:buttonRow.leadingAnchor],
        [sep.trailingAnchor constraintEqualToAnchor:buttonRow.trailingAnchor],
        [sep.heightAnchor constraintEqualToConstant:0.5],

        // 关闭 / 保存
        [closeBtn.leadingAnchor constraintEqualToAnchor:buttonRow.leadingAnchor constant:16],
        [closeBtn.centerYAnchor constraintEqualToAnchor:buttonRow.centerYAnchor],
        [saveBtn.trailingAnchor constraintEqualToAnchor:buttonRow.trailingAnchor constant:-16],
        [saveBtn.centerYAnchor constraintEqualToAnchor:buttonRow.centerYAnchor],
    ]];
    // 高度尽量 460，但不超过屏幕 80%（低优先级，给上限约束让路）
    NSLayoutConstraint *hEq = [card.heightAnchor constraintEqualToConstant:460];
    hEq.priority = 999;
    [c addObject:hEq];
    [NSLayoutConstraint activateConstraints:c];

    [self refreshEmptyState];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // 数据异步收录后（主动拉取/被动捕获）自动刷新列表
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onFriendsUpdated:)
                                                 name:kDYYYAMFriendsUpdatedNotification
                                               object:nil];
    [self reloadFriends];
    // 清空列表后重新拉取当前账号的互关好友（用户需求：每次打开弹窗都清空并重新获取，不提示已刷新）
    [DYYYAutoMessageManager clearCachedFriends];
    [DYYYAutoMessageManager autoFetchFriendsWithCompletion:^(NSInteger added) {
        dispatch_async(dispatch_get_main_queue(), ^{
            // 仅当弹窗仍可见时才刷新，避免对已关闭的 VC 操作
            if (self.isViewLoaded && self.view.window) {
                [self reloadFriends];
            }
        });
    }];
    // 居中卡片缩放淡入
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.cardView.alpha = 1;
        self.cardView.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)viewWillDisappear:(BOOL)animated {
    [[NSNotificationCenter defaultCenter] removeObserver:self name:kDYYYAMFriendsUpdatedNotification object:nil];
    [super viewWillDisappear:animated];
}

// 收到「数据已收录」通知：弹窗仍可见时刷新列表
- (void)onFriendsUpdated:(NSNotification *)note {
    if (self.isViewLoaded && self.view.window) {
        [self reloadFriends];
    }
}

- (void)reloadFriends {
    self.friends = [NSMutableArray arrayWithArray:[DYYYAutoMessageManager mutualFriends]];
    [self.tableView reloadData];
    [self refreshEmptyState];
    [self updateCountLabel];
}

- (void)refreshEmptyState {
    self.emptyLabel.hidden = (self.friends.count > 0);
    self.tableView.hidden = (self.friends.count == 0);
}

- (void)updateCountLabel {
    self.countLabel.text = [NSString stringWithFormat:@"已选 %lu 位 / 共 %lu 位",
        (unsigned long)self.selectedUids.count, (unsigned long)self.friends.count];
}

#pragma mark - 操作

- (void)onSave {
    NSMutableArray<NSDictionary *> *selected = [NSMutableArray array];
    for (NSDictionary *f in self.friends) {
        NSString *uid = f[@"uid"];
        if (uid && [self.selectedUids containsObject:uid]) {
            [selected addObject:f];
        }
    }
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *saveKey = (self.saveKey.length > 0) ? self.saveKey : kDYYYAutoMessageFriendsKey;
    [defaults setObject:[selected copy] forKey:saveKey];
    [defaults synchronize];
    [self updateCountLabel];
    // 通知设置页立即刷新对应按钮的「已选 X 人」显示
    [[NSNotificationCenter defaultCenter] postNotificationName:kDYYYAMFriendSelectionChangedNotification
                                                        object:self
                                                      userInfo:@{@"saveKey" : (saveKey ?: @"")}];
    [DYYYUtils showToastShort:[NSString stringWithFormat:@"已保存 %lu 位好友", (unsigned long)selected.count]];
    // 保存后立即关闭弹窗（用户需求：选择完直接返回）
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)onClose {
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - UITableView

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.friends.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"DYYYAMFriendCell";
    DYYYAMFriendCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[DYYYAMFriendCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
    }
    BOOL isDarkMode = [DYYYUtils isDarkMode];
    cell.textLabel.textColor = isDarkMode ? [UIColor colorWithRed:230.0 / 255.0 green:230.0 / 255.0 blue:235.0 / 255.0 alpha:1.0]
                                          : [UIColor colorWithRed:45.0 / 255.0 green:47.0 / 255.0 blue:56.0 / 255.0 alpha:1.0];
    cell.detailTextLabel.textColor = isDarkMode ? [UIColor colorWithRed:160.0 / 255.0 green:160.0 / 255.0 blue:165.0 / 255.0 alpha:1.0]
                                                : [UIColor colorWithRed:124.0 / 255.0 green:124.0 / 255.0 blue:130.0 / 255.0 alpha:1.0];
    NSDictionary *f = self.friends[indexPath.row];
    NSString *nickname = f[@"nickname"] ?: @"";
    NSString *uid = f[@"uid"] ?: @"";
    // 昵称后追加备注：昵称（备注）
    NSString *remark = f[@"remark"];
    if ([remark isKindOfClass:[NSString class]] && remark.length > 0 && ![remark isEqualToString:nickname]) {
        cell.textLabel.text = [NSString stringWithFormat:@"%@（%@）", nickname, remark];
    } else {
        cell.textLabel.text = nickname;
    }
    // 副标题：uid；若后续能拿到火花数据，追加 “· 火花 N 天(状态)”
    NSString *streak = f[@"streak"];
    cell.detailTextLabel.text = (streak.length > 0) ? [NSString stringWithFormat:@"%@ · %@", uid, streak] : uid;
    // 头像（异步加载 + 缓存）
    NSString *avatar = f[@"avatar"] ?: @"";
    DYYYAM_SetAvatar(avatar, cell.avatarView);
    BOOL selected = [self.selectedUids containsObject:uid];
    cell.accessoryType = selected ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    NSDictionary *f = self.friends[indexPath.row];
    NSString *uid = f[@"uid"];
    if (!uid) {
        return;
    }
    if ([self.selectedUids containsObject:uid]) {
        [self.selectedUids removeObject:uid];
    } else {
        [self.selectedUids addObject:uid];
    }
    // 直接改当前 cell 的勾选态（即时同步，避免 reloadRows 整行重绘造成的取消勾选延迟/闪烁）
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    cell.accessoryType = [self.selectedUids containsObject:uid] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    [self updateCountLabel];
}

@end

#pragma mark - 禁止发送时间段选择弹窗

@implementation DYYYTimeSlotPickerViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];

    // 背景自适应：按抖音主题（isDarkMode）设置卡片/文字/分隔线颜色
    BOOL isDarkMode = [DYYYUtils isDarkMode];
    UIColor *primaryText = isDarkMode ? [UIColor colorWithRed:230.0 / 255.0 green:230.0 / 255.0 blue:235.0 / 255.0 alpha:1.0]
                                      : [UIColor colorWithRed:45.0 / 255.0 green:47.0 / 255.0 blue:56.0 / 255.0 alpha:1.0];
    UIColor *secondaryText = isDarkMode ? [UIColor colorWithRed:160.0 / 255.0 green:160.0 / 255.0 blue:165.0 / 255.0 alpha:1.0]
                                        : [UIColor colorWithRed:124.0 / 255.0 green:124.0 / 255.0 blue:130.0 / 255.0 alpha:1.0];
    UIColor *cardBg = [DYYYUtils douyinPanelBackgroundColor];
    UIColor *sepColor = [DYYYUtils douyinSeparatorColor];

    // 24 个整点时间段：00:00-01:00 … 23:00-00:00
    self.timeSlots = [NSMutableArray array];
    for (NSInteger i = 0; i < 24; i++) {
        NSInteger end = (i + 1) % 24;
        [self.timeSlots addObject:[NSString stringWithFormat:@"%02ld:00-%02ld:00", (long)i, (long)end]];
    }
    self.selectedSlots = [NSMutableSet set];
    NSArray *saved = [[NSUserDefaults standardUserDefaults] objectForKey:kDYYYAutoSparkForbiddenTimeSlotsKey];
    if ([saved isKindOfClass:[NSArray class]]) {
        for (id s in saved) {
            if ([s isKindOfClass:[NSString class]]) {
                [self.selectedSlots addObject:s];
            }
        }
    }

    // 半透明遮罩（点击空白处关闭）
    UIView *backdrop = [[UIView alloc] init];
    backdrop.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
    backdrop.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:backdrop];
    [backdrop addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onClose)]];

    // 居中卡片
    UIView *card = [[UIView alloc] init];
    card.backgroundColor = cardBg;
    card.layer.cornerRadius = 16;
    card.clipsToBounds = YES;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:card];
    self.cardView = card;

    // 标题
    UILabel *titleLabel = [[UILabel alloc] init];
    titleLabel.text = @"禁止发送时间段";
    titleLabel.font = [UIFont boldSystemFontOfSize:18];
    titleLabel.textAlignment = NSTextAlignmentCenter;
    titleLabel.textColor = primaryText;
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:titleLabel];

    // 计数标签
    self.countLabel = [[UILabel alloc] init];
    self.countLabel.textColor = secondaryText;
    self.countLabel.font = [UIFont systemFontOfSize:13];
    [self updateCountLabel];
    self.countLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:self.countLabel];

    // 表格
    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.tableView.delegate = self;
    self.tableView.dataSource = self;
    self.tableView.tableFooterView = [[UIView alloc] init];
    self.tableView.allowsMultipleSelection = NO;
    self.tableView.rowHeight = 44;
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.backgroundColor = cardBg;
    [card addSubview:self.tableView];

    // 底部按钮行（关闭 / 保存）
    UIView *buttonRow = [[UIView alloc] init];
    buttonRow.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:buttonRow];

    UIView *sep = [[UIView alloc] init];
    sep.backgroundColor = sepColor;
    sep.translatesAutoresizingMaskIntoConstraints = NO;
    [buttonRow addSubview:sep];

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [closeBtn setTitle:@"关闭" forState:UIControlStateNormal];
    [closeBtn setTitleColor:secondaryText forState:UIControlStateNormal];
    [closeBtn.titleLabel setFont:[UIFont systemFontOfSize:17]];
    [closeBtn addTarget:self action:@selector(onClose) forControlEvents:UIControlEventTouchUpInside];
    closeBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [buttonRow addSubview:closeBtn];

    UIButton *saveBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [saveBtn setTitle:@"保存" forState:UIControlStateNormal];
    [saveBtn setTitleColor:primaryText forState:UIControlStateNormal];
    [saveBtn.titleLabel setFont:[UIFont boldSystemFontOfSize:17]];
    [saveBtn addTarget:self action:@selector(onSave) forControlEvents:UIControlEventTouchUpInside];
    saveBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [buttonRow addSubview:saveBtn];

    // 入场动画初始态
    card.alpha = 0;
    card.transform = CGAffineTransformMakeScale(0.92, 0.92);

    // 布局
    CGFloat screenW = CGRectGetWidth([UIScreen mainScreen].bounds);
    CGFloat maxW = MIN(340, screenW - 40);
    NSMutableArray *c = [NSMutableArray array];
    [c addObjectsFromArray:@[
        // 遮罩
        [backdrop.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [backdrop.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [backdrop.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [backdrop.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        // 卡片居中
        [card.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [card.widthAnchor constraintEqualToConstant:maxW],
        [card.heightAnchor constraintLessThanOrEqualToAnchor:self.view.heightAnchor multiplier:0.8],
        [card.heightAnchor constraintLessThanOrEqualToConstant:520],

        // 标题
        [titleLabel.topAnchor constraintEqualToAnchor:card.topAnchor constant:16],
        [titleLabel.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],

        // 计数行（标题下方）
        [self.countLabel.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [self.countLabel.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:10],

        // 表格
        [self.tableView.topAnchor constraintEqualToAnchor:self.countLabel.bottomAnchor constant:8],
        [self.tableView.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:buttonRow.topAnchor],

        // 按钮行
        [buttonRow.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [buttonRow.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [buttonRow.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
        [buttonRow.heightAnchor constraintEqualToConstant:52],

        // 按钮行分隔线
        [sep.topAnchor constraintEqualToAnchor:buttonRow.topAnchor],
        [sep.leadingAnchor constraintEqualToAnchor:buttonRow.leadingAnchor],
        [sep.trailingAnchor constraintEqualToAnchor:buttonRow.trailingAnchor],
        [sep.heightAnchor constraintEqualToConstant:0.5],

        // 关闭 / 保存
        [closeBtn.leadingAnchor constraintEqualToAnchor:buttonRow.leadingAnchor constant:16],
        [closeBtn.centerYAnchor constraintEqualToAnchor:buttonRow.centerYAnchor],
        [saveBtn.trailingAnchor constraintEqualToAnchor:buttonRow.trailingAnchor constant:-16],
        [saveBtn.centerYAnchor constraintEqualToAnchor:buttonRow.centerYAnchor],
    ]];
    NSLayoutConstraint *hEq = [card.heightAnchor constraintEqualToConstant:520];
    hEq.priority = 999;
    [c addObject:hEq];
    [NSLayoutConstraint activateConstraints:c];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // 居中卡片缩放淡入
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.cardView.alpha = 1;
        self.cardView.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)updateCountLabel {
    self.countLabel.text = [NSString stringWithFormat:@"已选 %lu 段 / 共 24 段", (unsigned long)self.selectedSlots.count];
}

#pragma mark - 操作

- (void)onSave {
    NSArray *sorted = [[self.selectedSlots allObjects] sortedArrayUsingSelector:@selector(compare:)];
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:sorted forKey:kDYYYAutoSparkForbiddenTimeSlotsKey];
    [defaults synchronize];
    [DYYYUtils showToastShort:@"已保存"];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)onClose {
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - UITableView

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.timeSlots.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"DYYYTimeSlotCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid];
    }
    BOOL isDarkMode = [DYYYUtils isDarkMode];
    cell.textLabel.textColor = isDarkMode ? [UIColor colorWithRed:230.0 / 255.0 green:230.0 / 255.0 blue:235.0 / 255.0 alpha:1.0]
                                          : [UIColor colorWithRed:45.0 / 255.0 green:47.0 / 255.0 blue:56.0 / 255.0 alpha:1.0];
    NSString *slot = self.timeSlots[indexPath.row];
    cell.textLabel.text = slot;
    cell.textLabel.font = [UIFont systemFontOfSize:16];
    cell.accessoryType = [self.selectedSlots containsObject:slot] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    NSString *slot = self.timeSlots[indexPath.row];
    if ([self.selectedSlots containsObject:slot]) {
        [self.selectedSlots removeObject:slot];
    } else {
        [self.selectedSlots addObject:slot];
    }
    // 直接改当前 cell 的勾选态（即时同步）
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    cell.accessoryType = [self.selectedSlots containsObject:slot] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    [self updateCountLabel];
}

@end

@implementation DYYYMessageListViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];

    BOOL isDarkMode = [DYYYUtils isDarkMode];
    UIColor *primaryText = isDarkMode ? [UIColor colorWithRed:230.0 / 255.0 green:230.0 / 255.0 blue:235.0 / 255.0 alpha:1.0]
                                      : [UIColor colorWithRed:45.0 / 255.0 green:47.0 / 255.0 blue:56.0 / 255.0 alpha:1.0];
    UIColor *secondaryText = isDarkMode ? [UIColor colorWithRed:160.0 / 255.0 green:160.0 / 255.0 blue:165.0 / 255.0 alpha:1.0]
                                        : [UIColor colorWithRed:124.0 / 255.0 green:124.0 / 255.0 blue:130.0 / 255.0 alpha:1.0];
    UIColor *cardBg = [DYYYUtils douyinPanelBackgroundColor];
    UIColor *sepColor = [DYYYUtils douyinSeparatorColor];

    // 消息列表：优先读列表键；为空时迁移旧单条键 DYYYAutoSparkMessage
    self.messages = [NSMutableArray array];
    NSArray *saved = [[NSUserDefaults standardUserDefaults] objectForKey:kDYYYAutoSparkMessageListKey];
    if ([saved isKindOfClass:[NSArray class]]) {
        for (id m in saved) {
            if ([m isKindOfClass:[NSString class]]) {
                [self.messages addObject:m];
            }
        }
    }
    if (self.messages.count == 0) {
        NSString *old = [[NSUserDefaults standardUserDefaults] stringForKey:@"DYYYAutoSparkMessage"];
        if ([old isKindOfClass:[NSString class]] && old.length > 0) {
            [self.messages addObject:old];
        }
    }

    // 半透明遮罩（点击空白处关闭）
    UIView *backdrop = [[UIView alloc] init];
    backdrop.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
    backdrop.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:backdrop];
    [backdrop addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onClose)]];

    // 居中卡片
    UIView *card = [[UIView alloc] init];
    card.backgroundColor = cardBg;
    card.layer.cornerRadius = 16;
    card.clipsToBounds = YES;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:card];
    self.cardView = card;

    // 标题区（浅色背景 + 底部分隔线，与列表明显区分）
    UIView *headerView = [[UIView alloc] init];
    headerView.backgroundColor = isDarkMode ? [UIColor colorWithWhite:1 alpha:0.06]
                                            : [UIColor colorWithWhite:0 alpha:0.04];
    headerView.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:headerView];

    UILabel *titleLabel = [[UILabel alloc] init];
    titleLabel.text = @"消息列表";
    titleLabel.font = [UIFont boldSystemFontOfSize:17];
    titleLabel.textAlignment = NSTextAlignmentCenter;
    titleLabel.textColor = primaryText;
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [headerView addSubview:titleLabel];

    UILabel *subLabel = [[UILabel alloc] init];
    subLabel.text = @"随机抽取以下消息发送 · 点击可编辑";
    subLabel.font = [UIFont systemFontOfSize:12];
    subLabel.textAlignment = NSTextAlignmentCenter;
    subLabel.textColor = secondaryText;
    subLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [headerView addSubview:subLabel];

    UIView *headerSep = [[UIView alloc] init];
    headerSep.backgroundColor = sepColor;
    headerSep.translatesAutoresizingMaskIntoConstraints = NO;
    [headerView addSubview:headerSep];

    // 计数标签
    self.countLabel = [[UILabel alloc] init];
    self.countLabel.textColor = secondaryText;
    self.countLabel.font = [UIFont systemFontOfSize:13];
    [self updateCountLabel];
    self.countLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:self.countLabel];

    // 表格（左滑删除，点击编辑）
    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.tableView.delegate = self;
    self.tableView.dataSource = self;
    self.tableView.tableFooterView = [[UIView alloc] init];
    self.tableView.rowHeight = 48;
    self.tableView.separatorColor = sepColor;
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 16, 0, 16);
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.backgroundColor = cardBg;
    [card addSubview:self.tableView];

    // 底部按钮行（关闭 / 添加）
    UIView *buttonRow = [[UIView alloc] init];
    buttonRow.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:buttonRow];

    UIView *sep = [[UIView alloc] init];
    sep.backgroundColor = sepColor;
    sep.translatesAutoresizingMaskIntoConstraints = NO;
    [buttonRow addSubview:sep];

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [closeBtn setTitle:@"关闭" forState:UIControlStateNormal];
    [closeBtn setTitleColor:secondaryText forState:UIControlStateNormal];
    [closeBtn.titleLabel setFont:[UIFont systemFontOfSize:17]];
    [closeBtn addTarget:self action:@selector(onClose) forControlEvents:UIControlEventTouchUpInside];
    closeBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [buttonRow addSubview:closeBtn];

    UIButton *addBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [addBtn setTitle:@"添加" forState:UIControlStateNormal];
    [addBtn setTitleColor:primaryText forState:UIControlStateNormal];
    [addBtn.titleLabel setFont:[UIFont boldSystemFontOfSize:17]];
    [addBtn addTarget:self action:@selector(onAdd) forControlEvents:UIControlEventTouchUpInside];
    addBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [buttonRow addSubview:addBtn];

    // 入场动画初始态
    card.alpha = 0;
    card.transform = CGAffineTransformMakeScale(0.92, 0.92);

    // 布局
    CGFloat screenW = CGRectGetWidth([UIScreen mainScreen].bounds);
    CGFloat maxW = MIN(340, screenW - 40);
    NSMutableArray *c = [NSMutableArray array];
    [c addObjectsFromArray:@[
        [backdrop.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [backdrop.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [backdrop.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [backdrop.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [card.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [card.widthAnchor constraintEqualToConstant:maxW],
        [card.heightAnchor constraintLessThanOrEqualToAnchor:self.view.heightAnchor multiplier:0.8],

        [headerView.topAnchor constraintEqualToAnchor:card.topAnchor],
        [headerView.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [headerView.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [headerView.heightAnchor constraintEqualToConstant:66],

        [titleLabel.centerXAnchor constraintEqualToAnchor:headerView.centerXAnchor],
        [titleLabel.topAnchor constraintEqualToAnchor:headerView.topAnchor constant:12],

        [subLabel.centerXAnchor constraintEqualToAnchor:headerView.centerXAnchor],
        [subLabel.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:4],

        [headerSep.leadingAnchor constraintEqualToAnchor:headerView.leadingAnchor],
        [headerSep.trailingAnchor constraintEqualToAnchor:headerView.trailingAnchor],
        [headerSep.bottomAnchor constraintEqualToAnchor:headerView.bottomAnchor],
        [headerSep.heightAnchor constraintEqualToConstant:0.5],

        [self.countLabel.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [self.countLabel.topAnchor constraintEqualToAnchor:headerView.bottomAnchor constant:10],

        [self.tableView.topAnchor constraintEqualToAnchor:self.countLabel.bottomAnchor constant:8],
        [self.tableView.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:buttonRow.topAnchor],

        [buttonRow.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [buttonRow.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [buttonRow.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
        [buttonRow.heightAnchor constraintEqualToConstant:52],

        [sep.topAnchor constraintEqualToAnchor:buttonRow.topAnchor],
        [sep.leadingAnchor constraintEqualToAnchor:buttonRow.leadingAnchor],
        [sep.trailingAnchor constraintEqualToAnchor:buttonRow.trailingAnchor],
        [sep.heightAnchor constraintEqualToConstant:0.5],

        [closeBtn.leadingAnchor constraintEqualToAnchor:buttonRow.leadingAnchor constant:16],
        [closeBtn.centerYAnchor constraintEqualToAnchor:buttonRow.centerYAnchor],
        [addBtn.trailingAnchor constraintEqualToAnchor:buttonRow.trailingAnchor constant:-16],
        [addBtn.centerYAnchor constraintEqualToAnchor:buttonRow.centerYAnchor],
    ]];
    NSLayoutConstraint *hEq = [card.heightAnchor constraintEqualToConstant:520];
    hEq.priority = 999;
    [c addObject:hEq];
    [NSLayoutConstraint activateConstraints:c];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.cardView.alpha = 1;
        self.cardView.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)updateCountLabel {
    self.countLabel.text = [NSString stringWithFormat:@"共 %lu 条", (unsigned long)self.messages.count];
}

- (void)saveMessages {
    [[NSUserDefaults standardUserDefaults] setObject:self.messages forKey:kDYYYAutoSparkMessageListKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

#pragma mark - 操作

- (void)onAdd {
    DYYYCustomInputView *inputView = [[DYYYCustomInputView alloc] initWithTitle:@"消息内容"
                                                                    defaultText:nil
                                                                     placeholder:@"输入发送的消息内容"
                                                                      multiline:YES];
    __weak DYYYMessageListViewController *weakSelf = self;
    inputView.onConfirm = ^(NSString *text) {
        __strong DYYYMessageListViewController *strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (trimmed.length == 0) {
            [DYYYUtils showToastShort:@"内容不能为空"];
            return;
        }
        [strongSelf.messages addObject:trimmed];
        [strongSelf saveMessages];
        [strongSelf.tableView reloadData];
        [strongSelf updateCountLabel];
        [DYYYUtils showToastShort:@"已添加"];
    };
    [inputView show];
}

- (void)onClose {
    [self dismissViewControllerAnimated:YES completion:^{
        [[NSNotificationCenter defaultCenter] postNotificationName:kDYYYSparkMessageListChangedNotification object:nil];
    }];
}

#pragma mark - UITableView

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.messages.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"DYYYMessageListCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid];
    }
    BOOL isDarkMode = [DYYYUtils isDarkMode];
    cell.textLabel.textColor = isDarkMode ? [UIColor colorWithRed:230.0 / 255.0 green:230.0 / 255.0 blue:235.0 / 255.0 alpha:1.0]
                                          : [UIColor colorWithRed:45.0 / 255.0 green:47.0 / 255.0 blue:56.0 / 255.0 alpha:1.0];
    cell.textLabel.text = self.messages[indexPath.row];
    cell.textLabel.font = [UIFont systemFontOfSize:16];
    cell.textLabel.numberOfLines = 1;
    cell.textLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    cell.backgroundColor = [UIColor clearColor];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *current = self.messages[indexPath.row];
    DYYYCustomInputView *inputView = [[DYYYCustomInputView alloc] initWithTitle:@"编辑消息"
                                                                    defaultText:current
                                                                     placeholder:@"修改消息内容"
                                                                      multiline:YES];
    __weak DYYYMessageListViewController *weakSelf = self;
    inputView.onConfirm = ^(NSString *text) {
        __strong DYYYMessageListViewController *strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (trimmed.length == 0) {
            [DYYYUtils showToastShort:@"内容不能为空"];
            return;
        }
        strongSelf.messages[indexPath.row] = trimmed;
        [strongSelf saveMessages];
        [strongSelf.tableView reloadData];
        [DYYYUtils showToastShort:@"已修改"];
    };
    [inputView show];
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return YES;
}

- (NSString *)tableView:(UITableView *)tableView titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)indexPath {
    return @"删除";
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle == UITableViewCellEditingStyleDelete) {
        [self.messages removeObjectAtIndex:indexPath.row];
        [self saveMessages];
        [tableView deleteRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
        [self updateCountLabel];
        [DYYYUtils showToastShort:@"已删除"];
    }
}

@end

#pragma mark - 抓取钩子

// 关注列表返回响应：userList 为 AWEUserModel 数组，逐页加载时触发
%hook AWEFollowListReadResponse
- (void)setUserList:(NSArray *)list {
    if ([list isKindOfClass:[NSArray class]] && list.count > 0) {
        [DYYYAutoMessageManager ingestUserModels:list];
    }
    %orig;
}
%end

// 朋友列表返回响应：userList 为 AWEUserModel 数组（互关好友），作为内置获取的备选捕获
%hook AWEFriendListReadResponse
- (void)setUserList:(NSArray *)list {
    if ([list isKindOfClass:[NSArray class]] && list.count > 0) {
        [DYYYAutoMessageManager ingestUserModels:list];
    }
    %orig;
}
%end

// 关注列表数据提供者：compensateUserList 通常为当页用户数组（双保险）
%hook AWEFollowListDataProvider
- (void)buildResponseWithFollowUids:(id)uids
                            request:(id)request
                   networkResponse:(id)networkResponse
               compensateUserList:(NSArray *)compensateUserList
                        completion:(id)completion {
    if ([compensateUserList isKindOfClass:[NSArray class]] && compensateUserList.count > 0) {
        [DYYYAutoMessageManager ingestUserModels:compensateUserList];
    }
    %orig;
}
%end

// 抖音「互关」主控制器（AFDFamiliarFriendsListDataController）——互关页真实数据链的核心。
// fetchFriendsListData: 是自包含入口（provider 先本地后网络 → setFriendsUserList:），
// 其 friendsUserList 为最终互关用户数组（AWEUserModel，含头像）。
// init 捕获抖音真实持有的实例（strong 常驻，供打开弹窗时主动复用）；setFriendsUserList: 直接收录最终互关列表。
%hook AFDFamiliarFriendsListDataController
- (instancetype)init {
    id obj = %orig;
    // 捕获抖音真实持有的实例（strong 常驻），打开弹窗时复用其 fetchFriendsListData: 触发拉取
    if (obj) {
        gDYYYLiveFamiliar = obj;
    }
    return obj;
}
- (void)setFriendsUserList:(NSArray *)list {
    // 最终互关用户数组：直接收录（元素为 AWEUserModel，含 uid/secUid/nickname/avatarThumb）
    if ([list isKindOfClass:[NSArray class]] && list.count > 0) {
        id first = [list firstObject];
        if ([first respondsToSelector:@selector(userID)] || [first respondsToSelector:@selector(uid)]) {
            [DYYYAutoMessageManager ingestUserModels:list];
        }
    }
    %orig;
}
%end

// 互关列表数据提供者：friendsList 为用户数组、storageFriendIDList 为 uid 数组，双路收录
%hook AFDFamiliarFriendsDataProvider
- (void)setFriendsList:(NSArray *)list {
    if ([list isKindOfClass:[NSArray class]] && list.count > 0) {
        [DYYYAutoMessageManager ingestUserModels:list];
    }
    %orig;
}
- (void)setStorageFriendIDList:(NSArray *)uids {
    if ([uids isKindOfClass:[NSArray class]] && uids.count > 0) {
        id first = [uids firstObject];
        if ([first isKindOfClass:[NSString class]]) {
            [DYYYAutoMessageManager ingestUidList:uids];
        } else {
            [DYYYAutoMessageManager ingestUserModels:uids];
        }
    }
    %orig;
}
%end

// 抖音「朋友/互关」列表数据控制器：被动捕获（核心来源，无需我们主动调用任何网络接口）。
// 抖音自身在加载好友列表时会经过这两个内部方法，hook 即可在 App 自己拉取时自动收录。
// handleRelationArraysWithModel: 的 model 通常含 relationList（AWEUserModel 数组，含 uid/secUid/nickname）；
// setInnerFriendsListUids: 的内部数组可能是 uid 字符串，也可能是 AWEUserModel，按首元素类型分别处理。
%hook AFDFriendsRelationListDataController
- (instancetype)init {
    id obj = %orig;
    // 捕获抖音真实持有的实例（weak），供主动拉取复用——其回调在抖音上下文必触发
    if (obj) {
        gDYYYLiveAFD = obj;
    }
    return obj;
}
- (void)handleRelationArraysWithModel:(id)model {
    if (model && [model respondsToSelector:@selector(relationList)]) {
        id rl = [model relationList];
        if ([rl isKindOfClass:[NSArray class]] && [rl count] > 0) {
            [DYYYAutoMessageManager ingestUserModels:rl];
        }
    }
    %orig;
}
- (void)setInnerFriendsListUids:(NSArray *)uids {
    if ([uids isKindOfClass:[NSArray class]] && [uids count] > 0) {
        id first = [uids firstObject];
        if ([first isKindOfClass:[NSString class]]) {
            [DYYYAutoMessageManager ingestUidList:uids];
        } else {
            [DYYYAutoMessageManager ingestUserModels:uids];
        }
    }
    %orig;
}
%end

// 抖音「互关列表」现代数据控制器：同样捕获真实实例并尝试收录其响应，双保险覆盖不同版本入口。
%hook AWERelationListDataController
- (instancetype)init {
    id obj = %orig;
    if (obj) {
        gDYYYLiveAWE = obj;
    }
    return obj;
}
- (void)trackResponseWithType:(long long)type response:(id)response dataList:(NSArray *)dataList error:(id)error extraInfo:(id)extraInfo {
    // 仅当 dataList 确为“用户模型”数组时才收录（首元素具备 userID），避免误收其它结构
    if ([dataList isKindOfClass:[NSArray class]] && dataList.count > 0) {
        id first = [dataList firstObject];
        if ([first respondsToSelector:@selector(userID)] || [first respondsToSelector:@selector(uid)]) {
            [DYYYAutoMessageManager ingestUserModels:dataList];
        }
    }
    %orig;
}
%end

#pragma mark - 快捷分享（分享面板一键转发）

// 续火花诊断文件日志：追加写抖音沙盒 Documents/DYYY/spark_auto.log（带时间戳与进程运行秒数）。
// 用于真机实测排查「自动续火花隔天不发送」：调度/就绪检查/重试/发送/记账所有关键分支都有落点。
// 文件超过 1MB 时清空重写，避免无限膨胀；写失败静默忽略，不影响宿主。
static void DYYYSparkFileLog(NSString *format, ...) {
    @try {
        va_list args;
        va_start(args, format);
        NSString *msg = [[NSString alloc] initWithFormat:format arguments:args];
        va_end(args);
        static NSString *logPath = nil;
        if (!logPath) {
            logPath = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/DYYY/spark_auto.log"];
        }
        NSFileManager *fm = [NSFileManager defaultManager];
        NSDictionary *attrs = [fm attributesOfItemAtPath:logPath error:nil];
        if ([attrs fileSize] > 1024 * 1024) {
            [fm removeItemAtPath:logPath error:nil];
        }
        NSString *line = [NSString stringWithFormat:@"[%@ +%.0fs] %@\n",
                          [NSDate date], [[NSProcessInfo processInfo] systemUptime], msg];
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:logPath];
        if (!fh) {
            [fm createDirectoryAtPath:[logPath stringByDeletingLastPathComponent]
          withIntermediateDirectories:YES attributes:nil error:nil];
            [line writeToFile:logPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        } else {
            [fh seekToEndOfFile];
            [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
            [fh closeFile];
        }
    } @catch (NSException *e) {}
}

// 日志（临时恢复用于真机校准文字发送链路）：NSLog + 沙盒 Documents/DYYYShare.log 双通道。
// 已按用户要求注释掉日志写出（NSLog + 写文件），后续新功能调试时取消注释恢复。
static void DYYYShareLog(NSString *format, ...) {
    (void)format;
    /*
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
    */
}

// 快捷分享按钮样式：按抖音主题（isDarkMode）设置文字/边框/背景颜色，主题切换后可重刷
static void DYYYQuickShareStyleButton(UIButton *btn) {
    BOOL dark = [DYYYUtils isDarkMode];
    UIColor *fc = dark ? [UIColor whiteColor] : [UIColor blackColor];
    [btn setTitleColor:fc forState:UIControlStateNormal];
    [btn setTitleColor:[fc colorWithAlphaComponent:0.6] forState:UIControlStateHighlighted];
    btn.backgroundColor = dark ? [UIColor colorWithWhite:1.0 alpha:0.12]
                               : [UIColor colorWithWhite:0.0 alpha:0.06];
    btn.layer.borderColor = [fc colorWithAlphaComponent:0.35].CGColor;
}

// 在分享面板标题栏（关闭 X 左边）安装「快捷分享」按钮
static void DYYYQuickShareInstallButton(id titleComponent) {
    @try {
        if (![[NSUserDefaults standardUserDefaults] boolForKey:@"DYYYQuickShareEnabled"]) {
            return;
        }
        UIView *container = [titleComponent containerView];
        UIButton *closeBtn = [titleComponent closeButton];
        if (!container || !closeBtn) {
            return;
        }
        CGFloat btnW = 76;
        CGFloat btnH = 32;
        // 已有按钮：保留不动（避免"先删后建"在布局未就绪时导致按钮彻底消失），仅刷新位置
        UIButton *existing = (UIButton *)[container viewWithTag:kDYYYQuickShareButtonTag];
        if (existing && existing.superview == container) {
            CGRect cf = closeBtn.frame;
            if (!CGRectIsEmpty(cf)) {
                CGFloat bx = CGRectGetMinX(cf) - btnW - 8;
                if (bx >= 0) {
                    CGRect f = existing.frame;
                    f.origin.x = bx;
                    existing.frame = f;
                }
            }
            return;
        }
        CGFloat btnX;
        BOOL usedRightPlaceholder = NO;
        CGRect cf = closeBtn.frame;
        if (!CGRectIsEmpty(cf) && CGRectGetMinX(cf) > 0) {
            btnX = CGRectGetMinX(cf) - btnW - 8;
        } else {
            // closeBtn 尚未布局：先用 container 宽度贴右定位（立即安装不等待），布局完成后校正
            btnX = CGRectGetWidth(container.bounds) - btnW - 12;
            usedRightPlaceholder = YES;
        }
        if (btnX < 0) {
            // 极端情况仍不放弃：极短间隔重试
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.03 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                id tc = titleComponent;
                if (tc) {
                    DYYYQuickShareInstallButton(tc);
                }
            });
            return;
        }
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        btn.tag = kDYYYQuickShareButtonTag;
        [btn setTitle:@"快捷分享" forState:UIControlStateNormal];
        // 字体加大 + 加粗
        btn.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
        DYYYQuickShareStyleButton(btn);
        // 防御：自身不参与任何 transform 缩放（配合缩放 hook 已排除分享面板，双保险）
        btn.transform = CGAffineTransformIdentity;
        // 圆角胶囊框
        btn.layer.cornerRadius = btnH / 2.0;
        btn.layer.borderWidth = 1.0;
        btn.clipsToBounds = YES;
        btn.frame = CGRectMake(btnX, CGRectGetMidY(closeBtn.frame) - btnH / 2.0, btnW, btnH);
        [btn addTarget:[DYYYAutoMessageManager class]
                action:@selector(dyyyQuickShareButtonTapped)
      forControlEvents:UIControlEventTouchUpInside];
        [container addSubview:btn];
        gDYYYQuickShareButton = btn;
        // 主题切换时即时刷新颜色
        __weak UIButton *weakBtn = btn;
        [[NSNotificationCenter defaultCenter] addObserverForName:kDYYYThemeChangedNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            UIButton *b = weakBtn;
            if (b) {
                DYYYQuickShareStyleButton(b);
            }
        }];
        DYYYShareLog(@"[DYYY] 快捷分享按钮已安装 x=%.1f container=%@ closeBtn.frame=%@",
                     btnX, NSStringFromClass([container class]), NSStringFromCGRect(closeBtn.frame));
        // 贴右占位安装后，等 closeBtn 布局完成校正位置（existing 分支刷新 X）
        if (usedRightPlaceholder) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                id tc = titleComponent;
                if (tc) {
                    DYYYQuickShareInstallButton(tc);
                }
            });
        }
    } @catch (NSException *e) {
        DYYYShareLog(@"[DYYY] 快捷分享按钮安装异常: %@", e);
    }
}

// 分享面板标题组件：componentView 构建后【同步】安装按钮（零延迟，随标题组件同时出现）
%hook AWESharePanelTitleComponent
- (UIView *)componentView {
    UIView *v = %orig;
    @try {
        DYYYShareLog(@"[DYYY] 标题组件 componentView 回调，安装按钮");
        DYYYQuickShareInstallButton(self);
    } @catch (NSException *e) {
        DYYYShareLog(@"[DYYY] 安装按钮异常: %@", e);
    }
    return v;
}
%end

// 转发选人数据源：初始化时把互关好友注入 defaultSelectUserIDs（打开选人界面自动勾选）
%hook IESIMShareSelectionContentDataProvider
- (id)initWithDataType:(unsigned long long)dataType context:(id)context {
    id obj = %orig;
    @try {
        if ([[NSUserDefaults standardUserDefaults] boolForKey:@"DYYYQuickShareEnabled"]) {
            NSArray *savedFriends = [[NSUserDefaults standardUserDefaults] objectForKey:kDYYYAutoMessageFriendsKey];
            if ([savedFriends isKindOfClass:[NSArray class]] && savedFriends.count > 0
                && context && [context respondsToSelector:@selector(setDefaultSelectUserIDs:)]) {
                NSMutableArray *uids = [NSMutableArray array];
                for (NSDictionary *f in savedFriends) {
                    NSString *uid = f[@"uid"];
                    if ([uid isKindOfClass:[NSString class]] && uid.length > 0) {
                        [uids addObject:uid];
                    }
                }
                if (uids.count > 0) {
                    [context setDefaultSelectUserIDs:uids];
                    DYYYShareLog(@"[DYYY] 已注入默认勾选 %ld 位互关好友", (long)uids.count);
                }
            }
        }
    } @catch (NSException *e) {
        DYYYShareLog(@"[DYYY] 注入默认勾选异常: %@", e);
    }
    return obj;
}
%end

// 学习 hook：抖音构造 AWEIMShareModel 时（打开分享面板/选人界面/手动转发），
// ① 保存真实模型（uid -> 模型，一键发送复用防闪退）；② 提取当前登录用户 uid（toSessionID 第 4 段）。
// 注意：可能在抖音后台线程调用，缓存读写需加锁（与主线程发送读并发安全）。
%hook AWEIMShareModel
- (void)updateWithIMUser:(id)user {
    %orig;
    @try {
        NSString *tid = self.toUserID;
        if ([tid isKindOfClass:[NSString class]] && tid.length > 0) {
            @synchronized(gDYYYRealShareModels) {
                if (!gDYYYRealShareModels) {
                    gDYYYRealShareModels = [NSMutableDictionary dictionary];
                }
                gDYYYRealShareModels[tid] = self;
                NSString *sid = self.toSessionID;
                if ([sid isKindOfClass:[NSString class]] && sid.length > 0 && !gDYYYSelfUid) {
                    NSArray *parts = [sid componentsSeparatedByString:@":"];
                    if (parts.count >= 4) {
                        NSString *selfUid = parts[3];
                        if ([selfUid isKindOfClass:[NSString class]] && selfUid.length > 0) {
                            gDYYYSelfUid = selfUid;
                        }
                    }
                }
            }
            DYYYShareLog(@"[DYYY] 学习: toSessionID=%@ toUserID=%@ secUserID=%@ type=%lld",
                         (self.toSessionID ?: @""), tid, (self.secUserID ?: @""), (long long)self.type);
        }
    } @catch (NSException *e) {
        // 忽略
    }
}
%end

// 学习 hook：抖音手动转发时构造真实 request 并填充字段，记录其结构（shareImpl/conversationID/containers 等），
// 用于校准一键发送的 request 构造（当前一键发送仅设 shareList，可能缺 shareImpl 等字段导致发送失败）。
%hook IESIMShareSendMessageRequest
- (void)setShareList:(NSArray *)list {
    %orig;
    @try {
        id first = [list isKindOfClass:[NSArray class]] && list.count > 0 ? list[0] : nil;
        DYYYShareLog(@"[DYYY] 学习request: setShareList count=%lu 元素类=%@",
                     (unsigned long)([list isKindOfClass:[NSArray class]] ? list.count : 0),
                     (first ? NSStringFromClass([first class]) : @"(空)"));
    } @catch (NSException *e) {}
}
- (void)setConversationID:(NSString *)cid {
    %orig;
    @try {
        DYYYShareLog(@"[DYYY] 学习request: setConversationID=%@", (cid ?: @"(nil)"));
    } @catch (NSException *e) {}
}
- (void)setShareImpl:(id)impl {
    %orig;
    @try {
        if (impl) {
            gDYYYRealShareImpl = impl;  // 缓存抖音真实 shareImpl（一键分享复用，格式 100% 正确）
            DYYYShareLog(@"[DYYY] 学习request: setShareImpl=%@（已缓存复用）", NSStringFromClass([impl class]));
        } else {
            DYYYShareLog(@"[DYYY] 学习request: setShareImpl=(nil)");
        }
    } @catch (NSException *e) {}
}
- (void)setContainers:(NSArray *)containers {
    %orig;
    @try {
        if ([containers isKindOfClass:[NSArray class]] && containers.count > 0) {
            gDYYYRealContainers = containers;  // 缓存抖音真实 containers（一键分享复用）
            id first = containers[0];
            DYYYShareLog(@"[DYYY] 学习request: setContainers count=%lu 元素类=%@（已缓存复用）",
                         (unsigned long)containers.count,
                         (first ? NSStringFromClass([first class]) : @"(空)"));
        } else {
            DYYYShareLog(@"[DYYY] 学习request: setContainers count=0");
        }
    } @catch (NSException *e) {}
}
- (void)setIsLastSend:(BOOL)v {
    %orig;
    DYYYShareLog(@"[DYYY] 学习request: setIsLastSend=%d", v);
}
- (void)setIsLastTarget:(BOOL)v {
    %orig;
    DYYYShareLog(@"[DYYY] 学习request: setIsLastTarget=%d", v);
}
- (void)setIsReusedMsg:(BOOL)v {
    %orig;
    DYYYShareLog(@"[DYYY] 学习request: setIsReusedMsg=%d", v);
}
- (void)setMessageID:(NSString *)mid {
    %orig;
    @try {
        DYYYShareLog(@"[DYYY] 学习request: setMessageID=%@", (mid ?: @"(nil)"));
    } @catch (NSException *e) {}
}
%end

#pragma mark - 发送状态弹窗

@implementation DYYYAMSendStatusView

- (instancetype)initWithStatuses:(NSArray<NSDictionary *> *)statuses {
    if (self = [super initWithFrame:UIScreen.mainScreen.bounds]) {
        BOOL isDarkMode = [DYYYUtils isDarkMode];
        UIColor *primaryText = isDarkMode ? [UIColor colorWithRed:230.0 / 255.0 green:230.0 / 255.0 blue:235.0 / 255.0 alpha:1.0]
                                          : [UIColor colorWithRed:45.0 / 255.0 green:47.0 / 255.0 blue:56.0 / 255.0 alpha:1.0];
        UIColor *secondaryText = isDarkMode ? [UIColor colorWithRed:160.0 / 255.0 green:160.0 / 255.0 blue:165.0 / 255.0 alpha:1.0]
                                            : [UIColor colorWithRed:124.0 / 255.0 green:124.0 / 255.0 blue:130.0 / 255.0 alpha:1.0];
        self.backgroundColor = [UIColor colorWithWhite:0 alpha:0.2];

        self.blurView = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:isDarkMode ? UIBlurEffectStyleDark : UIBlurEffectStyleLight]];
        self.blurView.frame = self.bounds;
        self.blurView.alpha = isDarkMode ? 0.3 : 0.2;
        [self addSubview:self.blurView];

        CGFloat cvW = 320.0;
        CGFloat cvH = 296.0;
        self.contentView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, cvW, cvH)];
        CGFloat screenHeight = UIScreen.mainScreen.bounds.size.height;
        self.contentView.center = CGPointMake(self.frame.size.width / 2, screenHeight / 2);
        self.originalFrame = self.contentView.frame;
        self.contentView.backgroundColor = [DYYYUtils douyinPanelBackgroundColor];
        self.contentView.layer.cornerRadius = 12;
        self.contentView.layer.masksToBounds = YES;
        [self addSubview:self.contentView];

        UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, 20, cvW - 40, 24)];
        titleLabel.text = @"发送状态";
        titleLabel.textColor = primaryText;
        titleLabel.textAlignment = NSTextAlignmentLeft;
        titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
        [self.contentView addSubview:titleLabel];

        CGFloat listX = 20.0;
        CGFloat listY = 56.0;
        CGFloat listW = cvW - 40.0;
        CGFloat listH = 164.0;
        UIScrollView *scrollView = [[UIScrollView alloc] initWithFrame:CGRectMake(listX, listY, listW, listH)];
        scrollView.backgroundColor = [DYYYUtils douyinOpaqueInputBackgroundColor];
        scrollView.layer.cornerRadius = 8;
        scrollView.showsVerticalScrollIndicator = YES;
        [self.contentView addSubview:scrollView];

        CGFloat rowH = 24.0;
        CGFloat nameW = 180.0;
        CGFloat statusW = listW - nameW - 20.0;
        CGFloat y = 8.0;
        for (NSDictionary *s in statuses) {
            NSString *nickname = [s[@"nickname"] isKindOfClass:[NSString class]] ? s[@"nickname"] : @"";
            NSString *remark = [s[@"remark"] isKindOfClass:[NSString class]] ? s[@"remark"] : @"";
            if (remark.length > 0 && ![remark isEqualToString:nickname]) {
                nickname = [NSString stringWithFormat:@"%@（%@）", nickname, remark];
            }
            NSString *statusText = [s[@"statusText"] isKindOfClass:[NSString class]] ? s[@"statusText"] : @"";
            UIColor *statusColor = [s[@"statusColor"] isKindOfClass:[UIColor class]] ? s[@"statusColor"] : secondaryText;
            NSString *avatar = [s[@"avatar"] isKindOfClass:[NSString class]] ? s[@"avatar"] : @"";

            UIImageView *avatarView = [[UIImageView alloc] initWithFrame:CGRectMake(10, y + (rowH - 18.0) / 2, 18, 18)];
            avatarView.contentMode = UIViewContentModeScaleAspectFill;
            avatarView.clipsToBounds = YES;
            avatarView.layer.cornerRadius = 9;
            [scrollView addSubview:avatarView];
            DYYYAM_SetAvatar(avatar, avatarView);

            UILabel *nameLabel = [[UILabel alloc] initWithFrame:CGRectMake(34, y, nameW - 24, rowH)];
            nameLabel.text = nickname;
            nameLabel.font = [UIFont systemFontOfSize:13.0];
            nameLabel.textColor = primaryText;
            nameLabel.textAlignment = NSTextAlignmentLeft;
            nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
            [scrollView addSubview:nameLabel];

            UILabel *statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(10 + nameW, y, statusW, rowH)];
            statusLabel.text = statusText;
            statusLabel.font = [UIFont systemFontOfSize:13.0];
            statusLabel.textColor = statusColor;
            statusLabel.textAlignment = NSTextAlignmentRight;
            [scrollView addSubview:statusLabel];

            y += rowH;
        }
        scrollView.contentSize = CGSizeMake(listW, MAX(y + 8.0, listH));

        UIView *separator = [[UIView alloc] initWithFrame:CGRectMake(0, 236.0, cvW, 0.5)];
        separator.backgroundColor = [DYYYUtils douyinSeparatorColor];
        [self.contentView addSubview:separator];

        UIButton *closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
        closeButton.frame = CGRectMake(0, 236.5, cvW, 55.5);
        closeButton.backgroundColor = [UIColor clearColor];
        [closeButton setTitle:@"关闭" forState:UIControlStateNormal];
        [closeButton setTitleColor:primaryText forState:UIControlStateNormal];
        closeButton.titleLabel.font = [UIFont systemFontOfSize:16.0];
        [closeButton addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:closeButton];

        [DYYYUtils prepareModalOverlayView:self contentView:self.contentView];
    }
    return self;
}

- (void)show {
    UIWindow *window = [DYYYUtils getActiveWindow];
    if (!window) {
        window = UIApplication.sharedApplication.windows.firstObject;
    }
    if (!window) {
        return;
    }
    [window addSubview:self];
    [DYYYUtils animateModalOverlayViewIn:self contentView:self.contentView completion:nil];
}

- (void)dismiss {
    [DYYYUtils animateModalOverlayViewOut:self
                              contentView:self.contentView
                               completion:^(__unused BOOL finished) {
                                 [self removeFromSuperview];
                               }];
}

- (void)closeTapped {
    void (^closeAction)(void) = [self.onClose copy];
    [self dismiss];
    if (closeAction) {
        closeAction();
    }
}

@end

// 私信通道学习 hook（续火花走私信，不走分享转发）：
// 用户手动给好友发一条文字私信时，IESIMSendMessageModel 会被构造并填充
// （initWithConversationId: / setMessageType: / setMessageContentDict: / setConversationId:），
// 最后由 IESIMMessageSender 发送（sendMessage: / asyncSendMessage:completion:）。
// 记录真实字段结构，用于精确构造续火花文字私信（messageType 数值、contentDict key、会话 ID 格式）。
%hook IESIMSendMessageModel
- (id)initWithConversationId:(NSString *)cid {
    id obj = %orig;
    @try {
        DYYYSparkFileLog(@"[DYYY] 学习私信: initWithConversationId=%@", (cid ?: @"(nil)"));
        // 顺带提取 selfUid（会话 ID 格式 0:1:<对方>:<自己>，第 4 段是自己）
        if ([cid isKindOfClass:[NSString class]] && cid.length > 0 && !gDYYYSelfUid) {
            NSArray *parts = [cid componentsSeparatedByString:@":"];
            if (parts.count >= 4) {
                NSString *selfUid = parts[3];
                if ([selfUid isKindOfClass:[NSString class]] && selfUid.length > 0) {
                    gDYYYSelfUid = selfUid;
                }
            }
        }
    } @catch (NSException *e) {}
    return obj;
}
- (void)setMessageType:(long long)t {
    %orig;
    @try {
        DYYYSparkFileLog(@"[DYYY] 学习私信: setMessageType=%lld", (long long)t);
    } @catch (NSException *e) {}
}
- (void)setMessageContentDict:(NSDictionary *)d {
    %orig;
    @try {
        NSArray *keys = [d isKindOfClass:[NSDictionary class]] ? [d allKeys] : @[];
        DYYYSparkFileLog(@"[DYYY] 学习私信: setMessageContentDict keys=%@", keys);
        if ([d isKindOfClass:[NSDictionary class]]) {
            for (id k in keys) {
                id v = d[k];
                DYYYSparkFileLog(@"[DYYY] 学习私信:   contentDict[%@]=%@ (%@)", k, v, NSStringFromClass([v class]));
            }
        }
    } @catch (NSException *e) {}
}
- (void)setConversationId:(NSString *)cid {
    %orig;
    @try {
        DYYYSparkFileLog(@"[DYYY] 学习私信: setConversationId=%@", (cid ?: @"(nil)"));
    } @catch (NSException *e) {}
}
- (void)setOriginSendMessage:(id)msg {
    %orig;
    @try {
        DYYYSparkFileLog(@"[DYYY] 学习私信: setOriginSendMessage=%@", (msg ? NSStringFromClass([msg class]) : @"(nil)"));
    } @catch (NSException *e) {}
}
- (void)setLocalExt:(NSDictionary *)d {
    %orig;
    @try {
        DYYYSparkFileLog(@"[DYYY] 学习私信: setLocalExt keys=%@", ([d isKindOfClass:[NSDictionary class]] ? [d allKeys] : @[]));
    } @catch (NSException *e) {}
}
- (void)setSyncedExt:(NSDictionary *)d {
    %orig;
    @try {
        DYYYSparkFileLog(@"[DYYY] 学习私信: setSyncedExt keys=%@", ([d isKindOfClass:[NSDictionary class]] ? [d allKeys] : @[]));
    } @catch (NSException *e) {}
}
%end

// 私信发送器：记录 sendMessage: / asyncSendMessage:completion: 实际接收的消息对象类型与字段
// 字段 getter 在仓库头文件无声明，统一用 KVC 读取（valueForKey 运行时解析，编译期不报错）
%hook IESIMMessageSender
// SDK 创建真实发送器实例时即捕获（不依赖用户手动发私信；冷启动后 IM 初始化完成即可用）
- (id)init {
    id obj = %orig;
    if (obj && obj != gDYYYRealMessageSender) {
        gDYYYRealMessageSender = obj;
        DYYYSparkFileLog(@"[DYYY] 学习私信: SDK 创建真实 sender 实例（init 捕获 %@）", NSStringFromClass([obj class]));
    }
    return obj;
}
- (id)sendMessage:(id)msg {
    gDYYYRealMessageSender = self;  // 缓存抖音真实发送器实例（发送测试优先复用）
    id r = %orig;
    @try {
        DYYYSparkFileLog(@"[DYYY] 学习私信: sendMessage 参数类=%@ 返回值=%@ (%@)",
                         (msg ? NSStringFromClass([msg class]) : @"(nil)"), r,
                         (r ? NSStringFromClass([r class]) : @"(nil)"));
        id cd = [msg valueForKey:@"messageContentDict"];
        DYYYSparkFileLog(@"[DYYY] 学习私信:   msg.messageContentDict=%@", ([cd isKindOfClass:[NSDictionary class]] ? cd : @"(非字典)"));
        id mt = [msg valueForKey:@"messageType"];
        DYYYSparkFileLog(@"[DYYY] 学习私信:   msg.messageType=%@", (mt ?: @"(nil)"));
        id cid = [msg valueForKey:@"conversationId"];
        DYYYSparkFileLog(@"[DYYY] 学习私信:   msg.conversationId=%@", (cid ?: @"(nil)"));
    } @catch (NSException *e) {}
    return r;
}
- (void)asyncSendMessage:(id)msg completion:(id)completion {
    gDYYYRealMessageSender = self;  // 缓存抖音真实发送器实例（发送测试优先复用）
    %orig;
    @try {
        DYYYSparkFileLog(@"[DYYY] 学习私信: asyncSendMessage 参数类=%@", (msg ? NSStringFromClass([msg class]) : @"(nil)"));
        id cd = [msg valueForKey:@"messageContentDict"];
        DYYYSparkFileLog(@"[DYYY] 学习私信:   msg.messageContentDict=%@", ([cd isKindOfClass:[NSDictionary class]] ? cd : @"(非字典)"));
        id mt = [msg valueForKey:@"messageType"];
        DYYYSparkFileLog(@"[DYYY] 学习私信:   msg.messageType=%@", (mt ?: @"(nil)"));
        id cid = [msg valueForKey:@"conversationId"];
        DYYYSparkFileLog(@"[DYYY] 学习私信:   msg.conversationId=%@", (cid ?: @"(nil)"));
    } @catch (NSException *e) {}
}
%end

// 分享面板 VC：记录 currentShareContext（构造 AWEIMShareAndForwardAwemeImpl 需注入分享上下文）。
// 用 initWithShareContext: 构造入口（每次打开面板必触发），比 currentShareContext getter 可靠。
%hook AWESharePanelViewController
- (id)initWithShareContext:(id)shareContext displayType:(unsigned long long)displayType customConfiguration:(id)config {
    id obj = %orig;
    @try {
        if (shareContext) {
            gDYYYQuickShareContext = shareContext;  // 当前视频的分享上下文（含 aweme）
            DYYYShareLog(@"[DYYY] 已记录当前分享上下文");
        }
        gDYYYQuickSharePanelVC = obj;
    } @catch (NSException *e) {}
    return obj;
}
- (id)currentShareContext {
    id ctx = %orig;
    if (ctx) {
        gDYYYQuickShareContext = ctx;
    }
    return ctx;
}
%end

// 抖音主题管理器：切换主题时广播通知，DYYY 相关按钮按 isDarkMode 即时刷新颜色（无需重启/重进）
%hook AWEUIThemeManager
- (void)switchToTheme:(id)theme {
    %orig;
    @try {
        [[NSNotificationCenter defaultCenter] postNotificationName:kDYYYThemeChangedNotification object:nil];
    } @catch (NSException *e) {}
}
- (void)awe_setCurrentTheme:(id)theme {
    %orig;
    @try {
        [[NSNotificationCenter defaultCenter] postNotificationName:kDYYYThemeChangedNotification object:nil];
    } @catch (NSException *e) {}
}
%end

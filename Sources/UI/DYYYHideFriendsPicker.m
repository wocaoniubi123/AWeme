//
//  DYYYHideFriendsPicker.m
//  DYYY - 抖音密友黑名单好友选择器
//
//  数据源：DYYYAutoMessageManager mutualFriends（续火花好友池，与「选择续火花好友」一致）
//  交互：点击行加入/移出黑名单，实时刷新；样式与 DYYY 好友选择弹窗一致。
//

#import "DYYYHideFriendsPicker.h"
#import "HFBlacklist.h"
#import "HFConstants.h"
#import "DYYYUtils.h"

// 续火花好友池（实现见 DYYYAutoMessage.xm）：列表获取方式与「选择续火花好友」一致
@interface DYYYAutoMessageManager : NSObject
+ (NSArray<NSDictionary *> *)mutualFriends;
+ (void)autoFetchFriendsWithCompletion:(void (^)(NSInteger added))completion;
@end

static NSString *const kDYYYAMFriendsUpdatedNotification = @"DYYYAMFriendsUpdatedNotification";

@interface DYYYHideFriendsPickerController : UIViewController <UITableViewDelegate, UITableViewDataSource>
@property(nonatomic, strong) NSArray *friends;
@property(nonatomic, strong) UITableView *tableView;
@property(nonatomic, strong) UILabel *countLabel;
@property(nonatomic, strong) UILabel *emptyLabel;
@property(nonatomic, strong) UIView *cardView;
@end

@implementation DYYYHideFriendsPicker

+ (void)present {
    UIViewController *top = topView();
    if (!top) {
        return;
    }
    DYYYHideFriendsPickerController *picker = [[DYYYHideFriendsPickerController alloc] init];
    if (@available(iOS 13.0, *)) {
        picker.modalPresentationStyle = UIModalPresentationOverFullScreen;
    } else {
        picker.modalPresentationStyle = UIModalPresentationFullScreen;
    }
    [top presentViewController:picker animated:YES completion:nil];
}

@end

@implementation DYYYHideFriendsPickerController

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

    self.friends = [DYYYAutoMessageManager mutualFriends];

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
    titleLabel.text = @"选择隐藏好友";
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
    self.tableView.rowHeight = 56;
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
    [saveBtn setTitle:@"完成" forState:UIControlStateNormal];
    [saveBtn setTitleColor:primaryText forState:UIControlStateNormal];
    [saveBtn.titleLabel setFont:[UIFont boldSystemFontOfSize:17]];
    [saveBtn addTarget:self action:@selector(onClose) forControlEvents:UIControlEventTouchUpInside];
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
        [backdrop.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [backdrop.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [backdrop.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [backdrop.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [card.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [card.widthAnchor constraintEqualToConstant:maxW],
        [card.heightAnchor constraintLessThanOrEqualToAnchor:self.view.heightAnchor multiplier:0.8],
        [card.heightAnchor constraintLessThanOrEqualToConstant:480],

        [titleLabel.topAnchor constraintEqualToAnchor:card.topAnchor constant:16],
        [titleLabel.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],

        [self.countLabel.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [self.countLabel.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:10],

        [self.tableView.topAnchor constraintEqualToAnchor:self.countLabel.bottomAnchor constant:8],
        [self.tableView.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:buttonRow.topAnchor],

        [self.emptyLabel.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [self.emptyLabel.centerYAnchor constraintEqualToAnchor:self.tableView.centerYAnchor],
        [self.emptyLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:card.leadingAnchor constant:20],
        [self.emptyLabel.trailingAnchor constraintLessThanOrEqualToAnchor:card.trailingAnchor constant:-20],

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
        [saveBtn.trailingAnchor constraintEqualToAnchor:buttonRow.trailingAnchor constant:-16],
        [saveBtn.centerYAnchor constraintEqualToAnchor:buttonRow.centerYAnchor],
    ]];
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
    // 打开弹窗即自动拉取互关好友（与「选择续火花好友」同一好友池）
    [DYYYAutoMessageManager autoFetchFriendsWithCompletion:^(NSInteger added) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.isViewLoaded && self.view.window) {
                [self reloadFriends];
            }
        });
    }];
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
    self.friends = [DYYYAutoMessageManager mutualFriends];
    [self.tableView reloadData];
    [self refreshEmptyState];
    [self updateCountLabel];
}

#pragma mark - 辅助

- (void)refreshEmptyState {
    self.emptyLabel.hidden = (self.friends.count > 0);
}

- (void)updateCountLabel {
    self.countLabel.text = [NSString stringWithFormat:@"已添加 %lu 人", (unsigned long)[HFBlacklist blockedIDs].count];
}

// 提取隐藏好友匹配参数：优先抖音号（uniqueID/shortID）；
// 续火花好友池无抖音号字段时，用 HFBlacklist 注册表按 uid 反查抖音号，再退 secUid/uid
- (NSString *)douyinIDForUser:(NSDictionary *)u {
    NSString *uniqueID = u[@"uniqueID"] ?: @"";
    NSString *shortID = u[@"shortID"] ?: @"";
    NSString *dyId = uniqueID.length > 0 ? uniqueID : shortID;
    if (dyId.length == 0) {
        NSString *uid = u[@"uid"] ?: @"";
        if (uid.length > 0) {
            NSString *fromRegistry = [HFBlacklist douyinIDForUid:uid];
            if (fromRegistry.length > 0) {
                dyId = fromRegistry;
            }
        }
    }
    if (dyId.length == 0) {
        dyId = u[@"secUid"] ?: @"";
    }
    if (dyId.length == 0) {
        dyId = u[@"uid"] ?: @"";
    }
    return dyId;
}

- (BOOL)isBlockedUser:(NSDictionary *)u {
    NSString *dyId = [self douyinIDForUser:u];
    if (dyId.length == 0) {
        return NO;
    }
    for (NSString *bid in [HFBlacklist blockedIDs]) {
        if ([bid isEqualToString:dyId]) {
            return YES;
        }
    }
    return NO;
}

- (void)onClose {
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - UITableViewDataSource

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.friends.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"HFHideFriendsCell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"HFHideFriendsCell"];
    }
    NSDictionary *u = self.friends[indexPath.row];
    NSString *nick = u[@"nickname"] ?: @"";
    NSString *uid = u[@"uid"] ?: @"";
    NSString *dyId = [self douyinIDForUser:u];
    cell.textLabel.text = nick.length > 0 ? nick : uid;
    NSMutableString *sub = [NSMutableString stringWithFormat:@"UID: %@", uid];
    if (dyId.length > 0 && ![dyId isEqualToString:uid]) {
        [sub appendFormat:@"  抖音号: %@", dyId];
    }
    if ([self isBlockedUser:u]) {
        cell.textLabel.textColor = [UIColor systemGreenColor];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@（已添加）", sub];
        cell.accessoryType = UITableViewCellAccessoryCheckmark;
    } else {
        cell.textLabel.textColor = UIColor.labelColor;
        cell.detailTextLabel.text = sub;
        cell.accessoryType = UITableViewCellAccessoryNone;
    }
    cell.backgroundColor = [UIColor clearColor];
    return cell;
}

#pragma mark - UITableViewDelegate

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row >= (NSInteger)self.friends.count) {
        return;
    }
    NSDictionary *u = self.friends[indexPath.row];
    NSString *dyId = [self douyinIDForUser:u];
    if (dyId.length == 0) {
        return;
    }
    if ([self isBlockedUser:u]) {
        [HFBlacklist removeBlockedID:dyId];
    } else {
        [HFBlacklist addBlockedID:dyId];
    }
    [HFBlacklist postBlacklistChangedNotification];
    [self.tableView reloadData];
    [self refreshEmptyState];
    [self updateCountLabel];
}

@end

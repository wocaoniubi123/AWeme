#import "DYYYOptionsSelectionView.h"
#import <objc/runtime.h>
#import "AwemeHeaders.h"
#import "DYYYUtils.h"

@implementation DYYYOptionsSelectionView

static UIColor *DYYYThemeColor(UIColor *darkColor, UIColor *lightColor, BOOL darkMode) {
    return darkMode ? darkColor : lightColor;
}

static UIColor *DYYYSelectionSheetBackgroundColor(BOOL darkMode) {
    // AWEUIColor BGPanelTint: d=FF262626, dl=FFFFFFFF。
    // 选项页可能在“经典背景 + 系统浅色外观”下创建，不能依赖全局 trait 再解析一次颜色。
    return darkMode ? [UIColor colorWithWhite:38.0 / 255.0 alpha:1.0] : [UIColor whiteColor];
}

static UIColor *DYYYSelectionSheetTextColor(BOOL darkMode) {
    return DYYYThemeColor([UIColor colorWithWhite:1.0 alpha:0.95], [UIColor colorWithRed:22 / 255.0 green:24 / 255.0 blue:35 / 255.0 alpha:1.0], darkMode);
}

static UIColor *DYYYSelectionSheetSeparatorColor(BOOL darkMode) {
    // 使用 LineSecondary 的可见前景方向，避免经典与浅色模式的分割线反色。
    return darkMode ? [UIColor colorWithWhite:1.0 alpha:20.0 / 255.0]
                    : [UIColor colorWithRed:22.0 / 255.0 green:24.0 / 255.0 blue:35.0 / 255.0 alpha:20.0 / 255.0];
}

+ (NSString *)showCenteredWithPreferenceKey:(NSString *)preferenceKey
                               optionsArray:(NSArray<NSString *> *)optionsArray
                                 headerText:(NSString *)headerText
                          defaultSelectedValue:(NSString *)defaultSelectedValue
                             onPresentingVC:(UIViewController *)presentingVC
                           selectionChanged:(void (^)(NSString *selectedValue))callback {
    NSString *savedPreference = [[NSUserDefaults standardUserDefaults] stringForKey:preferenceKey];
    if (!savedPreference) {
        savedPreference = defaultSelectedValue;
    }

    BOOL isDarkMode = ![DYYYUtils usesDouyinLightBackground];
    UIColor *cardColor = DYYYSelectionSheetBackgroundColor(isDarkMode);
    UIColor *textColor = DYYYSelectionSheetTextColor(isDarkMode);
    UIColor *accentColor = [UIColor colorWithRed:0.0 green:0.48 blue:1.0 alpha:1.0];
    UIColor *separatorColor = DYYYSelectionSheetSeparatorColor(isDarkMode);

    UIViewController *containerVC = [[UIViewController alloc] init];
    containerVC.modalPresentationStyle = UIModalPresentationOverFullScreen;
    containerVC.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    containerVC.view.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.45];
    __weak UIViewController *weakContainer = containerVC;

    // 遮罩点击关闭
    UIButton *dismissButton = [UIButton buttonWithType:UIButtonTypeCustom];
    dismissButton.frame = containerVC.view.bounds;
    dismissButton.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [dismissButton addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
        [weakContainer dismissViewControllerAnimated:NO completion:nil];
    }] forControlEvents:UIControlEventTouchUpInside];
    [containerVC.view addSubview:dismissButton];

    // 居中卡片
    CGFloat cardWidth = MIN(CGRectGetWidth([UIScreen mainScreen].bounds) - 72.0, 300.0);
    CGFloat titleHeight = 56.0;
    CGFloat optionHeight = 48.0;
    CGFloat cardHeight = titleHeight + optionHeight * optionsArray.count + 16.0;

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(0, 0, cardWidth, cardHeight)];
    card.center = containerVC.view.center;
    card.backgroundColor = cardColor;
    card.layer.cornerRadius = 16.0;
    card.layer.shadowColor = [UIColor blackColor].CGColor;
    card.layer.shadowOpacity = 0.3;
    card.layer.shadowRadius = 24.0;
    card.layer.shadowOffset = CGSizeMake(0, 10);
    card.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                            UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    [containerVC.view addSubview:card];

    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, cardWidth, titleHeight)];
    titleLabel.text = headerText;
    titleLabel.font = [UIFont boldSystemFontOfSize:16.0];
    titleLabel.textColor = textColor;
    titleLabel.textAlignment = NSTextAlignmentCenter;
    [card addSubview:titleLabel];

    UIView *titleSeparator = [[UIView alloc] initWithFrame:CGRectMake(0, titleHeight, cardWidth, 0.5)];
    titleSeparator.backgroundColor = separatorColor;
    [card addSubview:titleSeparator];

    for (int i = 0; i < optionsArray.count; i++) {
        NSString *option = optionsArray[i];
        BOOL selected = [savedPreference isEqualToString:option];
        CGFloat y = titleHeight + i * optionHeight;
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.frame = CGRectMake(12, y + 4, cardWidth - 24, optionHeight - 8);
        [button setTitle:option forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:selected ? UIFontWeightSemibold : UIFontWeightRegular];
        [button setTitleColor:selected ? accentColor : textColor forState:UIControlStateNormal];
        button.backgroundColor = selected ? [accentColor colorWithAlphaComponent:0.12] : [UIColor clearColor];
        button.layer.cornerRadius = 10.0;
        [button addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
            [[NSUserDefaults standardUserDefaults] setObject:option forKey:preferenceKey];
            [weakContainer dismissViewControllerAnimated:NO completion:^{
                if (callback) {
                    callback(option);
                }
            }];
        }] forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:button];

        if (selected) {
            UILabel *checkLabel = [[UILabel alloc] initWithFrame:CGRectMake(cardWidth - 24 - 32, y + 4, 32, optionHeight - 8)];
            checkLabel.text = @"✓";
            checkLabel.textColor = accentColor;
            checkLabel.font = [UIFont boldSystemFontOfSize:16.0];
            checkLabel.textAlignment = NSTextAlignmentRight;
            [card addSubview:checkLabel];
        }
    }

    [presentingVC presentViewController:containerVC animated:NO completion:nil];

    return savedPreference;
}

@end

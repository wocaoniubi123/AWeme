#import "DYYYCustomInputView.h"
#import "DYYYUtils.h"

@implementation DYYYCustomInputView

- (instancetype)initWithTitle:(NSString *)title defaultText:(NSString *)defaultText placeholder:(NSString *)placeholder multiline:(BOOL)multiline {
    if (self = [super initWithFrame:UIScreen.mainScreen.bounds]) {
        self.defaultText = defaultText;
        self.placeholderText = placeholder;
        self.multiline = multiline;
        self.confirmTitle = multiline ? @"保存" : @"确定";
        self.cancelTitle = multiline ? @"关闭" : @"取消";
        self.backgroundColor = [UIColor colorWithWhite:0 alpha:0.2];

        BOOL isDarkMode = [DYYYUtils isDarkMode];
        BOOL usesLightBackground = [DYYYUtils usesDouyinLightBackground];

        self.blurView = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:isDarkMode ? UIBlurEffectStyleDark : UIBlurEffectStyleLight]];
        self.blurView.frame = self.bounds;
        self.blurView.alpha = isDarkMode ? 0.3 : 0.2;
        [self addSubview:self.blurView];

        // 内容视图尺寸：多行模式更高（标题靠左 + 大编辑框 + 底部按钮）
        CGFloat cvW = 320.0;
        CGFloat cvH = multiline ? 280.0 : 180.0;
        self.contentView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, cvW, cvH)];
        CGFloat screenHeight = UIScreen.mainScreen.bounds.size.height;
        self.contentView.center = CGPointMake(self.frame.size.width / 2, screenHeight / 3);
        self.originalFrame = self.contentView.frame;
        self.contentView.backgroundColor = [DYYYUtils douyinPanelBackgroundColor];
        self.contentView.layer.cornerRadius = 12;
        self.contentView.layer.masksToBounds = YES;
        [self addSubview:self.contentView];

        // 主标题：单行模式居中，多行模式靠左上
        self.titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, 20, cvW - 40, 24)];
        self.titleLabel.text = title;
        self.titleLabel.textColor =
            isDarkMode ? [UIColor colorWithRed:230 / 255.0 green:230 / 255.0 blue:235 / 255.0 alpha:1.0] : [UIColor colorWithRed:45 / 255.0 green:47 / 255.0 blue:56 / 255.0 alpha:1.0];
        self.titleLabel.textAlignment = multiline ? NSTextAlignmentLeft : NSTextAlignmentCenter;
        self.titleLabel.font = [UIFont systemFontOfSize:multiline ? 15.0 : 18.0 weight:multiline ? UIFontWeightSemibold : UIFontWeightMedium];
        [self.contentView addSubview:self.titleLabel];

        NSString *placeholderString = placeholder.length > 0 ? placeholder : @"请输入内容";
        UIColor *placeholderColor =
            isDarkMode ? [UIColor colorWithRed:160 / 255.0 green:160 / 255.0 blue:165 / 255.0 alpha:1.0] : [UIColor colorWithRed:124 / 255.0 green:124 / 255.0 blue:130 / 255.0 alpha:1.0];

        if (multiline) {
            // 多行编辑框（UITextView）
            UITextView *textView = [[UITextView alloc] initWithFrame:CGRectMake(20, 56, cvW - 40, 150)];
            textView.backgroundColor = [DYYYUtils douyinOpaqueInputBackgroundColor];
            textView.textColor =
                isDarkMode ? [UIColor colorWithRed:230 / 255.0 green:230 / 255.0 blue:235 / 255.0 alpha:1.0] : [UIColor colorWithRed:45 / 255.0 green:47 / 255.0 blue:56 / 255.0 alpha:1.0];
            textView.font = [UIFont systemFontOfSize:15.0];
            textView.layer.cornerRadius = 8;
            textView.layer.borderWidth = usesLightBackground ? 1.0 : 0.0;
            textView.layer.borderColor = usesLightBackground ? [DYYYUtils douyinInteractiveSeparatorColor].CGColor : nil;
            textView.tintColor = [UIColor colorWithRed:11 / 255.0 green:223 / 255.0 blue:154 / 255.0 alpha:1.0];
            textView.textContainerInset = UIEdgeInsetsMake(10, 8, 10, 8);
            textView.keyboardAppearance = isDarkMode ? UIKeyboardAppearanceDark : UIKeyboardAppearanceLight;
            textView.delegate = self;
            if (defaultText && defaultText.length > 0) {
                textView.text = defaultText;
            }
            self.inputTextView = textView;
            [self.contentView addSubview:textView];
        } else {
            // 单行输入框（UITextField）
            self.inputTextField = [[UITextField alloc] initWithFrame:CGRectMake(20, 64, cvW - 40, 40)];
            self.inputTextField.backgroundColor = [DYYYUtils douyinOpaqueInputBackgroundColor];
            self.inputTextField.textColor =
                isDarkMode ? [UIColor colorWithRed:230 / 255.0 green:230 / 255.0 blue:235 / 255.0 alpha:1.0] : [UIColor colorWithRed:45 / 255.0 green:47 / 255.0 blue:56 / 255.0 alpha:1.0];
            self.inputTextField.attributedPlaceholder = [[NSAttributedString alloc] initWithString:placeholderString attributes:@{NSForegroundColorAttributeName : placeholderColor}];
            self.inputTextField.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 40)];
            self.inputTextField.leftViewMode = UITextFieldViewModeAlways;
            self.inputTextField.layer.cornerRadius = 8;
            self.inputTextField.layer.borderWidth = usesLightBackground ? 1.0 : 0.0;
            self.inputTextField.layer.borderColor = usesLightBackground ? [DYYYUtils douyinInteractiveSeparatorColor].CGColor : nil;
            self.inputTextField.tintColor = [UIColor colorWithRed:11 / 255.0 green:223 / 255.0 blue:154 / 255.0 alpha:1.0];
            self.inputTextField.delegate = self;
            self.inputTextField.returnKeyType = UIReturnKeyDone;
            self.inputTextField.keyboardAppearance = isDarkMode ? UIKeyboardAppearanceDark : UIKeyboardAppearanceLight;
            if (defaultText && defaultText.length > 0) {
                self.inputTextField.text = defaultText;
            }
            [self.contentView addSubview:self.inputTextField];
        }

        // 内容和按钮之间的分割线
        CGFloat separatorY = multiline ? 220.0 : 124.0;
        UIView *contentButtonSeparator = [[UIView alloc] initWithFrame:CGRectMake(0, separatorY, cvW, 0.5)];
        contentButtonSeparator.backgroundColor = [DYYYUtils douyinSeparatorColor];
        [self.contentView addSubview:contentButtonSeparator];

        // 按钮容器
        UIView *buttonContainer = [[UIView alloc] initWithFrame:CGRectMake(0, separatorY + 0.5, cvW, 55.5)];
        [self.contentView addSubview:buttonContainer];

        // 取消/关闭按钮
        self.cancelButton = [UIButton buttonWithType:UIButtonTypeSystem];
        self.cancelButton.frame = CGRectMake(0, 0, (cvW / 2) - 0.25, 55.5);
        self.cancelButton.backgroundColor = [UIColor clearColor];
        [self.cancelButton setTitle:self.cancelTitle forState:UIControlStateNormal];
        UIColor *cancelColor =
            isDarkMode ? [UIColor colorWithRed:160 / 255.0 green:160 / 255.0 blue:165 / 255.0 alpha:1.0] : [UIColor colorWithRed:124 / 255.0 green:124 / 255.0 blue:130 / 255.0 alpha:1.0];
        [self.cancelButton setTitleColor:cancelColor forState:UIControlStateNormal];
        [self.cancelButton addTarget:self action:@selector(cancelTapped) forControlEvents:UIControlEventTouchUpInside];
        [buttonContainer addSubview:self.cancelButton];

        // 按钮之间的分割线
        UIView *buttonSeparator = [[UIView alloc] initWithFrame:CGRectMake((cvW / 2) - 0.25, 0, 0.5, 55.5)];
        buttonSeparator.backgroundColor = [DYYYUtils douyinSeparatorColor];
        [buttonContainer addSubview:buttonSeparator];

        // 确认/保存按钮
        self.confirmButton = [UIButton buttonWithType:UIButtonTypeSystem];
        self.confirmButton.frame = CGRectMake(cvW / 2, 0, cvW / 2, 55.5);
        self.confirmButton.backgroundColor = [UIColor clearColor];
        [self.confirmButton setTitle:self.confirmTitle forState:UIControlStateNormal];
        UIColor *confirmColor =
            isDarkMode ? [UIColor colorWithRed:230 / 255.0 green:230 / 255.0 blue:235 / 255.0 alpha:1.0] : [UIColor colorWithRed:45 / 255.0 green:47 / 255.0 blue:56 / 255.0 alpha:1.0];
        [self.confirmButton setTitleColor:confirmColor forState:UIControlStateNormal];
        [self.confirmButton addTarget:self action:@selector(confirmTapped) forControlEvents:UIControlEventTouchUpInside];
        [buttonContainer addSubview:self.confirmButton];

        [DYYYUtils prepareModalOverlayView:self contentView:self.contentView];

        // 注册键盘通知
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillShow:) name:UIKeyboardWillShowNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillHide:) name:UIKeyboardWillHideNotification object:nil];
    }
    return self;
}

- (instancetype)initWithTitle:(NSString *)title defaultText:(NSString *)defaultText placeholder:(NSString *)placeholder {
    return [self initWithTitle:title defaultText:defaultText placeholder:placeholder multiline:NO];
}

- (instancetype)initWithTitle:(NSString *)title defaultText:(NSString *)defaultText {
    return [self initWithTitle:title defaultText:defaultText placeholder:nil];
}

- (instancetype)initWithTitle:(NSString *)title {
    return [self initWithTitle:title defaultText:nil placeholder:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self name:UIKeyboardWillShowNotification object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:UIKeyboardWillHideNotification object:nil];
}

// 键盘即将显示
- (void)keyboardWillShow:(NSNotification *)notification {
    NSDictionary *info = [notification userInfo];
    CGSize keyboardSize = [[info objectForKey:UIKeyboardFrameEndUserInfoKey] CGRectValue].size;
    CGFloat keyboardHeight = keyboardSize.height;

    CGRect screenBounds = [UIScreen mainScreen].bounds;
    CGFloat screenHeight = screenBounds.size.height;

    CGFloat contentViewBottom = self.contentView.frame.origin.y + self.contentView.frame.size.height;
    CGFloat bottomDistance = screenHeight - contentViewBottom;

    if (bottomDistance < keyboardHeight + 20) {
        CGFloat offsetY = keyboardHeight + 20 - bottomDistance;

        [UIView animateWithDuration:0.12
                         animations:^{
                           CGRect newFrame = self.contentView.frame;
                           newFrame.origin.y -= offsetY;
                           self.contentView.frame = newFrame;
                         }];
    }
}

- (void)keyboardWillHide:(NSNotification *)notification {
    [UIView animateWithDuration:0.1
                     animations:^{
                       self.contentView.frame = self.originalFrame;
                     }];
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

    [DYYYUtils animateModalOverlayViewIn:self
                            contentView:self.contentView
                             completion:^(__unused BOOL finished) {
                               if (self.multiline) {
                                   [self.inputTextView becomeFirstResponder];
                               } else {
                                   [self.inputTextField becomeFirstResponder];
                               }
                             }];
}

- (void)dismiss {
    [self dismissWithCompletion:nil];
}

- (void)dismissWithCompletion:(void (^)(void))completion {
    if (self.multiline) {
        [self.inputTextView resignFirstResponder];
    } else {
        [self.inputTextField resignFirstResponder];
    }
    [DYYYUtils animateModalOverlayViewOut:self
                             contentView:self.contentView
                              completion:^(__unused BOOL finished) {
                                [self removeFromSuperview];
                                if (completion) {
                                    completion();
                                }
                              }];
}

- (void)confirmTapped {
    NSString *text = self.multiline ? ([self.inputTextView.text copy] ?: @"") : ([self.inputTextField.text copy] ?: @"");
    void (^confirmAction)(NSString *) = [self.onConfirm copy];
    [self dismissWithCompletion:^{
      if (confirmAction) {
          confirmAction(text);
      }
    }];
}

- (void)cancelTapped {
    void (^cancelAction)(void) = [self.onCancel copy];
    [self dismissWithCompletion:^{
      if (cancelAction) {
          cancelAction();
      }
    }];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [self confirmTapped];
    return YES;
}

@end

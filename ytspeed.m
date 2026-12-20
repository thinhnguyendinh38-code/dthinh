// ytspeed.m
// Dylib inject: nút nổi đổi tốc độ phát của trình phát YouTube (IFrame API) trong WKWebView.
// Không hook, không ghi GOT / __DATA_CONST: chỉ dùng UIKit + WebKit công khai.

#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>

#pragma mark - Config

// Tốc độ chu kỳ mỗi lần chạm nút. YouTube chỉ nhận tốc độ mà video hỗ trợ (thường 0.25 đến 2.0).
static const double kRates[] = {1.0, 1.25, 1.5, 1.75, 2.0};
#define kRateCount ((NSUInteger)(sizeof(kRates) / sizeof(kRates[0])))

// Áp lại tốc độ định kỳ vì YouTube đặt lại về 1x khi đổi video.
static const NSTimeInterval kReapplyInterval = 1.5;
static const NSInteger kInstallMaxAttempts = 20;

// CHƯA XÁC NHẬN với OLM: tên biến global của YT.Player trong trang.
// Nếu sai, script tự quét window tìm đối tượng có setPlaybackRate, rồi fallback sang postMessage tới iframe.
static NSString *const kPlayerGlobalHint = @"player";

#pragma mark - State

typedef NS_ENUM(NSInteger, YTSStatus) {
    YTSStatusUnknown = 0,   // chưa thử lần nào
    YTSStatusOK = 1,        // có WebView và script không báo lỗi
    YTSStatusMissing = -1   // không có WebView, hoặc script không tìm thấy trình phát
};

static NSUInteger gIndex = 0;
static YTSStatus gStatus = YTSStatusUnknown;
static UIWindow *gWindow;
static UIButton *gButton;

#pragma mark - Page script

static NSString *BuildScript(double rate) {
    return [NSString stringWithFormat:
        @"(function(r,hint){"
         "try{"
         "var p=window[hint];"
         "if(!(p&&typeof p.setPlaybackRate==='function')){"
           "p=window.__ytsp||null;"
           "if(!p){"
             "for(var k in window){"
               "try{var v=window[k];"
                 "if(v&&typeof v.setPlaybackRate==='function'&&typeof v.getPlaybackRate==='function'){p=v;window.__ytsp=v;break;}"
               "}catch(e){}"
             "}"
           "}"
         "}"
         "if(p){if(p.getPlaybackRate()!==r){p.setPlaybackRate(r);}return 'api';}"
         "var f=document.getElementsByTagName('iframe');"
         "for(var i=0;i<f.length;i++){"
           "try{f[i].contentWindow.postMessage(JSON.stringify({event:'command',func:'setPlaybackRate',args:[r]}),'*');}catch(e){}"
         "}"
         "return f.length?'post':'none';"
         "}catch(e){return 'err';}"
         "})(%.2f,'%@')", rate, kPlayerGlobalHint];
}

#pragma mark - View discovery

static NSArray<UIWindow *> *AppWindows(void) {
    NSMutableArray<UIWindow *> *out = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (w != gWindow && !w.hidden) [out addObject:w];
        }
    }
    return out;
}

static void CollectWebViews(UIView *view, NSMutableArray<WKWebView *> *out) {
    if (view.hidden) return;
    if ([view isKindOfClass:WKWebView.class]) {
        [out addObject:(WKWebView *)view];
        return;
    }
    for (UIView *sub in view.subviews) CollectWebViews(sub, out);
}

#pragma mark - UI

static void RefreshTitle(void) {
    NSString *mark = @"";
    if (gStatus == YTSStatusOK) mark = @" ✓";
    else if (gStatus == YTSStatusMissing) mark = @" ✗";
    NSString *title = [NSString stringWithFormat:@"%gx%@", kRates[gIndex], mark];
    [gButton setTitle:title forState:UIControlStateNormal];
}

static void SetStatus(YTSStatus status) {
    gStatus = status;
    RefreshTitle();
}

static void ApplyRate(void) {
    NSMutableArray<WKWebView *> *views = [NSMutableArray array];
    for (UIWindow *w in AppWindows()) CollectWebViews(w, views);
    if (views.count == 0) {
        SetStatus(YTSStatusMissing);
        return;
    }

    NSString *js = BuildScript(kRates[gIndex]);
    __block NSInteger pending = (NSInteger)views.count;
    __block BOOL found = NO;
    for (WKWebView *wv in views) {
        // evaluateJavaScript: chạy trong page world và gọi completion trên main thread.
        [wv evaluateJavaScript:js completionHandler:^(id result, NSError *error) {
            if (!error && [result isKindOfClass:NSString.class] &&
                ![result isEqualToString:@"none"] && ![result isEqualToString:@"err"]) {
                found = YES;
            }
            if (--pending == 0) SetStatus(found ? YTSStatusOK : YTSStatusMissing);
        }];
    }
}

@interface YTSController : NSObject
+ (instancetype)shared;
- (void)tap;
- (void)pan:(UIPanGestureRecognizer *)gesture;
- (void)tick;
@end

@implementation YTSController

+ (instancetype)shared {
    static YTSController *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [YTSController new]; });
    return instance;
}

- (void)tap {
    gIndex = (gIndex + 1) % kRateCount;
    gStatus = YTSStatusUnknown;
    RefreshTitle();
    ApplyRate();
}

- (void)pan:(UIPanGestureRecognizer *)gesture {
    UIView *v = gesture.view;
    UIView *host = v.superview;
    if (!host) return;
    CGPoint t = [gesture translationInView:host];
    CGRect b = host.bounds;
    CGPoint c = CGPointMake(v.center.x + t.x, v.center.y + t.y);
    c.x = MIN(MAX(c.x, v.bounds.size.width / 2), b.size.width - v.bounds.size.width / 2);
    c.y = MIN(MAX(c.y, v.bounds.size.height / 2 + 40), b.size.height - v.bounds.size.height / 2 - 40);
    v.center = c;
    [gesture setTranslation:CGPointZero inView:host];
}

- (void)tick {
    if (kRates[gIndex] != 1.0) ApplyRate();
}

@end

// Cửa sổ riêng: chỉ nút nhận chạm, mọi chạm khác đi xuống app bên dưới.
@interface YTSWindow : UIWindow
@end

@implementation YTSWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return (hit == self || hit == self.rootViewController.view) ? nil : hit;
}
@end

static void Install(NSInteger attempt) {
    if (gWindow) return;

    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if ([s isKindOfClass:UIWindowScene.class] && s.activationState == UISceneActivationStateForegroundActive) {
            scene = (UIWindowScene *)s;
            break;
        }
    }
    if (!scene) {
        if (attempt >= kInstallMaxAttempts) {
            NSLog(@"[YTSpeed] không có UIWindowScene đang hoạt động, bỏ qua cài nút");
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ Install(attempt + 1); });
        return;
    }

    YTSWindow *window = [[YTSWindow alloc] initWithWindowScene:scene];
    window.windowLevel = UIWindowLevelAlert + 100;
    window.backgroundColor = UIColor.clearColor;

    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = UIColor.clearColor;
    window.rootViewController = vc;

    YTSController *controller = [YTSController shared];
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.frame = CGRectMake(12, 140, 84, 34);
    button.backgroundColor = [UIColor colorWithWhite:0 alpha:0.65];
    button.layer.cornerRadius = 17;
    button.titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightSemibold];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    [button addTarget:controller action:@selector(tap) forControlEvents:UIControlEventTouchUpInside];
    [button addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:controller action:@selector(pan:)]];
    [vc.view addSubview:button];

    gButton = button;
    gWindow = window;
    RefreshTitle();
    window.hidden = NO;

    [NSTimer scheduledTimerWithTimeInterval:kReapplyInterval
                                     target:controller
                                   selector:@selector(tick)
                                   userInfo:nil
                                    repeats:YES];
}

#pragma mark - Entry point

__attribute__((constructor))
static void YTSInit(void) {
    // Lúc dylib được nạp, UIApplication/scene chưa sẵn sàng: đợi app active rồi mới dựng nút.
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                      object:nil
                                                       queue:NSOperationQueue.mainQueue
                                                  usingBlock:^(NSNotification *note) { Install(0); }];
}

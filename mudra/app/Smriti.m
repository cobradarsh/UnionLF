/*  Smriti.m — the app: search the notification history that Mudra keeps (mudra/MudraStore.m).

    When it opens it asks SpringBoard to write what is still in memory, then reads the file. It can delete one
    notification, an app's, or all of them, and ask for Face ID first.                                               */

#import "../Mudra.h"
#import <LocalAuthentication/LocalAuthentication.h>
#import <UIKit/UIKit.h>
#import <notify.h>

#define RGB(r, g, b, a) [UIColor colorWithRed:(r) / 255.0 green:(g) / 255.0 blue:(b) / 255.0 alpha:(a)]
#define GOLD RGB(205, 165, 96, 1)
#define PALE RGB(239, 212, 154, 1)
#define PAGE 120

static NSString *AppName(NSString *bid) {
    static NSMutableDictionary *names;
    if (!names) names = [NSMutableDictionary dictionary];
    if (!names[bid]) names[bid] = KitStr(KitMsgObj(NSClassFromString(@"LSApplicationProxy"), @"applicationProxyForIdentifier:", bid), @"localizedName") ?: bid;
    return names[bid];
}

static UIImage *AppIcon(NSString *bid) {
    static NSCache *icons;
    if (!icons) icons = [NSCache new];
    UIImage *held = [icons objectForKey:bid];
    if (held) return held;
    SEL s = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    UIImage *im = nil;
    if ([UIImage respondsToSelector:s]) im = ((UIImage *(*)(Class, SEL, NSString *, int, double))objc_msgSend)(UIImage.class, s, bid, 0, UIScreen.mainScreen.scale);
    if (!im) im = [[UIImage systemImageNamed:@"app.fill"] imageWithTintColor:[UIColor colorWithWhite:0.4 alpha:1] renderingMode:UIImageRenderingModeAlwaysOriginal];
    [icons setObject:im forKey:bid];
    return im;
}

#pragma mark - a row

@interface SmritiCell : UITableViewCell
@property (nonatomic, readonly) UIImageView *icon;
@property (nonatomic, readonly) UILabel *title, *text, *time;
@end

@implementation SmritiCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuse {
    if (!(self = [super initWithStyle:style reuseIdentifier:reuse])) return nil;
    self.backgroundColor = UIColor.blackColor;
    UIView *pressed = [UIView new];
    pressed.backgroundColor = [UIColor colorWithWhite:0.1 alpha:1];
    self.selectedBackgroundView = pressed;
    _icon = [UIImageView new];
    _icon.contentMode = UIViewContentModeScaleAspectFit;
    _title = [UILabel new];
    _title.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    _title.textColor = PALE;
    _title.numberOfLines = 2;
    _text = [UILabel new];
    _text.font = [UIFont systemFontOfSize:14];
    _text.textColor = [UIColor colorWithWhite:0.86 alpha:1];
    _text.numberOfLines = 0;
    _time = [UILabel new];
    _time.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightRegular];
    _time.textColor = [UIColor colorWithWhite:0.5 alpha:1];
    [_time setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_time setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    for (UIView *v in @[ _icon, _title, _text, _time ]) { v.translatesAutoresizingMaskIntoConstraints = NO; [self.contentView addSubview:v]; }
    UIView *c = self.contentView;
    [NSLayoutConstraint activateConstraints:@[
        [_icon.leadingAnchor constraintEqualToAnchor:c.leadingAnchor constant:16],
        [_icon.topAnchor constraintEqualToAnchor:c.topAnchor constant:12],
        [_icon.widthAnchor constraintEqualToConstant:29], [_icon.heightAnchor constraintEqualToConstant:29],
        [_title.leadingAnchor constraintEqualToAnchor:_icon.trailingAnchor constant:12],
        [_title.topAnchor constraintEqualToAnchor:c.topAnchor constant:10],
        [_time.leadingAnchor constraintGreaterThanOrEqualToAnchor:_title.trailingAnchor constant:8],
        [_time.trailingAnchor constraintEqualToAnchor:c.trailingAnchor constant:-16],
        [_time.firstBaselineAnchor constraintEqualToAnchor:_title.firstBaselineAnchor],
        [_text.leadingAnchor constraintEqualToAnchor:_title.leadingAnchor],
        [_text.trailingAnchor constraintEqualToAnchor:c.trailingAnchor constant:-16],
        [_text.topAnchor constraintEqualToAnchor:_title.bottomAnchor constant:2],
        [_text.bottomAnchor constraintEqualToAnchor:c.bottomAnchor constant:-11],
        [c.heightAnchor constraintGreaterThanOrEqualToConstant:54],
    ]];
    return self;
}
@end

#pragma mark - the list

@interface SmritiList : UITableViewController <UISearchResultsUpdating>
- (void)refresh;
- (void)rest;
@end

@implementation SmritiList {
    SmritiStore *_store;
    NSMutableArray<SmritiEntry *> *_rows;
    NSArray<NSNumber *> *_starts;                              // where each day begins in _rows
    NSString *_words, *_app;
    BOOL _more;
    UILabel *_empty;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Smriti";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeAlways;
    self.view.backgroundColor = UIColor.blackColor;
    self.tableView.separatorColor = [UIColor colorWithWhite:0.14 alpha:1];
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 57, 0, 0);
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 72;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.tableView.sectionHeaderTopPadding = 0;
    [self.tableView registerClass:SmritiCell.class forCellReuseIdentifier:@"n"];
    UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:nil];
    search.searchResultsUpdater = self;
    search.obscuresBackgroundDuringPresentation = NO;
    search.searchBar.placeholder = @"Search notifications";
    self.navigationItem.searchController = search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;
    _empty = [UILabel new];
    _empty.numberOfLines = 0;
    _empty.textAlignment = NSTextAlignmentCenter;
    _empty.textColor = [UIColor colorWithWhite:0.5 alpha:1];
    _empty.font = [UIFont systemFontOfSize:15];
    _rows = [NSMutableArray array];
}

- (void)refresh {
    if (!_store) _store = [[SmritiStore alloc] initForWriting:NO];
    _store.hidden = KitHiddenApps();
    [_rows removeAllObjects];
    [self load];
    [self.tableView reloadData];
    [self menus];
}

- (void)rest {                                                 // in the background: no file is kept open
    [_store close];
    _store = nil;
}

- (void)load {
    NSArray *got = [_store search:_words app:_app before:_rows.lastObject.row limit:PAGE] ?: @[];
    [_rows addObjectsFromArray:got];
    _more = got.count == PAGE;
    NSMutableArray *starts = [NSMutableArray array];
    NSCalendar *cal = NSCalendar.currentCalendar;
    NSDateComponents *day = nil;
    for (NSUInteger i = 0; i < _rows.count; i++) {
        NSDateComponents *d = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:[NSDate dateWithTimeIntervalSince1970:_rows[i].when]];
        if (![d isEqual:day]) { [starts addObject:@(i)]; day = d; }
    }
    _starts = starts;
    _empty.text = _store == nil ? @"Nothing here yet.\nNew notifications appear here as they arrive." : _words.length ? @"Nothing found." : @"No notifications saved.";
    self.tableView.backgroundView = _rows.count ? nil : _empty;
}

- (void)updateSearchResultsForSearchController:(UISearchController *)search {
    NSString *words = search.searchBar.text ?: @"";
    if ([words isEqualToString:_words ?: @""]) return;
    _words = words;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(refresh) object:nil];
    [self performSelector:@selector(refresh) withObject:nil afterDelay:0.15];
}

- (void)menus {
    __weak typeof(self) me = self;
    NSMutableArray *apps = [NSMutableArray array];
    UIAction *every = [UIAction actionWithTitle:@"All apps" image:nil identifier:nil handler:^(__unused UIAction *a) { [me show:nil]; }];
    every.state = _app ? UIMenuElementStateOff : UIMenuElementStateOn;
    [apps addObject:every];
    for (NSArray *one in [_store apps]) {
        NSString *bid = one[0];
        UIAction *a = [UIAction actionWithTitle:[NSString stringWithFormat:@"%@  (%@)", AppName(bid), one[1]] image:nil identifier:nil handler:^(__unused UIAction *x) { [me show:bid]; }];
        a.state = [bid isEqualToString:_app ?: @""] ? UIMenuElementStateOn : UIMenuElementStateOff;
        [apps addObject:a];
    }
    UIAction *lock = [UIAction actionWithTitle:@"Ask for Face ID" image:[UIImage systemImageNamed:@"faceid"] identifier:nil handler:^(__unused UIAction *a) {
        [NSUserDefaults.standardUserDefaults setBool:![NSUserDefaults.standardUserDefaults boolForKey:@"lock"] forKey:@"lock"];
        [me menus];
    }];
    lock.state = [NSUserDefaults.standardUserDefaults boolForKey:@"lock"] ? UIMenuElementStateOn : UIMenuElementStateOff;
    UIAction *wipe = [UIAction actionWithTitle:_app ? [NSString stringWithFormat:@"Delete all from %@", AppName(_app)] : @"Delete everything" image:[UIImage systemImageNamed:@"trash"] identifier:nil
                                       handler:^(__unused UIAction *a) { [me wipe]; }];
    wipe.attributes = UIMenuElementAttributesDestructive;
    UIBarButtonItem *filter = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:_app ? @"line.3.horizontal.decrease.circle.fill" : @"line.3.horizontal.decrease.circle"] menu:[UIMenu menuWithTitle:@"" children:apps]];
    UIBarButtonItem *more = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"] menu:[UIMenu menuWithTitle:@"" children:@[ lock, wipe ]]];
    self.navigationItem.rightBarButtonItems = @[ more, filter ];
}

- (void)show:(NSString *)app {
    _app = app;
    [self refresh];
    [self.tableView setContentOffset:CGPointMake(0, -self.tableView.adjustedContentInset.top) animated:NO];
}

- (void)wipe {
    NSString *app = _app;
    UIAlertController *ask = [UIAlertController alertControllerWithTitle:app ? [NSString stringWithFormat:@"Delete all from %@?", AppName(app)] : @"Delete the whole history?"
                                                                 message:@"This cannot be undone." preferredStyle:UIAlertControllerStyleAlert];
    [ask addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [ask addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *a) {
        if (app) [self->_store removeApp:app]; else [self->_store removeAll];
        self->_app = nil;
        [self refresh];
    }]];
    [self presentViewController:ask animated:YES completion:nil];
}

#pragma mark table

- (NSRange)day:(NSInteger)section {
    NSUInteger from = _starts[(NSUInteger)section].unsignedIntegerValue, to = (NSUInteger)section + 1 < _starts.count ? _starts[(NSUInteger)section + 1].unsignedIntegerValue : _rows.count;
    return NSMakeRange(from, to - from);
}
- (SmritiEntry *)at:(NSIndexPath *)path { return _rows[[self day:path.section].location + (NSUInteger)path.row]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table { return (NSInteger)_starts.count; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return (NSInteger)[self day:section].length; }

- (UIView *)tableView:(UITableView *)table viewForHeaderInSection:(NSInteger)section {
    static NSDateFormatter *df;
    if (!df) { df = [NSDateFormatter new]; df.dateStyle = NSDateFormatterFullStyle; df.timeStyle = NSDateFormatterNoStyle; df.doesRelativeDateFormatting = NO; }
    NSDate *d = [NSDate dateWithTimeIntervalSince1970:_rows[[self day:section].location].when];
    NSCalendar *cal = NSCalendar.currentCalendar;
    UILabel *l = [UILabel new];
    l.text = [NSString stringWithFormat:@"    %@", [cal isDateInToday:d] ? @"Today" : [cal isDateInYesterday:d] ? @"Yesterday" : [df stringFromDate:d]];
    l.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    l.textColor = GOLD;
    l.backgroundColor = [UIColor colorWithWhite:0.03 alpha:1];
    return l;
}
- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section { return 32; }

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    SmritiCell *cell = [table dequeueReusableCellWithIdentifier:@"n" forIndexPath:path];
    SmritiEntry *e = [self at:path];
    cell.icon.image = AppIcon(e.app);
    cell.title.text = e.title.length ? e.title : AppName(e.app);
    cell.text.text = e.subtitle.length && e.body.length ? [NSString stringWithFormat:@"%@\n%@", e.subtitle, e.body] : e.subtitle.length ? e.subtitle : e.body;
    cell.time.text = KitClock(e.when);
    cell.accessibilityLabel = [NSString stringWithFormat:@"%@, %@, %@, %@", AppName(e.app), cell.title.text, cell.text.text, cell.time.text];
    return cell;
}

- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)path {
    if (!_more || [self day:path.section].location + (NSUInteger)path.row + 20 < _rows.count) return;
    _more = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ [self load]; [self.tableView reloadData]; });
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path { [table deselectRowAtIndexPath:path animated:YES]; }

- (UISwipeActionsConfiguration *)tableView:(UITableView *)table trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)path {
    long long row = [self at:path].row;
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Delete" handler:^(__unused UIContextualAction *a, __unused UIView *v, void (^done)(BOOL)) {
        [self->_store removeRows:@[ @(row) ]];
        done(YES);
        [self->_rows filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(SmritiEntry *e, __unused id b) { return e.row != row; }]];
        CGPoint at = self.tableView.contentOffset;
        NSUInteger n = self->_rows.count;
        [self load];                                           // counts the days anew
        if (self->_rows.count > n + PAGE) [self->_rows removeObjectsInRange:NSMakeRange(n, self->_rows.count - n)];
        [self.tableView reloadData];
        [self.tableView setContentOffset:at animated:NO];
        [self menus];
    }];
    return [UISwipeActionsConfiguration configurationWithActions:@[ del ]];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)table contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)path point:(CGPoint)point {
    SmritiEntry *e = [self at:path];
    __weak typeof(self) me = self;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(__unused NSArray *suggested) {
        UIAction *copy = [UIAction actionWithTitle:@"Copy text" image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(__unused UIAction *a) {
            NSMutableArray *parts = [NSMutableArray array];
            for (NSString *s in @[ e.title, e.subtitle, e.body ]) if (s.length) [parts addObject:s];
            UIPasteboard.generalPasteboard.string = [parts componentsJoinedByString:@"\n"];
        }];
        UIAction *only = [UIAction actionWithTitle:[NSString stringWithFormat:@"Only %@", AppName(e.app)] image:[UIImage systemImageNamed:@"line.3.horizontal.decrease.circle"] identifier:nil handler:^(__unused UIAction *a) { [me show:e.app]; }];
        UIAction *open = [UIAction actionWithTitle:[NSString stringWithFormat:@"Open %@", AppName(e.app)] image:[UIImage systemImageNamed:@"arrow.up.forward.app"] identifier:nil handler:^(__unused UIAction *a) {
            KitSendObj(KitMsg(NSClassFromString(@"LSApplicationWorkspace"), @"defaultWorkspace"), @"openApplicationWithBundleID:", e.app);
        }];
        return [UIMenu menuWithTitle:@"" children:@[ copy, only, open ]];
    }];
}

@end

#pragma mark - the app

@interface SmritiDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation SmritiDelegate {
    SmritiList *_list;
    UIView *_cover;
    UILabel *_hint;
    BOOL _open, _asking, _refused;                             // _refused: Face ID was called off, so it asks again only after a tap
}

- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    UINavigationBarAppearance *bar = [UINavigationBarAppearance new];
    [bar configureWithOpaqueBackground];
    bar.backgroundColor = UIColor.blackColor;
    bar.shadowColor = UIColor.clearColor;
    bar.titleTextAttributes = @{ NSForegroundColorAttributeName: PALE };
    bar.largeTitleTextAttributes = @{ NSForegroundColorAttributeName: PALE };
    _list = [[SmritiList alloc] initWithStyle:UITableViewStylePlain];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:_list];
    nav.navigationBar.standardAppearance = bar;
    nav.navigationBar.scrollEdgeAppearance = bar;
    nav.navigationBar.prefersLargeTitles = YES;
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.backgroundColor = UIColor.blackColor;
    self.window.tintColor = GOLD;
    self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.window.rootViewController = nav;
    _cover = [[UIView alloc] initWithFrame:self.window.bounds];
    _cover.backgroundColor = UIColor.blackColor;
    _cover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_cover addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped)]];
    _hint = [[UILabel alloc] initWithFrame:_cover.bounds];
    _hint.autoresizingMask = _cover.autoresizingMask;
    _hint.text = @"Locked\nTap to open";
    _hint.numberOfLines = 0;
    _hint.textAlignment = NSTextAlignmentCenter;
    _hint.textColor = GOLD;
    _hint.font = [UIFont systemFontOfSize:17];
    _hint.hidden = YES;
    [_cover addSubview:_hint];
    [self.window makeKeyAndVisible];
    [self cover:YES];
    KitListen(KIT_NOTE("flushed"), ^{ if (self->_open) [self->_list refresh]; });
    return YES;
}

- (void)cover:(BOOL)on {
    if (!on) { [_cover removeFromSuperview]; return; }
    _cover.frame = self.window.bounds;
    [self.window addSubview:_cover];
}

- (void)tapped { _refused = NO; [self unlock]; }

- (void)unlock {
    if (_open || _asking) return;
    _hint.hidden = YES;
    if (![NSUserDefaults.standardUserDefaults boolForKey:@"lock"]) { [self opened]; return; }
    LAContext *face = [LAContext new];
    if (![face canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:nil]) { [self opened]; return; }     // no passcode on this phone
    _asking = YES;
    [face evaluatePolicy:LAPolicyDeviceOwnerAuthentication localizedReason:@"Open your notification history" reply:^(BOOL ok, __unused NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_asking = NO;
            self->_refused = !ok;
            self->_hint.hidden = ok;
            if (ok) [self opened];
        });
    }];
}

- (void)opened {
    _open = YES;
    [self cover:NO];
    [_list refresh];
    notify_post(KIT_NOTE("flush"));                            // SpringBoard writes what it still holds and answers
}

- (void)applicationWillEnterForeground:(UIApplication *)app { _refused = NO; }
- (void)applicationDidBecomeActive:(UIApplication *)app {
    if (_open) [self cover:NO];                                // Control Centre or a call was in front of it
    else if (!_refused) [self unlock];
}
- (void)applicationWillResignActive:(UIApplication *)app { if (!_asking && [NSUserDefaults.standardUserDefaults boolForKey:@"lock"]) [self cover:YES]; }
- (void)applicationDidEnterBackground:(UIApplication *)app {
    _open = NO;
    [self cover:YES];
    [_list rest];
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(SmritiDelegate.class)); }
}

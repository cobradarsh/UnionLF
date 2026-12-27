/*  ArgalaApps.m — in Settings: the list of apps with a switch each, and what the main page shows.                     */
#import "ArgalaLocks.h"
#import <UIKit/UIKit.h>
#import <notify.h>

@interface PSViewController : UIViewController
@end

void KitSettingChanged(NSString *key, id value);
NSDictionary *KitStatusLive(void);

void KitSettingChanged(NSString *key, id value) {
    if ([key isEqualToString:@"enabled"]) ArgalaSetOn([value boolValue]);
}

NSDictionary *KitStatusLive(void) {
    NSInteger n = ArgalaCount();
    int token = 0;
    uint64_t state = 0;
    if (notify_register_check(KIT_NOTE("service"), &token) == NOTIFY_STATUS_OK) { notify_get_state(token, &state); notify_cancel(token); }
    NSUInteger may = (state >> 32) & 0x7fffffff, left = state & 0xffffffff;
    NSString *service = !(state >> 63) ? @"Starts with the App Store" : left ? [NSString stringWithFormat:@"%lu may, %lu may not", (unsigned long)may, (unsigned long)left] : @"Ready";
    return @{ @"locked": n == 1 ? @"1 app" : [NSString stringWithFormat:@"%ld apps", (long)n], @"service": service };
}

@interface ArgalaAppsController : PSViewController <UITableViewDataSource, UITableViewDelegate, UISearchResultsUpdating>
@end

@implementation ArgalaAppsController {
    NSArray<NSDictionary *> *_apps, *_shown;                   // name, id, locked
    UITableView *_table;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Locked Apps";
    _table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    _table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _table.dataSource = self;
    _table.delegate = self;
    [self.view addSubview:_table];
    UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:nil];
    search.searchResultsUpdater = self;
    search.obscuresBackgroundDuringPresentation = NO;
    self.navigationItem.searchController = search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    [self load];
}

- (void)load {
    NSSet *hidden = [self hidden];
    NSMutableArray *apps = [NSMutableArray array];
    for (id app in KitMsg(KitMsg(NSClassFromString(@"LSApplicationWorkspace"), @"defaultWorkspace"), @"allInstalledApplications") ?: @[]) {
        NSString *bid = KitStr(app, @"applicationIdentifier"), *name = KitStr(app, @"localizedName");
        if (!bid || !name || [hidden containsObject:bid] || ![KitStr(app, @"applicationType") isEqualToString:@"User"]) continue;
        // only what came from the App Store can be updated by it
        id item = KitMsg(app, @"itemID");
        if (![item respondsToSelector:@selector(longLongValue)] || [item longLongValue] == 0) continue;
        [apps addObject:@{ @"name": name, @"id": bid, @"locked": @(ArgalaHasLock(bid)) }];
    }
    [apps sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {      // the locked ones first
        NSComparisonResult r = [b[@"locked"] compare:a[@"locked"]];
        return r ?: [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];
    _apps = _shown = apps;
    [_table reloadData];
}

- (NSSet *)hidden {                                            // apps that the user's SporeX tweak hides are not named here
    NSMutableSet *out = [NSMutableSet set];
    CFStringRef dom = CFSTR("com.adarsh.sporex");
    id on = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("Enabled"), dom)), list = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("HiddenApps"), dom));
    if ([on respondsToSelector:@selector(boolValue)] && ![on boolValue]) return out;
    if ([list isKindOfClass:NSArray.class]) [out addObjectsFromArray:list];
    else if ([list isKindOfClass:NSDictionary.class]) [out addObjectsFromArray:[list allKeys]];
    return out;
}

- (void)updateSearchResultsForSearchController:(UISearchController *)search {
    NSString *words = search.searchBar.text;
    _shown = words.length ? [_apps filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"name CONTAINS[cd] %@", words]] : _apps;
    [_table reloadData];
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return (NSInteger)_shown.count; }

- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    return @"A locked app stays at its version when you press Update All and when the App Store updates by itself. You can still update it with its own Update button.";
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"app"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"app"];
    NSDictionary *app = _shown[(NSUInteger)path.row];
    cell.textLabel.text = app[@"name"];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    SEL s = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    if ([UIImage respondsToSelector:s]) cell.imageView.image = ((UIImage *(*)(Class, SEL, NSString *, int, double))objc_msgSend)(UIImage.class, s, app[@"id"], 0, UIScreen.mainScreen.scale);
    UISwitch *sw = [cell.accessoryView isKindOfClass:UISwitch.class] ? (UISwitch *)cell.accessoryView : [UISwitch new];
    [sw removeTarget:self action:NULL forControlEvents:UIControlEventValueChanged];
    [sw addTarget:self action:@selector(flip:) forControlEvents:UIControlEventValueChanged];
    sw.on = [app[@"locked"] boolValue];
    sw.tag = path.row;
    cell.accessoryView = sw;
    return cell;
}

- (void)flip:(UISwitch *)sw {
    if ((NSUInteger)sw.tag >= _shown.count) return;
    NSString *bid = _shown[(NSUInteger)sw.tag][@"id"];
    if (!ArgalaSetLocked(bid, sw.on)) {
        [sw setOn:!sw.on animated:YES];
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"The lock did not change" message:@"Settings could not write the file." preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    NSDictionary *(^changed)(NSDictionary *) = ^NSDictionary *(NSDictionary *a) {
        if (![a[@"id"] isEqualToString:bid]) return a;
        NSMutableDictionary *m = [a mutableCopy];
        m[@"locked"] = @(sw.on);
        return m;
    };
    NSMutableArray *all = [NSMutableArray array], *shown = [NSMutableArray array];
    for (NSDictionary *a in _apps) [all addObject:changed(a)];
    for (NSDictionary *a in _shown) [shown addObject:changed(a)];
    _apps = all;
    _shown = shown;
}

@end

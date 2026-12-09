#import "AppDelegate.h"
#import "ImageEngine.h"
#import "PhotoSchemeHandler.h"
#import "WatermarkLibrary.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <stdatomic.h>

// MARK: - Drag-Aware WKWebView Subclass

@protocol DragAwareWebViewDelegate <NSObject>
- (void)dragWebView:(WKWebView *)webView didUpdateDragActive:(BOOL)active pointInView:(NSPoint)pt;
- (void)dragWebView:(WKWebView *)webView didDropFileURLs:(NSArray<NSURL *> *)urls pointInView:(NSPoint)pt;
@end

@interface DragAwareWebView : WKWebView
@property (nonatomic, weak) id<DragAwareWebViewDelegate> dragDelegate;
@end

@implementation DragAwareWebView

- (instancetype)initWithFrame:(NSRect)frame configuration:(WKWebViewConfiguration *)configuration {
    self = [super initWithFrame:frame configuration:configuration];
    if (self) {
        [self registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    }
    return self;
}

- (NSArray<NSURL *> *)extractFileURLsFromDraggingInfo:(id<NSDraggingInfo>)sender {
    NSPasteboard *pb = [sender draggingPasteboard];
    NSArray *classes = @[[NSURL class]];
    NSDictionary *opts = @{ NSPasteboardURLReadingFileURLsOnlyKey: @YES };
    NSArray<NSURL *> *urls = [pb readObjectsForClasses:classes options:opts];
    return urls ?: @[];
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    NSArray<NSURL *> *urls = [self extractFileURLsFromDraggingInfo:sender];
    if (urls.count == 0) return NSDragOperationNone;
    NSPoint pt = [self convertPoint:sender.draggingLocation fromView:nil];
    NSPoint cssPt = NSMakePoint(pt.x, self.bounds.size.height - pt.y);
    [self.dragDelegate dragWebView:self didUpdateDragActive:YES pointInView:cssPt];
    return NSDragOperationCopy;
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    NSPoint pt = [self convertPoint:sender.draggingLocation fromView:nil];
    NSPoint cssPt = NSMakePoint(pt.x, self.bounds.size.height - pt.y);
    [self.dragDelegate dragWebView:self didUpdateDragActive:YES pointInView:cssPt];
    return NSDragOperationCopy;
}

- (void)draggingExited:(id<NSDraggingInfo>)sender {
    [self.dragDelegate dragWebView:self didUpdateDragActive:NO pointInView:NSZeroPoint];
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender {
    return YES;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    NSPoint pt = [self convertPoint:sender.draggingLocation fromView:nil];
    NSPoint cssPt = NSMakePoint(pt.x, self.bounds.size.height - pt.y);
    [self.dragDelegate dragWebView:self didUpdateDragActive:NO pointInView:cssPt];

    NSArray<NSURL *> *urls = [self extractFileURLsFromDraggingInfo:sender];
    if (urls.count == 0) return NO;
    [self.dragDelegate dragWebView:self didDropFileURLs:urls pointInView:cssPt];
    return YES;
}

@end

// MARK: - AppDelegate

@interface AppDelegate () <DragAwareWebViewDelegate>
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, strong) DragAwareWebView *webView;
@property (nonatomic, strong) PhotoSchemeHandler *schemeHandler;
@property (nonatomic, strong) WatermarkLibrary *watermarkLibrary;
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *exportPresets;
@property (nonatomic, strong) NSURL *exportPresetsFileURL;
@property (nonatomic, strong) NSMutableSet<NSString *> *importedPaths;
@property (nonatomic, strong) dispatch_queue_t exportQueue;
@property (nonatomic, assign) atomic_bool exportCancelled;
@property (nonatomic, assign) BOOL isExporting;
@property (nonatomic, assign) BOOL uiReady;
@property (nonatomic, strong) NSMutableArray<NSURL *> *pendingOpenURLs;
@end

static NSString * const kLegacyWatermarkPath       = @"WatermarkStudio.watermarkPath.v1";
static NSString * const kPrefGlobalSettings        = @"WatermarkStudio.globalSettings.v1";
static NSString * const kPrefExportSettings        = @"WatermarkStudio.exportSettings.v1";
static NSString * const kPrefSeededSinglePresetsV1 = @"WatermarkStudio.seededSingleExportPresets.v1";

/// Recursively strips NSNull and non-property-list values so NSUserDefaults never throws.
static id _Nullable WMSanitizePlistObject(id _Nullable obj) {
    if (!obj || obj == [NSNull null]) return nil;
    if ([obj isKindOfClass:[NSString class]] ||
        [obj isKindOfClass:[NSData class]] ||
        [obj isKindOfClass:[NSDate class]]) {
        return obj;
    }
    if ([obj isKindOfClass:[NSNumber class]]) {
        double d = [(NSNumber *)obj doubleValue];
        if (isnan(d) || isinf(d)) return nil;
        return obj;
    }
    if ([obj isKindOfClass:[NSArray class]]) {
        NSMutableArray *clean = [NSMutableArray array];
        for (id item in (NSArray *)obj) {
            id sanitized = WMSanitizePlistObject(item);
            if (sanitized) [clean addObject:sanitized];
        }
        return clean;
    }
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *clean = [NSMutableDictionary dictionary];
        [(NSDictionary *)obj enumerateKeysAndObjectsUsingBlock:^(id key, id val, BOOL *stop) {
            if (![key isKindOfClass:[NSString class]]) return;
            id sanitized = WMSanitizePlistObject(val);
            if (sanitized) {
                clean[key] = sanitized;
            }
        }];
        return clean;
    }
    return nil;
}

static double WMDoubleVal(NSDictionary * _Nullable dict, NSString *key, double fallback) {
    if (![dict isKindOfClass:[NSDictionary class]]) return fallback;
    id v = dict[key];
    if ([v isKindOfClass:[NSNumber class]]) {
        double d = [(NSNumber *)v doubleValue];
        return (isnan(d) || isinf(d)) ? fallback : d;
    }
    return fallback;
}

static BOOL WMBoolVal(NSDictionary * _Nullable dict, NSString *key, BOOL fallback) {
    if (![dict isKindOfClass:[NSDictionary class]]) return fallback;
    id v = dict[key];
    return [v isKindOfClass:[NSNumber class]] ? [(NSNumber *)v boolValue] : fallback;
}

static NSString * _Nullable WMStringVal(NSDictionary * _Nullable dict, NSString *key) {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    id v = dict[key];
    return [v isKindOfClass:[NSString class]] ? (NSString *)v : nil;
}

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    NSURL *baseDir = [WatermarkLibrary defaultBaseDirectoryURL];
    self.watermarkLibrary = [[WatermarkLibrary alloc] initWithBaseDirectory:baseDir];
    [self migrateLegacyWatermarkIfNeeded];

    self.exportPresetsFileURL = [baseDir URLByAppendingPathComponent:@"export_presets.json"];
    self.exportPresets = [NSMutableArray array];
    [self loadExportPresetsFromDisk];

    self.schemeHandler = [[PhotoSchemeHandler alloc] init];
    self.schemeHandler.watermarkLibrary = self.watermarkLibrary;

    self.importedPaths = [NSMutableSet set];
    self.exportQueue = dispatch_queue_create("com.local.WatermarkStudio.export", DISPATCH_QUEUE_SERIAL);
    atomic_init(&_exportCancelled, false);
    self.pendingOpenURLs = [NSMutableArray array];

    [self setupMenus];
    [self setupWindowAndWebView];

    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    [NSApp activateIgnoringOtherApps:YES];
}

// MARK: - Export Presets Storage

- (NSDictionary *)defaultVersionADict {
    return @{
        @"destinationMode": @"newSubfolder",
        @"newSubfolderName": @"水印导出",
        @"outputFolderPath": [self defaultOutputFolderPath],
        @"filenameSuffix": @"-WM L",
        @"overwriteExisting": @NO,
        @"mpPreset": @"0",
        @"customMaxMP": @24,
        @"qualityMode": @"autoMatch",
        @"targetSizeMB": @5,
        @"qualityTier": @"highJPEG"
    };
}

- (NSDictionary *)defaultVersionBDict {
    return @{
        @"destinationMode": @"newSubfolder",
        @"newSubfolderName": @"水印导出",
        @"outputFolderPath": [self defaultOutputFolderPath],
        @"filenameSuffix": @"-WM S",
        @"overwriteExisting": @NO,
        @"mpPreset": @"24",
        @"customMaxMP": @24,
        @"qualityMode": @"targetSize",
        @"targetSizeMB": @4.5,
        @"qualityTier": @"highJPEG"
    };
}

- (NSArray<NSMutableDictionary *> *)builtInDefaultExportPresets {
    NSDictionary *verL = [self defaultVersionADict];
    NSDictionary *verS = [self defaultVersionBDict];

    NSMutableDictionary *dualPreset = [@{
        @"id": @"default-dual-wm-l-s",
        @"name": @"双版本默认 (L 原图 + S 24MP/4.5MB)",
        @"dualVersionEnabled": @YES,
        @"autoOpenOutputFolder": @YES,
        @"versionA": verL,
        @"versionB": verS
    } mutableCopy];

    NSMutableDictionary *singlePresetL = [@{
        @"id": @"default-single-wm-l",
        @"name": @"单版本 L (-WM L · 原分辨率自适应)",
        @"dualVersionEnabled": @NO,
        @"autoOpenOutputFolder": @YES,
        @"versionA": verL,
        @"versionB": verS
    } mutableCopy];

    NSMutableDictionary *singlePresetS = [@{
        @"id": @"default-single-wm-s",
        @"name": @"单版本 S (-WM S · 24MP不扩大 ≤4.5MB)",
        @"dualVersionEnabled": @NO,
        @"autoOpenOutputFolder": @YES,
        @"versionA": verS,
        @"versionB": verS
    } mutableCopy];

    return @[dualPreset, singlePresetL, singlePresetS];
}

- (void)loadExportPresetsFromDisk {
    [self.exportPresets removeAllObjects];
    NSData *data = [NSData dataWithContentsOfURL:self.exportPresetsFileURL];
    if (data) {
        id parsed = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil];
        if ([parsed isKindOfClass:[NSArray class]]) {
            for (id item in (NSArray *)parsed) {
                if ([item isKindOfClass:[NSDictionary class]]) {
                    [self.exportPresets addObject:[item mutableCopy]];
                }
            }
        }
    }

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    BOOL needsSave = NO;

    if (self.exportPresets.count == 0) {
        [self.exportPresets addObjectsFromArray:[self builtInDefaultExportPresets]];
        [defaults setBool:YES forKey:kPrefSeededSinglePresetsV1];
        needsSave = YES;
    } else if (![defaults boolForKey:kPrefSeededSinglePresetsV1]) {
        // One-time upgrade: add built-in single-version L and S presets if missing
        NSArray<NSMutableDictionary *> *builtIns = [self builtInDefaultExportPresets];
        for (NSMutableDictionary *preset in builtIns) {
            NSString *pid = preset[@"id"];
            BOOL exists = NO;
            for (NSDictionary *cur in self.exportPresets) {
                if ([cur[@"id"] isEqualToString:pid]) {
                    exists = YES;
                    break;
                }
            }
            if (!exists) {
                [self.exportPresets addObject:preset];
                needsSave = YES;
            }
        }
        [defaults setBool:YES forKey:kPrefSeededSinglePresetsV1];
    }

    if (needsSave) {
        [self saveExportPresetsToDisk];
    }
}

- (void)saveExportPresetsToDisk {
    @try {
        NSData *json = [NSJSONSerialization dataWithJSONObject:self.exportPresets
                                                       options:NSJSONWritingPrettyPrinted
                                                         error:nil];
        if (json) {
            [json writeToURL:self.exportPresetsFileURL atomically:YES];
        }
    } @catch (NSException *ex) {
        NSLog(@"WatermarkStudio saveExportPresetsToDisk exception: %@", ex);
    }
}

- (void)pushExportPresetsWithToast:(nullable NSString *)toast activePresetID:(nullable NSString *)presetID {
    NSMutableDictionary *evt = [NSMutableDictionary dictionary];
    evt[@"type"] = @"exportPresetsUpdated";
    evt[@"exportPresets"] = [self.exportPresets copy];
    if (presetID.length > 0) evt[@"savedExportPresetId"] = presetID;
    if (toast.length > 0) evt[@"toast"] = toast;
    [self sendEventToJS:evt];
}

- (void)migrateLegacyWatermarkIfNeeded {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *legacyPath = [defaults stringForKey:kLegacyWatermarkPath];
    if (legacyPath.length == 0) return;

    if ([[NSFileManager defaultManager] fileExistsAtPath:legacyPath]) {
        NSURL *url = [NSURL fileURLWithPath:legacyPath];
        [self.watermarkLibrary importWatermarkFromURL:url outAlreadyExisted:NULL error:nil];
    }
    [defaults removeObjectForKey:kLegacyWatermarkPath];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    return YES;
}

- (void)application:(NSApplication *)application openURLs:(NSArray<NSURL *> *)urls {
    if (urls.count == 0) return;
    if (self.uiReady) {
        [self importPhotoURLs:urls];
    } else {
        [self.pendingOpenURLs addObjectsFromArray:urls];
    }
}

// MARK: - Native Menu Bar

- (void)setupMenus {
    NSMenu *mainMenu = [[NSMenu alloc] init];

    NSMenuItem *appItem = [[NSMenuItem alloc] init];
    [mainMenu addItem:appItem];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"水印工坊"];
    [appMenu addItemWithTitle:@"关于 水印工坊" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [appMenu addItem:[NSMenuItem separatorItem]];
    [appMenu addItemWithTitle:@"隐藏 水印工坊" action:@selector(hide:) keyEquivalent:@"h"];
    [appMenu addItemWithTitle:@"退出 水印工坊" action:@selector(terminate:) keyEquivalent:@"q"];
    appItem.submenu = appMenu;

    NSMenuItem *fileItem = [[NSMenuItem alloc] init];
    [mainMenu addItem:fileItem];
    NSMenu *fileMenu = [[NSMenu alloc] initWithTitle:@"文件"];

    NSMenuItem *importItem = [[NSMenuItem alloc] initWithTitle:@"导入照片或文件夹…" action:@selector(menuImportPhotos:) keyEquivalent:@"o"];
    importItem.target = self;
    [fileMenu addItem:importItem];

    NSMenuItem *wmItem = [[NSMenuItem alloc] initWithTitle:@"导入 PNG 水印到水印库…" action:@selector(menuPickWatermark:) keyEquivalent:@"W"];
    wmItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    wmItem.target = self;
    [fileMenu addItem:wmItem];

    [fileMenu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *exportItem = [[NSMenuItem alloc] initWithTitle:@"导出设置与批量导出…" action:@selector(menuTriggerExport:) keyEquivalent:@"e"];
    exportItem.target = self;
    [fileMenu addItem:exportItem];

    fileItem.submenu = fileMenu;

    NSMenuItem *editItem = [[NSMenuItem alloc] init];
    [mainMenu addItem:editItem];
    NSMenu *editMenu = [[NSMenu alloc] initWithTitle:@"编辑"];
    [editMenu addItemWithTitle:@"撤销" action:@selector(undo:) keyEquivalent:@"z"];
    [editMenu addItemWithTitle:@"重做" action:@selector(redo:) keyEquivalent:@"Z"];
    [editMenu addItem:[NSMenuItem separatorItem]];
    [editMenu addItemWithTitle:@"剪切" action:@selector(cut:) keyEquivalent:@"x"];
    [editMenu addItemWithTitle:@"拷贝" action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:@"粘贴" action:@selector(paste:) keyEquivalent:@"v"];
    [editMenu addItemWithTitle:@"全选" action:@selector(selectAll:) keyEquivalent:@"a"];
    editItem.submenu = editMenu;

    NSMenuItem *winItem = [[NSMenuItem alloc] init];
    [mainMenu addItem:winItem];
    NSMenu *winMenu = [[NSMenu alloc] initWithTitle:@"窗口"];
    [winMenu addItemWithTitle:@"最小化" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [winMenu addItemWithTitle:@"缩放" action:@selector(performZoom:) keyEquivalent:@""];
    winItem.submenu = winMenu;

    NSApp.mainMenu = mainMenu;
}

- (void)menuImportPhotos:(id)sender { [self openPhotosPanel]; }
- (void)menuPickWatermark:(id)sender { [self openWatermarkPanel]; }
- (void)menuTriggerExport:(id)sender {
    [self sendEventToJS:@{ @"type": @"triggerExport" }];
}

// MARK: - Window & WebView Setup

- (void)setupWindowAndWebView {
    NSRect frame = NSMakeRect(0, 0, 1280, 820);
    NSWindowStyleMask style = NSWindowStyleMaskTitled
                            | NSWindowStyleMaskClosable
                            | NSWindowStyleMaskMiniaturizable
                            | NSWindowStyleMaskResizable;

    self.window = [[NSWindow alloc] initWithContentRect:frame
                                              styleMask:style
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    self.window.title = @"水印工坊 — 批量 PNG 水印工具";
    self.window.minSize = NSMakeSize(1040, 680);
    self.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    self.window.backgroundColor = [NSColor colorWithRed:0.10 green:0.10 blue:0.11 alpha:1.0];
    [self.window center];

    WKWebViewConfiguration *config = [[WKWebViewConfiguration alloc] init];
    [config setURLSchemeHandler:self.schemeHandler forURLScheme:@"wmphoto"];
    [config.userContentController addScriptMessageHandler:self name:@"native"];
    [config.preferences setValue:@YES forKey:@"developerExtrasEnabled"];

    self.webView = [[DragAwareWebView alloc] initWithFrame:self.window.contentView.bounds configuration:config];
    self.webView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.webView.navigationDelegate = self;
    self.webView.dragDelegate = self;
    [self.webView setValue:@NO forKey:@"drawsBackground"];

    [self.window.contentView addSubview:self.webView];
    [self.window makeKeyAndOrderFront:nil];

    NSURL *uiDir = [[NSBundle mainBundle].resourceURL URLByAppendingPathComponent:@"UI" isDirectory:YES];
    NSURL *indexURL = [uiDir URLByAppendingPathComponent:@"index.html"];
    [self.webView loadFileURL:indexURL allowingReadAccessToURL:uiDir];
}

// MARK: - JS Communication

- (void)sendEventToJS:(NSDictionary *)payload {
    @try {
        if (![NSJSONSerialization isValidJSONObject:payload]) return;
        NSError *err = nil;
        NSData *jsonData = [NSJSONSerialization dataWithJSONObject:payload options:0 error:&err];
        if (!jsonData || err) return;
        NSString *jsonStr = [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding];
        NSString *script = [NSString stringWithFormat:@"window.__onNativeEvent && window.__onNativeEvent(%@);", jsonStr];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.webView evaluateJavaScript:script completionHandler:nil];
        });
    } @catch (NSException *ex) {
        NSLog(@"WatermarkStudio sendEventToJS exception: %@", ex);
    }
}

- (void)pushLibraryStateWithToast:(nullable NSString *)toast {
    NSMutableDictionary *evt = [NSMutableDictionary dictionary];
    evt[@"type"] = @"libraryUpdated";
    evt[@"library"] = [self.watermarkLibrary serializedState];
    if (toast.length > 0) evt[@"toast"] = toast;
    [self sendEventToJS:evt];
}

- (void)userContentController:(WKUserContentController *)userContentController
      didReceiveScriptMessage:(WKScriptMessage *)message {
    @try {
        if (![message.body isKindOfClass:[NSDictionary class]]) return;
        NSDictionary *body = (NSDictionary *)message.body;
        NSString *action = WMStringVal(body, @"action");
        if (action.length == 0) return;

        if ([action isEqualToString:@"ready"]) {
            self.uiReady = YES;
            [self sendInitialState];
            if (self.pendingOpenURLs.count > 0) {
                NSArray<NSURL *> *urls = [self.pendingOpenURLs copy];
                [self.pendingOpenURLs removeAllObjects];
                [self importPhotoURLs:urls];
            }
        } else if ([action isEqualToString:@"pickPhotos"]) {
            [self openPhotosPanel];
        } else if ([action isEqualToString:@"pickWatermark"]) {
            [self openWatermarkPanel];
        } else if ([action isEqualToString:@"selectWatermark"]) {
            NSString *wmID = WMStringVal(body, @"id");
            [self.watermarkLibrary selectWatermarkByID:wmID];
            [self pushLibraryStateWithToast:nil];
        } else if ([action isEqualToString:@"renameWatermark"]) {
            NSString *wmID = WMStringVal(body, @"id");
            NSString *newName = WMStringVal(body, @"name");
            if (wmID && newName && [self.watermarkLibrary renameWatermarkByID:wmID newName:newName]) {
                [self pushLibraryStateWithToast:@"已重命名水印"];
            }
        } else if ([action isEqualToString:@"deleteWatermark"]) {
            NSString *wmID = WMStringVal(body, @"id");
            if (wmID && [self.watermarkLibrary deleteWatermarkByID:wmID]) {
                [self pushLibraryStateWithToast:@"已从水印库删除"];
            }
        } else if ([action isEqualToString:@"savePositionPreset"]) {
            NSString *wmID = WMStringVal(body, @"watermarkId");
            NSDictionary *preset = body[@"preset"];
            if (wmID && [preset isKindOfClass:[NSDictionary class]]) {
                NSDictionary *saved = [self.watermarkLibrary savePresetForWatermarkID:wmID presetData:preset];
                if (saved) {
                    [self sendEventToJS:@{
                        @"type": @"libraryUpdated",
                        @"library": [self.watermarkLibrary serializedState],
                        @"savedPresetId": saved[@"id"],
                        @"toast": [NSString stringWithFormat:@"已保存位置预设「%@」", saved[@"name"]]
                    }];
                }
            }
        } else if ([action isEqualToString:@"renamePositionPreset"]) {
            NSString *wmID = WMStringVal(body, @"watermarkId");
            NSString *presetID = WMStringVal(body, @"presetId");
            NSString *newName = WMStringVal(body, @"name");
            if (wmID && presetID && newName &&
                [self.watermarkLibrary renamePresetForWatermarkID:wmID presetID:presetID newName:newName]) {
                [self pushLibraryStateWithToast:@"已重命名位置预设"];
            }
        } else if ([action isEqualToString:@"deletePositionPreset"]) {
            NSString *wmID = WMStringVal(body, @"watermarkId");
            NSString *presetID = WMStringVal(body, @"presetId");
            if (wmID && presetID &&
                [self.watermarkLibrary deletePresetForWatermarkID:wmID presetID:presetID]) {
                [self pushLibraryStateWithToast:@"已删除位置预设"];
            }
        } else if ([action isEqualToString:@"setWatermarkLastPreset"]) {
            NSString *wmID = WMStringVal(body, @"watermarkId");
            NSString *presetID = WMStringVal(body, @"presetId");
            if (wmID) {
                [self.watermarkLibrary setLastUsedPresetID:presetID forWatermarkID:wmID];
            }
        } else if ([action isEqualToString:@"pickOutputFolder"]) {
            [self openOutputFolderPanelWithCurrentPath:WMStringVal(body, @"currentPath")
                                            targetSlot:WMStringVal(body, @"slot") ?: @"A"];
        } else if ([action isEqualToString:@"openOutputFolder"]) {
            [self openFolderInFinder:WMStringVal(body, @"path")];
        } else if ([action isEqualToString:@"saveExportPreset"]) {
            NSDictionary *preset = WMSanitizePlistObject(body[@"preset"]);
            if ([preset isKindOfClass:[NSDictionary class]]) {
                NSMutableDictionary *clean = [preset mutableCopy];
                NSString *pid = WMStringVal(clean, @"id");
                if (pid.length == 0) {
                    pid = [[NSUUID UUID] UUIDString];
                    clean[@"id"] = pid;
                }
                NSString *pname = WMStringVal(clean, @"name");
                if (pname.length == 0) clean[@"name"] = @"自定义导出预设";

                NSUInteger existingIdx = NSNotFound;
                for (NSUInteger i = 0; i < self.exportPresets.count; i++) {
                    if ([self.exportPresets[i][@"id"] isEqualToString:pid]) {
                        existingIdx = i;
                        break;
                    }
                }
                if (existingIdx != NSNotFound) {
                    self.exportPresets[existingIdx] = clean;
                } else {
                    [self.exportPresets addObject:clean];
                }
                [self saveExportPresetsToDisk];
                [self pushExportPresetsWithToast:[NSString stringWithFormat:@"已保存导出预设「%@」", clean[@"name"]]
                                  activePresetID:pid];
            }
        } else if ([action isEqualToString:@"renameExportPreset"]) {
            NSString *pid = WMStringVal(body, @"id");
            NSString *newName = [WMStringVal(body, @"name") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (pid.length > 0 && newName.length > 0) {
                for (NSMutableDictionary *p in self.exportPresets) {
                    if ([p[@"id"] isEqualToString:pid]) {
                        p[@"name"] = newName;
                        [self saveExportPresetsToDisk];
                        [self pushExportPresetsWithToast:@"已重命名导出预设" activePresetID:nil];
                        break;
                    }
                }
            }
        } else if ([action isEqualToString:@"deleteExportPreset"]) {
            NSString *pid = WMStringVal(body, @"id");
            if (pid.length > 0) {
                for (NSUInteger i = 0; i < self.exportPresets.count; i++) {
                    if ([self.exportPresets[i][@"id"] isEqualToString:pid]) {
                        [self.exportPresets removeObjectAtIndex:i];
                        [self saveExportPresetsToDisk];
                        [self pushExportPresetsWithToast:@"已删除导出预设" activePresetID:nil];
                        break;
                    }
                }
            }
        } else if ([action isEqualToString:@"restoreDefaultExportPreset"]) {
            NSArray<NSMutableDictionary *> *defaultsList = [self builtInDefaultExportPresets];
            for (NSInteger k = (NSInteger)defaultsList.count - 1; k >= 0; k--) {
                NSMutableDictionary *def = defaultsList[k];
                NSUInteger idx = NSNotFound;
                for (NSUInteger i = 0; i < self.exportPresets.count; i++) {
                    if ([self.exportPresets[i][@"id"] isEqualToString:def[@"id"]]) {
                        idx = i;
                        break;
                    }
                }
                if (idx != NSNotFound) self.exportPresets[idx] = def;
                else [self.exportPresets insertObject:def atIndex:0];
            }
            [self saveExportPresetsToDisk];
            [self pushExportPresetsWithToast:@"已恢复默认导出预设（双版本 + 单版本 L / S）"
                              activePresetID:nil];
        } else if ([action isEqualToString:@"savePreferences"]) {
            [self savePreferences:body];
        } else if ([action isEqualToString:@"removePhoto"]) {
            NSString *photoID = WMStringVal(body, @"id");
            NSString *path = WMStringVal(body, @"path");
            if (photoID) [self.schemeHandler removePhotoForID:photoID];
            if (path) [self.importedPaths removeObject:path];
        } else if ([action isEqualToString:@"clearPhotos"]) {
            [self.schemeHandler clearAllPhotos];
            [self.importedPaths removeAllObjects];
        } else if ([action isEqualToString:@"startBatchExport"]) {
            [self handleStartBatchExport:body];
        } else if ([action isEqualToString:@"cancelBatchExport"]) {
            atomic_store(&_exportCancelled, true);
        }
    } @catch (NSException *ex) {
        NSLog(@"WatermarkStudio script message exception: %@", ex);
    }
}

// MARK: - DragAwareWebViewDelegate

- (void)dragWebView:(WKWebView *)webView didUpdateDragActive:(BOOL)active pointInView:(NSPoint)pt {
    [self sendEventToJS:@{
        @"type": @"dragState",
        @"active": @(active),
        @"x": @(pt.x),
        @"y": @(pt.y)
    }];
}

- (void)dragWebView:(WKWebView *)webView didDropFileURLs:(NSArray<NSURL *> *)urls pointInView:(NSPoint)pt {
    NSString *jsCheck = [NSString stringWithFormat:@"window.__isPointInWatermarkDropZone ? window.__isPointInWatermarkDropZone(%.1f, %.1f) : false", pt.x, pt.y];
    [self.webView evaluateJavaScript:jsCheck completionHandler:^(id result, NSError *error) {
        BOOL inWatermarkZone = [result respondsToSelector:@selector(boolValue)] && [result boolValue];
        if (inWatermarkZone && urls.count > 0) {
            [self importWatermarkURLsIntoLibrary:urls];
        } else {
            [self importPhotoURLs:urls];
        }
    }];
}

// MARK: - Initial State & Preferences

- (NSString *)defaultOutputFolderPath {
    NSArray<NSURL *> *desktops = [[NSFileManager defaultManager] URLsForDirectory:NSDesktopDirectory inDomains:NSUserDomainMask];
    NSURL *base = desktops.firstObject ?: [NSURL fileURLWithPath:NSHomeDirectory()];
    return [[base URLByAppendingPathComponent:@"水印导出" isDirectory:YES] path];
}

- (void)sendInitialState {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSDictionary *savedGlobal = [defaults dictionaryForKey:kPrefGlobalSettings];
    NSDictionary *savedExport = [defaults dictionaryForKey:kPrefExportSettings];

    NSMutableDictionary *exportDict = savedExport ? [savedExport mutableCopy] : [NSMutableDictionary dictionary];
    if (![exportDict[@"outputFolderPath"] isKindOfClass:[NSString class]] || [exportDict[@"outputFolderPath"] length] == 0) {
        exportDict[@"outputFolderPath"] = [self defaultOutputFolderPath];
    }

    NSMutableDictionary *payload = [NSMutableDictionary dictionary];
    payload[@"type"] = @"init";
    if (savedGlobal) payload[@"globalSettings"] = savedGlobal;
    payload[@"exportSettings"] = exportDict;
    payload[@"homeDir"] = NSHomeDirectory();
    payload[@"defaultOutputFolder"] = [self defaultOutputFolderPath];
    payload[@"library"] = [self.watermarkLibrary serializedState];
    payload[@"exportPresets"] = [self.exportPresets copy];

    [self sendEventToJS:payload];
}

- (void)savePreferences:(NSDictionary *)body {
    @try {
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        NSDictionary *cleanGlobal = WMSanitizePlistObject(body[@"globalSettings"]);
        if ([cleanGlobal isKindOfClass:[NSDictionary class]]) {
            [defaults setObject:cleanGlobal forKey:kPrefGlobalSettings];
        }
        NSDictionary *cleanExport = WMSanitizePlistObject(body[@"exportSettings"]);
        if ([cleanExport isKindOfClass:[NSDictionary class]]) {
            [defaults setObject:cleanExport forKey:kPrefExportSettings];
        }
    } @catch (NSException *ex) {
        NSLog(@"WatermarkStudio savePreferences exception: %@", ex);
    }
}

// MARK: - Watermark Library Importing

- (void)openWatermarkPanel {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.title = @"导入 PNG 水印到水印库";
    panel.message = @"导入后的水印会自动保存到本地水印库，下次打开软件可直接调用（可多选）";
    panel.allowedContentTypes = @[UTTypePNG, UTTypeImage];
    panel.allowsMultipleSelection = YES;
    panel.canChooseDirectories = NO;

    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse result) {
        if (result == NSModalResponseOK && panel.URLs.count > 0) {
            [self importWatermarkURLsIntoLibrary:panel.URLs];
        }
    }];
}

- (void)importWatermarkURLsIntoLibrary:(NSArray<NSURL *> *)urls {
    NSInteger importedCount = 0;
    NSInteger duplicateCount = 0;
    NSDictionary *lastEntry = nil;
    NSError *lastErr = nil;

    for (NSURL *url in urls) {
        BOOL isDir = NO;
        if (![[NSFileManager defaultManager] fileExistsAtPath:url.path isDirectory:&isDir] || isDir) {
            continue;
        }
        BOOL existed = NO;
        NSError *err = nil;
        NSDictionary *entry = [self.watermarkLibrary importWatermarkFromURL:url outAlreadyExisted:&existed error:&err];
        if (entry) {
            lastEntry = entry;
            if (existed) duplicateCount++;
            else importedCount++;
        } else if (err) {
            lastErr = err;
        }
    }

    if (importedCount == 0 && duplicateCount == 0) {
        [self sendEventToJS:@{
            @"type": @"alert",
            @"message": lastErr.localizedDescription ?: @"无法导入该图片作为水印。"
        }];
        return;
    }

    NSString *toast = nil;
    if (importedCount > 1) {
        toast = [NSString stringWithFormat:@"已保存 %ld 个水印到水印库", (long)importedCount];
    } else if (importedCount == 1 && lastEntry) {
        toast = [NSString stringWithFormat:@"已保存水印「%@」到水印库", lastEntry[@"name"]];
    } else if (duplicateCount > 0 && lastEntry) {
        toast = [NSString stringWithFormat:@"水印「%@」已在水印库中，已自动切换", lastEntry[@"name"]];
    }

    [self sendEventToJS:@{
        @"type": @"libraryUpdated",
        @"library": [self.watermarkLibrary serializedState],
        @"justImported": @YES,
        @"toast": toast ?: @""
    }];
}

// MARK: - Photo Importing

- (void)openPhotosPanel {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.title = @"导入照片或文件夹";
    panel.message = @"可多选照片，或直接选择整个照片文件夹";
    panel.allowedContentTypes = @[UTTypeImage];
    panel.allowsMultipleSelection = YES;
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = YES;

    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse result) {
        if (result == NSModalResponseOK && panel.URLs.count > 0) {
            [self importPhotoURLs:panel.URLs];
        }
    }];
}

- (void)importPhotoURLs:(NSArray<NSURL *> *)urls {
    NSSet<NSString *> *existingSnapshot = [self.importedPaths copy];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        NSSet<NSString *> *allowedExts = WMSupportedImageExtensions();
        NSMutableArray<NSURL *> *discovered = [NSMutableArray array];

        for (NSURL *rawURL in urls) {
            BOOL isDir = NO;
            if (![fm fileExistsAtPath:rawURL.path isDirectory:&isDir]) continue;
            if (isDir) {
                NSDirectoryEnumerator<NSURL *> *en = [fm enumeratorAtURL:rawURL
                                              includingPropertiesForKeys:@[NSURLIsRegularFileKey]
                                                                 options:NSDirectoryEnumerationSkipsHiddenFiles | NSDirectoryEnumerationSkipsPackageDescendants
                                                            errorHandler:nil];
                for (NSURL *fileURL in en) {
                    if ([allowedExts containsObject:fileURL.pathExtension.lowercaseString]) {
                        [discovered addObject:fileURL];
                    }
                }
            } else {
                if ([allowedExts containsObject:rawURL.pathExtension.lowercaseString]) {
                    [discovered addObject:rawURL];
                }
            }
        }

        [discovered sortUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
            return [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
        }];

        NSMutableSet<NSString *> *seen = [existingSnapshot mutableCopy];
        NSMutableArray<NSDictionary *> *addedItems = [NSMutableArray array];

        for (NSURL *fileURL in discovered) {
            NSString *stdPath = fileURL.URLByStandardizingPath.path;
            if ([seen containsObject:stdPath]) continue;
            CGSize pxSize = WMInspectImagePixelSize(fileURL);
            if (pxSize.width <= 0 || pxSize.height <= 0) continue;

            [seen addObject:stdPath];
            NSString *photoID = [[NSUUID UUID] UUIDString];
            [self.schemeHandler registerPhotoURL:fileURL forID:photoID];

            [addedItems addObject:@{
                @"id": photoID,
                @"path": stdPath,
                @"fileName": fileURL.lastPathComponent,
                @"width": @((NSInteger)pxSize.width),
                @"height": @((NSInteger)pxSize.height)
            }];
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            for (NSDictionary *item in addedItems) {
                [self.importedPaths addObject:item[@"path"]];
            }
            [self sendEventToJS:@{
                @"type": @"photosImported",
                @"photos": addedItems
            }];
        });
    });
}

// MARK: - Output Folder

- (void)openOutputFolderPanelWithCurrentPath:(nullable NSString *)currentPath
                                  targetSlot:(NSString *)slot {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.title = @"选择导出目标文件夹";
    panel.message = @"批量添加水印后的照片将保存到此文件夹";
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.canCreateDirectories = YES;
    panel.allowsMultipleSelection = NO;

    if ([currentPath isKindOfClass:[NSString class]] && currentPath.length > 0 &&
        [[NSFileManager defaultManager] fileExistsAtPath:currentPath]) {
        panel.directoryURL = [NSURL fileURLWithPath:currentPath isDirectory:YES];
    }

    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse result) {
        if (result == NSModalResponseOK && panel.URL) {
            [self sendEventToJS:@{
                @"type": @"outputFolderSelected",
                @"path": panel.URL.path,
                @"slot": slot ?: @"A"
            }];
        }
    }];
}

- (void)openFolderInFinder:(nullable NSString *)path {
    if (![path isKindOfClass:[NSString class]] || path.length == 0) return;
    NSURL *folderURL = [NSURL fileURLWithPath:path isDirectory:YES];
    if (![[NSFileManager defaultManager] fileExistsAtPath:folderURL.path]) {
        [[NSFileManager defaultManager] createDirectoryAtURL:folderURL withIntermediateDirectories:YES attributes:nil error:nil];
    }
    [[NSWorkspace sharedWorkspace] openURL:folderURL];
}

// MARK: - Batch Export Engine (Supports Single/Dual Versions + Per-Photo Independent Watermarks)

- (void)handleStartBatchExport:(NSDictionary *)body {
    if (self.isExporting) return;

    NSArray<NSDictionary *> *items = body[@"items"];
    NSDictionary *globalDict = body[@"globalSettings"];
    NSArray<NSDictionary *> *versionsInput = body[@"versions"];
    NSDictionary *fallbackExportDict = body[@"exportSettings"];
    BOOL autoOpenFolder = WMBoolVal(body, @"autoOpenOutputFolder",
                                    WMBoolVal(fallbackExportDict, @"autoOpenOutputFolder", YES));

    if (![items isKindOfClass:[NSArray class]] || items.count == 0) {
        [self sendEventToJS:@{ @"type": @"alert", @"message": @"请先导入需要添加水印的照片。" }];
        return;
    }

    // Build array of 1 (single) or 2 (dual) export version configs
    NSArray<NSDictionary *> *versions = nil;
    if ([versionsInput isKindOfClass:[NSArray class]] && versionsInput.count > 0) {
        versions = [versionsInput copy];
    } else if ([fallbackExportDict isKindOfClass:[NSDictionary class]]) {
        versions = @[fallbackExportDict];
    } else {
        [self sendEventToJS:@{ @"type": @"alert", @"message": @"缺少导出版本配置。" }];
        return;
    }

    // Validate & pre-decode default watermark + all per-photo independent watermarks
    NSURL *defaultWmURL = [self.watermarkLibrary activeWatermarkFileURL];
    NSMutableSet<NSString *> *neededWmIDs = [NSMutableSet set];
    for (NSDictionary *item in items) {
        NSDictionary *ov = item[@"override"];
        NSString *indWmID = [ov isKindOfClass:[NSDictionary class]] ? WMStringVal(ov, @"watermarkId") : nil;
        if (indWmID.length > 0) [neededWmIDs addObject:indWmID];
    }

    CGImageRef defaultWmCG = defaultWmURL ? WMCreateUprightCGImageFromURL(defaultWmURL) : NULL;
    NSMutableDictionary<NSString *, id> *wmImageCache = [NSMutableDictionary dictionary];
    for (NSString *wmID in neededWmIDs) {
        NSURL *u = [self.watermarkLibrary fileURLForWatermarkID:wmID];
        if (u) {
            CGImageRef cg = WMCreateUprightCGImageFromURL(u);
            if (cg) {
                wmImageCache[wmID] = CFBridgingRelease(cg);
            }
        }
    }

    if (!defaultWmCG && wmImageCache.count == 0) {
        [self sendEventToJS:@{ @"type": @"alert", @"message": @"请先在水印库中选择或导入 PNG 水印图片。" }];
        return;
    }

    // Parse Global Settings (supports both 9-grid anchor & custom-center presets)
    WMGlobalSettings globalSettings;
    WMParseAnchorName(WMStringVal(globalDict, @"anchor"), &globalSettings.anchorRow, &globalSettings.anchorCol);
    globalSettings.marginRatio = WMDoubleVal(globalDict, @"marginRatio", 0.04);
    globalSettings.scale = WMDoubleVal(globalDict, @"scale", 0.24);
    globalSettings.opacity = WMDoubleVal(globalDict, @"opacity", 0.85);
    globalSettings.hasCustomCenter = NO;
    globalSettings.customCenterXNorm = 0.5;
    globalSettings.customCenterYNorm = 0.5;

    NSDictionary *customCenter = [globalDict isKindOfClass:[NSDictionary class]] ? globalDict[@"customCenter"] : nil;
    if ([customCenter isKindOfClass:[NSDictionary class]] &&
        [customCenter[@"x"] isKindOfClass:[NSNumber class]] &&
        [customCenter[@"y"] isKindOfClass:[NSNumber class]]) {
        globalSettings.hasCustomCenter = YES;
        globalSettings.customCenterXNorm = WMDoubleVal(customCenter, @"x", 0.5);
        globalSettings.customCenterYNorm = WMDoubleVal(customCenter, @"y", 0.5);
    }

    NSString *defaultFolderStr = [self defaultOutputFolderPath];

    // Pre-create custom folders if needed
    for (NSDictionary *ver in versions) {
        NSString *destMode = WMStringVal(ver, @"destinationMode") ?: @"newSubfolder";
        if ([destMode isEqualToString:@"customFolder"]) {
            NSString *customOutPath = WMStringVal(ver, @"outputFolderPath");
            if (customOutPath.length == 0) customOutPath = defaultFolderStr;
            NSURL *customFolderURL = [NSURL fileURLWithPath:customOutPath isDirectory:YES];
            NSError *dirErr = nil;
            if (![[NSFileManager defaultManager] createDirectoryAtURL:customFolderURL
                                          withIntermediateDirectories:YES
                                                           attributes:nil
                                                                error:&dirErr]) {
                if (defaultWmCG) CGImageRelease(defaultWmCG);
                [self sendEventToJS:@{
                    @"type": @"alert",
                    @"message": [NSString stringWithFormat:@"无法创建导出文件夹：%@", dirErr.localizedDescription ?: customOutPath]
                }];
                return;
            }
        }
    }

    self.isExporting = YES;
    atomic_store(&_exportCancelled, false);

    NSArray<NSDictionary *> *itemsCopy = [items copy];
    NSInteger versionCount = (NSInteger)versions.count;
    NSInteger totalTasks = (NSInteger)itemsCopy.count * versionCount;

    [self sendEventToJS:@{
        @"type": @"exportStarted",
        @"total": @(totalTasks),
        @"photoCount": @(itemsCopy.count),
        @"versionCount": @(versionCount)
    }];

    dispatch_async(self.exportQueue, ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        NSInteger successCount = 0;
        NSInteger completedTasks = 0;
        BOOL cancelled = NO;
        NSMutableArray<NSString *> *errors = [NSMutableArray array];
        NSMutableArray<NSURL *> *touchedFolders = [NSMutableArray array];
        NSMutableSet<NSString *> *touchedFolderPaths = [NSMutableSet set];

        for (NSInteger i = 0; i < (NSInteger)itemsCopy.count && !cancelled; i++) {
            NSDictionary *item = itemsCopy[i];
            NSString *filePath = WMStringVal(item, @"path");
            NSString *fileName = WMStringVal(item, @"fileName") ?: @"";
            if (filePath.length == 0) {
                completedTasks += versionCount;
                continue;
            }

            NSURL *sourceURL = [NSURL fileURLWithPath:filePath];

            // Parse per-photo overrides (position, scale, opacity, AND independent watermark!)
            WMPlacementSpec spec = { NO, 0.5, 0.5, -1.0, -1.0 };
            CGImageRef effectiveWmCG = defaultWmCG;

            NSDictionary *ov = item[@"override"];
            if ([ov isKindOfClass:[NSDictionary class]]) {
                BOOL hasPos = WMBoolVal(ov, @"hasPosition", NO);
                if (!hasPos && ov[@"hasPosition"] == nil &&
                    [ov[@"centerXNorm"] isKindOfClass:[NSNumber class]] &&
                    [ov[@"centerYNorm"] isKindOfClass:[NSNumber class]]) {
                    hasPos = YES;
                }
                if (hasPos) {
                    spec.hasCustomPosition = YES;
                    spec.centerXNorm = WMDoubleVal(ov, @"centerXNorm", 0.5);
                    spec.centerYNorm = WMDoubleVal(ov, @"centerYNorm", 0.5);
                }
                if ([ov[@"scale"] isKindOfClass:[NSNumber class]]) {
                    spec.scale = WMDoubleVal(ov, @"scale", -1.0);
                }
                if ([ov[@"opacity"] isKindOfClass:[NSNumber class]]) {
                    spec.opacity = WMDoubleVal(ov, @"opacity", -1.0);
                }
                NSString *indWmID = WMStringVal(ov, @"watermarkId");
                if (indWmID.length > 0 && wmImageCache[indWmID]) {
                    effectiveWmCG = (__bridge CGImageRef)wmImageCache[indWmID];
                }
            }

            for (NSInteger vIdx = 0; vIdx < versionCount; vIdx++) {
                if (atomic_load(&self->_exportCancelled)) {
                    cancelled = YES;
                    break;
                }

                NSDictionary *ver = versions[vIdx];
                NSString *verLabel = WMStringVal(ver, @"label") ?: (versionCount > 1 ? (vIdx == 0 ? @"版本 A" : @"版本 B") : @"");

                [self sendEventToJS:@{
                    @"type": @"exportProgress",
                    @"completed": @(completedTasks),
                    @"total": @(totalTasks),
                    @"fileName": verLabel.length > 0 ? [NSString stringWithFormat:@"[%@] %@", verLabel, fileName] : fileName
                }];

                if (!effectiveWmCG) {
                    [errors addObject:[NSString stringWithFormat:@"%@：未找到有效水印", fileName]];
                    completedTasks++;
                    continue;
                }

                // Destination folder for this version
                NSString *destMode = WMStringVal(ver, @"destinationMode") ?: @"newSubfolder";
                NSString *rawSub = WMStringVal(ver, @"newSubfolderName") ?: @"水印导出";
                NSString *subName = [[rawSub stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
                                     stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
                if (subName.length == 0) subName = @"水印导出";

                NSString *customPath = WMStringVal(ver, @"outputFolderPath");
                if (customPath.length == 0) customPath = defaultFolderStr;

                NSURL *destFolderURL = [NSURL fileURLWithPath:customPath isDirectory:YES];
                if ([destMode isEqualToString:@"sameAsOriginal"]) {
                    destFolderURL = [sourceURL URLByDeletingLastPathComponent];
                } else if ([destMode isEqualToString:@"newSubfolder"]) {
                    destFolderURL = [[sourceURL URLByDeletingLastPathComponent]
                                     URLByAppendingPathComponent:subName isDirectory:YES];
                }

                NSError *mkdirErr = nil;
                if (![fm fileExistsAtPath:destFolderURL.path]) {
                    if (![fm createDirectoryAtURL:destFolderURL withIntermediateDirectories:YES attributes:nil error:&mkdirErr]) {
                        [errors addObject:[NSString stringWithFormat:@"%@：无法创建目录 (%@)",
                                           fileName, mkdirErr.localizedDescription ?: destFolderURL.path]];
                        completedTasks++;
                        continue;
                    }
                }

                // Quality / MP options for this version
                NSString *qualityMode = WMStringVal(ver, @"qualityMode") ?: @"autoMatch";
                double targetSizeMB = WMDoubleVal(ver, @"targetSizeMB", 5.0);
                BOOL isAutoMatchMode = [qualityMode isEqualToString:@"autoMatch"];
                BOOL isTargetSizeMode = (!isAutoMatchMode && [qualityMode isEqualToString:@"targetSize"] && targetSizeMB > 0.05);
                BOOL forceJPEGOutput = (isAutoMatchMode || isTargetSizeMode);

                WMExportOptions exportOptions;
                exportOptions.qualityTier = WMParseQualityTier(WMStringVal(ver, @"qualityTier"));
                exportOptions.autoMatchOriginalSize = isAutoMatchMode;
                exportOptions.targetFileSizeBytes = isTargetSizeMode
                    ? (NSUInteger)MAX(51200.0, llround(targetSizeMB * 1024.0 * 1024.0))
                    : 0;
                exportOptions.maxMegapixels = WMDoubleVal(ver, @"maxMegapixels", 0.0);
                exportOptions.overwriteExisting = WMBoolVal(ver, @"overwriteExisting", NO);

                NSString *suffix = WMStringVal(ver, @"filenameSuffix") ?: @"";
                NSURL *destURL = WMResolveOutputFileURL(sourceURL,
                                                        destFolderURL,
                                                        suffix,
                                                        exportOptions.qualityTier,
                                                        forceJPEGOutput,
                                                        exportOptions.overwriteExisting);

                NSUInteger writtenBytes = 0;
                NSError *renderErr = nil;
                BOOL ok = WMRenderAndExportImage(sourceURL,
                                                 destURL,
                                                 effectiveWmCG,
                                                 globalSettings,
                                                 spec,
                                                 exportOptions,
                                                 &writtenBytes,
                                                 &renderErr);
                if (ok) {
                    successCount++;
                    NSString *folderPath = destFolderURL.URLByStandardizingPath.path;
                    if (folderPath && ![touchedFolderPaths containsObject:folderPath]) {
                        [touchedFolderPaths addObject:folderPath];
                        [touchedFolders addObject:destFolderURL];
                    }
                } else {
                    [errors addObject:[NSString stringWithFormat:@"%@：%@", fileName, renderErr.localizedDescription ?: @"未知错误"]];
                }

                completedTasks++;
                NSString *displayOutName = destURL.lastPathComponent ?: fileName;
                [self sendEventToJS:@{
                    @"type": @"exportProgress",
                    @"completed": @(completedTasks),
                    @"total": @(totalTasks),
                    @"fileName": verLabel.length > 0 ? [NSString stringWithFormat:@"[%@] %@", verLabel, displayOutName] : displayOutName,
                    @"lastBytes": @(writtenBytes)
                }];
            }
        }

        if (defaultWmCG) CGImageRelease(defaultWmCG);

        dispatch_async(dispatch_get_main_queue(), ^{
            self.isExporting = NO;
            NSURL *primaryFolder = touchedFolders.firstObject ?: [NSURL fileURLWithPath:defaultFolderStr isDirectory:YES];
            [self sendEventToJS:@{
                @"type": @"exportComplete",
                @"successCount": @(successCount),
                @"totalCount": @(totalTasks),
                @"versionCount": @(versionCount),
                @"cancelled": @(cancelled),
                @"errors": errors,
                @"outputFolderPath": primaryFolder.path ?: @""
            }];

            if (!cancelled && autoOpenFolder && successCount > 0) {
                NSUInteger limit = MIN(touchedFolders.count, (NSUInteger)3);
                for (NSUInteger f = 0; f < limit; f++) {
                    [[NSWorkspace sharedWorkspace] openURL:touchedFolders[f]];
                }
            }
        });
    });
}

@end

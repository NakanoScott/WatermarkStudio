#import "PhotoSchemeHandler.h"
#import "ImageEngine.h"
#import "WatermarkLibrary.h"

@interface PhotoSchemeHandler ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSURL *> *photoMap;
@property (nonatomic, strong) NSCache<NSString *, NSData *> *thumbCache;
@property (nonatomic, strong) NSCache<NSString *, NSData *> *previewCache;
@property (nonatomic, strong) dispatch_queue_t workerQueue;
@property (nonatomic, strong) NSHashTable<id<WKURLSchemeTask>> *stoppedTasks;
@property (nonatomic, strong) NSLock *stateLock;
@end

@implementation PhotoSchemeHandler

- (instancetype)init {
    self = [super init];
    if (self) {
        _photoMap = [NSMutableDictionary dictionary];
        _thumbCache = [[NSCache alloc] init];
        _thumbCache.countLimit = 250;
        _previewCache = [[NSCache alloc] init];
        _previewCache.countLimit = 20;
        _workerQueue = dispatch_queue_create("com.local.WatermarkStudio.schemeWorker", DISPATCH_QUEUE_CONCURRENT);
        _stoppedTasks = [NSHashTable weakObjectsHashTable];
        _stateLock = [[NSLock alloc] init];
    }
    return self;
}

- (void)registerPhotoURL:(NSURL *)url forID:(NSString *)photoID {
    [self.stateLock lock];
    self.photoMap[photoID] = url;
    [self.stateLock unlock];
}

- (void)removePhotoForID:(NSString *)photoID {
    [self.stateLock lock];
    [self.photoMap removeObjectForKey:photoID];
    [self.stateLock unlock];
    [self.thumbCache removeObjectForKey:photoID];
    [self.previewCache removeObjectForKey:photoID];
}

- (void)clearAllPhotos {
    [self.stateLock lock];
    [self.photoMap removeAllObjects];
    [self.stateLock unlock];
    [self.thumbCache removeAllObjects];
    [self.previewCache removeAllObjects];
}

- (nullable NSURL *)photoURLForID:(NSString *)photoID {
    [self.stateLock lock];
    NSURL *u = self.photoMap[photoID];
    [self.stateLock unlock];
    return u;
}

- (BOOL)isTaskStopped:(id<WKURLSchemeTask>)task {
    [self.stateLock lock];
    BOOL stopped = [self.stoppedTasks containsObject:task];
    [self.stateLock unlock];
    return stopped;
}

- (void)webView:(WKWebView *)webView stopURLSchemeTask:(id<WKURLSchemeTask>)urlSchemeTask {
    [self.stateLock lock];
    [self.stoppedTasks addObject:urlSchemeTask];
    [self.stateLock unlock];
}

static NSString *WMMimeTypeForURL(NSURL *url) {
    NSString *ext = url.pathExtension.lowercaseString;
    if ([ext isEqualToString:@"png"]) return @"image/png";
    if ([ext isEqualToString:@"webp"]) return @"image/webp";
    if ([ext isEqualToString:@"gif"]) return @"image/gif";
    if ([ext isEqualToString:@"jpg"] || [ext isEqualToString:@"jpeg"]) return @"image/jpeg";
    return @"image/png";
}

- (void)webView:(WKWebView *)webView startURLSchemeTask:(id<WKURLSchemeTask>)urlSchemeTask {
    NSURL *reqURL = urlSchemeTask.request.URL;
    NSString *host = reqURL.host ?: @"";
    NSString *pathComp = [reqURL.path stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/"]];
    WatermarkLibrary *library = self.watermarkLibrary;

    dispatch_async(self.workerQueue, ^{
        if ([self isTaskStopped:urlSchemeTask]) return;

        NSData *payload = nil;
        NSString *mimeType = @"image/jpeg";
        NSString *cacheControl = @"no-store";

        if ([host isEqualToString:@"wm"] && pathComp.length > 0) {
            NSURL *wmURL = [library fileURLForWatermarkID:pathComp];
            if (wmURL) {
                payload = [NSData dataWithContentsOfURL:wmURL];
                mimeType = WMMimeTypeForURL(wmURL);
                cacheControl = @"max-age=3600";
            }
        } else if ([host isEqualToString:@"watermark"]) {
            NSURL *wmURL = [library activeWatermarkFileURL];
            if (wmURL) {
                payload = [NSData dataWithContentsOfURL:wmURL];
                mimeType = WMMimeTypeForURL(wmURL);
            }
        } else if ([host isEqualToString:@"thumb"] && pathComp.length > 0) {
            payload = [self.thumbCache objectForKey:pathComp];
            if (!payload) {
                NSURL *photoURL = [self photoURLForID:pathComp];
                if (photoURL) {
                    payload = WMGenerateThumbnailJPEGData(photoURL, 240, 0.78);
                    if (payload) {
                        [self.thumbCache setObject:payload forKey:pathComp];
                    }
                }
            }
        } else if ([host isEqualToString:@"preview"] && pathComp.length > 0) {
            payload = [self.previewCache objectForKey:pathComp];
            if (!payload) {
                NSURL *photoURL = [self photoURLForID:pathComp];
                if (photoURL) {
                    payload = WMGenerateThumbnailJPEGData(photoURL, 2200, 0.88);
                    if (payload) {
                        [self.previewCache setObject:payload forKey:pathComp];
                    }
                }
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self isTaskStopped:urlSchemeTask]) return;

            if (!payload) {
                NSError *err = [NSError errorWithDomain:@"WatermarkStudio" code:404 userInfo:@{
                    NSLocalizedDescriptionKey: @"Image resource not found"
                }];
                [urlSchemeTask didFailWithError:err];
                return;
            }

            NSDictionary *headers = @{
                @"Content-Type": mimeType,
                @"Content-Length": [NSString stringWithFormat:@"%lu", (unsigned long)payload.length],
                @"Cache-Control": cacheControl
            };
            NSHTTPURLResponse *resp = [[NSHTTPURLResponse alloc] initWithURL:reqURL
                                                                  statusCode:200
                                                                 HTTPVersion:@"HTTP/1.1"
                                                                headerFields:headers];
            [urlSchemeTask didReceiveResponse:resp];
            [urlSchemeTask didReceiveData:payload];
            [urlSchemeTask didFinish];
        });
    });
}

@end

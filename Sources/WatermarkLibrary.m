#import "WatermarkLibrary.h"
#import "ImageEngine.h"
#import <CommonCrypto/CommonDigest.h>

@interface WatermarkLibrary ()
@property (nonatomic, strong) NSURL *baseDirectoryURL;
@property (nonatomic, strong) NSURL *watermarksDirURL;
@property (nonatomic, strong) NSURL *catalogFileURL;
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *watermarks;
@property (nonatomic, copy, nullable) NSString *activeWatermarkID;
@property (nonatomic, strong) NSLock *lock;
@end

@implementation WatermarkLibrary

+ (NSURL *)defaultBaseDirectoryURL {
    NSArray<NSURL *> *urls = [[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory
                                                                    inDomains:NSUserDomainMask];
    NSURL *appSupport = urls.firstObject ?: [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support"]];
    return [appSupport URLByAppendingPathComponent:@"WatermarkStudio" isDirectory:YES];
}

- (instancetype)initWithBaseDirectory:(NSURL *)baseDirectoryURL {
    self = [super init];
    if (self) {
        _baseDirectoryURL = baseDirectoryURL;
        _watermarksDirURL = [baseDirectoryURL URLByAppendingPathComponent:@"Watermarks" isDirectory:YES];
        _catalogFileURL = [baseDirectoryURL URLByAppendingPathComponent:@"library.json"];
        _watermarks = [NSMutableArray array];
        _lock = [[NSLock alloc] init];

        NSFileManager *fm = [NSFileManager defaultManager];
        [fm createDirectoryAtURL:_watermarksDirURL withIntermediateDirectories:YES attributes:nil error:nil];
        [self loadFromDisk];
    }
    return self;
}

// MARK: - SHA-256 Helper

+ (NSString *)sha256HexOfData:(NSData *)data {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return hex;
}

// MARK: - Persistence

- (void)loadFromDisk {
    [self.lock lock];
    @try {
        [self.watermarks removeAllObjects];
        self.activeWatermarkID = nil;

        NSData *data = [NSData dataWithContentsOfURL:self.catalogFileURL];
        if (!data) return;

        id obj = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil];
        if (![obj isKindOfClass:[NSDictionary class]]) return;

        NSFileManager *fm = [NSFileManager defaultManager];
        NSArray *rawList = obj[@"watermarks"];
        if ([rawList isKindOfClass:[NSArray class]]) {
            for (id item in rawList) {
                if (![item isKindOfClass:[NSDictionary class]]) continue;
                NSString *storedFile = item[@"storedFileName"];
                if (![storedFile isKindOfClass:[NSString class]] || storedFile.length == 0) continue;
                NSURL *fileURL = [self.watermarksDirURL URLByAppendingPathComponent:storedFile];
                if (![fm fileExistsAtPath:fileURL.path]) continue;

                NSMutableDictionary *entry = [item mutableCopy];
                if (![entry[@"presets"] isKindOfClass:[NSMutableArray class]]) {
                    entry[@"presets"] = [entry[@"presets"] isKindOfClass:[NSArray class]]
                        ? [entry[@"presets"] mutableCopy]
                        : [NSMutableArray array];
                } else {
                    NSMutableArray *cleanPresets = [NSMutableArray array];
                    for (id p in entry[@"presets"]) {
                        if ([p isKindOfClass:[NSDictionary class]]) {
                            [cleanPresets addObject:[p mutableCopy]];
                        }
                    }
                    entry[@"presets"] = cleanPresets;
                }
                [self.watermarks addObject:entry];
            }
        }

        NSString *savedActive = obj[@"activeWatermarkId"];
        if ([savedActive isKindOfClass:[NSString class]] && [self indexOfWatermarkIDLocked:savedActive] != NSNotFound) {
            self.activeWatermarkID = savedActive;
        } else if (self.watermarks.count > 0) {
            self.activeWatermarkID = self.watermarks.firstObject[@"id"];
        }
    } @finally {
        [self.lock unlock];
    }
}

- (void)saveToDiskLocked {
    NSMutableDictionary *root = [NSMutableDictionary dictionary];
    root[@"version"] = @1;
    root[@"watermarks"] = self.watermarks;
    if (self.activeWatermarkID) {
        root[@"activeWatermarkId"] = self.activeWatermarkID;
    }

    NSData *json = [NSJSONSerialization dataWithJSONObject:root
                                                   options:NSJSONWritingPrettyPrinted
                                                     error:nil];
    if (json) {
        [json writeToURL:self.catalogFileURL atomically:YES];
    }
}

- (NSUInteger)indexOfWatermarkIDLocked:(NSString *)wmID {
    if (!wmID) return NSNotFound;
    for (NSUInteger i = 0; i < self.watermarks.count; i++) {
        if ([self.watermarks[i][@"id"] isEqualToString:wmID]) {
            return i;
        }
    }
    return NSNotFound;
}

// MARK: - Watermark CRUD

- (nullable NSDictionary *)importWatermarkFromURL:(NSURL *)sourceURL
                                outAlreadyExisted:(BOOL * _Nullable)outExisted
                                            error:(NSError * _Nullable * _Nullable)outError {
    if (outExisted) *outExisted = NO;

    CGSize sz = WMInspectImagePixelSize(sourceURL);
    if (sz.width <= 0 || sz.height <= 0) {
        if (outError) {
            *outError = [NSError errorWithDomain:@"WatermarkStudio" code:2001 userInfo:@{
                NSLocalizedDescriptionKey: [NSString stringWithFormat:@"无法读取该图片作为水印：%@", sourceURL.lastPathComponent]
            }];
        }
        return nil;
    }

    NSError *readErr = nil;
    NSData *fileData = [NSData dataWithContentsOfURL:sourceURL options:0 error:&readErr];
    if (!fileData || fileData.length == 0) {
        if (outError) *outError = readErr;
        return nil;
    }

    NSString *hash = [WatermarkLibrary sha256HexOfData:fileData];

    [self.lock lock];
    @try {
        // Deduplicate by exact image file bytes
        for (NSMutableDictionary *existing in self.watermarks) {
            if ([existing[@"sha256"] isEqualToString:hash]) {
                self.activeWatermarkID = existing[@"id"];
                [self saveToDiskLocked];
                if (outExisted) *outExisted = YES;
                return [existing copy];
            }
        }

        NSString *wmID = [[NSUUID UUID] UUIDString];
        NSString *ext = sourceURL.pathExtension.lowercaseString;
        if (ext.length == 0) ext = @"png";
        NSString *storedFileName = [NSString stringWithFormat:@"%@.%@", wmID, ext];
        NSURL *destURL = [self.watermarksDirURL URLByAppendingPathComponent:storedFileName];

        NSError *writeErr = nil;
        if (![fileData writeToURL:destURL options:NSDataWritingAtomic error:&writeErr]) {
            if (outError) *outError = writeErr;
            return nil;
        }

        NSString *baseName = [[sourceURL URLByDeletingPathExtension] lastPathComponent];
        if (baseName.length == 0) baseName = @"未命名水印";

        NSMutableDictionary *entry = [@{
            @"id": wmID,
            @"name": baseName,
            @"originalFileName": sourceURL.lastPathComponent ?: storedFileName,
            @"storedFileName": storedFileName,
            @"sha256": hash,
            @"width": @((NSInteger)sz.width),
            @"height": @((NSInteger)sz.height),
            @"createdAt": @((NSInteger)[[NSDate date] timeIntervalSince1970]),
            @"presets": [NSMutableArray array]
        } mutableCopy];

        [self.watermarks insertObject:entry atIndex:0];
        self.activeWatermarkID = wmID;
        [self saveToDiskLocked];
        return [entry copy];
    } @finally {
        [self.lock unlock];
    }
}

- (BOOL)selectWatermarkByID:(nullable NSString *)watermarkID {
    [self.lock lock];
    @try {
        if (!watermarkID || watermarkID.length == 0) {
            self.activeWatermarkID = nil;
            [self saveToDiskLocked];
            return YES;
        }
        if ([self indexOfWatermarkIDLocked:watermarkID] == NSNotFound) {
            return NO;
        }
        self.activeWatermarkID = watermarkID;
        [self saveToDiskLocked];
        return YES;
    } @finally {
        [self.lock unlock];
    }
}

- (BOOL)renameWatermarkByID:(NSString *)watermarkID newName:(NSString *)newName {
    NSString *trimmed = [newName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) return NO;

    [self.lock lock];
    @try {
        NSUInteger idx = [self indexOfWatermarkIDLocked:watermarkID];
        if (idx == NSNotFound) return NO;
        self.watermarks[idx][@"name"] = trimmed;
        [self saveToDiskLocked];
        return YES;
    } @finally {
        [self.lock unlock];
    }
}

- (BOOL)deleteWatermarkByID:(NSString *)watermarkID {
    [self.lock lock];
    @try {
        NSUInteger idx = [self indexOfWatermarkIDLocked:watermarkID];
        if (idx == NSNotFound) return NO;

        NSString *storedFile = self.watermarks[idx][@"storedFileName"];
        if ([storedFile isKindOfClass:[NSString class]] && storedFile.length > 0) {
            NSURL *fileURL = [self.watermarksDirURL URLByAppendingPathComponent:storedFile];
            [[NSFileManager defaultManager] removeItemAtURL:fileURL error:nil];
        }

        [self.watermarks removeObjectAtIndex:idx];

        if ([self.activeWatermarkID isEqualToString:watermarkID]) {
            if (self.watermarks.count > 0) {
                NSUInteger nextIdx = MIN(idx, self.watermarks.count - 1);
                self.activeWatermarkID = self.watermarks[nextIdx][@"id"];
            } else {
                self.activeWatermarkID = nil;
            }
        }
        [self saveToDiskLocked];
        return YES;
    } @finally {
        [self.lock unlock];
    }
}

// MARK: - Per-Watermark Position Presets CRUD

- (nullable NSDictionary *)savePresetForWatermarkID:(NSString *)watermarkID
                                         presetData:(NSDictionary *)presetData {
    [self.lock lock];
    @try {
        NSUInteger idx = [self indexOfWatermarkIDLocked:watermarkID];
        if (idx == NSNotFound) return nil;

        NSMutableDictionary *wm = self.watermarks[idx];
        NSMutableArray<NSMutableDictionary *> *presets = wm[@"presets"];
        if (![presets isKindOfClass:[NSMutableArray class]]) {
            presets = [NSMutableArray array];
            wm[@"presets"] = presets;
        }

        NSString *presetID = presetData[@"id"];
        if (![presetID isKindOfClass:[NSString class]] || presetID.length == 0) {
            presetID = [[NSUUID UUID] UUIDString];
        }

        NSString *rawName = [presetData[@"name"] isKindOfClass:[NSString class]] ? presetData[@"name"] : @"位置预设";
        NSString *trimmedName = [rawName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (trimmedName.length == 0) trimmedName = @"位置预设";

        NSString *mode = [presetData[@"mode"] isEqualToString:@"custom"] ? @"custom" : @"anchor";
        NSString *anchor = [presetData[@"anchor"] isKindOfClass:[NSString class]] ? presetData[@"anchor"] : @"bottomRight";

        double marginRatio = [presetData[@"marginRatio"] isKindOfClass:[NSNumber class]] ? [presetData[@"marginRatio"] doubleValue] : 0.04;
        double cx = [presetData[@"centerXNorm"] isKindOfClass:[NSNumber class]] ? [presetData[@"centerXNorm"] doubleValue] : 0.85;
        double cy = [presetData[@"centerYNorm"] isKindOfClass:[NSNumber class]] ? [presetData[@"centerYNorm"] doubleValue] : 0.90;
        double scale = [presetData[@"scale"] isKindOfClass:[NSNumber class]] ? [presetData[@"scale"] doubleValue] : 0.24;
        double opacity = [presetData[@"opacity"] isKindOfClass:[NSNumber class]] ? [presetData[@"opacity"] doubleValue] : 0.85;

        NSMutableDictionary *cleanPreset = [@{
            @"id": presetID,
            @"name": trimmedName,
            @"mode": mode,
            @"anchor": anchor,
            @"marginRatio": @(marginRatio),
            @"centerXNorm": @(cx),
            @"centerYNorm": @(cy),
            @"scale": @(scale),
            @"opacity": @(opacity)
        } mutableCopy];

        NSUInteger existingIdx = NSNotFound;
        for (NSUInteger i = 0; i < presets.count; i++) {
            if ([presets[i][@"id"] isEqualToString:presetID]) {
                existingIdx = i;
                break;
            }
        }

        if (existingIdx != NSNotFound) {
            presets[existingIdx] = cleanPreset;
        } else {
            [presets addObject:cleanPreset];
        }

        wm[@"lastUsedPresetId"] = presetID;
        [self saveToDiskLocked];
        return [cleanPreset copy];
    } @finally {
        [self.lock unlock];
    }
}

- (BOOL)renamePresetForWatermarkID:(NSString *)watermarkID
                          presetID:(NSString *)presetID
                           newName:(NSString *)newName {
    NSString *trimmed = [newName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) return NO;

    [self.lock lock];
    @try {
        NSUInteger idx = [self indexOfWatermarkIDLocked:watermarkID];
        if (idx == NSNotFound) return NO;
        NSMutableArray<NSMutableDictionary *> *presets = self.watermarks[idx][@"presets"];
        for (NSMutableDictionary *p in presets) {
            if ([p[@"id"] isEqualToString:presetID]) {
                p[@"name"] = trimmed;
                [self saveToDiskLocked];
                return YES;
            }
        }
        return NO;
    } @finally {
        [self.lock unlock];
    }
}

- (BOOL)deletePresetForWatermarkID:(NSString *)watermarkID
                          presetID:(NSString *)presetID {
    [self.lock lock];
    @try {
        NSUInteger idx = [self indexOfWatermarkIDLocked:watermarkID];
        if (idx == NSNotFound) return NO;
        NSMutableDictionary *wm = self.watermarks[idx];
        NSMutableArray<NSMutableDictionary *> *presets = wm[@"presets"];
        for (NSUInteger i = 0; i < presets.count; i++) {
            if ([presets[i][@"id"] isEqualToString:presetID]) {
                [presets removeObjectAtIndex:i];
                if ([wm[@"lastUsedPresetId"] isEqualToString:presetID]) {
                    [wm removeObjectForKey:@"lastUsedPresetId"];
                }
                [self saveToDiskLocked];
                return YES;
            }
        }
        return NO;
    } @finally {
        [self.lock unlock];
    }
}

- (BOOL)setLastUsedPresetID:(nullable NSString *)presetID
             forWatermarkID:(NSString *)watermarkID {
    [self.lock lock];
    @try {
        NSUInteger idx = [self indexOfWatermarkIDLocked:watermarkID];
        if (idx == NSNotFound) return NO;
        if (presetID && presetID.length > 0) {
            self.watermarks[idx][@"lastUsedPresetId"] = presetID;
        } else {
            [self.watermarks[idx] removeObjectForKey:@"lastUsedPresetId"];
        }
        [self saveToDiskLocked];
        return YES;
    } @finally {
        [self.lock unlock];
    }
}

// MARK: - Queries

- (nullable NSURL *)fileURLForWatermarkID:(NSString *)watermarkID {
    [self.lock lock];
    @try {
        NSUInteger idx = [self indexOfWatermarkIDLocked:watermarkID];
        if (idx == NSNotFound) return nil;
        NSString *storedFile = self.watermarks[idx][@"storedFileName"];
        if (![storedFile isKindOfClass:[NSString class]] || storedFile.length == 0) return nil;
        return [self.watermarksDirURL URLByAppendingPathComponent:storedFile];
    } @finally {
        [self.lock unlock];
    }
}

- (nullable NSURL *)activeWatermarkFileURL {
    [self.lock lock];
    NSString *activeID = self.activeWatermarkID;
    [self.lock unlock];
    if (!activeID) return nil;
    return [self fileURLForWatermarkID:activeID];
}

- (nullable NSDictionary *)entryForWatermarkID:(NSString *)watermarkID {
    [self.lock lock];
    @try {
        NSUInteger idx = [self indexOfWatermarkIDLocked:watermarkID];
        if (idx == NSNotFound) return nil;
        return [self.watermarks[idx] copy];
    } @finally {
        [self.lock unlock];
    }
}

- (NSDictionary *)serializedState {
    [self.lock lock];
    @try {
        NSMutableArray *list = [NSMutableArray arrayWithCapacity:self.watermarks.count];
        for (NSDictionary *entry in self.watermarks) {
            NSMutableDictionary *copy = [entry mutableCopy];
            NSArray *presets = entry[@"presets"];
            if ([presets isKindOfClass:[NSArray class]]) {
                NSMutableArray *presetCopies = [NSMutableArray arrayWithCapacity:presets.count];
                for (NSDictionary *p in presets) {
                    [presetCopies addObject:[p copy]];
                }
                copy[@"presets"] = presetCopies;
            }
            [list addObject:copy];
        }
        NSMutableDictionary *result = [NSMutableDictionary dictionary];
        result[@"watermarks"] = list;
        if (self.activeWatermarkID) {
            result[@"activeWatermarkId"] = self.activeWatermarkID;
        }
        return result;
    } @finally {
        [self.lock unlock];
    }
}

@end

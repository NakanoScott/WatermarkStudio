#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface WatermarkLibrary : NSObject

@property (nonatomic, readonly) NSURL *baseDirectoryURL;
@property (nonatomic, readonly, nullable) NSString *activeWatermarkID;

+ (NSURL *)defaultBaseDirectoryURL;
- (instancetype)initWithBaseDirectory:(NSURL *)baseDirectoryURL;

/// Imports a watermark image into persistent storage (deduplicating by SHA-256).
- (nullable NSDictionary *)importWatermarkFromURL:(NSURL *)sourceURL
                                outAlreadyExisted:(BOOL * _Nullable)outExisted
                                            error:(NSError * _Nullable * _Nullable)outError;

- (BOOL)selectWatermarkByID:(nullable NSString *)watermarkID;
- (BOOL)renameWatermarkByID:(NSString *)watermarkID newName:(NSString *)newName;
- (BOOL)deleteWatermarkByID:(NSString *)watermarkID;

/// Creates or updates a position preset belonging to a specific watermark.
- (nullable NSDictionary *)savePresetForWatermarkID:(NSString *)watermarkID
                                         presetData:(NSDictionary *)presetData;
- (BOOL)renamePresetForWatermarkID:(NSString *)watermarkID
                          presetID:(NSString *)presetID
                           newName:(NSString *)newName;
- (BOOL)deletePresetForWatermarkID:(NSString *)watermarkID
                          presetID:(NSString *)presetID;
- (BOOL)setLastUsedPresetID:(nullable NSString *)presetID
             forWatermarkID:(NSString *)watermarkID;

- (nullable NSURL *)fileURLForWatermarkID:(NSString *)watermarkID;
- (nullable NSURL *)activeWatermarkFileURL;
- (nullable NSDictionary *)entryForWatermarkID:(NSString *)watermarkID;

/// JSON-serializable state snapshot for UI.
- (NSDictionary *)serializedState;

@end

NS_ASSUME_NONNULL_END

#import <Foundation/Foundation.h>
#import <WebKit/WebKit.h>

@class WatermarkLibrary;

NS_ASSUME_NONNULL_BEGIN

@interface PhotoSchemeHandler : NSObject <WKURLSchemeHandler>

@property (nonatomic, weak, nullable) WatermarkLibrary *watermarkLibrary;

- (void)registerPhotoURL:(NSURL *)url forID:(NSString *)photoID;
- (void)removePhotoForID:(NSString *)photoID;
- (void)clearAllPhotos;
- (nullable NSURL *)photoURLForID:(NSString *)photoID;

@end

NS_ASSUME_NONNULL_END

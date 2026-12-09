#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, WMQualityTier) {
    WMQualityTierLosslessPNG  = 0,
    WMQualityTierUltraJPEG    = 1, // 98%
    WMQualityTierHighJPEG     = 2, // 90%
    WMQualityTierStandardJPEG = 3, // 82%
    WMQualityTierCompactJPEG  = 4  // 68%
};

typedef struct {
    BOOL hasCustomPosition;
    CGFloat centerXNorm;
    CGFloat centerYNorm;
    /// > 0 overrides global scale independently; <= 0 inherits global scale
    CGFloat scale;
    /// >= 0 overrides global opacity independently; < 0 inherits global opacity
    CGFloat opacity;
} WMPlacementSpec;

typedef struct {
    NSInteger anchorCol; // 0=left, 1=center, 2=right
    NSInteger anchorRow; // 0=top, 1=middle, 2=bottom
    CGFloat marginRatio;
    CGFloat scale;
    CGFloat opacity;
    BOOL hasCustomCenter;
    CGFloat customCenterXNorm;
    CGFloat customCenterYNorm;
} WMGlobalSettings;

typedef struct {
    WMQualityTier qualityTier;
    /// If YES, automatically matches original JPEG size & high visual fidelity without unnecessary bloat
    BOOL autoMatchOriginalSize;
    /// If > 0 (and !autoMatchOriginalSize), exports JPEG via binary search <= targetFileSizeBytes
    NSUInteger targetFileSizeBytes;
    /// If > 0, downscales total pixels so width * height <= maxMegapixels * 1,000,000 (never upscales)
    double maxMegapixels;
    BOOL overwriteExisting;
} WMExportOptions;

/// Supported image file extensions (lowercase).
NSSet<NSString *> *WMSupportedImageExtensions(void);

/// Inspects upright pixel size (accounting for EXIF orientation 5..8) without full decode.
CGSize WMInspectImagePixelSize(NSURL *url);

/// Generates an upright JPEG thumbnail/preview data bounded by maxPixelSize.
NSData * _Nullable WMGenerateThumbnailJPEGData(NSURL *url, NSInteger maxPixelSize, CGFloat jpegQuality);

/// Loads an upright CGImage (accounting for EXIF orientation) for watermark or export.
CGImageRef _Nullable WMCreateUprightCGImageFromURL(NSURL *url) CF_RETURNS_RETAINED;

/// Computes target export dimensions given optional maxMegapixels (never upscales).
CGSize WMComputeTargetExportSizeForMegapixels(CGSize originalSize, double maxMegapixels);

/// Computes watermark rect in top-left origin coordinate space for any imageSize.
CGRect WMComputeWatermarkTopLeftRect(CGSize imageSize,
                                     CGSize watermarkSize,
                                     WMGlobalSettings globalSettings,
                                     WMPlacementSpec overrideSpec,
                                     CGFloat * _Nullable outOpacity);

/// Resolves output file URL with suffix, extension, and conflict handling.
NSURL *WMResolveOutputFileURL(NSURL *sourceURL,
                              NSURL *outputFolderURL,
                              NSString *filenameSuffix,
                              WMQualityTier qualityTier,
                              BOOL forceJPEGOutput,
                              BOOL overwriteExisting);

/// Renders full-resolution watermarked image and writes it to destinationURL.
/// Optionally outputs the final written byte size in outWrittenBytes.
BOOL WMRenderAndExportImage(NSURL *sourceURL,
                            NSURL *destinationURL,
                            CGImageRef watermarkImage,
                            WMGlobalSettings globalSettings,
                            WMPlacementSpec overrideSpec,
                            WMExportOptions exportOptions,
                            NSUInteger * _Nullable outWrittenBytes,
                            NSError * _Nullable * _Nullable outError);

/// Parses anchor string ("topLeft", "bottomRight", etc.) into row/col (0..2).
void WMParseAnchorName(NSString * _Nullable anchorName, NSInteger *outRow, NSInteger *outCol);

/// Parses quality tier string ("losslessPNG", "ultraJPEG", "highJPEG", "standardJPEG", "compactJPEG").
WMQualityTier WMParseQualityTier(NSString * _Nullable tierName);

NS_ASSUME_NONNULL_END

#import "ImageEngine.h"
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <math.h>

static CIContext *WMSharedCIContext(void) {
    static CIContext *ctx = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        CGColorSpaceRef workingCS = CGColorSpaceCreateWithName(kCGColorSpaceExtendedSRGB);
        NSDictionary *opts = @{
            kCIContextWorkingColorSpace: (__bridge id)workingCS,
            kCIContextHighQualityDownsample: @YES
        };
        ctx = [CIContext contextWithOptions:opts];
        if (workingCS) CGColorSpaceRelease(workingCS);
    });
    return ctx;
}

static CGFloat WMClamp(CGFloat v, CGFloat lo, CGFloat hi) {
    return MAX(lo, MIN(hi, v));
}

NSSet<NSString *> *WMSupportedImageExtensions(void) {
    static NSSet<NSString *> *exts = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        exts = [NSSet setWithArray:@[
            @"jpg", @"jpeg", @"png", @"heic", @"heif", @"tif", @"tiff", @"webp", @"bmp"
        ]];
    });
    return exts;
}

void WMParseAnchorName(NSString * _Nullable anchorName, NSInteger *outRow, NSInteger *outCol) {
    NSInteger r = 2, c = 2; // default bottomRight
    if ([anchorName isEqualToString:@"topLeft"])           { r = 0; c = 0; }
    else if ([anchorName isEqualToString:@"topCenter"])    { r = 0; c = 1; }
    else if ([anchorName isEqualToString:@"topRight"])     { r = 0; c = 2; }
    else if ([anchorName isEqualToString:@"middleLeft"])   { r = 1; c = 0; }
    else if ([anchorName isEqualToString:@"center"])       { r = 1; c = 1; }
    else if ([anchorName isEqualToString:@"middleRight"])  { r = 1; c = 2; }
    else if ([anchorName isEqualToString:@"bottomLeft"])   { r = 2; c = 0; }
    else if ([anchorName isEqualToString:@"bottomCenter"]) { r = 2; c = 1; }
    else if ([anchorName isEqualToString:@"bottomRight"])  { r = 2; c = 2; }
    if (outRow) *outRow = r;
    if (outCol) *outCol = c;
}

WMQualityTier WMParseQualityTier(NSString * _Nullable tierName) {
    if ([tierName isEqualToString:@"losslessPNG"])  return WMQualityTierLosslessPNG;
    if ([tierName isEqualToString:@"ultraJPEG"])    return WMQualityTierUltraJPEG;
    if ([tierName isEqualToString:@"highJPEG"])     return WMQualityTierHighJPEG;
    if ([tierName isEqualToString:@"standardJPEG"]) return WMQualityTierStandardJPEG;
    if ([tierName isEqualToString:@"compactJPEG"])  return WMQualityTierCompactJPEG;
    return WMQualityTierHighJPEG;
}

static CGFloat WMJPEGQualityForTier(WMQualityTier tier) {
    switch (tier) {
        case WMQualityTierLosslessPNG:  return 1.0;
        case WMQualityTierUltraJPEG:    return 0.98;
        case WMQualityTierHighJPEG:     return 0.90;
        case WMQualityTierStandardJPEG: return 0.82;
        case WMQualityTierCompactJPEG:  return 0.68;
    }
}

static NSString *WMFileExtensionForExport(WMQualityTier tier, BOOL forceJPEGOutput) {
    if (forceJPEGOutput) return @"jpg";
    return (tier == WMQualityTierLosslessPNG) ? @"png" : @"jpg";
}

static CGColorSpaceRef WMResolveOutputColorSpace(CGImageRef image) CF_RETURNS_RETAINED {
    CGColorSpaceRef cs = CGImageGetColorSpace(image);
    if (cs && CGColorSpaceGetModel(cs) == kCGColorSpaceModelRGB && CGColorSpaceSupportsOutput(cs)) {
        return CGColorSpaceRetain(cs);
    }
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (srgb) return srgb;
    return CGColorSpaceCreateDeviceRGB();
}

static CGImageRef _Nullable WMApplyExifOrientationIfNeeded(CGImageRef rawImage, uint32_t orientation) CF_RETURNS_RETAINED {
    if (orientation <= 1 || orientation > 8) {
        return CGImageRetain(rawImage);
    }
    @autoreleasepool {
        CIImage *ci = [[CIImage imageWithCGImage:rawImage] imageByApplyingOrientation:(int)orientation];
        CGColorSpaceRef cs = WMResolveOutputColorSpace(rawImage);
        CGImageRef rendered = [WMSharedCIContext() createCGImage:ci
                                                        fromRect:ci.extent
                                                          format:kCIFormatRGBA8
                                                      colorSpace:cs];
        CGColorSpaceRelease(cs);
        if (rendered) {
            return rendered;
        }
        return CGImageRetain(rawImage);
    }
}

CGSize WMInspectImagePixelSize(NSURL *url) {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!source) return CGSizeZero;

    CFDictionaryRef propsRef = CGImageSourceCopyPropertiesAtIndex(source, 0, NULL);
    CFRelease(source);
    if (!propsRef) return CGSizeZero;

    NSDictionary *props = (__bridge_transfer NSDictionary *)propsRef;
    NSNumber *wNum = props[(__bridge NSString *)kCGImagePropertyPixelWidth];
    NSNumber *hNum = props[(__bridge NSString *)kCGImagePropertyPixelHeight];
    if (!wNum || !hNum) return CGSizeZero;

    CGFloat w = wNum.doubleValue;
    CGFloat h = hNum.doubleValue;
    if (w <= 0 || h <= 0) return CGSizeZero;

    NSNumber *oriNum = props[(__bridge NSString *)kCGImagePropertyOrientation];
    uint32_t ori = oriNum ? oriNum.unsignedIntValue : 1;
    if (ori >= 5 && ori <= 8) {
        return CGSizeMake(h, w);
    }
    return CGSizeMake(w, h);
}

NSData * _Nullable WMGenerateThumbnailJPEGData(NSURL *url, NSInteger maxPixelSize, CGFloat jpegQuality) {
    @autoreleasepool {
        CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
        if (!source) return nil;

        NSDictionary *thumbOpts = @{
            (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
            (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
            (__bridge NSString *)kCGImageSourceShouldCacheImmediately: @YES,
            (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @(MAX(64, maxPixelSize))
        };
        CGImageRef thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)thumbOpts);
        CFRelease(source);
        if (!thumb) return nil;

        NSMutableData *outData = [NSMutableData data];
        CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)outData,
                                                                      (__bridge CFStringRef)UTTypeJPEG.identifier,
                                                                      1,
                                                                      NULL);
        if (!dest) {
            CGImageRelease(thumb);
            return nil;
        }
        NSDictionary *encodeOpts = @{
            (__bridge NSString *)kCGImageDestinationLossyCompressionQuality: @(jpegQuality)
        };
        CGImageDestinationAddImage(dest, thumb, (__bridge CFDictionaryRef)encodeOpts);
        BOOL ok = CGImageDestinationFinalize(dest);
        CFRelease(dest);
        CGImageRelease(thumb);
        return ok ? outData : nil;
    }
}

CGImageRef _Nullable WMCreateUprightCGImageFromURL(NSURL *url) {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!source) return NULL;

    CFDictionaryRef propsRef = CGImageSourceCopyPropertiesAtIndex(source, 0, NULL);
    NSDictionary *props = (__bridge_transfer NSDictionary *)propsRef;
    uint32_t ori = props[(__bridge NSString *)kCGImagePropertyOrientation]
        ? [props[(__bridge NSString *)kCGImagePropertyOrientation] unsignedIntValue]
        : 1;

    NSDictionary *decodeOpts = @{
        (__bridge NSString *)kCGImageSourceShouldCache: @NO
    };
    CGImageRef raw = CGImageSourceCreateImageAtIndex(source, 0, (__bridge CFDictionaryRef)decodeOpts);
    CFRelease(source);
    if (!raw) return NULL;

    CGImageRef upright = WMApplyExifOrientationIfNeeded(raw, ori);
    CGImageRelease(raw);
    return upright;
}

CGSize WMComputeTargetExportSizeForMegapixels(CGSize originalSize, double maxMegapixels) {
    if (originalSize.width <= 0 || originalSize.height <= 0) return originalSize;
    double origW = round(originalSize.width);
    double origH = round(originalSize.height);
    if (maxMegapixels <= 0.0 || isnan(maxMegapixels) || isinf(maxMegapixels)) {
        return CGSizeMake(origW, origH);
    }

    double maxPixels = maxMegapixels * 1000000.0;
    double origPixels = origW * origH;
    // Never upscale images whose pixel count is already within the MP cap
    if (origPixels <= maxPixels) {
        return CGSizeMake(origW, origH);
    }

    double ratio = sqrt(maxPixels / origPixels);
    double newW = MAX(1.0, round(origW * ratio));
    double newH = MAX(1.0, round(origH * ratio));
    return CGSizeMake(newW, newH);
}

CGRect WMComputeWatermarkTopLeftRect(CGSize imageSize,
                                     CGSize watermarkSize,
                                     WMGlobalSettings globalSettings,
                                     WMPlacementSpec overrideSpec,
                                     CGFloat * _Nullable outOpacity) {
    if (imageSize.width <= 0 || imageSize.height <= 0 ||
        watermarkSize.width <= 0 || watermarkSize.height <= 0) {
        if (outOpacity) *outOpacity = globalSettings.opacity;
        return CGRectZero;
    }

    // Scale & opacity can be overridden completely independently of position!
    CGFloat effScale = (overrideSpec.scale > 0.0) ? overrideSpec.scale : globalSettings.scale;
    effScale = WMClamp(effScale, 0.02, 1.5);

    CGFloat effOpacity = (overrideSpec.opacity >= 0.0) ? overrideSpec.opacity : globalSettings.opacity;
    effOpacity = WMClamp(effOpacity, 0.0, 1.0);
    if (outOpacity) *outOpacity = effOpacity;

    CGFloat shortEdge = MIN(imageSize.width, imageSize.height);
    CGFloat wmW = MAX(1.0, shortEdge * effScale);
    CGFloat wmH = MAX(1.0, wmW * (watermarkSize.height / watermarkSize.width));

    CGFloat centerXNorm = 0.5;
    CGFloat centerYNorm = 0.5;

    if (overrideSpec.hasCustomPosition) {
        centerXNorm = overrideSpec.centerXNorm;
        centerYNorm = overrideSpec.centerYNorm;
    } else if (globalSettings.hasCustomCenter) {
        centerXNorm = globalSettings.customCenterXNorm;
        centerYNorm = globalSettings.customCenterYNorm;
    } else {
        CGFloat margin = shortEdge * WMClamp(globalSettings.marginRatio, 0.0, 0.35);
        CGFloat originX = 0.0;
        if (globalSettings.anchorCol == 0) {
            originX = margin;
        } else if (globalSettings.anchorCol == 1) {
            originX = (imageSize.width - wmW) / 2.0;
        } else {
            originX = imageSize.width - margin - wmW;
        }

        CGFloat originY = 0.0;
        if (globalSettings.anchorRow == 0) {
            originY = margin;
        } else if (globalSettings.anchorRow == 1) {
            originY = (imageSize.height - wmH) / 2.0;
        } else {
            originY = imageSize.height - margin - wmH;
        }

        centerXNorm = (originX + wmW / 2.0) / imageSize.width;
        centerYNorm = (originY + wmH / 2.0) / imageSize.height;
    }

    CGFloat centerX = centerXNorm * imageSize.width;
    CGFloat centerY = centerYNorm * imageSize.height;
    return CGRectMake(centerX - wmW / 2.0, centerY - wmH / 2.0, wmW, wmH);
}

NSURL *WMResolveOutputFileURL(NSURL *sourceURL,
                              NSURL *outputFolderURL,
                              NSString *filenameSuffix,
                              WMQualityTier qualityTier,
                              BOOL forceJPEGOutput,
                              BOOL overwriteExisting) {
    NSString *baseName = [[sourceURL URLByDeletingPathExtension] lastPathComponent];
    NSString *suffix = filenameSuffix ?: @"";
    NSString *ext = WMFileExtensionForExport(qualityTier, forceJPEGOutput);
    NSString *initialName = [NSString stringWithFormat:@"%@%@.%@", baseName, suffix, ext];
    NSURL *initialURL = [outputFolderURL URLByAppendingPathComponent:initialName];

    NSFileManager *fm = [NSFileManager defaultManager];
    if (overwriteExisting || ![fm fileExistsAtPath:initialURL.path]) {
        return initialURL;
    }

    for (NSInteger i = 1; i < 10000; i++) {
        NSString *candidateName = [NSString stringWithFormat:@"%@%@_%ld.%@", baseName, suffix, (long)i, ext];
        NSURL *candidateURL = [outputFolderURL URLByAppendingPathComponent:candidateName];
        if (![fm fileExistsAtPath:candidateURL.path]) {
            return candidateURL;
        }
    }
    return initialURL;
}

// MARK: - In-Memory Image Encoding (Supports Lightroom-style Target File Size Binary Search)

static NSData * _Nullable WMEncodeImageData(CGImageRef image,
                                            NSString *utTypeID,
                                            NSDictionary *baseMeta,
                                            BOOL isJPEG,
                                            CGFloat jpegQuality) {
    @autoreleasepool {
        NSMutableData *data = [NSMutableData data];
        CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data,
                                                                      (__bridge CFStringRef)utTypeID,
                                                                      1,
                                                                      NULL);
        if (!dest) return nil;

        NSMutableDictionary *meta = [baseMeta mutableCopy];
        if (isJPEG) {
            meta[(__bridge NSString *)kCGImageDestinationLossyCompressionQuality] = @(WMClamp(jpegQuality, 0.05, 1.0));
        }

        CGImageDestinationAddImage(dest, image, (__bridge CFDictionaryRef)meta);
        BOOL ok = CGImageDestinationFinalize(dest);
        CFRelease(dest);
        return ok ? data : nil;
    }
}

static NSData * _Nullable WMEncodeJPEGToTargetBytes(CGImageRef image,
                                                    NSDictionary *baseMeta,
                                                    NSUInteger targetBytes) {
    NSString *jpegUTI = UTTypeJPEG.identifier;

    // 1. Try high quality first — if already under target size, done in 1 pass!
    NSData *highData = WMEncodeImageData(image, jpegUTI, baseMeta, YES, 0.96);
    if (!highData) return nil;
    if (highData.length <= targetBytes) {
        return highData;
    }

    // 2. Binary search JPEG quality to get as close as possible <= targetBytes
    CGFloat lo = 0.12;
    CGFloat hi = 0.96;
    NSData *bestFit = nil;

    for (int iter = 0; iter < 8; iter++) {
        CGFloat mid = (lo + hi) * 0.5;
        NSData *trial = WMEncodeImageData(image, jpegUTI, baseMeta, YES, mid);
        if (!trial) break;

        if (trial.length <= targetBytes) {
            bestFit = trial;
            lo = mid;
        } else {
            hi = mid;
        }
    }

    if (bestFit) {
        return bestFit;
    }

    // 3. Extreme fallback if even quality=0.12 exceeds a tiny target MB
    NSData *minData = WMEncodeImageData(image, jpegUTI, baseMeta, YES, 0.05);
    return minData ?: highData;
}

/// Smart Auto-Match JPEG encoder:
/// Preserves original visual fidelity (never drops below Q78) while automatically matching the
/// original JPEG's byte budget (scaled by pixel downscale ratio) to prevent pointless file bloat.
static NSData * _Nullable WMEncodeJPEGSmartAutoMatch(CGImageRef image,
                                                     NSDictionary *baseMeta,
                                                     NSURL *sourceURL,
                                                     CGSize origSize,
                                                     CGSize targetSize) {
    NSString *jpegUTI = UTTypeJPEG.identifier;
    NSString *ext = sourceURL.pathExtension.lowercaseString;
    BOOL sourceIsJPEG = ([ext isEqualToString:@"jpg"] || [ext isEqualToString:@"jpeg"]);

    // For non-JPEG sources (PNG/HEIC/TIFF/WebP), encode at crisp high-efficiency Q90
    if (!sourceIsJPEG) {
        return WMEncodeImageData(image, jpegUTI, baseMeta, YES, 0.90);
    }

    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:sourceURL.path error:nil];
    unsigned long long origFileBytes = [attrs fileSize];
    if (origFileBytes == 0) {
        return WMEncodeImageData(image, jpegUTI, baseMeta, YES, 0.90);
    }

    double origPixels = MAX(1.0, origSize.width * origSize.height);
    double targetPixels = MAX(1.0, targetSize.width * targetSize.height);
    double pixelRatio = MIN(1.0, targetPixels / origPixels);

    // Budget scales proportionally with resolution downscaling (+5% headroom for watermark detail)
    NSUInteger smartBudget = (NSUInteger)MAX(32768.0, llround((double)origFileBytes * pixelRatio * 1.05));

    // Start at visually near-lossless Q90 (compact & razor sharp)
    NSData *q90 = WMEncodeImageData(image, jpegUTI, baseMeta, YES, 0.90);
    if (!q90) return nil;

    if (q90.length <= smartBudget) {
        // If source had very generous bitrate (e.g. camera Q96-Q98), step up slightly to Q92 if still compact
        if ((double)q90.length < (double)smartBudget * 0.78) {
            NSData *q92 = WMEncodeImageData(image, jpegUTI, baseMeta, YES, 0.92);
            if (q92 && q92.length <= smartBudget) {
                return q92;
            }
        }
        return q90;
    }

    // Source JPEG was originally saved more compactly than Q90:
    // Binary search in [0.78, 0.90] so we match original file size WITHOUT degrading visual quality!
    CGFloat lo = 0.78;
    CGFloat hi = 0.90;
    NSData *bestFit = nil;

    for (int iter = 0; iter < 6; iter++) {
        CGFloat mid = (lo + hi) * 0.5;
        NSData *trial = WMEncodeImageData(image, jpegUTI, baseMeta, YES, mid);
        if (!trial) break;

        if (trial.length <= smartBudget) {
            bestFit = trial;
            lo = mid;
        } else {
            hi = mid;
        }
    }

    if (bestFit) {
        return bestFit;
    }

    // Floor at Q78 so we never visibly degrade original image quality
    NSData *q78 = WMEncodeImageData(image, jpegUTI, baseMeta, YES, 0.78);
    return q78 ?: q90;
}

BOOL WMRenderAndExportImage(NSURL *sourceURL,
                            NSURL *destinationURL,
                            CGImageRef watermarkImage,
                            WMGlobalSettings globalSettings,
                            WMPlacementSpec overrideSpec,
                            WMExportOptions exportOptions,
                            NSUInteger * _Nullable outWrittenBytes,
                            NSError * _Nullable * _Nullable outError) {
    @autoreleasepool {
        if (outWrittenBytes) *outWrittenBytes = 0;

        CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)sourceURL, NULL);
        if (!source) {
            if (outError) {
                *outError = [NSError errorWithDomain:@"WatermarkStudio" code:1001 userInfo:@{
                    NSLocalizedDescriptionKey: [NSString stringWithFormat:@"无法读取图片：%@", sourceURL.lastPathComponent]
                }];
            }
            return NO;
        }

        CFDictionaryRef srcPropsRef = CGImageSourceCopyPropertiesAtIndex(source, 0, NULL);
        NSDictionary *srcProps = (__bridge_transfer NSDictionary *)srcPropsRef ?: @{};
        uint32_t exifOri = srcProps[(__bridge NSString *)kCGImagePropertyOrientation]
            ? [srcProps[(__bridge NSString *)kCGImagePropertyOrientation] unsignedIntValue]
            : 1;

        NSDictionary *decodeOpts = @{ (__bridge NSString *)kCGImageSourceShouldCache: @NO };
        CGImageRef rawImage = CGImageSourceCreateImageAtIndex(source, 0, (__bridge CFDictionaryRef)decodeOpts);
        CFRelease(source);

        if (!rawImage) {
            if (outError) {
                *outError = [NSError errorWithDomain:@"WatermarkStudio" code:1002 userInfo:@{
                    NSLocalizedDescriptionKey: [NSString stringWithFormat:@"无法解码图片：%@", sourceURL.lastPathComponent]
                }];
            }
            return NO;
        }

        CGImageRef uprightBase = WMApplyExifOrientationIfNeeded(rawImage, exifOri);
        CGImageRelease(rawImage);
        if (!uprightBase) {
            if (outError) {
                *outError = [NSError errorWithDomain:@"WatermarkStudio" code:1003 userInfo:@{
                    NSLocalizedDescriptionKey: @"图像方向校正失败"
                }];
            }
            return NO;
        }

        CGSize origSize = CGSizeMake(CGImageGetWidth(uprightBase), CGImageGetHeight(uprightBase));
        CGSize targetSize = WMComputeTargetExportSizeForMegapixels(origSize, exportOptions.maxMegapixels);
        size_t targetW = (size_t)MAX(1.0, targetSize.width);
        size_t targetH = (size_t)MAX(1.0, targetSize.height);

        BOOL isAutoMatchMode = exportOptions.autoMatchOriginalSize;
        BOOL isTargetSizeMode = (!isAutoMatchMode && exportOptions.targetFileSizeBytes > 0);
        BOOL isPNG = (!isAutoMatchMode && !isTargetSizeMode && exportOptions.qualityTier == WMQualityTierLosslessPNG);

        CGColorSpaceRef outputCS = WMResolveOutputColorSpace(uprightBase);
        CGBitmapInfo bitmapInfo = isPNG
            ? (kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big)
            : (kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);

        CGContextRef ctx = CGBitmapContextCreate(NULL, targetW, targetH, 8, 0, outputCS, bitmapInfo);
        if (!ctx) {
            CGColorSpaceRelease(outputCS);
            CGImageRelease(uprightBase);
            if (outError) {
                *outError = [NSError errorWithDomain:@"WatermarkStudio" code:1004 userInfo:@{
                    NSLocalizedDescriptionKey: @"创建图像渲染上下文失败"
                }];
            }
            return NO;
        }

        CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
        CGContextSetAllowsAntialiasing(ctx, true);
        CGContextSetShouldAntialias(ctx, true);

        CGRect canvasRect = CGRectMake(0, 0, targetW, targetH);

        if (!isPNG) {
            CGFloat whiteComps[4] = { 1.0, 1.0, 1.0, 1.0 };
            CGColorRef whiteColor = CGColorCreate(outputCS, whiteComps);
            if (whiteColor) {
                CGContextSetFillColorWithColor(ctx, whiteColor);
                CGContextFillRect(ctx, canvasRect);
                CGColorRelease(whiteColor);
            }
        }

        CGContextDrawImage(ctx, canvasRect, uprightBase);

        CGSize wmSize = CGSizeMake(CGImageGetWidth(watermarkImage), CGImageGetHeight(watermarkImage));
        CGFloat wmOpacity = 1.0;
        CGRect topLeftRect = WMComputeWatermarkTopLeftRect(CGSizeMake(targetW, targetH),
                                                           wmSize,
                                                           globalSettings,
                                                           overrideSpec,
                                                           &wmOpacity);
        CGRect cgWmRect = CGRectMake(topLeftRect.origin.x,
                                     (CGFloat)targetH - topLeftRect.origin.y - topLeftRect.size.height,
                                     topLeftRect.size.width,
                                     topLeftRect.size.height);

        CGContextSaveGState(ctx);
        CGContextSetAlpha(ctx, wmOpacity);
        CGContextDrawImage(ctx, cgWmRect, watermarkImage);
        CGContextRestoreGState(ctx);

        CGImageRef finalImg = CGBitmapContextCreateImage(ctx);
        CGContextRelease(ctx);
        CGColorSpaceRelease(outputCS);
        CGImageRelease(uprightBase);

        if (!finalImg) {
            if (outError) {
                *outError = [NSError errorWithDomain:@"WatermarkStudio" code:1005 userInfo:@{
                    NSLocalizedDescriptionKey: @"合成最终图像失败"
                }];
            }
            return NO;
        }

        // Build clean metadata preserving EXIF/GPS/IPTC while resetting Orientation to 1
        NSMutableDictionary *meta = [NSMutableDictionary dictionary];
        NSDictionary *srcExif = srcProps[(__bridge NSString *)kCGImagePropertyExifDictionary];
        if ([srcExif isKindOfClass:[NSDictionary class]]) {
            NSMutableDictionary *exif = [srcExif mutableCopy];
            exif[(__bridge NSString *)kCGImagePropertyExifPixelXDimension] = @(targetW);
            exif[(__bridge NSString *)kCGImagePropertyExifPixelYDimension] = @(targetH);
            meta[(__bridge NSString *)kCGImagePropertyExifDictionary] = exif;
        }
        if (srcProps[(__bridge NSString *)kCGImagePropertyGPSDictionary]) {
            meta[(__bridge NSString *)kCGImagePropertyGPSDictionary] = srcProps[(__bridge NSString *)kCGImagePropertyGPSDictionary];
        }
        if (srcProps[(__bridge NSString *)kCGImagePropertyIPTCDictionary]) {
            meta[(__bridge NSString *)kCGImagePropertyIPTCDictionary] = srcProps[(__bridge NSString *)kCGImagePropertyIPTCDictionary];
        }
        NSDictionary *srcTiff = srcProps[(__bridge NSString *)kCGImagePropertyTIFFDictionary];
        if ([srcTiff isKindOfClass:[NSDictionary class]]) {
            NSMutableDictionary *tiff = [srcTiff mutableCopy];
            tiff[(__bridge NSString *)kCGImagePropertyTIFFOrientation] = @1;
            meta[(__bridge NSString *)kCGImagePropertyTIFFDictionary] = tiff;
        }

        meta[(__bridge NSString *)kCGImagePropertyOrientation] = @1;
        meta[(__bridge NSString *)kCGImagePropertyPixelWidth] = @(targetW);
        meta[(__bridge NSString *)kCGImagePropertyPixelHeight] = @(targetH);

        NSData *encodedData = nil;
        if (isAutoMatchMode) {
            encodedData = WMEncodeJPEGSmartAutoMatch(finalImg, meta, sourceURL, origSize, targetSize);
        } else if (isTargetSizeMode) {
            encodedData = WMEncodeJPEGToTargetBytes(finalImg, meta, exportOptions.targetFileSizeBytes);
        } else {
            NSString *utTypeID = isPNG ? UTTypePNG.identifier : UTTypeJPEG.identifier;
            encodedData = WMEncodeImageData(finalImg,
                                            utTypeID,
                                            meta,
                                            !isPNG,
                                            WMJPEGQualityForTier(exportOptions.qualityTier));
        }
        CGImageRelease(finalImg);

        if (!encodedData) {
            if (outError) {
                *outError = [NSError errorWithDomain:@"WatermarkStudio" code:1006 userInfo:@{
                    NSLocalizedDescriptionKey: [NSString stringWithFormat:@"编码图像失败：%@", destinationURL.lastPathComponent]
                }];
            }
            return NO;
        }

        NSError *writeErr = nil;
        BOOL wrote = [encodedData writeToURL:destinationURL options:NSDataWritingAtomic error:&writeErr];
        if (!wrote) {
            if (outError) {
                *outError = writeErr ?: [NSError errorWithDomain:@"WatermarkStudio" code:1007 userInfo:@{
                    NSLocalizedDescriptionKey: [NSString stringWithFormat:@"保存图片失败：%@", destinationURL.lastPathComponent]
                }];
            }
            return NO;
        }

        if (outWrittenBytes) *outWrittenBytes = encodedData.length;
        return YES;
    }
}

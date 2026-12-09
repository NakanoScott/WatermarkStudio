#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "../Sources/ImageEngine.h"
#import "../Sources/WatermarkLibrary.h"

static BOOL WriteSolidJPEG(NSURL *url, int w, int h, CGFloat r, CGFloat g, CGFloat b, int exifOrientation) {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, 0, cs, kCGImageAlphaNoneSkipLast);
    CGContextSetRGBFillColor(ctx, r, g, b, 1.0);
    CGContextFillRect(ctx, CGRectMake(0, 0, w, h));
    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);

    CGImageDestinationRef dest = CGImageDestinationCreateWithURL((__bridge CFURLRef)url,
                                                                 (__bridge CFStringRef)UTTypeJPEG.identifier,
                                                                 1, NULL);
    NSDictionary *meta = @{
        (__bridge NSString *)kCGImagePropertyOrientation: @(exifOrientation),
        (__bridge NSString *)kCGImageDestinationLossyCompressionQuality: @0.95
    };
    CGImageDestinationAddImage(dest, img, (__bridge CFDictionaryRef)meta);
    BOOL ok = CGImageDestinationFinalize(dest);
    CFRelease(dest);
    CGImageRelease(img);
    return ok;
}

static BOOL WriteHighEntropyNoiseJPEG(NSURL *url, int w, int h) {
    // Realistic photographic gradient + multi-frequency detail + mild texture (~2.2MB at Q96, ~250KB at Q20)
    uint8_t *buf = malloc((size_t)w * (size_t)h * 4);
    uint32_t seed = 0x12345678u;
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            seed = seed * 1664525u + 1013904223u;
            int grain = (int)((seed >> 24) % 28) - 14;
            double nx = (double)x / w;
            double ny = (double)y / h;
            int r = (int)(128 + 90 * sin(nx * 28.0 + ny * 11.0) + 30 * cos(nx * 90.0) + grain);
            int g = (int)(128 + 80 * cos(ny * 22.0 - nx * 17.0) + 35 * sin(ny * 75.0) + grain);
            int b = (int)(128 + 85 * sin((nx + ny) * 35.0) + grain);
            size_t idx = ((size_t)y * (size_t)w + (size_t)x) * 4;
            buf[idx + 0] = (uint8_t)MAX(0, MIN(255, r));
            buf[idx + 1] = (uint8_t)MAX(0, MIN(255, g));
            buf[idx + 2] = (uint8_t)MAX(0, MIN(255, b));
            buf[idx + 3] = 255;
        }
    }
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(buf, w, h, 8, (size_t)w * 4, cs,
                                             kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    free(buf);

    CGImageDestinationRef dest = CGImageDestinationCreateWithURL((__bridge CFURLRef)url,
                                                                 (__bridge CFStringRef)UTTypeJPEG.identifier,
                                                                 1, NULL);
    NSDictionary *meta = @{
        (__bridge NSString *)kCGImageDestinationLossyCompressionQuality: @0.98
    };
    CGImageDestinationAddImage(dest, img, (__bridge CFDictionaryRef)meta);
    BOOL ok = CGImageDestinationFinalize(dest);
    CFRelease(dest);
    CGImageRelease(img);
    return ok;
}

static BOOL WriteTransparentPNGWatermark(NSURL *url, int w, int h) {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, 0, cs, kCGImageAlphaPremultipliedLast);
    CGContextClearRect(ctx, CGRectMake(0, 0, w, h));
    CGContextSetRGBFillColor(ctx, 1.0, 0.0, 0.0, 1.0);
    CGContextFillRect(ctx, CGRectMake(w * 0.25, h * 0.25, w * 0.5, h * 0.5));
    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);

    CGImageDestinationRef dest = CGImageDestinationCreateWithURL((__bridge CFURLRef)url,
                                                                 (__bridge CFStringRef)UTTypePNG.identifier,
                                                                 1, NULL);
    CGImageDestinationAddImage(dest, img, NULL);
    BOOL ok = CGImageDestinationFinalize(dest);
    CFRelease(dest);
    CGImageRelease(img);
    return ok;
}

static void SamplePixelTopLeft(NSURL *url, int x, int y, uint8_t *outR, uint8_t *outG, uint8_t *outB) {
    CGImageRef img = WMCreateUprightCGImageFromURL(url);
    assert(img != NULL);
    size_t w = CGImageGetWidth(img);
    size_t h = CGImageGetHeight(img);
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    uint8_t *buf = calloc(w * h * 4, 1);
    CGContextRef ctx = CGBitmapContextCreate(buf, w, h, 8, w * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), img);
    size_t idx = ((size_t)y * w + (size_t)x) * 4;
    *outR = buf[idx + 0];
    *outG = buf[idx + 1];
    *outB = buf[idx + 2];
    free(buf);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    CGImageRelease(img);
}

int main(void) {
    @autoreleasepool {
        NSString *tmpDir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"WatermarkStudioTestV2"];
        NSFileManager *fm = [NSFileManager defaultManager];
        [fm removeItemAtPath:tmpDir error:nil];
        [fm createDirectoryAtPath:tmpDir withIntermediateDirectories:YES attributes:nil error:nil];

        NSURL *dirURL = [NSURL fileURLWithPath:tmpDir isDirectory:YES];
        NSURL *landscapeURL = [dirURL URLByAppendingPathComponent:@"landscape.jpg"];
        NSURL *portraitExif6URL = [dirURL URLByAppendingPathComponent:@"portrait_exif6.jpg"];
        NSURL *noiseURL = [dirURL URLByAppendingPathComponent:@"noise.jpg"];
        NSURL *wmURL = [dirURL URLByAppendingPathComponent:@"wm.png"];

        assert(WriteSolidJPEG(landscapeURL, 2400, 1600, 0.0, 0.2, 0.9, 1));
        assert(WriteSolidJPEG(portraitExif6URL, 1800, 1200, 0.0, 0.2, 0.9, 6));
        assert(WriteHighEntropyNoiseJPEG(noiseURL, 2000, 1500));
        assert(WriteTransparentPNGWatermark(wmURL, 400, 200));

        // 1. Verify MP calculation math: 45MP (8256x5504) -> 24MP exact 6000x4000; 12MP -> stays 4000x3000 (never upscales!)
        CGSize mp24From45 = WMComputeTargetExportSizeForMegapixels(CGSizeMake(8256, 5504), 24.0);
        assert(mp24From45.width == 6000 && mp24From45.height == 4000);
        CGSize mp24From12 = WMComputeTargetExportSizeForMegapixels(CGSizeMake(4000, 3000), 24.0);
        assert(mp24From12.width == 4000 && mp24From12.height == 3000);
        CGSize mp2From4 = WMComputeTargetExportSizeForMegapixels(CGSizeMake(2400, 1600), 1.5);
        assert(mp2From4.width * mp2From4.height <= 1510000 && mp2From4.width < 2400);
        printf("[PASS] MP resolution cap math verified (8256x5504 -> 6000x4000 @24MP; 12MP never upscaled)\n");

        // 2. Verify EXIF orientation-aware size inspection
        CGSize sPort = WMInspectImagePixelSize(portraitExif6URL);
        assert(sPort.width == 1200 && sPort.height == 1800);
        printf("[PASS] EXIF orientation-aware pixel size inspection (portrait 1200x1800)\n");

        CGImageRef wmImg = WMCreateUprightCGImageFromURL(wmURL);
        assert(wmImg != NULL);

        WMGlobalSettings global = {
            .anchorCol = 2,
            .anchorRow = 2,
            .marginRatio = 0.05,
            .scale = 0.20,
            .opacity = 1.0,
            .hasCustomCenter = NO,
            .customCenterXNorm = 0.5,
            .customCenterYNorm = 0.5
        };
        WMPlacementSpec noOverride = { NO, 0.5, 0.5, -1.0, -1.0 };

        // 3. Test MP downscale + PNG transparency + bottom-right placement
        NSURL *outMP = [dirURL URLByAppendingPathComponent:@"out_1mp.jpg"];
        WMExportOptions optMP = {
            .qualityTier = WMQualityTierHighJPEG,
            .targetFileSizeBytes = 0,
            .maxMegapixels = 1.0, // 2400x1600 (3.84MP) -> 1225x816 (~1.0MP)
            .overwriteExisting = YES
        };
        NSUInteger writtenBytes = 0;
        NSError *err = nil;
        assert(WMRenderAndExportImage(landscapeURL, outMP, wmImg, global, noOverride, optMP, &writtenBytes, &err));
        assert(writtenBytes > 0);
        CGSize outMPSize = WMInspectImagePixelSize(outMP);
        assert(outMPSize.width == 1225 && outMPSize.height == 816);

        CGRect expectedRect = WMComputeWatermarkTopLeftRect(outMPSize, CGSizeMake(400, 200), global, noOverride, NULL);
        uint8_t r=0, g=0, b=0;
        SamplePixelTopLeft(outMP, (int)CGRectGetMidX(expectedRect), (int)CGRectGetMidY(expectedRect), &r, &g, &b);
        assert(r > 200 && b < 40);
        SamplePixelTopLeft(outMP, (int)(expectedRect.origin.x + 3), (int)(expectedRect.origin.y + 3), &r, &g, &b);
        assert(b > 180 && r < 40);
        printf("[PASS] MP downscaling (3.84MP -> 1.0MP), PNG alpha transparency, and bottom-right placement\n");

        // 4. Test Independent Per-Photo Scale Override (NO position override -> stays bottom-right with independent scale=0.50!)
        WMPlacementSpec independentScaleOnly = { NO, 0.5, 0.5, 0.50, -1.0 };
        CGRect rectGlobal = WMComputeWatermarkTopLeftRect(CGSizeMake(2400, 1600), CGSizeMake(400, 200), global, noOverride, NULL);
        CGRect rectIndep  = WMComputeWatermarkTopLeftRect(CGSizeMake(2400, 1600), CGSizeMake(400, 200), global, independentScaleOnly, NULL);
        // Global scale 0.20 => width = 1600*0.20 = 320; Independent scale 0.50 => width = 1600*0.50 = 800
        assert(fabs(rectGlobal.size.width - 320.0) < 0.5);
        assert(fabs(rectIndep.size.width - 800.0) < 0.5);
        // Both anchored at bottom-right margin = 1600*0.05 = 80 => maxX = 2400 - 80 = 2320
        assert(fabs(CGRectGetMaxX(rectGlobal) - 2320.0) < 0.5);
        assert(fabs(CGRectGetMaxX(rectIndep) - 2320.0) < 0.5);
        printf("[PASS] Independent per-photo watermark size override decoupled from global size slider\n");

        // 5. Test Lightroom-style Target File Size (MB) binary search JPEG encoder!
        NSURL *outTarget = [dirURL URLByAppendingPathComponent:@"out_target_600kb.jpg"];
        NSUInteger targetLimit = 600 * 1024; // 600 KB target on noisy 2000x1500 (~3.5MB at Q98!)
        WMExportOptions optTarget = {
            .qualityTier = WMQualityTierHighJPEG,
            .targetFileSizeBytes = targetLimit,
            .maxMegapixels = 0.0,
            .overwriteExisting = YES
        };
        NSUInteger actualBytes = 0;
        assert(WMRenderAndExportImage(noiseURL, outTarget, wmImg, global, noOverride, optTarget, &actualBytes, &err));
        assert(actualBytes <= targetLimit);
        assert(actualBytes >= 420 * 1024); // Tightly utilizes budget for highest quality!
        printf("[PASS] Lightroom-style target file size encoder verified (target <= %lu KB, actual = %lu KB)\n",
               (unsigned long)(targetLimit / 1024), (unsigned long)(actualBytes / 1024));

        // 5b. Test Smart Auto-Match JPG (Unconstrained high-fidelity compact matching)
        NSURL *outAutoMatch = [dirURL URLByAppendingPathComponent:@"out_auto_match.jpg"];
        WMExportOptions optAutoMatch = {
            .qualityTier = WMQualityTierHighJPEG,
            .autoMatchOriginalSize = YES,
            .targetFileSizeBytes = 0,
            .maxMegapixels = 0.0,
            .overwriteExisting = YES
        };
        unsigned long long origNoiseBytes = [[fm attributesOfItemAtPath:noiseURL.path error:nil] fileSize];
        NSUInteger autoMatchBytes = 0;
        assert(WMRenderAndExportImage(noiseURL, outAutoMatch, wmImg, global, noOverride, optAutoMatch, &autoMatchBytes, &err));
        assert(autoMatchBytes > 0 && autoMatchBytes <= (NSUInteger)(origNoiseBytes * 1.06));
        printf("[PASS] Smart Auto-Match JPG verified (orig Q98 = %llu KB -> auto-matched = %lu KB)\n",
               origNoiseBytes / 1024, (unsigned long)(autoMatchBytes / 1024));

        // 6. Test Lossless PNG + Output filename resolution
        NSURL *outPNG = [dirURL URLByAppendingPathComponent:@"out_lossless.png"];
        WMExportOptions optPNG = {
            .qualityTier = WMQualityTierLosslessPNG,
            .targetFileSizeBytes = 0,
            .maxMegapixels = 1.0,
            .overwriteExisting = YES
        };
        assert(WMRenderAndExportImage(landscapeURL, outPNG, wmImg, global, noOverride, optPNG, &actualBytes, &err));
        assert(actualBytes > 0);

        NSURL *resolvedJPG = WMResolveOutputFileURL(landscapeURL, dirURL, @"_wm", WMQualityTierLosslessPNG, YES, NO);
        assert([resolvedJPG.lastPathComponent isEqualToString:@"landscape_wm.jpg"]);
        NSURL *resolvedPNG = WMResolveOutputFileURL(landscapeURL, dirURL, @"_wm", WMQualityTierLosslessPNG, NO, NO);
        assert([resolvedPNG.lastPathComponent isEqualToString:@"landscape_wm.png"]);
        printf("[PASS] Target-MB JPG vs Lossless PNG extension & conflict resolution verified\n");

        // 7. Test WatermarkLibrary persistence & multi-presets
        NSURL *libDir = [dirURL URLByAppendingPathComponent:@"LibStore" isDirectory:YES];
        WatermarkLibrary *lib = [[WatermarkLibrary alloc] initWithBaseDirectory:libDir];
        BOOL existed = NO;
        NSDictionary *wmEntry1 = [lib importWatermarkFromURL:wmURL outAlreadyExisted:&existed error:&err];
        assert(wmEntry1 != nil && !existed);
        NSString *wmID1 = wmEntry1[@"id"];
        NSDictionary *savedPreset = [lib savePresetForWatermarkID:wmID1 presetData:@{
            @"name": @"右下角24%", @"mode": @"anchor", @"anchor": @"bottomRight",
            @"marginRatio": @0.04, @"scale": @0.24, @"opacity": @0.85
        }];
        assert(savedPreset != nil);
        [fm removeItemAtURL:wmURL error:nil];
        WatermarkLibrary *reloaded = [[WatermarkLibrary alloc] initWithBaseDirectory:libDir];
        assert([[reloaded entryForWatermarkID:wmID1][@"presets"] count] == 1);
        printf("[PASS] WatermarkLibrary persistent storage verified\n");

        CGImageRelease(wmImg);
        [fm removeItemAtPath:tmpDir error:nil];
        printf("\nALL TESTS PASSED!\n");
    }
    return 0;
}

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static CGImageRef CreateIconImage(int size) {
    CGFloat s = (CGFloat)size;
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, size, size, 8, 0, cs, kCGImageAlphaPremultipliedLast);
    if (!ctx) {
        CGColorSpaceRelease(cs);
        return NULL;
    }

    CGContextSetAllowsAntialiasing(ctx, true);
    CGContextSetShouldAntialias(ctx, true);

    CGFloat inset = s * 0.08;
    CGRect bgRect = CGRectMake(inset, inset, s - inset * 2.0, s - inset * 2.0);
    CGFloat cr = bgRect.size.width * 0.225;
    CGPathRef bgPath = CGPathCreateWithRoundedRect(bgRect, cr, cr, NULL);

    // Outer soft drop shadow
    CGContextSaveGState(ctx);
    CGFloat shComps[4] = {0, 0, 0, 0.35};
    CGColorRef shColor = CGColorCreate(cs, shComps);
    CGContextSetShadowWithColor(ctx, CGSizeMake(0, -s * 0.015), s * 0.035, shColor);
    CGColorRelease(shColor);
    CGContextAddPath(ctx, bgPath);
    CGContextSetRGBFillColor(ctx, 0.09, 0.14, 0.28, 1.0);
    CGContextFillPath(ctx);
    CGContextRestoreGState(ctx);

    // Clipped gradient background
    CGContextSaveGState(ctx);
    CGContextAddPath(ctx, bgPath);
    CGContextClip(ctx);

    CGFloat bgColors[] = {
        0.10, 0.18, 0.38, 1.0,
        0.14, 0.36, 0.65, 1.0,
        0.07, 0.12, 0.24, 1.0
    };
    CGFloat bgLocs[] = {0.0, 0.55, 1.0};
    CGGradientRef bgGrad = CGGradientCreateWithColorComponents(cs, bgColors, bgLocs, 3);
    CGContextDrawLinearGradient(ctx, bgGrad,
                                CGPointMake(CGRectGetMinX(bgRect), CGRectGetMaxY(bgRect)),
                                CGPointMake(CGRectGetMaxX(bgRect), CGRectGetMinY(bgRect)), 0);
    CGGradientRelease(bgGrad);

    // Back stacked photo card
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, s * 0.50, s * 0.53);
    CGContextRotateCTM(ctx, -0.09);
    CGRect backCard = CGRectMake(-s * 0.27, -s * 0.21, s * 0.54, s * 0.42);
    CGPathRef backPath = CGPathCreateWithRoundedRect(backCard, s * 0.045, s * 0.045, NULL);
    CGContextAddPath(ctx, backPath);
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.18);
    CGContextFillPath(ctx);
    CGPathRelease(backPath);
    CGContextRestoreGState(ctx);

    // Front photo frame
    CGRect cardRect = CGRectMake(s * 0.22, s * 0.30, s * 0.56, s * 0.44);
    CGPathRef cardPath = CGPathCreateWithRoundedRect(cardRect, s * 0.045, s * 0.045, NULL);

    CGContextSaveGState(ctx);
    CGFloat cshComps[4] = {0, 0, 0, 0.32};
    CGColorRef cshColor = CGColorCreate(cs, cshComps);
    CGContextSetShadowWithColor(ctx, CGSizeMake(0, -s * 0.015), s * 0.035, cshColor);
    CGColorRelease(cshColor);
    CGContextAddPath(ctx, cardPath);
    CGContextSetRGBFillColor(ctx, 0.96, 0.98, 1.0, 0.96);
    CGContextFillPath(ctx);
    CGContextRestoreGState(ctx);
    CGPathRelease(cardPath);

    // Inner landscape photo
    CGFloat innerPad = s * 0.032;
    CGRect photoRect = CGRectInset(cardRect, innerPad, innerPad);
    CGPathRef photoPath = CGPathCreateWithRoundedRect(photoRect, s * 0.022, s * 0.022, NULL);
    CGContextSaveGState(ctx);
    CGContextAddPath(ctx, photoPath);
    CGContextClip(ctx);

    CGFloat skyColors[] = {
        0.24, 0.56, 0.88, 1.0,
        0.52, 0.78, 0.96, 1.0
    };
    CGFloat skyLocs[] = {0.0, 1.0};
    CGGradientRef skyGrad = CGGradientCreateWithColorComponents(cs, skyColors, skyLocs, 2);
    CGContextDrawLinearGradient(ctx, skyGrad,
                                CGPointMake(CGRectGetMidX(photoRect), CGRectGetMaxY(photoRect)),
                                CGPointMake(CGRectGetMidX(photoRect), CGRectGetMinY(photoRect)), 0);
    CGGradientRelease(skyGrad);

    // Sun
    CGFloat sunR = photoRect.size.width * 0.095;
    CGPoint sunC = CGPointMake(CGRectGetMinX(photoRect) + photoRect.size.width * 0.24,
                               CGRectGetMinY(photoRect) + photoRect.size.height * 0.72);
    CGContextSetRGBFillColor(ctx, 1.0, 0.93, 0.68, 0.96);
    CGContextFillEllipseInRect(ctx, CGRectMake(sunC.x - sunR, sunC.y - sunR, sunR * 2, sunR * 2));

    // Back mountain
    CGContextBeginPath(ctx);
    CGContextMoveToPoint(ctx, CGRectGetMinX(photoRect) - 4, CGRectGetMinY(photoRect));
    CGContextAddLineToPoint(ctx, CGRectGetMinX(photoRect) + photoRect.size.width * 0.36, CGRectGetMinY(photoRect) + photoRect.size.height * 0.56);
    CGContextAddLineToPoint(ctx, CGRectGetMinX(photoRect) + photoRect.size.width * 0.74, CGRectGetMinY(photoRect));
    CGContextClosePath(ctx);
    CGContextSetRGBFillColor(ctx, 0.14, 0.31, 0.56, 0.95);
    CGContextFillPath(ctx);

    // Front mountain
    CGContextBeginPath(ctx);
    CGContextMoveToPoint(ctx, CGRectGetMinX(photoRect) + photoRect.size.width * 0.32, CGRectGetMinY(photoRect));
    CGContextAddLineToPoint(ctx, CGRectGetMinX(photoRect) + photoRect.size.width * 0.68, CGRectGetMinY(photoRect) + photoRect.size.height * 0.68);
    CGContextAddLineToPoint(ctx, CGRectGetMaxX(photoRect) + 4, CGRectGetMinY(photoRect));
    CGContextClosePath(ctx);
    CGContextSetRGBFillColor(ctx, 0.09, 0.21, 0.42, 1.0);
    CGContextFillPath(ctx);

    CGContextRestoreGState(ctx);
    CGPathRelease(photoPath);

    // Watermark Seal Badge (bottom-right)
    CGPoint badgeC = CGPointMake(CGRectGetMaxX(cardRect) - s * 0.055, CGRectGetMinY(cardRect) + s * 0.04);
    CGFloat badgeR = s * 0.145;
    CGRect badgeRect = CGRectMake(badgeC.x - badgeR, badgeC.y - badgeR, badgeR * 2, badgeR * 2);

    CGContextSaveGState(ctx);
    CGFloat bshComps[4] = {0, 0, 0, 0.42};
    CGColorRef bshColor = CGColorCreate(cs, bshComps);
    CGContextSetShadowWithColor(ctx, CGSizeMake(0, -s * 0.012), s * 0.025, bshColor);
    CGColorRelease(bshColor);
    CGContextAddEllipseInRect(ctx, badgeRect);
    CGContextSetRGBFillColor(ctx, 0.98, 0.48, 0.20, 1.0);
    CGContextFillPath(ctx);
    CGContextRestoreGState(ctx);

    CGContextSaveGState(ctx);
    CGContextAddEllipseInRect(ctx, badgeRect);
    CGContextClip(ctx);
    CGFloat badgeColors[] = {
        1.0, 0.64, 0.16, 1.0,
        0.95, 0.35, 0.24, 1.0
    };
    CGFloat badgeLocs[] = {0.0, 1.0};
    CGGradientRef badgeGrad = CGGradientCreateWithColorComponents(cs, badgeColors, badgeLocs, 2);
    CGContextDrawLinearGradient(ctx, badgeGrad,
                                CGPointMake(CGRectGetMinX(badgeRect), CGRectGetMaxY(badgeRect)),
                                CGPointMake(CGRectGetMaxX(badgeRect), CGRectGetMinY(badgeRect)), 0);
    CGGradientRelease(badgeGrad);
    CGContextRestoreGState(ctx);

    // White ring inside badge
    CGContextSetRGBStrokeColor(ctx, 1, 1, 1, 0.92);
    CGContextSetLineWidth(ctx, MAX(1.2, s * 0.014));
    CGContextStrokeEllipseInRect(ctx, CGRectInset(badgeRect, s * 0.024, s * 0.024));

    // Stylized "W" emblem
    CGContextSetRGBStrokeColor(ctx, 1, 1, 1, 1.0);
    CGContextSetLineWidth(ctx, MAX(1.6, s * 0.024));
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGFloat wSpan = badgeR * 0.48;
    CGFloat wH = badgeR * 0.36;
    CGContextBeginPath(ctx);
    CGContextMoveToPoint(ctx, badgeC.x - wSpan, badgeC.y + wH);
    CGContextAddLineToPoint(ctx, badgeC.x - wSpan * 0.48, badgeC.y - wH);
    CGContextAddLineToPoint(ctx, badgeC.x, badgeC.y + wH * 0.35);
    CGContextAddLineToPoint(ctx, badgeC.x + wSpan * 0.48, badgeC.y - wH);
    CGContextAddLineToPoint(ctx, badgeC.x + wSpan, badgeC.y + wH);
    CGContextStrokePath(ctx);

    // Subtle glass border
    CGContextAddPath(ctx, bgPath);
    CGContextSetRGBStrokeColor(ctx, 1, 1, 1, 0.16);
    CGContextSetLineWidth(ctx, MAX(1.0, s * 0.006));
    CGContextStrokePath(ctx);

    CGContextRestoreGState(ctx);
    CGPathRelease(bgPath);

    CGImageRef result = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    return result;
}

static NSData *PNGDataForImage(CGImageRef img) {
    NSMutableData *data = [NSMutableData data];
    CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data,
                                                                  (__bridge CFStringRef)UTTypePNG.identifier,
                                                                  1, NULL);
    if (!dest) return nil;
    CGImageDestinationAddImage(dest, img, NULL);
    BOOL ok = CGImageDestinationFinalize(dest);
    CFRelease(dest);
    return ok ? data : nil;
}

static void AppendBigEndianUInt32(NSMutableData *buf, uint32_t value) {
    uint32_t be = CFSwapInt32HostToBig(value);
    [buf appendBytes:&be length:4];
}

static void AppendLittleEndianUInt16(NSMutableData *buf, uint16_t value) {
    uint16_t le = CFSwapInt16HostToLittle(value);
    [buf appendBytes:&le length:2];
}

static void AppendLittleEndianUInt32(NSMutableData *buf, uint32_t value) {
    uint32_t le = CFSwapInt32HostToLittle(value);
    [buf appendBytes:&le length:4];
}

static BOOL WriteICOFile(NSString *outPath) {
    int sizes[] = { 16, 32, 48, 64, 128, 256 };
    size_t count = sizeof(sizes) / sizeof(sizes[0]);
    NSMutableArray<NSData *> *pngs = [NSMutableArray arrayWithCapacity:count];
    for (size_t i = 0; i < count; i++) {
        CGImageRef img = CreateIconImage(sizes[i]);
        if (!img) return NO;
        NSData *png = PNGDataForImage(img);
        CGImageRelease(img);
        if (!png) return NO;
        [pngs addObject:png];
    }

    NSMutableData *ico = [NSMutableData data];
    // ICONDIR header (6 bytes)
    AppendLittleEndianUInt16(ico, 0);              // reserved
    AppendLittleEndianUInt16(ico, 1);              // type = 1 (ICO)
    AppendLittleEndianUInt16(ico, (uint16_t)count);

    uint32_t dataOffset = (uint32_t)(6 + count * 16);
    for (size_t i = 0; i < count; i++) {
        uint8_t dim = (sizes[i] >= 256) ? 0 : (uint8_t)sizes[i];
        uint8_t zero = 0;
        [ico appendBytes:&dim length:1];           // width
        [ico appendBytes:&dim length:1];           // height
        [ico appendBytes:&zero length:1];          // color count
        [ico appendBytes:&zero length:1];          // reserved
        AppendLittleEndianUInt16(ico, 1);          // color planes
        AppendLittleEndianUInt16(ico, 32);         // bits per pixel
        AppendLittleEndianUInt32(ico, (uint32_t)pngs[i].length);
        AppendLittleEndianUInt32(ico, dataOffset);
        dataOffset += (uint32_t)pngs[i].length;
    }

    for (NSData *png in pngs) {
        [ico appendData:png];
    }
    return [ico writeToFile:outPath atomically:YES];
}

int main(int argc, const char * argv[]) {
    @autoreleasepool {
        NSString *outPath = (argc > 1) ? [NSString stringWithUTF8String:argv[1]] : @"AppIcon.icns";

        if ([[outPath pathExtension].lowercaseString isEqualToString:@"ico"]) {
            if (!WriteICOFile(outPath)) {
                fprintf(stderr, "Failed to write %s\n", outPath.UTF8String);
                return 1;
            }
            return 0;
        }

        // Standard modern macOS ICNS PNG-chunk types
        struct { const char tag[4]; int size; } specs[] = {
            {"icp4", 16},
            {"icp5", 32},
            {"ic11", 32},
            {"icp6", 64},
            {"ic12", 64},
            {"ic07", 128},
            {"ic13", 256},
            {"ic08", 256},
            {"ic14", 512},
            {"ic09", 512},
            {"ic10", 1024}
        };

        NSMutableData *chunks = [NSMutableData data];
        for (size_t i = 0; i < sizeof(specs)/sizeof(specs[0]); i++) {
            CGImageRef img = CreateIconImage(specs[i].size);
            if (!img) continue;
            NSData *png = PNGDataForImage(img);
            CGImageRelease(img);
            if (!png) continue;

            [chunks appendBytes:specs[i].tag length:4];
            AppendBigEndianUInt32(chunks, (uint32_t)(8 + png.length));
            [chunks appendData:png];
        }

        NSMutableData *icns = [NSMutableData dataWithCapacity:8 + chunks.length];
        [icns appendBytes:"icns" length:4];
        AppendBigEndianUInt32(icns, (uint32_t)(8 + chunks.length));
        [icns appendData:chunks];

        if (![icns writeToFile:outPath atomically:YES]) {
            fprintf(stderr, "Failed to write %s\n", outPath.UTF8String);
            return 1;
        }
    }
    return 0;
}

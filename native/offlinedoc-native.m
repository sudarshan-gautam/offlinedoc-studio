#import <Foundation/Foundation.h>
#import <PDFKit/PDFKit.h>
#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <CoreImage/CoreImage.h>
#import <Vision/Vision.h>

static NSString *jsonEscape(NSString *s) {
    NSData *d = [NSJSONSerialization dataWithJSONObject:@[s ?: @""] options:0 error:nil];
    NSString *arr = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    return [arr substringWithRange:NSMakeRange(1, arr.length - 2)];
}

static NSData *renderPageData(PDFPage *page, double dpi, NSString *fmt, double quality, size_t *outW, size_t *outH) {
    NSRect bounds = [page boundsForBox:kPDFDisplayBoxMediaBox];
    double scale = dpi / 72.0;
    size_t w = MAX(1, (size_t)llround(bounds.size.width * scale));
    size_t h = MAX(1, (size_t)llround(bounds.size.height * scale));
    if (outW) *outW = w;
    if (outH) *outH = h;

    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL
        pixelsWide:w pixelsHigh:h
        bitsPerSample:8 samplesPerPixel:4
        hasAlpha:YES isPlanar:NO
        colorSpaceName:NSCalibratedRGBColorSpace
        bytesPerRow:0 bitsPerPixel:0];
    NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:ctx];
    [[NSColor whiteColor] setFill];
    NSRectFill(NSMakeRect(0, 0, w, h));
    CGContextRef cg = [ctx CGContext];
    CGContextScaleCTM(cg, scale, scale);
    CGContextTranslateCTM(cg, -bounds.origin.x, -bounds.origin.y);
    [page drawWithBox:kPDFDisplayBoxMediaBox toContext:cg];
    [NSGraphicsContext restoreGraphicsState];

    if ([fmt isEqualToString:@"jpg"] || [fmt isEqualToString:@"jpeg"]) {
        // Flatten to opaque RGB rep for JPEG
        NSBitmapImageRep *rgbRep = [[NSBitmapImageRep alloc]
            initWithBitmapDataPlanes:NULL
            pixelsWide:w pixelsHigh:h
            bitsPerSample:8 samplesPerPixel:3
            hasAlpha:NO isPlanar:NO
            colorSpaceName:NSCalibratedRGBColorSpace
            bytesPerRow:0 bitsPerPixel:0];
        NSGraphicsContext *rgbCtx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rgbRep];
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:rgbCtx];
        [[NSColor whiteColor] setFill];
        NSRectFill(NSMakeRect(0, 0, w, h));
        [rep drawInRect:NSMakeRect(0, 0, w, h)];
        [NSGraphicsContext restoreGraphicsState];
        return [rgbRep representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor: @(quality)}];
    }
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

static int cmdPdf2Img(NSArray<NSString *> *args) {
    if (args.count < 7) {
        fprintf(stderr, "Usage: pdf2img <in.pdf> <outDir> <png|jpg> <dpi> <quality> <maxBytes>\n");
        return 1;
    }
    NSString *inPath = args[1];
    NSString *outDir = args[2];
    NSString *fmt = [args[3] lowercaseString];
    double baseDpi = [args[4] doubleValue];
    double baseQuality = [args[5] doubleValue];
    NSInteger maxBytes = [args[6] integerValue];

    PDFDocument *doc = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:inPath]];
    if (!doc || doc.pageCount == 0) {
        fprintf(stderr, "Failed to open PDF\n");
        return 2;
    }

    [[NSFileManager defaultManager] createDirectoryAtPath:outDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *stem = [[inPath lastPathComponent] stringByDeletingPathExtension];
    NSMutableArray *pagesJson = [NSMutableArray array];

    for (NSUInteger i = 0; i < doc.pageCount; i++) {
        @autoreleasepool {
            PDFPage *page = [doc pageAtIndex:i];
            size_t w = 0, h = 0;
            NSData *data = renderPageData(page, baseDpi, fmt, baseQuality, &w, &h);

            if (maxBytes > 0 && (NSInteger)data.length > maxBytes) {
                double dpiCandidates[] = {baseDpi, 135, 115, 100, 85, 72, 56};
                double qCandidates[] = {baseQuality, 0.72, 0.58, 0.45, 0.35, 0.25};
                BOOL found = NO;
                for (int d = 0; d < 7 && !found; d++) {
                    double tryDpi = MIN(baseDpi, dpiCandidates[d]);
                    if ([fmt isEqualToString:@"png"]) {
                        NSData *cand = renderPageData(page, tryDpi, @"png", 1.0, &w, &h);
                        data = cand;
                        if ((NSInteger)cand.length <= maxBytes) found = YES;
                    } else {
                        for (int q = 0; q < 6 && !found; q++) {
                            double tryQ = MIN(baseQuality, qCandidates[q]);
                            NSData *cand = renderPageData(page, tryDpi, fmt, tryQ, &w, &h);
                            data = cand;
                            if ((NSInteger)cand.length <= maxBytes) found = YES;
                        }
                    }
                }
            }

            NSString *ext = ([fmt isEqualToString:@"png"]) ? @"png" : @"jpg";
            NSString *outFile = doc.pageCount == 1
                ? [outDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@", stem, ext]]
                : [outDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@_page_%lu.%@", stem, (unsigned long)(i + 1), ext]];
            [data writeToFile:outFile atomically:YES];
            [pagesJson addObject:@{
                @"page": @(i + 1),
                @"path": outFile,
                @"bytes": @(data.length),
                @"width": @(w),
                @"height": @(h)
            }];
        }
    }

    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:@{@"pages": pagesJson} options:0 error:nil];
    printf("%s\n", [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding].UTF8String);
    return 0;
}

static NSData *buildCompressedPdfData(PDFDocument *doc, double dpi, double quality) {
    NSMutableData *pdfData = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)pdfData);
    CGContextRef pdfCtx = CGPDFContextCreate(consumer, NULL, NULL);

    for (NSUInteger i = 0; i < doc.pageCount; i++) {
        PDFPage *page = [doc pageAtIndex:i];
        NSRect bounds = [page boundsForBox:kPDFDisplayBoxMediaBox];
        size_t w = 0, h = 0;
        NSData *jpgData = renderPageData(page, dpi, @"jpg", quality, &w, &h);
        CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)jpgData);
        CGImageRef cgImg = CGImageCreateWithJPEGDataProvider(provider, NULL, true, kCGRenderingIntentDefault);

        CGRect mediaBox = CGRectMake(0, 0, bounds.size.width, bounds.size.height);
        CGPDFContextBeginPage(pdfCtx, (__bridge CFDictionaryRef)@{
            (__bridge NSString *)kCGPDFContextMediaBox: [NSData dataWithBytes:&mediaBox length:sizeof(CGRect)]
        });
        if (cgImg) {
            CGContextDrawImage(pdfCtx, mediaBox, cgImg);
            CGImageRelease(cgImg);
        }
        CGPDFContextEndPage(pdfCtx);
        CGDataProviderRelease(provider);
    }

    CGPDFContextClose(pdfCtx);
    CGContextRelease(pdfCtx);
    CGDataConsumerRelease(consumer);
    return pdfData;
}

static int cmdCompressPdf(NSArray<NSString *> *args) {
    if (args.count < 6) {
        fprintf(stderr, "Usage: compress-pdf <in.pdf> <out.pdf> <dpi> <quality> <maxBytes>\n");
        return 1;
    }
    NSString *inPath = args[1];
    NSString *outPath = args[2];
    double baseDpi = [args[3] doubleValue];
    double baseQ = [args[4] doubleValue];
    NSInteger maxBytes = [args[5] integerValue];

    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:inPath error:nil];
    unsigned long long origBytes = [attrs fileSize];

    PDFDocument *doc = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:inPath]];
    if (!doc || doc.pageCount == 0) {
        fprintf(stderr, "Failed to open PDF\n");
        return 2;
    }

    NSData *bestData = buildCompressedPdfData(doc, baseDpi, baseQ);
    if (maxBytes > 0 && (NSInteger)bestData.length > maxBytes) {
        double dpiSteps[] = {baseDpi, 130, 110, 95, 80, 68, 55};
        double qSteps[] = {baseQ, 0.65, 0.50, 0.38, 0.28, 0.18};
        BOOL done = NO;
        for (int d = 0; d < 7 && !done; d++) {
            double tryDpi = MIN(baseDpi, dpiSteps[d]);
            for (int q = 0; q < 6 && !done; q++) {
                double tryQ = MIN(baseQ, qSteps[q]);
                NSData *cand = buildCompressedPdfData(doc, tryDpi, tryQ);
                if (cand.length < bestData.length) bestData = cand;
                if ((NSInteger)cand.length <= maxBytes) {
                    bestData = cand;
                    done = YES;
                }
            }
        }
    }

    [bestData writeToFile:outPath atomically:YES];
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:@{
        @"output": outPath,
        @"originalBytes": @(origBytes),
        @"compressedBytes": @(bestData.length),
        @"pages": @(doc.pageCount)
    } options:0 error:nil];
    printf("%s\n", [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding].UTF8String);
    return 0;
}

static NSBitmapImageRep *loadRgbaRep(NSString *path) {
    NSImage *img = [[NSImage alloc] initWithContentsOfFile:path];
    if (!img) return nil;
    CGImageRef cg = [img CGImageForProposedRect:NULL context:nil hints:nil];
    if (!cg) return nil;
    size_t w = CGImageGetWidth(cg);
    size_t h = CGImageGetHeight(cg);
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL
        pixelsWide:w pixelsHigh:h
        bitsPerSample:8 samplesPerPixel:4
        hasAlpha:YES isPlanar:NO
        colorSpaceName:NSCalibratedRGBColorSpace
        bytesPerRow:w * 4 bitsPerPixel:32];
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate([rep bitmapData], w, h, 8, w * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), cg);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    return rep;
}

static BOOL isUniformBorder(NSBitmapImageRep *rep, uint8_t *outBg) {
    size_t w = rep.pixelsWide, h = rep.pixelsHigh;
    uint8_t *px = [rep bitmapData];
    // Average 4 corners
    size_t coords[4][2] = {{0,0}, {w-1,0}, {0,h-1}, {w-1,h-1}};
    double sum[3] = {0,0,0};
    for (int i = 0; i < 4; i++) {
        size_t idx = (coords[i][1] * w + coords[i][0]) * 4;
        sum[0] += px[idx]; sum[1] += px[idx+1]; sum[2] += px[idx+2];
    }
    uint8_t bg[3] = {(uint8_t)(sum[0]/4.0), (uint8_t)(sum[1]/4.0), (uint8_t)(sum[2]/4.0)};
    outBg[0] = bg[0]; outBg[1] = bg[1]; outBg[2] = bg[2];

    size_t total = 0, match = 0;
    for (size_t x = 0; x < w; x += MAX(1, w/60)) {
        for (int row = 0; row < 2; row++) {
            size_t y = (row == 0) ? 0 : (h - 1);
            size_t idx = (y * w + x) * 4;
            int d = abs((int)px[idx]-bg[0]) + abs((int)px[idx+1]-bg[1]) + abs((int)px[idx+2]-bg[2]);
            total++;
            if (d <= 36) match++;
        }
    }
    return total > 0 && ((double)match / (double)total) >= 0.65;
}

static void removeSolidBackground(NSBitmapImageRep *rep, uint8_t bg[3]) {
    size_t w = rep.pixelsWide, h = rep.pixelsHigh;
    uint8_t *px = [rep bitmapData];
    double low = 24.0;

    // Sample non-background distances to adaptively set high threshold (eliminates gray/white halos on JPEGs)
    double sumTop = 0;
    size_t fgCount = 0;
    double maxDist = 0;
    for (size_t i = 0; i < w * h; i += 4) {
        size_t idx = i * 4;
        double a0 = px[idx+3] / 255.0;
        if (a0 <= 0.05) continue;
        double r = MIN(255.0, px[idx] / a0);
        double g = MIN(255.0, px[idx+1] / a0);
        double b = MIN(255.0, px[idx+2] / a0);
        double dist = sqrt((r - bg[0])*(r - bg[0]) + (g - bg[1])*(g - bg[1]) + (b - bg[2])*(b - bg[2]));
        if (dist > 45.0) {
            sumTop += dist;
            fgCount++;
            if (dist > maxDist) maxDist = dist;
        }
    }
    double avgFg = fgCount > 0 ? (sumTop / (double)fgCount) : 180.0;
    double high = fmin(395.0, fmax(90.0, avgFg * 0.92));

    for (size_t i = 0; i < w * h; i++) {
        size_t idx = i * 4;
        double a0 = px[idx+3] / 255.0;
        if (a0 <= 0.001) continue;
        double r = MIN(255.0, px[idx] / a0);
        double g = MIN(255.0, px[idx+1] / a0);
        double b = MIN(255.0, px[idx+2] / a0);

        double dist = sqrt((r - bg[0])*(r - bg[0]) + (g - bg[1])*(g - bg[1]) + (b - bg[2])*(b - bg[2]));
        double alpha = 1.0;
        if (dist <= low) {
            alpha = 0.0;
        } else if (dist < high) {
            alpha = (dist - low) / (high - low);
            r = fmin(255.0, fmax(0.0, (r - (1.0 - alpha) * bg[0]) / alpha));
            g = fmin(255.0, fmax(0.0, (g - (1.0 - alpha) * bg[1]) / alpha));
            b = fmin(255.0, fmax(0.0, (b - (1.0 - alpha) * bg[2]) / alpha));
        }
        double finalA = alpha * a0;
        px[idx]   = (uint8_t)llround(r * finalA);
        px[idx+1] = (uint8_t)llround(g * finalA);
        px[idx+2] = (uint8_t)llround(b * finalA);
        px[idx+3] = (uint8_t)llround(finalA * 255.0);
    }
}

static int cmdRmBg(NSArray<NSString *> *args) {
    if (args.count < 4) {
        fprintf(stderr, "Usage: rmbg <in.img> <out.png> <auto|logo|photo>\n");
        return 1;
    }
    NSString *inPath = args[1];
    NSString *outPath = args[2];
    NSString *mode = [args[3] lowercaseString];

    NSBitmapImageRep *rep = loadRgbaRep(inPath);
    if (!rep) {
        fprintf(stderr, "Failed to load image\n");
        return 2;
    }

    uint8_t bg[3] = {255, 255, 255};
    BOOL uniform = isUniformBorder(rep, bg);
    NSString *used = mode;

    if ([mode isEqualToString:@"auto"]) {
        used = uniform ? @"logo" : @"photo";
    }

    if ([used isEqualToString:@"photo"]) {
        if (@available(macOS 14.0, *)) {
            CIImage *ciInput = [CIImage imageWithContentsOfURL:[NSURL fileURLWithPath:inPath]];
            VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCIImage:ciInput options:@{}];
            VNGenerateForegroundInstanceMaskRequest *req = [[VNGenerateForegroundInstanceMaskRequest alloc] init];
            NSError *err = nil;
            if ([handler performRequests:@[req] error:&err] && req.results.count > 0) {
                VNInstanceMaskObservation *obs = req.results.firstObject;
                CVPixelBufferRef maskBuf = [obs generateScaledMaskForImageForInstances:obs.allInstances fromRequestHandler:handler error:&err];
                if (maskBuf) {
                    CIImage *maskImg = [CIImage imageWithCVPixelBuffer:maskBuf];
                    CIImage *clearBg = [CIImage imageWithColor:[CIColor clearColor]];
                    CIImage *croppedClear = [clearBg imageByCroppingToRect:ciInput.extent];
                    CIFilter *blend = [CIFilter filterWithName:@"CIBlendWithMask"];
                    [blend setValue:ciInput forKey:kCIInputImageKey];
                    [blend setValue:croppedClear forKey:kCIInputBackgroundImageKey];
                    [blend setValue:maskImg forKey:kCIInputMaskImageKey];
                    CIImage *outCi = blend.outputImage;
                    CIContext *ciCtx = [CIContext context];
                    CGImageRef outCg = [ciCtx createCGImage:outCi fromRect:ciInput.extent];
                    NSBitmapImageRep *outRep = [[NSBitmapImageRep alloc] initWithCGImage:outCg];
                    NSData *png = [outRep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
                    [png writeToFile:outPath atomically:YES];
                    CGImageRelease(outCg);

                    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:@{
                        @"output": outPath,
                        @"modeUsed": @"vision-photo",
                        @"bytes": @(png.length),
                        @"width": @(outRep.pixelsWide),
                        @"height": @(outRep.pixelsHigh)
                    } options:0 error:nil];
                    printf("%s\n", [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding].UTF8String);
                    return 0;
                }
            }
        }
        used = @"logo-fallback";
    }

    removeSolidBackground(rep, bg);
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    [png writeToFile:outPath atomically:YES];
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:@{
        @"output": outPath,
        @"modeUsed": used,
        @"bytes": @(png.length),
        @"width": @(rep.pixelsWide),
        @"height": @(rep.pixelsHigh)
    } options:0 error:nil];
    printf("%s\n", [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding].UTF8String);
    return 0;
}

int main(int argc, const char * argv[]) {
    @autoreleasepool {
        NSArray<NSString *> *args = [[NSProcessInfo processInfo] arguments];
        if (args.count < 2) {
            fprintf(stderr, "Usage: offlinedoc-native <pdf2img|compress-pdf|rmbg> ...\n");
            return 1;
        }
        NSString *cmd = args[1];
        NSArray<NSString *> *sub = [args subarrayWithRange:NSMakeRange(1, args.count - 1)];
        if ([cmd isEqualToString:@"pdf2img"]) return cmdPdf2Img(sub);
        if ([cmd isEqualToString:@"compress-pdf"]) return cmdCompressPdf(sub);
        if ([cmd isEqualToString:@"rmbg"]) return cmdRmBg(sub);
        fprintf(stderr, "Unknown command: %s\n", cmd.UTF8String);
        return 1;
    }
}

#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

static NSData *render_icon_png(NSInteger size) {
    CGFloat s = (CGFloat)size;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL
                      pixelsWide:size
                      pixelsHigh:size
                   bitsPerSample:8
                 samplesPerPixel:4
                        hasAlpha:YES
                        isPlanar:NO
                  colorSpaceName:NSDeviceRGBColorSpace
                     bytesPerRow:0
                    bitsPerPixel:0];
    if (!rep) return nil;

    NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    if (!ctx) return nil;

    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:ctx];
    CGContextRef cg = ctx.CGContext;
    CGContextSetAllowsAntialiasing(cg, true);
    CGContextSetShouldAntialias(cg, true);

    CGFloat inset = s * 0.08;
    CGRect rect = CGRectMake(inset, inset, s - inset * 2.0, s - inset * 2.0);
    CGFloat radius = rect.size.width * 0.225;
    CGPathRef bgPath = CGPathCreateWithRoundedRect(rect, radius, radius, NULL);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();

    // Dark slate-indigo background gradient
    CGContextSaveGState(cg);
    CGContextAddPath(cg, bgPath);
    CGContextClip(cg);

    CGFloat bgComps[] = {
        0.09, 0.11, 0.17, 1.0,
        0.15, 0.17, 0.27, 1.0,
        0.07, 0.08, 0.13, 1.0
    };
    CGFloat bgLocs[] = {0.0, 0.55, 1.0};
    CGGradientRef bgGrad = CGGradientCreateWithColorComponents(cs, bgComps, bgLocs, 3);
    CGContextDrawLinearGradient(
        cg, bgGrad,
        CGPointMake(CGRectGetMinX(rect), CGRectGetMaxY(rect)),
        CGPointMake(CGRectGetMaxX(rect), CGRectGetMinY(rect)),
        0
    );
    CGGradientRelease(bgGrad);

    // Subtle crimson radial glow
    CGPoint center = CGPointMake(s * 0.5, s * 0.5);
    CGFloat glowComps[] = {
        0.96, 0.22, 0.28, 0.38,
        0.96, 0.22, 0.28, 0.0
    };
    CGFloat glowLocs[] = {0.0, 1.0};
    CGGradientRef glowGrad = CGGradientCreateWithColorComponents(cs, glowComps, glowLocs, 2);
    CGContextDrawRadialGradient(cg, glowGrad, center, s * 0.05, center, s * 0.42, 0);
    CGGradientRelease(glowGrad);
    CGContextRestoreGState(cg);

    // Rim highlight
    CGContextAddPath(cg, bgPath);
    CGContextSetRGBStrokeColor(cg, 1.0, 1.0, 1.0, 0.18);
    CGContextSetLineWidth(cg, fmax(1.0, s * 0.012));
    CGContextStrokePath(cg);
    CGPathRelease(bgPath);

    // Outer crisp white viewfinder ring
    CGContextSetRGBStrokeColor(cg, 1.0, 1.0, 1.0, 0.90);
    CGContextSetLineWidth(cg, fmax(1.5, s * 0.036));
    CGContextAddArc(cg, center.x, center.y, s * 0.255, 0.0, M_PI * 2.0, 0);
    CGContextStrokePath(cg);

    // Inner crimson record circle
    CGFloat dotR = s * 0.155;
    CGRect dotRect = CGRectMake(center.x - dotR, center.y - dotR, dotR * 2.0, dotR * 2.0);
    CGContextSaveGState(cg);
    CGContextAddEllipseInRect(cg, dotRect);
    CGContextClip(cg);
    CGFloat dotComps[] = {
        1.0, 0.34, 0.34, 1.0,
        0.84, 0.11, 0.20, 1.0
    };
    CGFloat dotLocs[] = {0.0, 1.0};
    CGGradientRef dotGrad = CGGradientCreateWithColorComponents(cs, dotComps, dotLocs, 2);
    CGContextDrawLinearGradient(
        cg, dotGrad,
        CGPointMake(CGRectGetMidX(dotRect), CGRectGetMaxY(dotRect)),
        CGPointMake(CGRectGetMidX(dotRect), CGRectGetMinY(dotRect)),
        0
    );
    CGGradientRelease(dotGrad);
    CGContextRestoreGState(cg);

    // Dual emerald audio waveform arcs (system + mic voice)
    CGContextSetRGBStrokeColor(cg, 0.28, 0.88, 0.60, 0.88);
    CGContextSetLineWidth(cg, fmax(1.2, s * 0.025));
    CGContextSetLineCap(cg, kCGLineCapRound);
    CGFloat waveR = s * 0.345;
    CGContextAddArc(cg, center.x, center.y, waveR, -M_PI * 0.18, M_PI * 0.18, 0);
    CGContextStrokePath(cg);
    CGContextAddArc(cg, center.x, center.y, waveR, M_PI * 0.82, M_PI * 1.18, 0);
    CGContextStrokePath(cg);

    CGColorSpaceRelease(cs);
    [NSGraphicsContext restoreGraphicsState];
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

static void append_be32(NSMutableData *buf, uint32_t v) {
    uint8_t b[4] = {
        (uint8_t)((v >> 24) & 0xFF),
        (uint8_t)((v >> 16) & 0xFF),
        (uint8_t)((v >> 8) & 0xFF),
        (uint8_t)(v & 0xFF),
    };
    [buf appendBytes:b length:4];
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc < 2) {
            fprintf(stderr, "Usage: %s <output_icns_path>\n", argv[0]);
            return 1;
        }
        NSString *outPath = [NSString stringWithUTF8String:argv[1]];

        // Standard Apple ICNS PNG chunk types (supported since macOS 10.7 -> macOS 26+)
        struct { const char tag[4]; NSInteger px; } specs[] = {
            {"icp4", 16},   // 16x16
            {"icp5", 32},   // 32x32
            {"ic11", 32},   // 16x16@2x
            {"icp6", 64},   // 64x64
            {"ic12", 64},   // 32x32@2x
            {"ic07", 128},  // 128x128
            {"ic13", 256},  // 128x128@2x
            {"ic08", 256},  // 256x256
            {"ic14", 512},  // 256x256@2x
            {"ic09", 512},  // 512x512
            {"ic10", 1024}, // 512x512@2x
        };

        NSMutableData *chunks = [NSMutableData data];
        for (size_t i = 0; i < sizeof(specs) / sizeof(specs[0]); i++) {
            NSData *png = render_icon_png(specs[i].px);
            if (!png) {
                fprintf(stderr, "Failed to render %ld px icon\n", (long)specs[i].px);
                return 1;
            }
            [chunks appendBytes:specs[i].tag length:4];
            append_be32(chunks, (uint32_t)(8 + png.length));
            [chunks appendData:png];
        }

        NSMutableData *icns = [NSMutableData dataWithCapacity:8 + chunks.length];
        [icns appendBytes:"icns" length:4];
        append_be32(icns, (uint32_t)(8 + chunks.length));
        [icns appendData:chunks];

        if (![icns writeToFile:outPath atomically:NO]) {
            fprintf(stderr, "Failed to write %s\n", outPath.UTF8String);
            return 1;
        }
        printf("Generated %s (%lu bytes)\n", outPath.UTF8String, (unsigned long)icns.length);
        return 0;
    }
}

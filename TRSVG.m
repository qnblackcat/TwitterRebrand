#import "TRSVG.h"
#import "TRCommon.h"
#import <dlfcn.h>

// CoreSVG is a private framework, so its few entry points are resolved at
// runtime instead of linking against it.
typedef const void* TRSVGDocumentRef;

static TRSVGDocumentRef (*SVGDocumentCreateFromData)(CFDataRef data, CFDictionaryRef options);
static CGSize (*SVGDocumentGetCanvasSize)(TRSVGDocumentRef document);
static void (*SVGContextDrawDocument)(CGContextRef context, TRSVGDocumentRef document);

static BOOL TRLoadCoreSVG(void) {
    static BOOL available = NO;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void* handle = dlopen("/System/Library/PrivateFrameworks/CoreSVG.framework/CoreSVG",
                              RTLD_LAZY);
        if (!handle) return;
        SVGDocumentCreateFromData = dlsym(handle, "CGSVGDocumentCreateFromData");
        SVGDocumentGetCanvasSize = dlsym(handle, "CGSVGDocumentGetCanvasSize");
        SVGContextDrawDocument = dlsym(handle, "CGContextDrawSVGDocument");
        available = SVGDocumentCreateFromData && SVGDocumentGetCanvasSize &&
                    SVGContextDrawDocument;
    });
    return available;
}

// Many glyphs of the pack are <svg fill="none"> with plain <path>s that set no fill of their
// own, and CoreSVG then draws nothing (grok_icon_stroke, media_tab_stroke, ...). Browsers
// would show them black. When no element sets a fill or a stroke, the root fill="none" is
// dropped; the clip-path attributes and <clipPath> blocks are removed first (they only trim
// the canvas, and their <rect fill="white"> would hide that no element sets a fill).
static NSData* TRSVGDataWithRootFill(NSData* data) {
    NSString* text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!text) return data;

    static NSRegularExpression *rootTag, *clipAttribute, *clipBlock, *fillAttribute, *anyFill;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        rootTag = [NSRegularExpression regularExpressionWithPattern:@"<svg\\b[^>]*>" options:0 error:nil];
        clipAttribute = [NSRegularExpression regularExpressionWithPattern:@"\\s+clip-path\\s*=\\s*\"[^\"]*\""
                                                                  options:0
                                                                    error:nil];
        clipBlock = [NSRegularExpression regularExpressionWithPattern:@"<clipPath\\b.*?</clipPath>"
                                                              options:NSRegularExpressionDotMatchesLineSeparators
                                                                error:nil];
        fillAttribute = [NSRegularExpression regularExpressionWithPattern:@"\\sfill\\s*=\\s*\"none\""
                                                                  options:0
                                                                    error:nil];
        anyFill = [NSRegularExpression regularExpressionWithPattern:@"\\sfill\\s*=" options:0 error:nil];
    });

    NSTextCheckingResult* root = [rootTag firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    if (!root) return data;
    NSRange rootFill = [fillAttribute rangeOfFirstMatchInString:text options:0 range:root.range];
    if (rootFill.location == NSNotFound) return data;

    NSMutableString* body = [[text substringFromIndex:NSMaxRange(root.range)] mutableCopy];
    for (NSRegularExpression* expression in @[ clipAttribute, clipBlock ]) {
        [expression replaceMatchesInString:body options:0 range:NSMakeRange(0, body.length) withTemplate:@""];
    }
    if ([body rangeOfString:@"stroke"].location != NSNotFound ||
        [anyFill firstMatchInString:body options:0 range:NSMakeRange(0, body.length)]) {
        return data;
    }

    NSString* head = [text substringWithRange:NSMakeRange(root.range.location, rootFill.location - root.range.location)];
    NSString* tail = [text substringWithRange:NSMakeRange(NSMaxRange(rootFill), NSMaxRange(root.range) - NSMaxRange(rootFill))];
    NSString* result = [NSString stringWithFormat:@"%@%@%@%@", [text substringToIndex:root.range.location],
                                                  head, tail, body];
    return [result dataUsingEncoding:NSUTF8StringEncoding];
}

// Parsed documents are kept for the life of the process: the pack is a few
// hundred small files and every glyph is requested many times.
static TRSVGDocumentRef TRDocumentForPath(NSString* path) {
    static NSMutableDictionary<NSString*, NSValue*>* documents;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        documents = [NSMutableDictionary dictionary];
    });

    @synchronized(documents) {
        NSValue* cached = documents[path];
        if (cached) return cached.pointerValue;

        TRSVGDocumentRef document = NULL;
        NSData* data = [NSData dataWithContentsOfFile:path];
        if (data) document = SVGDocumentCreateFromData((__bridge CFDataRef)TRSVGDataWithRootFill(data), NULL);
        // A failed parse is cached as NULL so it is not retried on every lookup.
        documents[path] = [NSValue valueWithPointer:document];
        return document;
    }
}

UIImage* TRImageFromSVGFile(NSString* path, CGSize size, CGFloat scale,
                            UIImageRenderingMode renderingMode) {
    if (size.width <= 0 || size.height <= 0 || scale <= 0) return nil;
    if (!TRLoadCoreSVG()) return nil;

    TRSVGDocumentRef document = TRDocumentForPath(path);
    if (!document) return nil;

    CGSize canvas = SVGDocumentGetCanvasSize(document);
    if (canvas.width <= 0 || canvas.height <= 0) return nil;

    UIGraphicsImageRendererFormat* format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = scale;
    format.opaque = NO;
    UIGraphicsImageRenderer* renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size
                                                                              format:format];
    UIImage* image = [renderer imageWithActions:^(UIGraphicsImageRendererContext* rendererContext) {
        CGContextRef context = rendererContext.CGContext;
        CGFloat fit = MIN(size.width / canvas.width, size.height / canvas.height);
        CGFloat width = canvas.width * fit;
        CGFloat height = canvas.height * fit;

        // CoreSVG expects a bottom-left origin, UIKit's renderer is top-left.
        CGContextTranslateCTM(context, (size.width - width) / 2,
                              (size.height - height) / 2 + height);
        CGContextScaleCTM(context, fit, -fit);
        SVGContextDrawDocument(context, document);
    }];
    return [image imageWithRenderingMode:renderingMode];
}

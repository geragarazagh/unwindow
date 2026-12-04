// capture APPEARANCE SCALE: reads AppKit's own pictures of the three window buttons on this Mac, out of sight (a window
// never ordered front, at -5000,-5000), forced to look key and active (isKeyWindow, _hasActiveAppearance, NSApp.isActive,
// NSThemeFrame._currentThemeStateIsActive overridden in this process only), and saves each SwiftUI.ImageLayer's contents
// as raw premultiplied extended-sRGB float: APPEARANCE-<button>-<n>.f32, 44 x 44 px at 2x. A backing scale up to 16
// (SkyLight's limit) did not make SwiftUI render them larger. Build: clang -fobjc-arc -framework AppKit -framework
// QuartzCore capture.m. Opus 5.5, 2026-12-04.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
@interface KW:NSWindow @end @implementation KW -(BOOL)isKeyWindow{return YES;} -(BOOL)isMainWindow{return YES;} -(BOOL)_isKeyWindow{return YES;} -(BOOL)hasKeyAppearance{return YES;} -(BOOL)_hasKeyAppearance{return YES;} -(BOOL)_hasActiveAppearance{return YES;} -(BOOL)_hasActiveAppearanceIgnoringKeyFocus{return YES;} -(BOOL)_isKeyWindowIgnoringFocus{return YES;} @end
static BOOL yes(id s,SEL c){return YES;}
static double SC=2; static double scf(id s,SEL c){return SC;}
static void save(CGImageRef im,NSString*name){ size_t w=CGImageGetWidth(im),h=CGImageGetHeight(im); CGColorSpaceRef cs=CGColorSpaceCreateWithName(kCGColorSpaceExtendedSRGB);
  NSMutableData*raw=[NSMutableData dataWithLength:w*h*16];
  CGContextRef cx=CGBitmapContextCreate(raw.mutableBytes,w,h,32,w*16,cs,kCGImageAlphaPremultipliedLast|kCGBitmapFloatComponents|kCGBitmapByteOrder32Little);
  CGContextDrawImage(cx,CGRectMake(0,0,w,h),im); CGContextRelease(cx); CGColorSpaceRelease(cs);
  [raw writeToFile:name atomically:NO]; printf("saved %s %zux%zu\n",name.UTF8String,w,h);}
int main(int c,char**a){@autoreleasepool{
 SC=atof(a[2]); for(NSString*sel in @[@"backingScaleFactor",@"_backingScaleFactorForDrawing",@"_effectiveBackingScaleFactorForLayout"]) class_replaceMethod([NSView class],NSSelectorFromString(sel),(IMP)scf,"d"); class_replaceMethod([NSWindow class],@selector(backingScaleFactor),(IMP)scf,"d"); class_replaceMethod([NSWindow class],NSSelectorFromString(@"_displayScale"),(IMP)scf,"d"); class_replaceMethod([NSScreen class],@selector(backingScaleFactor),(IMP)scf,"d");
 class_replaceMethod(objc_getClass("NSThemeFrame"),NSSelectorFromString(@"_currentThemeStateIsActive"),(IMP)yes,"c");
 class_replaceMethod([NSApplication class],@selector(isActive),(IMP)yes,"c@:");
 [NSApplication sharedApplication];
 NSApp.appearance=[NSAppearance appearanceNamed:@(a[1])];
 double sc=atof(a[2]);
 KW*w=[[KW alloc] initWithContentRect:NSMakeRect(-5000,-5000,300,200) styleMask:15 backing:2 defer:NO];
 ((void(*)(id,SEL,double))objc_msgSend)(w,NSSelectorFromString(@"_setBackingScaleFactor:"),sc);
 ((void(*)(id,SEL,double,id))objc_msgSend)(w,NSSelectorFromString(@"_postWindowDidChangeBackingPropertiesAndDisplayWindowForPreviousBackingScaleFactor:previousColorSpace:"),2.0,w.colorSpace); for(int bi=0;bi<3;bi++){NSView*v=[w standardWindowButton:bi].subviews.firstObject; [v viewDidChangeBackingProperties]; v.needsLayout=YES; v.needsDisplay=YES;}
 w.styleMask=NSWindowStyleMaskBorderless; w.styleMask=15; ((void(*)(id,SEL,double))objc_msgSend)(w,NSSelectorFromString(@"_setBackingScaleFactor:"),sc); for(int bi=0;bi<3;bi++){NSView*v=[w standardWindowButton:bi].subviews.firstObject; [v viewDidChangeBackingProperties];}
 printf("backing %.1f\n",w.backingScaleFactor);
 [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidBecomeKeyNotification object:w];
 [[NSNotificationCenter defaultCenter] postNotificationName:NSApplicationDidBecomeActiveNotification object:NSApp];
 for(int i=0;i<20;i++){ [w displayIfNeeded]; [CATransaction flush]; [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]]; }
 int k=0; for(int bi=0;bi<3;bi++){ NSButton*b=[w standardWindowButton:bi]; NSView*v=b.subviews.firstObject;
  for(CALayer*x in v.layer.sublayers) if(x.contents && CFGetTypeID((__bridge CFTypeRef)x.contents)==CGImageGetTypeID()) save((__bridge CGImageRef)x.contents,[NSString stringWithFormat:@"%s-%d-%d.f32",a[1],bi,k++]);}
}}

// Native macOS terminal player. Build with ./build.sh on a Mac with Xcode tools.
#import <AVFoundation/AVFoundation.h>
#include <mach-o/getsect.h>
#include <mach-o/ldsyms.h>
#include <signal.h>
#include <sys/ioctl.h>
#include <unistd.h>

static volatile sig_atomic_t interrupted;
static void stop(int sig) { interrupted = sig; }

static int color256(const uint8_t *p) {
    return 16 + 36*((p[2]*5+127)/255) + 6*((p[1]*5+127)/255) + (p[0]*5+127)/255;
}

static void draw(CVPixelBufferRef frame, BOOL palette) {
    struct winsize ws = {0};
    ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws);
    int cols = MIN(ws.ws_col ?: 80, 320), rows = MIN(ws.ws_row ?: 24, 160);
    int w = (int)CVPixelBufferGetWidth(frame), h = (int)CVPixelBufferGetHeight(frame);
    // One terminal cell is roughly twice as tall as wide; ▄ holds two pixels.
    int W = MAX(1, MIN(cols, rows*2*w/h)), H = MAX(1, MIN(rows, W*h/(2*w)));
    if (CVPixelBufferLockBaseAddress(frame, kCVPixelBufferLock_ReadOnly)) return;
    const uint8_t *base = CVPixelBufferGetBaseAddress(frame);
    size_t stride = CVPixelBufferGetBytesPerRow(frame);
    static int oldCols, oldRows;
    if (oldCols != cols || oldRows != rows) {
        fputs("\033[0m\033[2J", stdout); // Clear old letterboxing after a resize.
        oldCols = cols; oldRows = rows;
    }
    for (int y = 0; y < H; y++) {
        printf("\033[%d;%dH", (rows-H)/2+y+1,(cols-W)/2+1);
        const uint8_t *a = base + (y*2*h/(H*2))*stride;
        const uint8_t *b = base + ((y*2+1)*h/(H*2))*stride;
        for (int x = 0; x < W; x++) {
            int i = (x*w/W)*4;
            if (palette) printf("\033[48;5;%d;38;5;%dm▄", color256(a+i),color256(b+i));
            else printf("\033[48;2;%d;%d;%d;38;2;%d;%d;%dm▄",a[i+2],a[i+1],a[i],b[i+2],b[i+1],b[i]);
        }
    }
    fflush(stdout);
    CVPixelBufferUnlockBaseAddress(frame, kCVPixelBufferLock_ReadOnly);
}

int main(int argc, char **argv) { @autoreleasepool {
    if (argc > 1 && !strcmp(argv[1], "--help")) {
        puts("saycena [announcement]"); return 0;
    }
    if (!isatty(STDOUT_FILENO)) { fputs("saycena: run in a terminal to see the video\n",stderr); return 1; }
    signal(SIGINT,stop); signal(SIGTERM,stop); signal(SIGHUP,stop);
    // AVPlayer opens file URLs. Stage the embedded bytes in a private temporary file.
    unsigned long size = 0;
    const void *bytes = getsectiondata(&_mh_execute_header, "__TEXT", "__sting", &size);
    NSData *clip = [NSData dataWithBytesNoCopy:(void *)bytes length:size freeWhenDone:NO];
    NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSUUID.UUID.UUIDString stringByAppendingString:@".mp4"]]];
    NSError *writeError = nil;
    if (![clip writeToURL:url options:NSDataWritingWithoutOverwriting error:&writeError]) {
        fprintf(stderr,"saycena: %s\n",writeError.localizedDescription.UTF8String); return 1;
    }
    fputs("\033[?1049h\033[?25l", stdout); fflush(stdout);
    BOOL palette = [NSProcessInfo.processInfo.environment[@"TERM_PROGRAM"] isEqual:@"Apple_Terminal"];
    AVPlayerItem *item = [AVPlayerItem playerItemWithURL:url];
    AVPlayerItemVideoOutput *frames = [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:
        @{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA)}];
    [item addOutput:frames];
    AVPlayer *player = [AVPlayer playerWithPlayerItem:item]; player.volume = .65;
    __block BOOL ended = NO;
    id observer = [NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:item queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note){ ended = YES; }];
    [player play];
    NSString *error = nil;
    double lastFrame = NSProcessInfo.processInfo.systemUptime;
    while (!ended && !interrupted) { @autoreleasepool {
        if (item.status == AVPlayerItemStatusFailed) { error = item.error.localizedDescription; break; }
        CMTime now = player.currentTime;
        double clock = NSProcessInfo.processInfo.systemUptime;
        if ([frames hasNewPixelBufferForItemTime:now]) {
            CVPixelBufferRef frame = [frames copyPixelBufferForItemTime:now itemTimeForDisplay:NULL];
            if (frame) { draw(frame,palette); CVPixelBufferRelease(frame); lastFrame = clock; }
        }
        if (clock-lastFrame > 5) { error = @"Could not play the embedded clip."; break; }
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1./18]];
    }}
    [player pause]; [NSNotificationCenter.defaultCenter removeObserver:observer];
    [NSFileManager.defaultManager removeItemAtURL:url error:nil];
    fputs("\033[0m\033[?25h\033[?1049l",stdout); fflush(stdout);
    if (error) { fprintf(stderr,"saycena: %s\n",error.UTF8String); return 1; }
    return interrupted ? 128+interrupted : 0;
}}

#import <Cocoa/Cocoa.h>
#import <CoreText/CoreText.h>
#include <ctype.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <time.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>

#include "EnginePlatformMac.h"
#include <SDL_syswm.h>
#include <GLES3/gl3.h>
#include "system4.h"
#include "system4/cg.h"
#include "system4/file.h"
#include "xsystem4.h"
#include "modifier_api.h"

// Forward declarations instead of gfx/gfx.h (Cocoa's MacTypes.h defines Point)
typedef struct texture Texture;
Texture *gfx_main_surface(void);
float gfx_get_frame_rate(void);
int gfx_save_texture(Texture *t, const char *path, enum cg_type);
bool gfx_is_fullscreen(void);
bool gfx_set_fullscreen(bool enable);
void gfx_toggle_fullscreen(void);
void gfx_update_screen_scale(void);
void gfx_set_wait_vsync(bool wait);
bool gfx_get_wait_vsync(void);
void system_service_persist_wait_vsync(bool wait);
void system_service_note_frame_presented(void);

static pthread_mutex_t s_cmd_mutex = PTHREAD_MUTEX_INITIALIZER;
static SDL_Window *s_sdl_window = NULL;
static __weak NSWindow *s_sdl_nswindow = nil;
static id<NSObject> s_headless_activity = nil;
static bool s_headless_fullscreen = false;
static SDL_Rect s_headless_saved_win_rect = {0, 0, 0, 0};
static NSWindowStyleMask s_headless_saved_style = 0;
static bool s_headless_has_saved_style = false;
static alicehub_macos_window_ready_fn s_window_ready_cb = NULL;
static bool s_pending_toggle_fullscreen = false;
static bool s_pending_reset_window = false;
static bool s_pending_fit_desktop = false;
static int s_pending_win_w = 0;
static int s_pending_win_h = 0;
static bool s_pending_screenshot = false;
static alicehub_macos_screenshot_done_fn s_screenshot_done_cb = NULL;
static bool s_pending_vsync_change = false;
static bool s_vsync_enabled = true;
static GLint s_last_drawable_vp[4] = {0, 0, 0, 0};
static uint64_t s_last_frame_end_ns = 0;

bool alicehub_macos_is_headless(void)
{
    static int s_cached = -1;
    if (s_cached < 0) {
        const char *env = getenv("ALICEHUB_HEADLESS");
        s_cached = (env && env[0] != '\0' && strcmp(env, "0") != 0) ? 1 : 0;
    }
    return s_cached != 0;
}

static bool is_fast_unpaced_mode(void)
{
    const char *env = getenv("ALICEHUB_FAST");
    return env && env[0] != '\0' && strcmp(env, "0") != 0;
}

static NSWindow *resolve_sdl_nswindow(SDL_Window *window)
{
    SDL_Window *target_win = window ? window : s_sdl_window;
    if (target_win) {
        SDL_SysWMinfo wminfo;
        SDL_VERSION(&wminfo.version);
        if (SDL_GetWindowWMInfo(target_win, &wminfo) && wminfo.subsystem == SDL_SYSWM_COCOA && wminfo.info.cocoa.window) {
            s_sdl_nswindow = wminfo.info.cocoa.window;
            return wminfo.info.cocoa.window;
        }
    }
    NSWindow *cached = s_sdl_nswindow;
    if (cached)
        return cached;
    Class sdlWinClass = NSClassFromString(@"SDLWindow");
    for (NSWindow *w in NSApp.windows) {
        if (sdlWinClass && [w isKindOfClass:sdlWinClass]) {
            s_sdl_nswindow = w;
            return w;
        }
    }
    return nil;
}

static void enforce_headless_nswindow(NSWindow *w)
{
    if (!w)
        return;
    w.alphaValue = 0.0;
    w.ignoresMouseEvents = YES;
    w.sharingType = NSWindowSharingNone;
    w.collectionBehavior |= (NSWindowCollectionBehaviorTransient |
                             NSWindowCollectionBehaviorIgnoresCycle |
                             NSWindowCollectionBehaviorStationary);
    w.animationBehavior = NSWindowAnimationBehaviorNone;
    [w orderWindow:NSWindowBelow relativeTo:0];
}

static void wait_until_uptime_ns(uint64_t target_ns)
{
    static mach_timebase_info_data_t s_tb = {0, 0};
    if (s_tb.denom == 0)
        mach_timebase_info(&s_tb);
    uint64_t now_ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (target_ns <= now_ns || s_tb.numer == 0)
        return;
    uint64_t delta_ns = target_ns - now_ns;
    uint64_t delta_abs = (uint64_t)((__uint128_t)delta_ns * s_tb.denom / s_tb.numer);
    mach_wait_until(mach_absolute_time() + delta_abs);
}

static void pace_vsync_60fps_on_high_refresh(SDL_Window *window)
{
    bool headless = alicehub_macos_is_headless();
    if (!gfx_get_wait_vsync() || (headless && is_fast_unpaced_mode())) {
        s_last_frame_end_ns = 0;
        return;
    }
    static int s_cached_max_fps = 0;
    static CGDirectDisplayID s_cached_display_id = 0;
    static uint32_t s_refresh_check_counter = 0;
    if ((s_refresh_check_counter++ & 63u) == 0 && [NSThread isMainThread]) {
        @autoreleasepool {
            NSWindow *nswin = resolve_sdl_nswindow(window);
            NSScreen *scr = (nswin ? nswin.screen : nil) ?: [NSScreen mainScreen];
            NSNumber *num = scr ? scr.deviceDescription[@"NSScreenNumber"] : nil;
            CGDirectDisplayID did = num ? (CGDirectDisplayID)num.unsignedIntValue : 0;
            int max_fps = scr ? (int)scr.maximumFramesPerSecond : 60;
            if (did != s_cached_display_id || max_fps != s_cached_max_fps) {
                s_cached_display_id = did;
                s_cached_max_fps = max_fps;
                s_last_frame_end_ns = 0;
            }
        }
    }
    // On standard 60Hz displays in normal visible mode, SDL_GL_SetSwapInterval(1) hardware-paces
    // at 60Hz directly. In headless mode SwapInterval is 0 to avoid occluded display-link stalls,
    // so always pace to 16.6667ms (60.0 FPS) just like >65Hz ProMotion displays.
    if (!headless && s_cached_max_fps <= 65) {
        s_last_frame_end_ns = 0;
        return;
    }
    const uint64_t kFramePeriod60HzNs = 16666667ULL;
    uint64_t now_ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    uint64_t target_end_ns = (s_last_frame_end_ns > 0) ? (s_last_frame_end_ns + kFramePeriod60HzNs) : 0;
    if (target_end_ns > now_ns + 250000ULL && (target_end_ns - now_ns) < 17500000ULL) {
        wait_until_uptime_ns(target_end_ns);
        now_ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    }
    if (target_end_ns > 0 && now_ns >= target_end_ns && (now_ns - target_end_ns) < 2000000ULL) {
        s_last_frame_end_ns = target_end_ns;
    } else {
        s_last_frame_end_ns = now_ns;
    }
}

static CGFloat query_screen_notch_top_points(NSScreen *screen)
{
    if (!screen)
        return 0.0;
    static CGDirectDisplayID s_cached_id = 0;
    static int s_cached_screen_h = 0;
    static CGFloat s_cached_notch = 0.0;

    NSNumber *num = screen.deviceDescription[@"NSScreenNumber"];
    CGDirectDisplayID did = num ? (CGDirectDisplayID)num.unsignedIntValue : 0;
    int screen_h = (int)lround(screen.frame.size.height);

    CGFloat top = screen.safeAreaInsets.top;
    if (@available(macOS 12.0, *)) {
        CGFloat auxL = screen.auxiliaryTopLeftArea.size.height;
        CGFloat auxR = screen.auxiliaryTopRightArea.size.height;
        if (auxL > top)
            top = auxL;
        if (auxR > top)
            top = auxR;
    }
    if (top > 0.0) {
        s_cached_id = did;
        s_cached_screen_h = screen_h;
        s_cached_notch = top;
        return top;
    }
    // SDL borderless fullscreen (SetSystemUIMode kUIModeAllHidden) can zero out
    // safeAreaInsets.top while the window still spans the full physical panel height.
    if (did != 0 && did == s_cached_id && screen_h == s_cached_screen_h)
        return s_cached_notch;
    return 0.0;
}

const char *alicehub_macos_window_title(void)
{
    static char *s_title = NULL;
    static bool s_resolved = false;
    if (!s_resolved) {
        s_resolved = true;
        @autoreleasepool {
            NSBundle *bundle = [NSBundle mainBundle];
            NSString *name = [bundle objectForInfoDictionaryKey:@"CFBundleDisplayName"];
            if (![name isKindOfClass:[NSString class]] || name.length == 0)
                name = [bundle objectForInfoDictionaryKey:@"CFBundleName"];
            if ([name isKindOfClass:[NSString class]] && name.length > 0)
                s_title = strdup(name.UTF8String);
        }
    }
    return s_title;
}

static NSString *resolve_system_font_spec(NSString *postScriptName)
{
    CTFontRef font = CTFontCreateWithName((__bridge CFStringRef)postScriptName, 12.0, NULL);
    if (!font)
        return nil;
    NSString *actualPS = CFBridgingRelease(CTFontCopyPostScriptName(font));
    NSURL *url = CFBridgingRelease(CTFontCopyAttribute(font, kCTFontURLAttribute));
    CFRelease(font);
    if (![actualPS isEqualToString:postScriptName] || !url || !url.path)
        return nil;
    if (![[NSFileManager defaultManager] isReadableFileAtPath:url.path])
        return nil;
    return [NSString stringWithFormat:@"%@#%@", url.path, postScriptName];
}

void alicehub_macos_setup_system_fonts(void)
{
    @autoreleasepool {
        NSString *jp = resolve_system_font_spec(@"HiraginoSans-W3");
        NSString *sc = resolve_system_font_spec(@"PingFangSC-Medium");
        if (!sc)
            sc = resolve_system_font_spec(@"STHeitiSC-Medium");
        if (!sc)
            sc = jp;

        if (jp) {
            setenv("XSYSTEM4_FONT_GOTHIC", jp.UTF8String, 0);
            setenv("XSYSTEM4_FONT_MINCHO", jp.UTF8String, 0);
        }
        if (sc) {
            setenv("XSYSTEM4_FONT_GOTHIC_SC", sc.UTF8String, 0);
            setenv("XSYSTEM4_FONT_MINCHO_SC", sc.UTF8String, 0);
        }
    }
}

void alicehub_macos_configure_angle_libraries(void)
{
    @autoreleasepool {
        // Force Google ANGLE to use its native Apple Metal backend instead of legacy CGL OpenGL 4.1
        setenv("ANGLE_DEFAULT_PLATFORM", "metal", 1);
        SDL_SetHint(SDL_HINT_OPENGL_ES_DRIVER, "1");
        SDL_SetHint("SDL_MAC_MOUSE_FOCUS_CLICKTHROUGH", "1");
        SDL_SetHint("SDL_MOUSE_FOCUS_CLICKTHROUGH", "1");
        if (alicehub_macos_is_headless()) {
            setenv("SDL_AUDIODRIVER", "dummy", 0);
            setenv("XSYSTEM4_NO_ERROR_BOX", "1", 0);
            // Pre-initialize SDLApplication in Accessory policy without activateIgnoringOtherApps
            // so SDL2's Cocoa_RegisterApp() skips Regular policy & foreground activation while
            // Cocoa_PumpEvents keeps pumping the full AppKit/Menu/SwiftUI runloop every frame.
            if (NSApp == nil) {
                Class appCls = NSClassFromString(@"SDLApplication") ?: [NSApplication class];
                [appCls sharedApplication];
                [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
                [NSApp finishLaunching];
            } else {
                [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
            }
        }
        const char *app_name = alicehub_macos_window_title();
        if (app_name)
            SDL_SetHint(SDL_HINT_APP_NAME, app_name);

        NSFileManager *fm = [NSFileManager defaultManager];
        NSMutableArray<NSString *> *candidates = [NSMutableArray array];

        const char *envDir = getenv("ALICEHUB_ANGLE_DIR");
        if (envDir && envDir[0]) {
            [candidates addObject:[NSString stringWithUTF8String:envDir]];
        }
        NSString *fwDir = [[NSBundle mainBundle] privateFrameworksPath];
        if (fwDir) {
            [candidates addObject:fwDir];
        }
        NSString *execPath = [[NSBundle mainBundle] executablePath];
        if (execPath) {
            NSString *execDir = [execPath stringByDeletingLastPathComponent];
            [candidates addObject:[[execDir stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"Frameworks"]];
            [candidates addObject:execDir];
        }

        for (NSString *dir in candidates) {
            NSString *egl = [dir stringByAppendingPathComponent:@"libEGL.dylib"];
            NSString *gles = [dir stringByAppendingPathComponent:@"libGLESv2.dylib"];
            if ([fm isReadableFileAtPath:egl] && [fm isReadableFileAtPath:gles]) {
                setenv("SDL_VIDEO_EGL_DRIVER", egl.UTF8String, 0);
                setenv("SDL_VIDEO_GL_DRIVER", gles.UTF8String, 0);
                break;
            }
        }
    }
}

void alicehub_macos_set_window_ready_callback(alicehub_macos_window_ready_fn cb)
{
    pthread_mutex_lock(&s_cmd_mutex);
    s_window_ready_cb = cb;
    pthread_mutex_unlock(&s_cmd_mutex);
}

void alicehub_macos_prepare_window(SDL_Window *window)
{
    @autoreleasepool {
        // Warm up hardware notch metrics before SDL enters borderless fullscreen.
        (void)query_screen_notch_top_points([NSScreen mainScreen]);
        s_sdl_window = window;
        NSWindow *nswin = resolve_sdl_nswindow(window);
        if (alicehub_macos_is_headless()) {
            [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
            enforce_headless_nswindow(nswin);
            if (!s_headless_activity) {
                s_headless_activity = [[NSProcessInfo processInfo]
                    beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep
                                      reason:@"AliceHub Headless Offscreen Verification"];
            }
        }
        const char *title = alicehub_macos_window_title();
        if (window && title) {
            SDL_SetWindowTitle(window, title);
        }
        if (!alicehub_macos_is_headless()) {
            NSString *iconPath = [[NSBundle mainBundle] pathForResource:@"AppIcon" ofType:@"icns"];
            if (iconPath) {
                NSImage *icon = [[NSImage alloc] initWithContentsOfFile:iconPath];
                if (icon)
                    [NSApp setApplicationIconImage:icon];
            }
        }
        alicehub_macos_window_ready_fn cb = NULL;
        pthread_mutex_lock(&s_cmd_mutex);
        cb = s_window_ready_cb;
        pthread_mutex_unlock(&s_cmd_mutex);
        if (cb)
            cb();
    }
}

bool alicehub_macos_headless_set_fullscreen(SDL_Window *window, bool enable)
{
    if (!window)
        return false;
    if (s_headless_fullscreen == enable)
        return true;
    @autoreleasepool {
        NSWindow *nswin = resolve_sdl_nswindow(window);
        NSScreen *screen = (nswin ? nswin.screen : nil) ?: [NSScreen mainScreen];
        if (enable) {
            SDL_GetWindowPosition(window, &s_headless_saved_win_rect.x, &s_headless_saved_win_rect.y);
            SDL_GetWindowSize(window, &s_headless_saved_win_rect.w, &s_headless_saved_win_rect.h);
            if (nswin) {
                s_headless_saved_style = nswin.styleMask;
                s_headless_has_saved_style = true;
                nswin.styleMask = NSWindowStyleMaskBorderless;
            }
            s_headless_fullscreen = true;
            if (screen && nswin) {
                [nswin setFrame:screen.frame display:NO];
                SDL_SetWindowSize(window, (int)lround(screen.frame.size.width), (int)lround(screen.frame.size.height));
            }
        } else {
            s_headless_fullscreen = false;
            if (nswin && s_headless_has_saved_style) {
                nswin.styleMask = s_headless_saved_style;
            }
            if (s_headless_saved_win_rect.w > 0 && s_headless_saved_win_rect.h > 0) {
                SDL_SetWindowSize(window, s_headless_saved_win_rect.w, s_headless_saved_win_rect.h);
                SDL_SetWindowPosition(window, s_headless_saved_win_rect.x, s_headless_saved_win_rect.y);
            }
        }
        enforce_headless_nswindow(nswin);
    }
    gfx_update_screen_scale();
    return true;
}

bool alicehub_macos_headless_is_fullscreen(void)
{
    return s_headless_fullscreen;
}

int alicehub_macos_fullscreen_safe_top_inset(SDL_Window *window)
{
    if (!window || !gfx_is_fullscreen() || ![NSThread isMainThread])
        return 0;
    @autoreleasepool {
        NSWindow *target = resolve_sdl_nswindow(window);
        if (target && !alicehub_macos_is_headless() && !target.isVisible)
            target = nil;
        NSScreen *screen = (target ? target.screen : nil) ?: [NSScreen mainScreen];
        if (!screen)
            return 0;
        CGFloat safeTop = query_screen_notch_top_points(screen);
        if (safeTop <= 0.0)
            return 0;
        if (target && target.contentView) {
            NSRect contentInWin = [target.contentView convertRect:target.contentView.bounds toView:nil];
            NSRect contentOnScreen = [target convertRectToScreen:contentInWin];
            CGFloat safeCeilingY = NSMaxY(screen.frame) - safeTop;
            CGFloat overlap = NSMaxY(contentOnScreen) - safeCeilingY;
            return overlap > 0.5 ? (int)ceil(overlap) : 0;
        }
        return (int)ceil(safeTop);
    }
}

void alicehub_macos_bind_drawable(SDL_Window *window, const SDL_Rect *viewport)
{
    glBindFramebuffer(GL_FRAMEBUFFER, 0);
    int w = 0, h = 0, drawable_w = 0, drawable_h = 0;
    SDL_GetWindowSize(window, &w, &h);
    SDL_GL_GetDrawableSize(window, &drawable_w, &drawable_h);
    // sdl.viewport is in top-down SDL window points; glViewport uses bottom-up pixels.
    int bottom_y = (h > 0) ? (h - viewport->y - viewport->h) : viewport->y;
    if (bottom_y < 0)
        bottom_y = 0;
    if (w > 0 && h > 0 && drawable_w > 0 && drawable_h > 0) {
        s_last_drawable_vp[0] = (GLint)((int64_t)viewport->x * drawable_w / w);
        s_last_drawable_vp[1] = (GLint)((int64_t)bottom_y * drawable_h / h);
        s_last_drawable_vp[2] = (GLint)((int64_t)viewport->w * drawable_w / w);
        s_last_drawable_vp[3] = (GLint)((int64_t)viewport->h * drawable_h / h);
    } else {
        s_last_drawable_vp[0] = viewport->x;
        s_last_drawable_vp[1] = bottom_y;
        s_last_drawable_vp[2] = viewport->w;
        s_last_drawable_vp[3] = viewport->h;
    }
    glViewport(s_last_drawable_vp[0], s_last_drawable_vp[1], s_last_drawable_vp[2], s_last_drawable_vp[3]);
}

static void apply_window_size_internal(SDL_Window *window, int target_w, int target_h, bool fit_usable_area)
{
    if (!window || target_w <= 0 || target_h <= 0)
        return;
    if (gfx_is_fullscreen())
        gfx_set_fullscreen(false);

    int display_id = SDL_GetWindowDisplayIndex(window);
    if (display_id < 0)
        display_id = 0;
    SDL_Rect bounds = { 0, 0, target_w, target_h };
    if (SDL_GetDisplayUsableBounds(display_id, &bounds) == 0) {
        int border_top = 0, border_left = 0, border_bot = 0, border_right = 0;
        if (SDL_GetWindowBordersSize(window, &border_top, &border_left, &border_bot, &border_right) < 0) {
            border_top = border_left = border_bot = border_right = 0;
        }
        int avail_w = bounds.w - (border_left + border_right);
        int avail_h = bounds.h - (border_top + border_bot);
        if (avail_w > 0 && avail_h > 0 && (fit_usable_area || target_w > avail_w || target_h > avail_h)) {
            double sx = (double)avail_w / (double)target_w;
            double sy = (double)avail_h / (double)target_h;
            double scale = sx < sy ? sx : sy;
            target_w = max(1, (int)(target_w * scale));
            target_h = max(1, (int)(target_h * scale));
        }
        SDL_SetWindowSize(window, target_w, target_h);
        int pos_x = bounds.x + border_left + (avail_w - target_w) / 2;
        int pos_y = bounds.y + border_top + (avail_h - target_h) / 2;
        SDL_SetWindowPosition(window, pos_x, pos_y);
    } else {
        SDL_SetWindowSize(window, target_w, target_h);
        SDL_SetWindowPosition(window, SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED);
    }
    if (alicehub_macos_is_headless()) {
        @autoreleasepool {
            enforce_headless_nswindow(resolve_sdl_nswindow(window));
        }
    }
    gfx_update_screen_scale();
}

static void apply_window_size_centered(SDL_Window *window, int target_w, int target_h)
{
    apply_window_size_internal(window, target_w, target_h, false);
}

char *alicehub_macos_default_screenshot_path(void)
{
    @autoreleasepool {
        NSArray<NSString *> *pics = NSSearchPathForDirectoriesInDomains(NSPicturesDirectory, NSUserDomainMask, YES);
        NSString *baseDir = pics.firstObject ?: [NSHomeDirectory() stringByAppendingPathComponent:@"Pictures"];
        const char *title_c = alicehub_macos_window_title();
        NSString *title = title_c ? [NSString stringWithUTF8String:title_c] : @"xsystem4";
        NSString *shotDir = [baseDir stringByAppendingPathComponent:[title stringByAppendingString:@"截图"]];
        [[NSFileManager defaultManager] createDirectoryAtPath:shotDir
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
        time_t now = time(NULL);
        struct tm tm_now;
        localtime_r(&now, &tm_now);
        char ts[64];
        strftime(ts, sizeof(ts), "%Y%m%d_%H%M%S", &tm_now);
        NSString *fullPath = [shotDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@_%s.png", title, ts]];
        return xstrdup(fullPath.UTF8String);
    }
}

/*
 * Unattended verification aid (no effect unless the variable is set):
 *   ALICEHUB_AUTOINPUT="<ms>:click:<x>:<y>;<ms>:key:<name>;<ms>:shot:<png>;<ms>:quit"
 *   further verbs: "<ms>:fullscreen" (toggle), "<ms>:winfo" (log window geometry),
 *   "<ms>:menukey:<c>" (Command-<c> through the main menu), "<ms>:postkey:<c>"
 *   (Command-<c> posted to the event queue, like a real key press), "<ms>:uishot:<png>"
 *   (render the visible AppKit windows other than the game's, e.g. the
 *   modifier panel), "<ms>:state" (log the modifier live-state JSON)
 * <ms> counts from the first presented frame; <x>,<y> are logical game pixels.
 * Clicks are pushed as touch-mouse events, which the engine routes through
 * its synthetic cursor, so the real pointer is never moved. Keys use SDL key
 * names ("Return", "Escape", "Space", ...). Shots save the main surface.
 */
enum autoinput_kind { AUTOINPUT_CLICK, AUTOINPUT_KEY, AUTOINPUT_SHOT, AUTOINPUT_QUIT,
    AUTOINPUT_FULLSCREEN, AUTOINPUT_WINFO, AUTOINPUT_MENUKEY, AUTOINPUT_POSTKEY, AUTOINPUT_UISHOT,
    AUTOINPUT_STATE };
struct autoinput_step {
    uint32_t at_ms;
    enum autoinput_kind kind;
    int x, y;
    SDL_Keycode key;
    char *path;
};
static struct autoinput_step *s_autoinput = NULL;
static size_t s_nr_autoinput = 0, s_next_autoinput = 0;

static void autoinput_parse(void)
{
    const char *spec = getenv("ALICEHUB_AUTOINPUT");
    if (!spec || !spec[0])
        return;
    char *copy = strdup(spec);
    for (char *save = NULL, *tok = strtok_r(copy, ";", &save); tok; tok = strtok_r(NULL, ";", &save)) {
        char *ms_end = NULL;
        unsigned long at = strtoul(tok, &ms_end, 10);
        if (!ms_end || *ms_end != ':')
            continue;
        char *verb = ms_end + 1;
        char *arg = strchr(verb, ':');
        if (arg)
            *arg++ = '\0';
        struct autoinput_step st = { .at_ms = (uint32_t)at };
        if (!strcmp(verb, "click") && arg) {
            st.kind = AUTOINPUT_CLICK;
            if (sscanf(arg, "%d,%d", &st.x, &st.y) != 2 && sscanf(arg, "%d:%d", &st.x, &st.y) != 2)
                continue;
        } else if (!strcmp(verb, "key") && arg) {
            st.kind = AUTOINPUT_KEY;
            st.key = SDL_GetKeyFromName(arg);
            if (st.key == SDLK_UNKNOWN)
                continue;
        } else if (!strcmp(verb, "shot") && arg) {
            st.kind = AUTOINPUT_SHOT;
            st.path = strdup(arg);
        } else if (!strcmp(verb, "quit")) {
            st.kind = AUTOINPUT_QUIT;
        } else if (!strcmp(verb, "fullscreen")) {
            st.kind = AUTOINPUT_FULLSCREEN;
        } else if (!strcmp(verb, "winfo")) {
            st.kind = AUTOINPUT_WINFO;
        } else if (!strcmp(verb, "menukey") && arg) {
            st.kind = AUTOINPUT_MENUKEY;
            st.path = strdup(arg);
        } else if (!strcmp(verb, "postkey") && arg) {
            st.kind = AUTOINPUT_POSTKEY;
            st.path = strdup(arg);
        } else if (!strcmp(verb, "uishot") && arg) {
            st.kind = AUTOINPUT_UISHOT;
            st.path = strdup(arg);
        } else if (!strcmp(verb, "state")) {
            st.kind = AUTOINPUT_STATE;
        } else {
            continue;
        }
        s_autoinput = realloc(s_autoinput, (s_nr_autoinput + 1) * sizeof(*s_autoinput));
        s_autoinput[s_nr_autoinput++] = st;
    }
    free(copy);
}

static void autoinput_push_click(SDL_Window *window, int gx, int gy)
{
    // logical game pixel -> window point, mirroring gfx_update_screen_scale()
    int ww = 0, wh = 0;
    SDL_GetWindowSize(window, &ww, &wh);
    int lw = config.view_width, lh = config.view_height;
    if (ww <= 0 || wh <= 0 || lw <= 0 || lh <= 0)
        return;
    int safe_top = alicehub_macos_fullscreen_safe_top_inset(window);
    if (safe_top < 0 || safe_top >= wh)
        safe_top = 0;
    int avail_h = wh - safe_top;
    int vx = 0, vy = safe_top, vw = ww, vh = avail_h;
    if ((int64_t)ww * lh != (int64_t)avail_h * lw) {
        if ((double)lw / lh > (double)ww / avail_h) {
            vh = (int)((int64_t)lh * ww / lw);
            vy = safe_top + (avail_h - vh) / 2;
        } else {
            vw = (int)((int64_t)lw * avail_h / lh);
            vx = (ww - vw) / 2;
        }
    }
    int wx = vx + (int)((int64_t)gx * vw / lw);
    int wy = vy + (int)((int64_t)gy * vh / lh);
    Uint32 wid = SDL_GetWindowID(window);
    for (int i = 0; i < 2; i++) {
        SDL_Event ev = {0};
        ev.type = i == 0 ? SDL_MOUSEBUTTONDOWN : SDL_MOUSEBUTTONUP;
        ev.button.timestamp = SDL_GetTicks();
        ev.button.windowID = wid;
        ev.button.which = SDL_TOUCH_MOUSEID;
        ev.button.button = SDL_BUTTON_LEFT;
        ev.button.state = i == 0 ? SDL_PRESSED : SDL_RELEASED;
        ev.button.clicks = 1;
        ev.button.x = wx;
        ev.button.y = wy;
        SDL_PushEvent(&ev);
    }
}

struct pending_key_release {
    SDL_Keycode key;
    Uint32 windowID;
    int frames_left;
};
#define MAX_PENDING_KEY_RELEASES 16
static struct pending_key_release s_pending_key_releases[MAX_PENDING_KEY_RELEASES];
static size_t s_nr_pending_key_releases = 0;

static void autoinput_push_key_event(Uint32 windowID, SDL_Keycode key, bool pressed)
{
    SDL_Event ev = {0};
    ev.type = pressed ? SDL_KEYDOWN : SDL_KEYUP;
    ev.key.timestamp = SDL_GetTicks();
    ev.key.windowID = windowID;
    ev.key.state = pressed ? SDL_PRESSED : SDL_RELEASED;
    ev.key.keysym.sym = key;
    ev.key.keysym.scancode = SDL_GetScancodeFromKey(key);
    SDL_PushEvent(&ev);
}

static void autoinput_tick_pending_keys(bool flush_all)
{
    size_t write_idx = 0;
    for (size_t i = 0; i < s_nr_pending_key_releases; i++) {
        struct pending_key_release kr = s_pending_key_releases[i];
        kr.frames_left--;
        if (flush_all || kr.frames_left <= 0) {
            autoinput_push_key_event(kr.windowID, kr.key, false);
        } else {
            s_pending_key_releases[write_idx++] = kr;
        }
    }
    s_nr_pending_key_releases = write_idx;
}

static BOOL headless_dispatch_menu_key_equivalent(NSMenu *menu, NSString *keyChar, NSEventModifierFlags targetMods, NSString **outMatchedTitle)
{
    if (!menu || !keyChar || keyChar.length == 0)
        return NO;
    const NSEventModifierFlags kMask = (NSEventModifierFlagCommand |
                                        NSEventModifierFlagOption |
                                        NSEventModifierFlagControl |
                                        NSEventModifierFlagShift);
    NSEventModifierFlags wanted = targetMods & kMask;
    NSString *wantedKey = [keyChar lowercaseString];
    if (menu.delegate && [menu.delegate respondsToSelector:@selector(menuNeedsUpdate:)]) {
        [menu.delegate menuNeedsUpdate:menu];
    }
    for (NSMenuItem *item in menu.itemArray) {
        if (item.hasSubmenu && item.submenu) {
            if (headless_dispatch_menu_key_equivalent(item.submenu, keyChar, targetMods, outMatchedTitle))
                return YES;
            continue;
        }
        NSString *eq = item.keyEquivalent;
        if (!eq || eq.length == 0 || !item.action)
            continue;
        NSEventModifierFlags itemMods = item.keyEquivalentModifierMask & kMask;
        if (eq.length == 1) {
            unichar uc = [eq characterAtIndex:0];
            if (uc >= 'A' && uc <= 'Z')
                itemMods |= NSEventModifierFlagShift;
        }
        if (itemMods == wanted && [[eq lowercaseString] isEqualToString:wantedKey]) {
            BOOL enabled = item.isEnabled;
            if (item.target) {
                if (![item.target respondsToSelector:item.action]) {
                    enabled = NO;
                } else if ([item.target respondsToSelector:@selector(validateMenuItem:)]) {
                    enabled = [(id<NSMenuItemValidation>)item.target validateMenuItem:item];
                } else {
                    enabled = YES;
                }
            }
            if (!enabled)
                continue;
            if (outMatchedTitle)
                *outMatchedTitle = [item.title copy];
            return [NSApp sendAction:item.action to:item.target from:item];
        }
    }
    return NO;
}

static void autoinput_run(SDL_Window *window)
{
    static bool s_parsed = false;
    static uint32_t s_start = 0;
    if (!s_parsed) {
        s_parsed = true;
        autoinput_parse();
        s_start = SDL_GetTicks();
    }
    if (s_nr_pending_key_releases > 0)
        autoinput_tick_pending_keys(false);
    uint32_t elapsed = SDL_GetTicks() - s_start;
    if (s_next_autoinput < s_nr_autoinput && s_autoinput[s_next_autoinput].at_ms <= elapsed) {
        struct autoinput_step *st = &s_autoinput[s_next_autoinput++];
        switch (st->kind) {
        case AUTOINPUT_CLICK:
            autoinput_push_click(window, st->x, st->y);
            break;
        case AUTOINPUT_KEY: {
            Uint32 wid = SDL_GetWindowID(window);
            for (size_t i = 0; i < s_nr_pending_key_releases; i++) {
                if (s_pending_key_releases[i].key == st->key) {
                    autoinput_push_key_event(s_pending_key_releases[i].windowID, st->key, false);
                    s_pending_key_releases[i] = s_pending_key_releases[--s_nr_pending_key_releases];
                    break;
                }
            }
            autoinput_push_key_event(wid, st->key, true);
            if (s_nr_pending_key_releases < MAX_PENDING_KEY_RELEASES) {
                s_pending_key_releases[s_nr_pending_key_releases++] = (struct pending_key_release){
                    .key = st->key,
                    .windowID = wid,
                    .frames_left = 2,
                };
            } else {
                autoinput_push_key_event(wid, st->key, false);
            }
            break;
        }
        case AUTOINPUT_SHOT:
            if (gfx_main_surface())
                gfx_save_texture(gfx_main_surface(), st->path, ALCG_PNG);
            break;
        case AUTOINPUT_QUIT: {
            if (s_nr_pending_key_releases > 0)
                autoinput_tick_pending_keys(true);
            SDL_Event ev = { .type = SDL_QUIT };
            SDL_PushEvent(&ev);
            break;
        }
        case AUTOINPUT_FULLSCREEN:
            gfx_toggle_fullscreen();
            break;
        case AUTOINPUT_WINFO: {
            int ww = 0, wh = 0, dw = 0, dh = 0, wx = 0, wy = 0;
            SDL_GetWindowSize(window, &ww, &wh);
            SDL_GL_GetDrawableSize(window, &dw, &dh);
            SDL_GetWindowPosition(window, &wx, &wy);
            NSWindow *nswin = resolve_sdl_nswindow(window);
            NSScreen *screen = (nswin ? nswin.screen : nil) ?: [NSScreen mainScreen];
            CGFloat notchPt = query_screen_notch_top_points(screen);
            NSLog(@"WINFO window=%dx%d@(%d,%d) drawable=%dx%d safeInset=%d glvp=%d,%d,%dx%d fullscreen=%d vsync=%d fps=%.1f screen=%@ visible=%@ safeTop=%.0f maxFPS=%ld",
                  ww, wh, wx, wy, dw, dh, alicehub_macos_fullscreen_safe_top_inset(window),
                  s_last_drawable_vp[0], s_last_drawable_vp[1], s_last_drawable_vp[2], s_last_drawable_vp[3],
                  (int)gfx_is_fullscreen(), (int)gfx_get_wait_vsync(), gfx_get_frame_rate(),
                  NSStringFromRect(screen.frame), NSStringFromRect(screen.visibleFrame),
                  notchPt, (long)screen.maximumFramesPerSecond);
            break;
        }
        case AUTOINPUT_MENUKEY:
        case AUTOINPUT_POSTKEY: {
            // ANSI virtual key codes for a..z and 0..9 (menus match on the key code too)
            static const unsigned short kAnsiLetterCodes[26] = {
                0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6
            };
            const char *p = st->path;
            NSEventModifierFlags mods = NSEventModifierFlagCommand;
            while (*p == '^' || *p == '~' || *p == '$') {
                if (*p == '^')
                    mods |= NSEventModifierFlagControl;
                else if (*p == '~')
                    mods |= NSEventModifierFlagOption;
                else if (*p == '$')
                    mods |= NSEventModifierFlagShift;
                p++;
            }
            char c = p[0];
            unsigned short code = 0;
            if (c >= 'a' && c <= 'z') {
                code = kAnsiLetterCodes[c - 'a'];
            } else if (c >= 'A' && c <= 'Z') {
                code = kAnsiLetterCodes[(c - 'A')];
                mods |= NSEventModifierFlagShift;
            } else if (c == '0') {
                code = 29;
            }
            NSString *keyChar = c ? [NSString stringWithFormat:@"%c", c] : @"";
            if (st->kind == AUTOINPUT_POSTKEY) {
                NSWindow *w = (NSApp.keyWindow ?: NSApp.mainWindow) ?: resolve_sdl_nswindow(window);
                NSInteger winNum = w ? w.windowNumber : 0;
                for (int i = 0; i < 2; i++) {
                    NSEvent *e = [NSEvent keyEventWithType:(i == 0 ? NSEventTypeKeyDown : NSEventTypeKeyUp)
                                                  location:NSZeroPoint
                                             modifierFlags:mods
                                                 timestamp:[[NSProcessInfo processInfo] systemUptime]
                                              windowNumber:winNum context:nil characters:keyChar
                               charactersIgnoringModifiers:[keyChar lowercaseString] isARepeat:NO keyCode:code];
                    [NSApp postEvent:e atStart:NO];
                }
                NSLog(@"POSTKEY cmd-%s queued (key window: %@)", st->path, w.title ?: @"none");
                break;
            }
            BOOL handled = NO;
            NSString *matchedTitle = nil;
            if (alicehub_macos_is_headless() || !NSApp.isActive) {
                // AppKit's NSCocoaMenuImpl suppresses performKeyEquivalent action dispatch
                // when NSApp is inactive (which is mandatory in zero-interference headless mode).
                handled = headless_dispatch_menu_key_equivalent(NSApp.mainMenu, keyChar, mods, &matchedTitle);
            } else {
                NSWindow *keyWin = (NSApp.keyWindow ?: NSApp.mainWindow) ?: resolve_sdl_nswindow(window);
                NSInteger winNum = keyWin ? keyWin.windowNumber : 0;
                NSEvent *ev = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                                          modifierFlags:mods
                                              timestamp:[[NSProcessInfo processInfo] systemUptime]
                                           windowNumber:winNum context:nil characters:keyChar
                            charactersIgnoringModifiers:[keyChar lowercaseString] isARepeat:NO keyCode:code];
                handled = [[NSApp mainMenu] performKeyEquivalent:ev];
            }
            NSEvent *queued = nil;
            while ((queued = [NSApp nextEventMatchingMask:NSEventMaskAny
                                                untilDate:[NSDate distantPast]
                                                   inMode:NSDefaultRunLoopMode
                                                  dequeue:YES]) != nil) {
                [NSApp sendEvent:queued];
            }
            Class sdlWindowCls = NSClassFromString(@"SDLWindow");
            int auxWins = 0;
            for (NSWindow *aw in NSApp.windows) {
                if (aw.isVisible && !aw.isMiniaturized && (!sdlWindowCls || ![aw isKindOfClass:sdlWindowCls]))
                    auxWins++;
            }
            NSMutableArray<NSString *> *titles = [NSMutableArray array];
            for (NSMenuItem *item in NSApp.mainMenu.itemArray)
                [titles addObject:item.title ?: @"?"];
            NSLog(@"MENUKEY cmd-%s handled=%d menus=[%@] item=[%@] auxWins=%d", st->path, (int)handled,
                  [titles componentsJoinedByString:@" | "], matchedTitle ?: @"", auxWins);
            break;
        }
        case AUTOINPUT_UISHOT: {
            Class sdlWindow = NSClassFromString(@"SDLWindow");
            int n = 0;
            for (NSWindow *w in NSApp.windows) {
                if (!w.isVisible || (sdlWindow && [w isKindOfClass:sdlWindow]))
                    continue;
                NSView *v = w.contentView;
                if (!v || NSIsEmptyRect(v.bounds))
                    continue;
                [v layoutSubtreeIfNeeded];
                NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
                if (!rep)
                    continue;
                [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
                NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
                NSString *path = n == 0 ? [NSString stringWithUTF8String:st->path]
                    : [NSString stringWithFormat:@"%s.%d.png", st->path, n];
                [png writeToFile:path atomically:YES];
                NSLog(@"UISHOT %@ title=%@ frame=%@", path, w.title, NSStringFromRect(w.frame));
                n++;
            }
            if (n == 0)
                NSLog(@"UISHOT no AppKit window visible");
            break;
        }
        case AUTOINPUT_STATE: {
            char *js = modifier_api_get_live_state_json();
            fprintf(stderr, "STATE %s\n", js ? js : "(null)");
            fflush(stderr);
            free(js);
            break;
        }
        }
    }
}

void alicehub_macos_on_frame(SDL_Window *window)
{
    static uint64_t s_frame_counter = 0;
    s_frame_counter++;
    system_service_note_frame_presented();
    pace_vsync_60fps_on_high_refresh(window);
    autoinput_run(window);
    const char *autoshot_path = getenv("ALICEHUB_AUTOSHOT_PATH");
    if (autoshot_path && autoshot_path[0]) {
        const char *frame_env = getenv("ALICEHUB_AUTOSHOT_FRAME");
        uint64_t target_frame = (frame_env && frame_env[0]) ? (uint64_t)strtoull(frame_env, NULL, 10) : 240;
        if (s_frame_counter == target_frame && gfx_main_surface()) {
            gfx_save_texture(gfx_main_surface(), autoshot_path, ALCG_PNG);
        }
    }

    bool do_fs = false;
    bool do_reset = false;
    bool do_fit = false;
    int req_w = 0, req_h = 0;
    bool do_shot = false;
    alicehub_macos_screenshot_done_fn shot_cb = NULL;
    bool do_vsync = false;
    bool vsync_val = true;

    pthread_mutex_lock(&s_cmd_mutex);
    if (s_pending_toggle_fullscreen) {
        do_fs = true;
        s_pending_toggle_fullscreen = false;
    }
    if (s_pending_reset_window) {
        do_reset = true;
        s_pending_reset_window = false;
    }
    if (s_pending_fit_desktop) {
        do_fit = true;
        s_pending_fit_desktop = false;
    }
    if (s_pending_win_w > 0 && s_pending_win_h > 0) {
        req_w = s_pending_win_w;
        req_h = s_pending_win_h;
        s_pending_win_w = 0;
        s_pending_win_h = 0;
    }
    if (s_pending_screenshot) {
        do_shot = true;
        shot_cb = s_screenshot_done_cb;
        s_pending_screenshot = false;
        s_screenshot_done_cb = NULL;
    }
    if (s_pending_vsync_change) {
        do_vsync = true;
        vsync_val = s_vsync_enabled;
        s_pending_vsync_change = false;
    }
    pthread_mutex_unlock(&s_cmd_mutex);

    if (do_vsync) {
        gfx_set_wait_vsync(vsync_val);
        system_service_persist_wait_vsync(vsync_val);
    }
    if (do_fs) {
        gfx_toggle_fullscreen();
    }
    if (do_fit) {
        apply_window_size_internal(window, config.view_width, config.view_height, true);
    } else if (do_reset) {
        apply_window_size_centered(window, config.view_width, config.view_height);
    } else if (req_w > 0 && req_h > 0) {
        apply_window_size_centered(window, req_w, req_h);
    }
    if (do_shot) {
        char *path = alicehub_macos_default_screenshot_path();
        bool ok = path && gfx_main_surface() && gfx_save_texture(gfx_main_surface(), path, ALCG_PNG) != 0;
        if (ok) {
            NOTICE("Screenshot saved to %s", path);
        }
        if (shot_cb && path) {
            char *path_copy = strdup(path);
            dispatch_async(dispatch_get_main_queue(), ^{
                shot_cb(path_copy, ok);
                free(path_copy);
            });
        }
        free(path);
    }
}

void alicehub_macos_request_toggle_fullscreen(void)
{
    pthread_mutex_lock(&s_cmd_mutex);
    s_pending_toggle_fullscreen = true;
    pthread_mutex_unlock(&s_cmd_mutex);
}

bool alicehub_macos_is_fullscreen(void)
{
    return s_sdl_window ? gfx_is_fullscreen() : false;
}

void alicehub_macos_request_window_size(int width, int height)
{
    pthread_mutex_lock(&s_cmd_mutex);
    s_pending_win_w = width;
    s_pending_win_h = height;
    s_pending_reset_window = false;
    s_pending_fit_desktop = false;
    pthread_mutex_unlock(&s_cmd_mutex);
}

void alicehub_macos_request_reset_window(void)
{
    pthread_mutex_lock(&s_cmd_mutex);
    s_pending_reset_window = true;
    s_pending_fit_desktop = false;
    s_pending_win_w = 0;
    s_pending_win_h = 0;
    pthread_mutex_unlock(&s_cmd_mutex);
}

void alicehub_macos_request_fit_desktop(void)
{
    pthread_mutex_lock(&s_cmd_mutex);
    s_pending_fit_desktop = true;
    s_pending_reset_window = false;
    s_pending_win_w = 0;
    s_pending_win_h = 0;
    pthread_mutex_unlock(&s_cmd_mutex);
}

void alicehub_macos_request_screenshot(alicehub_macos_screenshot_done_fn done_cb)
{
    pthread_mutex_lock(&s_cmd_mutex);
    s_pending_screenshot = true;
    s_screenshot_done_cb = done_cb;
    pthread_mutex_unlock(&s_cmd_mutex);
}

void alicehub_macos_set_vsync(bool enabled)
{
    pthread_mutex_lock(&s_cmd_mutex);
    s_vsync_enabled = enabled;
    s_pending_vsync_change = true;
    pthread_mutex_unlock(&s_cmd_mutex);
}

bool alicehub_macos_get_vsync(void)
{
    pthread_mutex_lock(&s_cmd_mutex);
    bool pending = s_pending_vsync_change;
    bool v = s_vsync_enabled;
    pthread_mutex_unlock(&s_cmd_mutex);
    return pending ? v : gfx_get_wait_vsync();
}

void alicehub_macos_open_manual(const char *path)
{
    if (!path || !path[0])
        return;
    if (alicehub_macos_is_headless()) {
        NSLog(@"HEADLESS: suppressed open_manual(%s)", path);
        return;
    }
    char *resolved = NULL;
    if (path[0] == '/') {
        resolved = strdup(path);
    } else if (config.game_dir && config.game_dir[0]) {
        char *norm = strdup(path);
        if (norm) {
            for (char *p = norm; *p; p++) {
                if (*p == '\\')
                    *p = '/';
            }
            resolved = gamedir_path_icase(norm);
            if (!resolved)
                resolved = path_join(config.game_dir, norm);
            free(norm);
        }
    } else {
        resolved = strdup(path);
    }
    if (!resolved)
        return;
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            NSString *nsPath = [NSString stringWithUTF8String:resolved];
            free(resolved);
            if (nsPath && [[NSFileManager defaultManager] isReadableFileAtPath:nsPath]) {
                [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:nsPath]];
            }
        }
    });
}

void alicehub_macos_paste_text(const char *utf8)
{
    if (!utf8 || !utf8[0])
        return;
    // Extract first single line (strip leading/trailing CR/LF) and push valid
    // UTF-8 codepoint chunks <= 31 bytes (SDL_TEXTINPUTEVENT_TEXT_SIZE - 1).
    while (*utf8 == '\r' || *utf8 == '\n')
        utf8++;
    size_t total = strcspn(utf8, "\r\n");
    if (total == 0)
        return;
    if (total > 512)
        total = 512;

    Uint32 wid = s_sdl_window ? SDL_GetWindowID(s_sdl_window) : 0;
    size_t pos = 0;
    while (pos < total) {
        size_t chunk_end = pos;
        while (chunk_end < total) {
            unsigned char lead = (unsigned char)utf8[chunk_end];
            size_t cp_len = 1;
            if ((lead & 0x80u) == 0) {
                cp_len = 1;
            } else if ((lead & 0xE0u) == 0xC0u) {
                cp_len = 2;
            } else if ((lead & 0xF0u) == 0xE0u) {
                cp_len = 3;
            } else if ((lead & 0xF8u) == 0xF0u) {
                cp_len = 4;
            }
            if (chunk_end + cp_len > total) {
                // Incomplete trailing UTF-8 sequence; stop cleanly at boundary.
                total = chunk_end;
                break;
            }
            if ((chunk_end - pos) + cp_len >= SDL_TEXTINPUTEVENT_TEXT_SIZE)
                break;
            chunk_end += cp_len;
        }
        size_t chunk_len = chunk_end - pos;
        if (chunk_len == 0)
            break;
        SDL_Event ev;
        memset(&ev, 0, sizeof(ev));
        ev.type = SDL_TEXTINPUT;
        ev.text.timestamp = SDL_GetTicks();
        ev.text.windowID = wid;
        memcpy(ev.text.text, utf8 + pos, chunk_len);
        ev.text.text[chunk_len] = '\0';
        SDL_PushEvent(&ev);
        pos = chunk_end;
    }
}

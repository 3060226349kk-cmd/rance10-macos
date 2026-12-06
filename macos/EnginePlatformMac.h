#ifndef ALICEHUB_MACOS_PLATFORM_H
#define ALICEHUB_MACOS_PLATFORM_H

#include <stdbool.h>
#include <SDL.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void (*alicehub_macos_window_ready_fn)(void);
typedef void (*alicehub_macos_screenshot_done_fn)(const char *saved_path, bool ok);

bool alicehub_macos_is_headless(void);
void alicehub_macos_setup_system_fonts(void);
// The app bundle's display name (CFBundleDisplayName / CFBundleName), used for
// the window title, the menu bar and screenshot names; NULL outside a bundle.
const char *alicehub_macos_window_title(void);
void alicehub_macos_configure_angle_libraries(void);
void alicehub_macos_prepare_window(SDL_Window *window);
bool alicehub_macos_headless_set_fullscreen(SDL_Window *window, bool enable);
bool alicehub_macos_headless_is_fullscreen(void);
int alicehub_macos_fullscreen_safe_top_inset(SDL_Window *window);
void alicehub_macos_bind_drawable(SDL_Window *window, const SDL_Rect *viewport);
void alicehub_macos_on_frame(SDL_Window *window);
char *alicehub_macos_default_screenshot_path(void);

void alicehub_macos_set_window_ready_callback(alicehub_macos_window_ready_fn cb);
void alicehub_macos_request_toggle_fullscreen(void);
bool alicehub_macos_is_fullscreen(void);
void alicehub_macos_request_window_size(int width, int height);
void alicehub_macos_request_reset_window(void);
void alicehub_macos_request_fit_desktop(void);
void alicehub_macos_request_screenshot(alicehub_macos_screenshot_done_fn done_cb);
void alicehub_macos_set_vsync(bool enabled);
bool alicehub_macos_get_vsync(void);
void alicehub_macos_open_manual(const char *path);
void alicehub_macos_paste_text(const char *utf8);

#ifdef __cplusplus
}
#endif

#endif /* ALICEHUB_MACOS_PLATFORM_H */

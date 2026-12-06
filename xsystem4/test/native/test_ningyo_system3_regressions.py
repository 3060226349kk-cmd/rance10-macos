"""Regression tests for Ningyo -Tsutako- (PC-9801) System 3 game ID detection
and touchscreen/wait-loop hang fixes in cmake/system3/CMakeLists.txt."""

import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[3]
SYS3_CMAKE = REPO / "cmake" / "system3" / "CMakeLists.txt"


def _resolve_sys3_build() -> Path | None:
    env_dir = os.environ.get("SYSTEM3_BUILD_DIR")
    if env_dir and Path(env_dir).is_dir():
        return Path(env_dir)
    sibling = REPO.parent / "host-build" / "system3"
    if sibling.is_dir():
        return sibling
    return None


def _resolve_sys3_upstream(build_dir: Path | None) -> Path | None:
    if build_dir is None:
        return None
    deps = build_dir / "_deps" / "system3_source-src" / "src"
    if deps.is_dir():
        return deps
    return None


def _pkg_flags(pkg: str, flag: str) -> list[str]:
    out = subprocess.check_output(["pkg-config", flag, pkg], text=True).strip()
    return out.split() if out else []


def _compile_and_run_cpp(source: str, extra_sources: list[Path], include_dirs: list[Path], link_flags: list[str]) -> str:
    with tempfile.TemporaryDirectory() as td:
        tdp = Path(td)
        harness = tdp / "harness.cpp"
        exe = tdp / "harness"
        harness.write_text(source, encoding="utf-8")
        cmd = [
            "g++",
            "-std=c++17",
            "-O1",
            "-fsanitize=address,undefined",
            "-fno-omit-frame-pointer",
            str(harness),
            *[str(p) for p in extra_sources],
            *[f"-I{d}" for d in include_dirs],
            "-o",
            str(exe),
            *link_flags,
        ]
        res = subprocess.run(cmd, capture_output=True, text=True)
        if res.returncode != 0:
            raise AssertionError(f"Compilation failed:\nSTDOUT:\n{res.stdout}\nSTDERR:\n{res.stderr}")
        env = dict(os.environ)
        env["ASAN_OPTIONS"] = "detect_leaks=0"
        env["UBSAN_OPTIONS"] = "print_stacktrace=1"
        run = subprocess.run([str(exe)], capture_output=True, text=True, env=env, timeout=15)
        if run.returncode != 0:
            raise AssertionError(f"Test binary failed (rc={run.returncode}):\nSTDOUT:\n{run.stdout}\nSTDERR:\n{run.stderr}")
        return run.stdout.strip()


class NingyoSystem3RegressionTest(unittest.TestCase):
    def test_cmake_has_no_duplicate_game_id_configure_clobber_and_preserves_switch_anchors(self):
        text = SYS3_CMAKE.read_text(encoding="utf-8")
        # Every file(CONFIGURE OUTPUT ...) target outside mutually exclusive platform branches must be unique.
        # Specifically game_id.cpp must only be configured once so Ningyo PC-98 CRC32 and GDISK/AGAME
        # auto-detection patches never clobber each other.
        game_id_outputs = re.findall(r'file\s*\(\s*CONFIGURE\s+OUTPUT\s+[^\n]*game_id\.cpp', text)
        self.assertEqual(len(game_id_outputs), 1, f"Expected single game_id.cpp configure, got {game_id_outputs}")
        self.assertEqual(text.count('"${src}/sys/game_id.cpp"'), 2)  # REMOVE_ITEM + orig_game_id_cpp
        self.assertEqual(text.count('"${CMAKE_CURRENT_BINARY_DIR}/game_id.cpp"'), 2)  # CONFIGURE + APPEND
        self.assertIn("CRC32_NINGYO_PC98", text)
        self.assertIn("0x00b218b3", text)
        self.assertIn('calc_crc32("GDISK.DAT")', text)
        self.assertIn('calc_crc32("AGAME.DAT")', text)

        # Verify all Switch nact_input.cpp anchor substrings remain intact in the generated nact_input.cpp
        sys3_build = _resolve_sys3_build()
        if sys3_build and (sys3_build / "nact_input.cpp").is_file():
            gen_input = (sys3_build / "nact_input.cpp").read_text(encoding="utf-8")
            for anchor in [
                "case SDL_QUIT:\n\t\tshow_quit_dialog();",
                "SDL_GameControllerGetButton(sdl_gamecontroller, SDL_CONTROLLER_BUTTON_A)",
                "SDL_GameControllerGetButton(sdl_gamecontroller, SDL_CONTROLLER_BUTTON_B)",
                "void NACT::handle_event(SDL_Event e)\n{",
                "\tif(sdl_gamecontroller) {",
                "\treturn val;\n}\n\nvoid NACT::wait_key_release",
                "SDL_GetNumTouchFingers(e.tfinger.touchId)",
                "void NACT::pump_events()\n{\n",
            ]:
                self.assertIn(anchor, gen_input, f"Switch anchor missing from patched nact_input.cpp: {anchor!r}")

    def test_game_id_detects_ningyo_pc98_cd_gdisk_and_agame_without_warning(self):
        sys3_build = _resolve_sys3_build()
        sys3_upstream = _resolve_sys3_upstream(sys3_build)
        if not sys3_build or not sys3_upstream:
            self.skipTest("host-build/system3 not available")

        harness = r"""
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <SDL.h>
#include "common.h"
#include "config.h"
#include "game_id.h"

SDL_Window *g_window = nullptr;
static int g_msgbox_calls = 0;

extern "C" int SDL_ShowSimpleMessageBox(Uint32, const char*, const char*, SDL_Window*) {
    g_msgbox_calls++;
    return 0;
}
void sys_error(const char *fmt, ...) { (void)fmt; abort(); }
void sys_warning(const char *fmt, ...) { (void)fmt; }

static uint32_t crc32_buf(const uint8_t *buf, size_t len) {
    uint32_t crc = 0xffffffffu;
    for (size_t i = 0; i < len; ++i) {
        crc ^= buf[i];
        for (int b = 0; b < 8; ++b)
            crc = (crc >> 1) ^ (0xedb88320u & (0u - (crc & 1u)));
    }
    return ~crc;
}

static void write_forged_crc256(const char *path, uint32_t target_crc) {
    uint8_t buf[256];
    memset(buf, 0, sizeof(buf));
    uint32_t crc = 0xffffffffu;
    for (size_t i = 0; i < 252; ++i) {
        crc ^= buf[i];
        for (int b = 0; b < 8; ++b)
            crc = (crc >> 1) ^ (0xedb88320u & (0u - (crc & 1u)));
    }
    uint32_t want = ~target_crc;
    for (int i = 0; i < 32; ++i) {
        if (want & 0x80000000u)
            want = ((want ^ 0xedb88320u) << 1) | 1u;
        else
            want <<= 1;
    }
    uint32_t patch = crc ^ want;
    buf[252] = patch & 0xffu;
    buf[253] = (patch >> 8) & 0xffu;
    buf[254] = (patch >> 16) & 0xffu;
    buf[255] = (patch >> 24) & 0xffu;
    assert(crc32_buf(buf, 256) == target_crc);
    FILE *fp = fopen(path, "wb");
    assert(fp != nullptr);
    assert(fwrite(buf, 1, sizeof(buf), fp) == sizeof(buf));
    fclose(fp);
}

int main() {
    char tmpdir[] = "/tmp/sys3_ningyo_gid_XXXXXX";
    assert(mkdtemp(tmpdir) != nullptr);
    assert(chdir(tmpdir) == 0);

    char arg0[] = "system3";
    char *argv[] = { arg0 };

    // 1. Ningyo -Tsutako- PC-9801 CRC32 (0x00b218b3) must resolve to GameId::NINGYO with zero dialog warnings
    write_forged_crc256("ADISK.DAT", 0x00b218b3u);
    {
        Config cfg(1, argv);
        GameId gid(cfg);
        assert(gid.game == GameId::NINGYO);
        assert(gid.sys_ver == 3);
        assert(strcmp(gid.name, "ningyo_pc98") == 0);
        assert(g_msgbox_calls == 0);
    }
    unlink("ADISK.DAT");

    // 2. Ningyo -Tsutako- CD CRC32 (0xd491e7ab)
    write_forged_crc256("ADISK.DAT", 0xd491e7abu);
    {
        Config cfg(1, argv);
        GameId gid(cfg);
        assert(gid.game == GameId::NINGYO);
        assert(gid.sys_ver == 3);
        assert(strcmp(gid.name, "ningyo") == 0);
        assert(g_msgbox_calls == 0);
    }
    unlink("ADISK.DAT");

    // 3. GDISK.DAT (Rance 2 Hint) and AGAME.DAT (Prostudent G Omake) still auto-detect cleanly
    write_forged_crc256("GDISK.DAT", 0x2a85e5fau);
    {
        Config cfg(1, argv);
        GameId gid(cfg);
        assert(gid.game == GameId::RANCE2_HINT);
        assert(g_msgbox_calls == 0);
    }
    unlink("GDISK.DAT");

    write_forged_crc256("AGAME.DAT", 0x8ba18bffu);
    {
        Config cfg(1, argv);
        GameId gid(cfg);
        assert(gid.game == GameId::PROG_OMAKE);
        assert(g_msgbox_calls == 0);
    }
    unlink("AGAME.DAT");

    assert(chdir("/tmp") == 0);
    rmdir(tmpdir);
    puts("OK");
    return 0;
}
"""
        out = _compile_and_run_cpp(
            harness,
            [
                sys3_build / "config.cpp",
                sys3_build / "fileio.cpp",
                sys3_build / "encoding.cpp",
                sys3_build / "game_id.cpp",
            ],
            [sys3_build, sys3_upstream, sys3_upstream / "sys"],
            _pkg_flags("sdl2", "--cflags") + _pkg_flags("sdl2", "--libs"),
        )
        self.assertEqual(out, "OK")

    def test_nact_input_touch_tap_latch_focus_loss_clear_and_y3_short_poll(self):
        sys3_build = _resolve_sys3_build()
        sys3_upstream = _resolve_sys3_upstream(sys3_build)
        if not sys3_build or not sys3_upstream:
            self.skipTest("host-build/system3 not available")

        # Include the patched nact_input.cpp directly in a clean mock harness so we can
        # deterministically control SDL_GetTicks, SDL_PollEvent, and SDL_GetNumTouchFingers!
        nact_input_code = (sys3_build / "nact_input.cpp").read_text(encoding="utf-8")
        # Extract the actual patched case 3 body from generated nact_sys3.cpp
        nact_sys3_code = (sys3_build / "nact_sys3.cpp").read_text(encoding="utf-8")
        m_y3 = re.search(
            r"(case 3:\s*if\s*\(param == 10000\).*?break;\s*\n)\s*case 4:",
            nact_sys3_code,
            re.DOTALL,
        )
        self.assertIsNotNone(m_y3, "Could not locate patched case 3 in generated nact_sys3.cpp")
        y3_case_code = m_y3.group(1)

        # Verify patched ags.cpp fade_out / fade_in termination and zero-duration guards
        ags_code = (sys3_build / "ags.cpp").read_text(encoding="utf-8")
        self.assertGreaterEqual(ags_code.count("if (g_nact->is_terminating())"), 2)
        self.assertGreaterEqual(ags_code.count("duration_ms <= 0"), 2)

        harness = f"""
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <deque>
#include <vector>
#include <SDL.h>

// Mock SDL input/timing state for deterministic unit testing of patched nact_input.cpp
static Uint32 g_fake_ticks = 1000;
static int g_fake_num_fingers = 0;
static std::vector<SDL_Finger> g_fake_live_fingers;
static std::deque<SDL_Event> g_events;
static uint8_t g_keystate[SDL_NUM_SCANCODES] = {{}};
static bool g_ags_bg = false;
static int g_ags_present_requests = 0;
static int g_ags_textures_lost_calls = 0;
static bool g_audio_paused = false;
static int g_render_flush_calls = 0;

#define SDL_GetTicks mock_SDL_GetTicks
#define SDL_GetNumTouchFingers mock_SDL_GetNumTouchFingers
#define SDL_GetTouchFinger mock_SDL_GetTouchFinger
#define SDL_RenderFlush mock_SDL_RenderFlush
#define SDL_PollEvent mock_SDL_PollEvent
#define SDL_WaitEvent mock_SDL_WaitEvent
#define SDL_GetKeyboardState mock_SDL_GetKeyboardState
#define SDL_GetMouseState mock_SDL_GetMouseState
#define SDL_WarpMouseInWindow mock_SDL_WarpMouseInWindow
#define SDL_ShowMessageBox mock_SDL_ShowMessageBox
#define SDL_GameControllerGetButton mock_SDL_GameControllerGetButton
#define SDL_GameControllerGetAxis mock_SDL_GameControllerGetAxis

static Uint32 mock_SDL_GetTicks() {{ return g_fake_ticks; }}
static int mock_SDL_GetNumTouchFingers(SDL_TouchID) {{ return g_fake_num_fingers; }}
static SDL_Finger* mock_SDL_GetTouchFinger(SDL_TouchID, int idx) {{
    if (idx < 0 || static_cast<size_t>(idx) >= g_fake_live_fingers.size()) return nullptr;
    return &g_fake_live_fingers[static_cast<size_t>(idx)];
}}
static int mock_SDL_RenderFlush(SDL_Renderer*) {{ g_render_flush_calls++; return 0; }}
static int mock_SDL_PollEvent(SDL_Event* e) {{
    if (g_events.empty()) return 0;
    *e = g_events.front();
    g_events.pop_front();
    return 1;
}}
static int mock_SDL_WaitEvent(SDL_Event* e) {{ return mock_SDL_PollEvent(e); }}
static const Uint8* mock_SDL_GetKeyboardState(int*) {{ return g_keystate; }}
static Uint32 mock_SDL_GetMouseState(int*, int*) {{ return 0; }}
static void mock_SDL_WarpMouseInWindow(SDL_Window*, int, int) {{}}
static int mock_SDL_ShowMessageBox(const SDL_MessageBoxData*, int* btn) {{ *btn = 0; return 0; }}
static Uint8 mock_SDL_GameControllerGetButton(SDL_GameController*, SDL_GameControllerButton) {{ return 0; }}
static Sint16 mock_SDL_GameControllerGetAxis(SDL_GameController*, SDL_GameControllerAxis) {{ return 0; }}

// Minimal stubs for NACT / AGS / texthook referenced by nact_input.cpp
SDL_Window* g_window = nullptr;
SDL_Renderer* g_renderer = reinterpret_cast<SDL_Renderer*>(0x1);
void ags_set_backgrounded(bool backgrounded) {{ g_ags_bg = backgrounded; }}
void ags_request_present() {{ g_ags_present_requests++; }}
void ags_mark_textures_lost() {{ g_ags_textures_lost_calls++; }}
void system3_set_audio_paused(bool paused) {{ g_audio_paused = paused; }}
void system3_handle_audio_device_removed(uint32_t) {{}}
void system3_retry_audio_device() {{}}
extern "C" void texthook_keywait(void) {{}}
void sys_warning(const char*, ...) {{}}
[[noreturn]] void sys_error(const char*, ...) {{ abort(); }}

#include "nact.h"
#include "ags.h"

static int g_sleep_calls = 0;
static int g_total_sleep_ms = 0;
void NACT::sys_sleep(int ms) {{
    g_sleep_calls++;
    g_total_sleep_ms += ms;
    g_fake_ticks += static_cast<Uint32>(ms);
    pump_events();
}}
void NACT::quit(int code) {{ exit_code = code; terminate = true; }}
bool NACT::handle_platform_event(const SDL_Event& e) {{
    // Mirror Android/iOS handle_platform_event returning true on DIDENTERFOREGROUND
    return e.type == SDL_APP_DIDENTERFOREGROUND;
}}
void AGS::translate_mouse_coords(int*, int*) {{}}

""" + nact_input_code + r"""

// Direct subclass avoiding NACT ctor file I/O (run actual patched case 3 code from nact_sys3.cpp)
struct BareNACT : public NACT {
    uint8_t call_get_key() { return get_key(false); }
    void call_wait_key_release(uint8_t mask = 0xff) { wait_key_release(mask); }
    void exec_y3_impl(int param) {
        int cmd = 3;
        switch (cmd) {
""" + y3_case_code + r"""
        }
    }
    uint16_t run_y3(int param) {
        exec_y3_impl(param);
        return RND;
    }
    void cmd_branch() override {}
    void cmd_open_verb() override {}
    uint16 cali() override { return 0; }
};

static SDL_Event make_finger(Uint32 type, float x, float y, SDL_FingerID finger_id = 1) {
    SDL_Event e = {};
    e.type = type;
    e.tfinger.touchId = 1;
    e.tfinger.fingerId = finger_id;
    e.tfinger.x = x;
    e.tfinger.y = y;
    return e;
}

int main() {
    // Allocate BareNACT without running NACT::NACT (just zero-init + set ags screen size)
    void* mem = calloc(1, sizeof(BareNACT));
    BareNACT* nact = reinterpret_cast<BareNACT*>(mem);
    void* ags_mem = calloc(1, sizeof(AGS));
    AGS* mock_ags = reinterpret_cast<AGS*>(ags_mem);
    mock_ags->screen_width = 640;
    mock_ags->screen_height = 400;
    nact->ags = mock_ags;
    system3_reset_input_state();

    // Test 1: Quick Android tap (FINGERDOWN + FINGERUP arriving in same batch while
    // SDL_GetNumTouchFingers is already 0) MUST NOT be dropped!
    g_fake_ticks = 1000;
    g_fake_num_fingers = 0;
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.5f, 0.5f));
    g_events.push_back(make_finger(SDL_FINGERUP, 0.5f, 0.5f));
    assert(nact->call_get_key() == 0x10);
    // Consumed once -> second poll must be 0 so wait_key_release never stalls
    assert(nact->call_get_key() == 0);

    // Test 2: Edge quick tap produces right-click (0x20) once
    g_fake_ticks = 1100;
    g_fake_num_fingers = 0;
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.0f, 0.5f));
    g_events.push_back(make_finger(SDL_FINGERUP, 0.0f, 0.5f));
    assert(nact->call_get_key() == 0x20);
    assert(nact->call_get_key() == 0);

    // Test 2b (Devin + Codex review): Fast two-finger tap inside viewport where both fingers
    // lift before polling (live SDL finger count == 0) MUST produce right-click (0x20), NOT 0x10!
    g_fake_ticks = 1200;
    g_fake_num_fingers = 0;
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.4f, 0.5f, 10));
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.6f, 0.5f, 20));
    g_events.push_back(make_finger(SDL_FINGERUP, 0.4f, 0.5f, 10));
    g_events.push_back(make_finger(SDL_FINGERUP, 0.6f, 0.5f, 20));
    assert(nact->call_get_key() == 0x20);
    assert(nact->call_get_key() == 0);

    // Test 2c: Sequential single-finger taps in one batch remain left-click (0x10), not right-click
    g_fake_ticks = 1250;
    g_fake_num_fingers = 0;
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.4f, 0.5f, 10));
    g_events.push_back(make_finger(SDL_FINGERUP, 0.4f, 0.5f, 10));
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.6f, 0.5f, 20));
    g_events.push_back(make_finger(SDL_FINGERUP, 0.6f, 0.5f, 20));
    assert(nact->call_get_key() == 0x10);
    assert(nact->call_get_key() == 0);

    // Test 2d: Fast three-finger gesture with all fingers lifted before polling produces no click
    g_fake_ticks = 1300;
    g_fake_num_fingers = 0;
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.3f, 0.5f, 1));
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.5f, 0.5f, 2));
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.7f, 0.5f, 3));
    g_events.push_back(make_finger(SDL_FINGERUP, 0.3f, 0.5f, 1));
    g_events.push_back(make_finger(SDL_FINGERUP, 0.5f, 0.5f, 2));
    g_events.push_back(make_finger(SDL_FINGERUP, 0.7f, 0.5f, 3));
    assert(nact->call_get_key() == 0);

    // Test 3: Stuck touch_state MUST clear on SDL_APP_WILLENTERBACKGROUND and SDL_APP_DIDENTERFOREGROUND
    // (even when handle_platform_event returns true on DIDENTERFOREGROUND!)
    g_fake_num_fingers = 1;
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.5f, 0.5f));
    assert(nact->call_get_key() == 0x10);
    assert(nact->call_get_key() == 0x10); // still held

    SDL_Event bg = {};
    bg.type = SDL_APP_WILLENTERBACKGROUND;
    g_events.push_back(bg);
    assert(nact->call_get_key() == 0); // cleared!

    // Also verify DIDENTERFOREGROUND clears touch_state even though handle_platform_event returns true
    g_fake_num_fingers = 1;
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.5f, 0.5f));
    assert(nact->call_get_key() == 0x10);
    SDL_Event fg = {};
    fg.type = SDL_APP_DIDENTERFOREGROUND;
    g_events.push_back(fg);
    assert(nact->call_get_key() == 0);

    // Also verify SDL_WINDOWEVENT_FOCUS_LOST clears touch_state
    g_fake_num_fingers = 1;
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.5f, 0.5f));
    assert(nact->call_get_key() == 0x10);
    SDL_Event fl = {};
    fl.type = SDL_WINDOWEVENT;
    fl.window.event = SDL_WINDOWEVENT_FOCUS_LOST;
    g_events.push_back(fl);
    assert(nact->call_get_key() == 0);

    // Also verify 3-finger touch clears touch_state (no stale TOUCH_LBUTTON)
    g_fake_num_fingers = 1;
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.5f, 0.5f));
    assert(nact->call_get_key() == 0x10);
    g_fake_num_fingers = 3;
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.5f, 0.5f));
    assert(nact->call_get_key() == 0);

    // Test 4: Stale pending tap older than 250ms (e.g. tapped during a long fade) expires
    g_fake_ticks = 2000;
    g_fake_num_fingers = 0;
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.5f, 0.5f));
    g_events.push_back(make_finger(SDL_FINGERUP, 0.5f, 0.5f));
    // Simulate pump_events during fade without get_key
    nact->sys_sleep(16);
    g_fake_ticks += 300;
    assert(nact->call_get_key() == 0);

    // Test 5: Ningyo CALL 286f (Y 3, 10000 then Y 3, 1): quick tap observed on poll #1
    // and lifted before poll #2 MUST return RND == 0x10 instead of being overwritten with 0!
    g_fake_ticks = 3000;
    g_fake_num_fingers = 0;
    nact->run_y3(10000); // wait_keydown = false
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.5f, 0.5f));
    g_events.push_back(make_finger(SDL_FINGERUP, 0.5f, 0.5f));
    assert(nact->run_y3(1) == 0x10);

    // Next Y 3, 1 with no touch (Ningyo CALL 285d wait-for-release) must return 0!
    assert(nact->run_y3(1) == 0);

    // Test 6: Y 3, 2 wait accuracy: sleeps exactly 33ms (16 + 16 + 1), NOT 48ms!
    g_sleep_calls = 0;
    g_total_sleep_ms = 0;
    g_fake_ticks = 5000;
    nact->run_y3(2);
    assert(g_total_sleep_ms == 33);

    // Test 7: wait_key_release exits immediately after a quick tap
    g_fake_ticks = 6000;
    g_fake_num_fingers = 0;
    g_fake_live_fingers.clear();
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.5f, 0.5f));
    g_events.push_back(make_finger(SDL_FINGERUP, 0.5f, 0.5f));
    nact->sys_sleep(16); // pump events without get_key
    g_sleep_calls = 0;
    nact->call_wait_key_release(0x1f);
    assert(g_sleep_calls == 0);

    // Test 8a: Orphaned active_touch_fingers (dropped FINGERUP) MUST reconcile when live_fingers == 0
    // so subsequent single-finger taps stay left-click (0x10) and never degrade to right-click or dead taps!
    g_fake_ticks = 7000;
    g_fake_num_fingers = 1;
    g_fake_live_fingers.clear();
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.5f, 0.5f, 101));
    assert(nact->call_get_key() == 0x10);
    g_fake_num_fingers = 2;
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.55f, 0.5f, 102));
    assert(nact->call_get_key() == 0x20);
    // Both FINGERUP events dropped by OS, live_fingers is now 0
    g_fake_num_fingers = 0;
    assert(nact->call_get_key() == 0);
    // Next single-finger quick tap MUST return 0x10 (not 0x20, not 0x00!)
    g_fake_ticks = 7050;
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.5f, 0.5f, 103));
    g_events.push_back(make_finger(SDL_FINGERUP, 0.5f, 0.5f, 103));
    assert(nact->call_get_key() == 0x10);
    assert(nact->call_get_key() == 0);

    // Test 8b: Orphaned finger pruned even while ANOTHER finger is still physically down!
    g_fake_ticks = 7200;
    g_fake_num_fingers = 1;
    g_fake_live_fingers = { { 201, 0.4f, 0.5f, 1.0f } };
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.4f, 0.5f, 201));
    assert(nact->call_get_key() == 0x10);
    // Finger 201's FINGERUP is missed, and now finger 202 is the ONLY live finger on screen
    g_fake_num_fingers = 1;
    g_fake_live_fingers = { { 202, 0.6f, 0.5f, 1.0f } };
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.6f, 0.5f, 202));
    // Reconcile prunes ghost 201 and keeps 202 -> held touch_state is left-click (0x10), not stuck 2-finger 0x20!
    assert(nact->call_get_key() == 0x10);
    // Releasing 202 clears cleanly
    g_fake_num_fingers = 0;
    g_fake_live_fingers.clear();
    g_events.push_back(make_finger(SDL_FINGERUP, 0.6f, 0.5f, 202));
    assert(nact->call_get_key() == 0);

    // Test 9: Rapid quick tap queued right before/during wait_key_release MUST NOT trap wait_key_release in a loop!
    g_fake_ticks = 8000;
    g_fake_num_fingers = 0;
    g_fake_live_fingers.clear();
    g_events.push_back(make_finger(SDL_FINGERDOWN, 0.5f, 0.5f, 301));
    g_events.push_back(make_finger(SDL_FINGERUP, 0.5f, 0.5f, 301));
    g_sleep_calls = 0;
    nact->call_wait_key_release(0x1f);
    assert(g_sleep_calls == 0);
    // And that queued next quick tap arriving while waiting is preserved for the next get_key()!
    assert(nact->call_get_key() == 0x10);
    assert(nact->call_get_key() == 0);

    // Test 10: Stale event-timestamp tap (queued 350ms ago during a stall) expires immediately on poll!
    g_fake_ticks = 9000;
    g_fake_num_fingers = 0;
    {
        SDL_Event d = make_finger(SDL_FINGERDOWN, 0.5f, 0.5f, 401);
        SDL_Event u = make_finger(SDL_FINGERUP, 0.5f, 0.5f, 401);
        d.tfinger.timestamp = 8650;
        u.tfinger.timestamp = 8660;
        g_events.push_back(d);
        g_events.push_back(u);
    }
    assert(nact->call_get_key() == 0);

    // Test 11: Background/foreground/render-reset lifecycle hooks
    g_ags_bg = false;
    g_audio_paused = false;
    g_render_flush_calls = 0;
    g_ags_present_requests = 0;
    g_ags_textures_lost_calls = 0;
    {
        SDL_Event ev = {};
        ev.type = SDL_APP_WILLENTERBACKGROUND;
        g_events.push_back(ev);
    }
    assert(nact->call_get_key() == 0);
    assert(g_ags_bg == true);
    assert(g_audio_paused == true);
    assert(g_render_flush_calls == 1);
    {
        SDL_Event ev = {};
        ev.type = SDL_APP_DIDENTERFOREGROUND;
        g_events.push_back(ev);
    }
    assert(nact->call_get_key() == 0);
    assert(g_ags_bg == false);
    assert(g_audio_paused == false);
    assert(g_ags_present_requests >= 1);
    {
        SDL_Event ev = {};
        ev.type = SDL_RENDER_DEVICE_RESET;
        g_events.push_back(ev);
    }
    assert(nact->call_get_key() == 0);
    assert(g_ags_textures_lost_calls == 1);

    free(ags_mem);
    free(mem);
    puts("OK");
    return 0;
}
"""
        out = _compile_and_run_cpp(
            harness,
            [],
            [sys3_build, sys3_upstream, sys3_upstream / "sys", sys3_build / "_deps" / "sdl2_ttf-src"],
            ["-fno-rtti", *_pkg_flags("sdl2", "--cflags")],
        )
        self.assertEqual(out, "OK")

    def test_fileio_cached_case_insensitive_lookup_and_stat_save(self):
        sys3_build = _resolve_sys3_build()
        sys3_upstream = _resolve_sys3_upstream(sys3_build)
        if not sys3_build or not sys3_upstream:
            self.skipTest("host-build/system3 not available")

        harness = r"""
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include "fileio.h"

void fileio_clear_dir_cache();

int main() {
    char tmpdir[] = "/tmp/sys3_fileio_cache_XXXXXX";
    assert(mkdtemp(tmpdir) != nullptr);
    assert(chdir(tmpdir) == 0);

    // Exact-case read
    {
        FILE* f = fopen("ADISK.DAT", "wb");
        assert(f != nullptr);
        fwrite("EXACT", 1, 5, f);
        fclose(f);
        auto fio = FILEIO::open("ADISK.DAT", FILEIO_READ_BINARY);
        assert(fio != nullptr);
        char buf[6] = {};
        assert(fio->read(buf, 5) && memcmp(buf, "EXACT", 5) == 0);
    }

    // Case-insensitive read (lowercase on disk, uppercase query)
    {
        FILE* f = fopen("acg.dat", "wb");
        assert(f != nullptr);
        fwrite("LOWER", 1, 5, f);
        fclose(f);
        auto fio = FILEIO::open("ACG.DAT", FILEIO_READ_BINARY);
        assert(fio != nullptr);
        char buf[6] = {};
        assert(fio->read(buf, 5) && memcmp(buf, "LOWER", 5) == 0);
    }

    // Save dir: preserve existing mixed-case save on write and find it via stat_save
    FILEIO::set_savedir(tmpdir);
    {
        FILE* f = fopen("asleep_a.dat", "wb");
        assert(f != nullptr);
        fwrite("OLD", 1, 3, f);
        fclose(f);

        auto wf = FILEIO::open_save(1, FILEIO_WRITE_BINARY);
        assert(wf != nullptr);
        assert(wf->write("NEWDATA", 7));
        wf.reset();

        // Must have overwritten asleep_a.dat, NOT created a duplicate ASLEEP_A.DAT
        struct stat st = {};
        assert(stat("ASLEEP_A.DAT", &st) != 0);
        assert(FILEIO::stat_save(1, &st) == 0);
        assert(st.st_size == 7);

        auto rf = FILEIO::open_save(1, FILEIO_READ_BINARY);
        assert(rf != nullptr);
        char buf[8] = {};
        assert(rf->read(buf, 7) && memcmp(buf, "NEWDATA", 7) == 0);
    }

    // New save slot write + immediate stat_save + read
    {
        auto wf = FILEIO::open_save(2, FILEIO_WRITE_BINARY);
        assert(wf != nullptr);
        assert(wf->write("SLOTB", 5));
        wf.reset();

        struct stat st = {};
        assert(FILEIO::stat_save(2, &st) == 0);
        assert(st.st_size == 5);
    }

    // Dual-case save slot (both ASLEEP_C.DAT and asleep_c.dat exist):
    // reads, writes, and stat_save MUST all agree on exact-case ASLEEP_C.DAT and leave asleep_c.dat untouched!
    {
        FILE* f_low = fopen("asleep_c.dat", "wb");
        assert(f_low != nullptr);
        fwrite("LOWERCASE", 1, 9, f_low);
        fclose(f_low);
        FILE* f_up = fopen("ASLEEP_C.DAT", "wb");
        assert(f_up != nullptr);
        fwrite("UPPER", 1, 5, f_up);
        fclose(f_up);
        fileio_clear_dir_cache();

        auto wf = FILEIO::open_save(3, FILEIO_WRITE_BINARY);
        assert(wf != nullptr);
        assert(wf->write("FRESH_PROG", 10));
        wf.reset();

        struct stat st = {};
        assert(FILEIO::stat_save(3, &st) == 0);
        assert(st.st_size == 10);

        auto rf = FILEIO::open_save(3, FILEIO_READ_BINARY);
        assert(rf != nullptr);
        char buf[11] = {};
        assert(rf->read(buf, 10) && memcmp(buf, "FRESH_PROG", 10) == 0);

        // Lowercase alias MUST remain completely untouched
        FILE* chk = fopen("asleep_c.dat", "rb");
        assert(chk != nullptr);
        char lbuf[10] = {};
        assert(fread(lbuf, 1, 9, chk) == 9 && memcmp(lbuf, "LOWERCASE", 9) == 0);
        fclose(chk);
        unlink("ASLEEP_C.DAT");
        unlink("asleep_c.dat");
    }

    // External deletion must not leave a stale read hit
    unlink("acg.dat");
    assert(FILEIO::open("ACG.DAT", FILEIO_READ_BINARY) == nullptr);

    unlink("ADISK.DAT");
    unlink("asleep_a.dat");
    unlink("ASLEEP_B.DAT");
    fileio_clear_dir_cache();
    assert(chdir("/tmp") == 0);
    rmdir(tmpdir);
    puts("OK");
    return 0;
}
"""
        out = _compile_and_run_cpp(
            harness,
            [sys3_build / "fileio.cpp"],
            [sys3_build, sys3_upstream, sys3_upstream / "sys"],
            _pkg_flags("sdl2", "--cflags") + _pkg_flags("sdl2", "--libs"),
        )
        self.assertEqual(out, "OK")

    def test_mako_music_mix_resampled_loop_and_empty_eof_guard(self):
        sys3_build = _resolve_sys3_build()
        sys3_upstream = _resolve_sys3_upstream(sys3_build)
        if not sys3_build or not sys3_upstream:
            self.skipTest("host-build/system3 not available")

        harness = r"""
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <vector>
#include <SDL.h>
#include "mako_music.h"

void sys_warning(const char*, ...) {}

static void write_le16(std::vector<uint8_t>& out, uint16_t v) {
    out.push_back(v & 0xff);
    out.push_back((v >> 8) & 0xff);
}
static void write_le32(std::vector<uint8_t>& out, uint32_t v) {
    out.push_back(v & 0xff);
    out.push_back((v >> 8) & 0xff);
    out.push_back((v >> 16) & 0xff);
    out.push_back((v >> 24) & 0xff);
}
static void write_pcm16_wav(const char* path, int sample_rate, int channels, int frames) {
    uint32_t data_bytes = static_cast<uint32_t>(frames * channels * 2);
    std::vector<uint8_t> buf;
    buf.reserve(44 + data_bytes);
    buf.insert(buf.end(), {'R','I','F','F'});
    write_le32(buf, 36 + data_bytes);
    buf.insert(buf.end(), {'W','A','V','E'});
    buf.insert(buf.end(), {'f','m','t',' '});
    write_le32(buf, 16);
    write_le16(buf, 1); // PCM
    write_le16(buf, static_cast<uint16_t>(channels));
    write_le32(buf, static_cast<uint32_t>(sample_rate));
    write_le32(buf, static_cast<uint32_t>(sample_rate * channels * 2));
    write_le16(buf, static_cast<uint16_t>(channels * 2));
    write_le16(buf, 16);
    buf.insert(buf.end(), {'d','a','t','a'});
    write_le32(buf, data_bytes);
    for (int i = 0; i < frames * channels; ++i) {
        int16_t s = static_cast<int16_t>((i & 1) ? 4000 : -4000);
        write_le16(buf, static_cast<uint16_t>(s));
    }
    FILE* f = fopen(path, "wb");
    assert(f != nullptr);
    assert(fwrite(buf.data(), 1, buf.size(), f) == buf.size());
    fclose(f);
}

int main() {
    char tmpdir[] = "/tmp/sys3_makomusic_XXXXXX";
    assert(mkdtemp(tmpdir) != nullptr);
    assert(chdir(tmpdir) == 0);

    SDL_AudioSpec dev = {};
    dev.freq = 44100;
    dev.format = AUDIO_S16SYS;
    dev.channels = 2;

    // 1. Valid 48 kHz stereo looping WAV with short 100-frame final tail (1124 frames total)
    // resampled to 44.1 kHz MUST keep looping indefinitely without premature EOF!
    write_pcm16_wav("loop48k.wav", 48000, 2, 1124);
    {
        MakoMusic mm("loop48k.wav", 0, dev);
        assert(mm.is_open());
        assert(mm.is_playing());
        uint8_t out[8192];
        for (int iter = 0; iter < 12; ++iter) {
            memset(out, 0, sizeof(out));
            mm.mix(out, sizeof(out));
            assert(mm.is_playing());
        }
        bool any_nonzero = false;
        for (uint8_t b : out) {
            if (b != 0) { any_nonzero = true; break; }
        }
        assert(any_nonzero);
    }
    unlink("loop48k.wav");

    // 2. Empty 0-frame WAV with infinite loop (loops=0) MUST NOT hang inside mix()!
    write_pcm16_wav("empty.wav", 44100, 2, 0);
    {
        MakoMusic mm("empty.wav", 0, dev);
        if (mm.is_open()) {
            uint8_t out[4096] = {};
            mm.mix(out, sizeof(out));
            assert(!mm.is_playing());
        }
    }
    unlink("empty.wav");

    assert(chdir("/tmp") == 0);
    rmdir(tmpdir);
    puts("OK");
    return 0;
}
"""
        out = _compile_and_run_cpp(
            harness,
            [sys3_build / "mako_music.cpp"],
            [
                sys3_build,
                sys3_upstream,
                sys3_upstream / "sys",
                sys3_upstream.parent / "deps" / "dr_libs",
                sys3_upstream.parent / "deps" / "stb",
            ],
            _pkg_flags("sdl2", "--cflags") + _pkg_flags("sdl2", "--libs"),
        )
        self.assertEqual(out, "OK")

    def test_ram_font_glyph_cache_vsync_and_audio_deadlock_guards(self):
        sys3_build = _resolve_sys3_build()
        if not sys3_build:
            self.skipTest("host-build/system3 not available")

        # 1. Android APK build must not DEFLATE-compress .ttf/.otf font assets
        gradle = (REPO / "project" / "app" / "build.gradle").read_text(encoding="utf-8")
        self.assertRegex(gradle, r"noCompress[^\n]*'ttf'")

        # 2. ags.cpp loads TTF into RAM once and uses independent per-size SDL_RWFromConstMem
        ags_code = (sys3_build / "ags.cpp").read_text(encoding="utf-8")
        self.assertIn("read_rwops_all(src_rw, g_font_data)", ags_code)
        self.assertIn("SDL_RWFromConstMem(g_font_data.data()", ags_code)
        self.assertIn("TTF_OpenFontRW(mem_rw, 1, ptsize)", ags_code)
        self.assertIn("#if !defined(__ANDROID__) && !defined(ALICEHUB_IOS)", ags_code)
        self.assertIn("if (g_ags_backgrounded || !g_renderer)", ags_code)
        self.assertIn("if (!state_changed)", ags_code)
        self.assertIn("g_ags_textures_lost", ags_code)

        # 3. ags_text.cpp uses in-memory TTF glyph bitmap/metrics cache
        ags_text_code = (sys3_build / "ags_text.cpp").read_text(encoding="utf-8")
        self.assertIn("get_cached_ttf_glyph(", ags_text_code)
        self.assertIn("ags_ttf_glyph_cache_clear()", ags_text_code)

        # 4. sdlmain.cpp sets mobile hints & VSync renderer with fallback
        sdlmain_code = (sys3_build / "sdlmain.cpp").read_text(encoding="utf-8")
        self.assertIn('SDL_SetHint(SDL_HINT_ACCELEROMETER_AS_JOYSTICK, "0")', sdlmain_code)
        self.assertIn('SDL_SetHint(SDL_HINT_RENDER_VSYNC, "1")', sdlmain_code)
        self.assertIn("SDL_RENDERER_ACCELERATED | SDL_RENDERER_PRESENTVSYNC", sdlmain_code)

        # 5. mako.cpp & mako_music.cpp guard audio callbacks against infinite-loop mutex deadlocks
        mako_code = (sys3_build / "mako.cpp").read_text(encoding="utf-8")
        self.assertIn("pcm_loops == 0 || pcm_src.empty()", mako_code)
        self.assertIn("want.samples = 2048;", mako_code)
        self.assertIn("void system3_set_audio_paused(bool paused)", mako_code)

        mako_music_code = (sys3_build / "mako_music.cpp").read_text(encoding="utf-8")
        self.assertIn("consecutive_eof >= 2", mako_music_code)

        # 6. Linux branch clears full touch tracking on runtime menu poll, and runtime menu forces redraw
        cm_text = SYS3_CMAKE.read_text(encoding="utf-8")
        self.assertNotIn("switch_menu_system3_poll(ags, msgskip)) {\n\t\ttouch_state = TOUCH_NONE;", cm_text)
        rm_text = (REPO / "cmake" / "switch" / "hub" / "runtime_menu_system3.cpp").read_text(encoding="utf-8")
        self.assertIn("ags_request_present();", rm_text)
        ios_nact = (REPO / "cmake" / "system3" / "nact.ios.mm").read_text(encoding="utf-8")
        self.assertIn("system3_clear_touch_tracking();", ios_nact)
        self.assertIn("ags_mark_textures_lost();", ios_nact)


if __name__ == "__main__":
    unittest.main()

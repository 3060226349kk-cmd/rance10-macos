#!/usr/bin/env python3
"""Host C regression tests for Haharanman (母爛漫, AIN v14.0) fixes.

Covers:
1. Re-entrant Array.PopBack / Array.Free / Array.Erase / set_element / Array.Copy
   during struct element destructors in xsystem4/src/vm_v12.c (under ASan).
2. Short-string heap-buffer-overread fix in asset_cg_format_special_org_fallback()
   in xsystem4/src/asset_manager.c (under ASan).
3. EX_FLOAT -> int coercion in MainEXFile_v12.c and MainEXFile.c (fixing Haharanman
   unit sprite coordinate lists like ユニットピース.*.座標 = [-47.0, -87.0]).
"""

import re
import shutil
import struct
import subprocess
import tempfile
import unittest
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LIBSYS4_DIR = ROOT / "subprojects" / "libsys4"
LIBSYS4_CORE = [
    LIBSYS4_DIR / "src" / "ain.c",
    LIBSYS4_DIR / "src" / "buffer.c",
    LIBSYS4_DIR / "src" / "ex.c",
    LIBSYS4_DIR / "src" / "file.c",
    LIBSYS4_DIR / "src" / "hashtable.c",
    LIBSYS4_DIR / "src" / "instructions.c",
    LIBSYS4_DIR / "src" / "mt19937int.c",
    LIBSYS4_DIR / "src" / "string.c",
    LIBSYS4_DIR / "src" / "system.c",
    LIBSYS4_DIR / "src" / "utfsjis.c",
    LIBSYS4_DIR / "src" / "zlib.c",
]


def _ex_encode_tables():
    inv = [0] * 256
    for i in range(256):
        t = i
        bc = bin(i).count("1")
        if bc % 2 == 0:
            t = ((t << (8 - bc)) | (t >> bc)) & 0xFF
        else:
            t = ((t >> (8 - bc)) | (t << bc)) & 0xFF
        inv[t] = i
    return bytes(inv)


_EX_ENC = _EX_ENC_TABLE = _ex_encode_tables()


def _ex_pstr(b: bytes) -> bytes:
    return struct.pack("<i", len(b)) + b


def _ex_list(items: list[tuple[int, bytes]]) -> bytes:
    out = bytearray(struct.pack("<I", len(items)))
    for val_type, payload in items:
        out.extend(struct.pack("<II", val_type, len(payload)))
        out.extend(payload)
    return bytes(out)


def _ex_table(
    fields: list[tuple[int, bytes, int]],
    rows: list[list[tuple[int, bytes]]],
) -> bytes:
    out = bytearray(struct.pack("<I", len(fields)))
    for ft, fname, is_index in fields:
        out.extend(struct.pack("<I", ft))
        out.extend(_ex_pstr(fname))
        out.extend(struct.pack("<II", 0, is_index))
    out.extend(struct.pack("<II", len(fields), len(rows)))
    for row in rows:
        for cell_type, payload in row:
            out.extend(struct.pack("<I", cell_type))
            out.extend(payload)
    return bytes(out)


def _ex_block(name: bytes, val_type: int, payload: bytes) -> bytes:
    body = _ex_pstr(name) + payload
    return struct.pack("<II", val_type, len(body)) + body


def build_extf(blocks: list[bytes]) -> bytes:
    raw = b"".join(blocks)
    comp = zlib.compress(raw)
    enc = bytes(_EX_ENC_TABLE[b] for b in comp)
    return (
        b"HEAD\x00\x00\x00\x00"
        b"EXTF\x00\x00\x00\x00"
        + struct.pack("<I", len(blocks))
        + b"DATA"
        + struct.pack("<II", len(comp), len(raw))
        + enc
    )


def extract_function(rel_path: str, name: str) -> str:
    source = (ROOT / rel_path).read_text(encoding="utf-8")
    pattern = re.compile(
        rf"^(?:static\s+)?(?:inline\s+)?[A-Za-z_][A-Za-z0-9_\s\*]*\b{re.escape(name)}\([^;{{}}]*\)\s*\r?\n?\{{",
        re.MULTILINE,
    )
    match = pattern.search(source)
    if not match:
        raise ValueError(f"Function definition not found: {name} in {rel_path}")
    start = match.start()
    brace = source.index("{", start)
    depth = 1
    end = brace + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


def _compiler_supports_asan(cc: str) -> bool:
    with tempfile.TemporaryDirectory() as tmp:
        src = Path(tmp) / "p.c"
        exe = Path(tmp) / "p"
        src.write_text("int main(void){return 0;}\n", encoding="utf-8")
        res = subprocess.run(
            [cc, "-fsanitize=address", "-fno-omit-frame-pointer", str(src), "-o", str(exe)],
            capture_output=True,
        )
        return res.returncode == 0


def compile_and_run(
    harness_c: str,
    sources: list[Path],
    extra_flags: list[str] | None = None,
    use_asan: bool = False,
) -> str:
    cc = shutil.which("cc") or shutil.which("gcc") or shutil.which("clang")
    if not cc:
        raise unittest.SkipTest("No C compiler available")
    asan_flags: list[str] = []
    if use_asan and _compiler_supports_asan(cc):
        asan_flags = ["-fsanitize=address", "-fno-omit-frame-pointer"]

    with tempfile.TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        src = tmp_path / "harness.c"
        exe = tmp_path / "harness"
        src.write_text(harness_c, encoding="utf-8")
        sdl_flags = subprocess.run(
            ["pkg-config", "--cflags", "sdl2"],
            capture_output=True,
            text=True,
        )
        sdl_cflags = sdl_flags.stdout.split() if sdl_flags.returncode == 0 else ["-I/usr/include/SDL2"]
        cmd = [
            cc,
            "-std=gnu11",
            "-O1",
            "-g",
            "-Wno-unused-function",
            "-Wno-unused-parameter",
            *asan_flags,
            f"-I{ROOT / 'include'}",
            f"-I{ROOT / 'src'}",
            f"-I{ROOT / 'src' / 'hll'}",
            f"-I{LIBSYS4_DIR / 'include'}",
            *sdl_cflags,
            str(src),
            *(str(s) for s in sources),
            *(extra_flags or []),
            "-o",
            str(exe),
        ]
        res_c = subprocess.run(cmd, capture_output=True, text=True)
        if res_c.returncode != 0:
            raise AssertionError(
                f"Compile failed ({res_c.returncode}):\nSTDOUT:\n{res_c.stdout}\nSTDERR:\n{res_c.stderr}"
            )
        res_r = subprocess.run([str(exe)], capture_output=True, text=True)
        if res_r.returncode != 0:
            raise AssertionError(
                f"Run failed ({res_r.returncode}):\nSTDOUT:\n{res_r.stdout}\nSTDERR:\n{res_r.stderr}"
            )
        return res_r.stdout


class TestHaharanmanRegressions(unittest.TestCase):
    def test_vm_v12_reentrant_array_shrink_and_erase_asan(self):
        """Re-entrant PopBack/Free/Erase/Set/Copy during struct element destruction has no UAF/double-free."""
        v12_funcs = "\n".join(
            extract_function("src/vm_v12.c", name)
            for name in (
                "type_stride",
                "element_type",
                "v12_array_length",
                "v12_array_new",
                "resize_array_mode",
                "resize_array",
                "set_element",
                "erase_elements_range",
                "erase_element",
                "insert_element",
            )
        )
        harness = f"""
#define _POSIX_C_SOURCE 200809L
#include <assert.h>
#include <limits.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "system4.h"
#include "system4/ain.h"
#include "system4/string.h"
#include "vm.h"
#include "vm/heap.h"
#include "vm/page.h"

struct ain *ain = NULL;
size_t instr_ptr = 0;

static union vm_value test_stack[256];
union vm_value *stack = test_stack;
int32_t stack_ptr = 0;
union vm_value stack_pop(void) {{ return stack[--stack_ptr]; }}

const char *display_sjis0(const char *s) {{ return s ? s : ""; }}
void _vm_error(const char *fmt, ...) {{
    va_list ap;
    va_start(ap, fmt);
    vfprintf(stderr, fmt, ap);
    fprintf(stderr, "\\n");
    va_end(ap);
    abort();
}}
void _sys_warning(const char *fmt, ...) {{ (void)fmt; }}
bool vm_string_equal_gbk(const struct string *a, const struct string *b) {{
    return strcmp(a->text, b->text) == 0;
}}
int vm_capture_environment(int fno) {{ (void)fno; return -1; }}
void vm_v12_init(void) {{}}
void vm_v12_fini(void) {{}}

static int active_array_slot = -1;
static int dtor_mode = 0;
static int dtor_calls = 0;
static int destroyed_ids[512];

static void resize_array(int slot, int count);
static void erase_element(int slot, int index);
static void set_element(int slot, int index, const union vm_value *value);

void vm_call(int fno, int struct_page) {{
    if (fno != 1)
        return;
    struct page *sp = heap_get_page(struct_page);
    int id = sp ? sp->values[0].i : -1;
    assert(id >= 0 && id < 512);
    // Every element's destructor must run at most once.
    assert(destroyed_ids[id] == 0);
    destroyed_ids[id] = 1;
    dtor_calls++;

    if (dtor_mode == 1 && active_array_slot >= 0) {{
        // Mirror Haharanman CPartsMessageManager@GC: re-entrant PopBack on the
        // exact same array slot while the outer PopBack is destroying the tail.
        struct page *arr = heap_get_page(active_array_slot);
        int len = arr ? arr->nr_vars : 0;
        if (len > 180)
            resize_array(active_array_slot, len - 1);
    }} else if (dtor_mode == 2 && active_array_slot >= 0) {{
        // Re-entrant Array.Free during Array.Erase.
        dtor_mode = 0;
        resize_array(active_array_slot, 0);
    }} else if (dtor_mode == 3 && active_array_slot >= 0) {{
        // Re-entrant Array.Erase(0) during set_element.
        dtor_mode = 0;
        erase_element(active_array_slot, 0);
    }}
}}

int vm_copy_page(int source);
union vm_value vm_copy(union vm_value v, enum ain_data_type type);

#include "heap.c"
#include "page.c"

int vm_copy_page(int source) {{
    struct page *page = heap_get_page(source);
    int slot = heap_alloc_slot(VM_PAGE);
    heap_set_page(slot, copy_page(page));
    heap_copy_delegate_targets(source, slot);
    return slot;
}}

union vm_value vm_copy(union vm_value v, enum ain_data_type type) {{
    switch (type) {{
    case AIN_STRUCT:
    case AIN_DELEGATE:
    case AIN_ARRAY:
    case AIN_ARRAY_TYPE:
        return (union vm_value){{ .i = vm_copy_page(v.i) }};
    default:
        return v;
    }}
}}

{v12_funcs}

static int make_struct_array(int count) {{
    struct ain_type elem = {{ .data = AIN_STRUCT, .struc = 0 }};
    struct page *arr = v12_array_new(&elem, count, true);
    for (int i = 0; i < count; i++) {{
        int s = arr->values[i].i;
        heap_get_page(s)->values[0].i = i;
    }}
    return heap_alloc_page(arr);
}}

int main(void) {{
    ain = ain_new(14, 1);
    for (int i = 0; i < ain->nr_functions; i++)
        free(ain->functions[i].name);
    free(ain->functions);
    ain->nr_functions = 2;
    ain->functions = xcalloc(2, sizeof(struct ain_function));
    ain->functions[0].name = strdup("main");
    ain->functions[1].name = strdup("CPartsFunctionSet@1");
    free(ain->structures);
    ain->nr_structures = 1;
    ain->structures = xcalloc(1, sizeof(struct ain_struct));
    ain->structures[0].name = strdup("CPartsFunctionSet");
    ain->structures[0].constructor = -1;
    ain->structures[0].destructor = 1;
    ain->structures[0].nr_members = 1;
    ain->structures[0].members = xcalloc(1, sizeof(struct ain_variable));
    ain->structures[0].members[0].name = strdup("id");
    ain->structures[0].members[0].type.data = AIN_INT;

    heap_init();

    // 1. Re-entrant PopBack on a 200-element array (page size > NR_CACHES, direct free()).
    memset(destroyed_ids, 0, sizeof(destroyed_ids));
    dtor_calls = 0;
    active_array_slot = make_struct_array(200);
    dtor_mode = 1;
    resize_array(active_array_slot, 199);
    dtor_mode = 0;
    assert(v12_array_length(heap_get_page(active_array_slot)) == 180);
    assert(dtor_calls == 20);
    for (int i = 180; i < 200; i++)
        assert(destroyed_ids[i] == 1);
    resize_array(active_array_slot, 0);
    assert(dtor_calls == 200);
    heap_unref(active_array_slot);

    // 2. Re-entrant Free during erase_elements_range.
    memset(destroyed_ids, 0, sizeof(destroyed_ids));
    dtor_calls = 0;
    active_array_slot = make_struct_array(30);
    dtor_mode = 2;
    erase_elements_range(active_array_slot, 5, 10);
    assert(v12_array_length(heap_get_page(active_array_slot)) == 0);
    assert(dtor_calls == 30);
    for (int i = 0; i < 30; i++)
        assert(destroyed_ids[i] == 1);
    heap_unref(active_array_slot);

    // 3. Re-entrant Erase(0) during set_element(slot, 1, new_val).
    memset(destroyed_ids, 0, sizeof(destroyed_ids));
    dtor_calls = 0;
    active_array_slot = make_struct_array(10);
    int replacement = alloc_struct(0);
    heap_get_page(replacement)->values[0].i = 99;
    dtor_mode = 3;
    union vm_value val = {{ .i = replacement }};
    set_element(active_array_slot, 1, &val);
    // Give the original template a separate id before freeing it so the copy inside the array keeps id=99.
    heap_get_page(replacement)->values[0].i = 100;
    heap_unref(replacement);
    // Element 1 was destroyed by set_element; its dtor erased element 0.
    assert(v12_array_length(heap_get_page(active_array_slot)) == 9);
    assert(destroyed_ids[1] == 1 && destroyed_ids[0] == 1 && destroyed_ids[100] == 1);
    assert(heap_get_page(heap_get_page(active_array_slot)->values[0].i)->values[0].i == 99);
    resize_array(active_array_slot, 0);
    assert(destroyed_ids[99] == 1);
    heap_unref(active_array_slot);

    ain_free(ain);
    free(heap);
    heap = NULL;
    heap_size = 0;
    puts("OK");
    return 0;
}}
"""
        out = compile_and_run(
            harness,
            LIBSYS4_CORE,
            ["-lz", "-lm"],
            use_asan=True,
        )
        self.assertEqual(out.strip(), "OK")

    def test_asset_cg_special_org_fallback_short_strings_asan(self):
        """asset_cg_format_special_org_fallback() never reads past NUL on short names."""
        fn = extract_function("src/asset_manager.c", "asset_cg_format_special_org_fallback")
        harness = f"""
#include <assert.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "system4/utfsjis.h"

{fn}

static char *exact_dup(const char *s) {{
    size_t n = strlen(s);
    char *p = malloc(n + 1);
    assert(p);
    memcpy(p, s, n + 1);
    return p;
}}

int main(void) {{
    char buf[128];
    const char *shorts[] = {{
        "", "1", "10", "11", "abc", "1234567",
        "\\xcc\\xd8\\xca\\xe2\\xcb\\xf9",
        "\\x93\\xc1\\x8e\\xea\\x8f\\x8a"
    }};
    for (int gbk = 0; gbk <= 1; gbk++) {{
        sys4_set_text_gbk(gbk != 0);
        for (size_t i = 0; i < sizeof(shorts) / sizeof(*shorts); i++) {{
            char *s = exact_dup(shorts[i]);
            assert(!asset_cg_format_special_org_fallback(s, buf, sizeof(buf)));
            free(s);
        }}
    }}

    sys4_set_text_gbk(false);
    char *sjis_hit = exact_dup("CG/\\x93\\xc1\\x8e\\xea\\x8f\\x8a\\x91\\xae/icon");
    assert(asset_cg_format_special_org_fallback(sjis_hit, buf, sizeof(buf)));
    assert(strcmp(buf, "CG/\\x82\\xbb\\x82\\xcc\\x91\\xbc\\x8f\\x8a\\x91\\xae/icon") == 0);
    free(sjis_hit);

    sys4_set_text_gbk(true);
    char *gbk_hit = exact_dup("CG/\\xcc\\xd8\\xca\\xe2\\xcb\\xf9\\xca\\xf4/icon");
    assert(asset_cg_format_special_org_fallback(gbk_hit, buf, sizeof(buf)));
    assert(strcmp(buf, "CG/\\xc6\\xe4\\xcb\\xfb\\xcb\\xf9\\xca\\xf4/icon") == 0);
    free(gbk_hit);

    puts("OK");
    return 0;
}}
"""
        out = compile_and_run(
            harness,
            [
                LIBSYS4_DIR / "src" / "file.c",
                LIBSYS4_DIR / "src" / "string.c",
                LIBSYS4_DIR / "src" / "system.c",
                LIBSYS4_DIR / "src" / "utfsjis.c",
            ],
            use_asan=True,
        )
        self.assertEqual(out.strip(), "OK")

    def test_mainexfile_float_to_int_coercion(self):
        """MainEXFile_v12 and MainEXFile Int/AInt/A2Int coerce finite in-range EX_FLOAT values."""
        ex_bytes = build_extf([
            _ex_block(b"ScalarInt", 1, struct.pack("<i", 42)),
            _ex_block(b"ScalarFlt", 2, struct.pack("<f", -12.75)),
            _ex_block(b"ScalarNaN", 2, struct.pack("<f", float("nan"))),
            _ex_block(b"ScalarInf", 2, struct.pack("<f", float("inf"))),
            _ex_block(b"ScalarHuge", 2, struct.pack("<f", 1e20)),
            _ex_block(b"ScalarStr", 3, _ex_pstr(b"not_an_int")),
            _ex_block(
                b"UnitCoord",
                5,
                _ex_list([
                    (2, struct.pack("<f", -47.0)),
                    (2, struct.pack("<f", -87.0)),
                    (1, struct.pack("<i", 15)),
                    (2, struct.pack("<f", float("nan"))),
                    (2, struct.pack("<f", 1e20)),
                    (3, _ex_pstr(b"bad")),
                ]),
            ),
            _ex_block(
                b"UnitTable",
                4,
                _ex_table(
                    [
                        (1, b"Id", 1),
                        (3, b"Key", 0),
                        (2, b"OffX", 0),
                        (2, b"OffY", 0),
                        (2, b"Huge", 0),
                    ],
                    [
                        [
                            (1, struct.pack("<i", 100)),
                            (3, _ex_pstr(b"troll")),
                            (2, struct.pack("<f", -47.0)),
                            (2, struct.pack("<f", -87.0)),
                            (2, struct.pack("<f", 1e20)),
                        ],
                    ],
                ),
            ),
            _ex_block(
                b"StrUnitTable",
                4,
                _ex_table(
                    [
                        (3, b"Key", 1),
                        (2, b"OffY", 0),
                    ],
                    [
                        [
                            (3, _ex_pstr(b"troll")),
                            (2, struct.pack("<f", -87.0)),
                        ],
                    ],
                ),
            ),
        ])

        with tempfile.TemporaryDirectory() as td:
            ex_path = Path(td) / "HaharanmanEX.ex"
            ex_path.write_bytes(ex_bytes)

            harness = f"""
#define _POSIX_C_SOURCE 200809L
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "system4.h"
#include "system4/ain.h"
#include "system4/ex.h"
#include "system4/string.h"
#include "vm.h"
#include "vm/heap.h"
#include "vm/page.h"
#include "xsystem4.h"
#include "hll.h"
#include "mainex_v12.h"

struct config config = {{ .ex_path = "{ex_path}" }};
struct ain *ain = NULL;
struct vm_pointer *heap = NULL;
size_t heap_size = 0;
bool game_evenicle2 = false;
bool game_okusama = false;
bool game_haharanman = false;
bool game_rance10 = false;

extern struct static_library lib_MainEXFile;
extern void mainex_v12_prelink(struct static_library *lib);

char *gamedir_path(const char *path) {{ return strdup(path ? path : ""); }}
char *gamedir_path_icase(const char *path) {{ return strdup(path ? path : ""); }}
struct page *heap_get_page(int index) {{ (void)index; return NULL; }}
void heap_set_page(int slot, struct page *page) {{ (void)slot; (void)page; }}
int heap_alloc_slot(enum vm_pointer_type type) {{ (void)type; return -1; }}
struct page *alloc_page(enum page_type type, int type_index, int nr_vars) {{ (void)type; (void)type_index; (void)nr_vars; return NULL; }}
struct page *v12_array_new(const struct ain_type *element, int count, bool construct) {{ (void)element; (void)count; (void)construct; return NULL; }}
void delete_page_vars(struct page *page) {{ (void)page; }}
void free_page(struct page *page) {{ (void)page; }}
void heap_ref(int slot) {{ (void)slot; }}
void heap_unref(int slot) {{ (void)slot; }}
int vm_string_ref(struct string *s) {{ (void)s; return -1; }}
struct string *heap_get_string(int i) {{ (void)i; return NULL; }}
void _vm_error(const char *fmt, ...) {{ (void)fmt; abort(); }}
void _sys_warning(const char *fmt, ...) {{ (void)fmt; }}
bool re_archive_exists(const char *path) {{ (void)path; return false; }}
struct archive *afa_open(const char *file, int flags, int *error) {{ (void)file; (void)flags; if (error) *error = 0; return NULL; }}
const char *display_utf0(const char *s) {{ return s ? s : ""; }}
struct archive *RE_open_3d_archive(const char *path) {{ (void)path; return NULL; }}
struct archive_data *RE_archive_find_txtex(struct archive *ar, const char *name) {{ (void)ar; (void)name; return NULL; }}
struct page *alloc_array(int rank, union vm_value *dims, enum ain_data_type dt, int st, bool init) {{
    (void)rank; (void)dims; (void)dt; (void)st; (void)init; return NULL;
}}
void static_library_replace(struct static_library *lib, const char *name, void *fun) {{
    for (size_t i = 0; lib->functions[i].name; i++) {{
        if (strcmp(lib->functions[i].name, name) == 0) {{
            lib->functions[i].fun = fun;
            return;
        }}
    }}
}}

static void *find_exported(struct static_library *lib, const char *name) {{
    for (size_t i = 0; lib->functions[i].name; i++) {{
        if (strcmp(lib->functions[i].name, name) == 0)
            return lib->functions[i].fun;
    }}
    return NULL;
}}

static void add_hll_fun(struct ain_library *lib, const char *name, enum ain_data_type ret, int argc, const enum ain_data_type *argv) {{
    lib->functions = xrealloc_array(lib->functions, lib->nr_functions, lib->nr_functions + 1, sizeof(struct ain_hll_function));
    struct ain_hll_function *f = &lib->functions[lib->nr_functions++];
    memset(f, 0, sizeof(*f));
    f->name = strdup(name);
    f->return_type.data = ret;
    f->nr_arguments = argc;
    if (argc > 0) {{
        f->arguments = xcalloc(argc, sizeof(struct ain_hll_argument));
        for (int i = 0; i < argc; i++) {{
            f->arguments[i].name = strdup("a");
            f->arguments[i].type.data = argv[i];
        }}
    }}
}}

int main(void) {{
    struct string *s_int = cstr_to_string("ScalarInt");
    struct string *s_flt = cstr_to_string("ScalarFlt");
    struct string *s_nan = cstr_to_string("ScalarNaN");
    struct string *s_inf = cstr_to_string("ScalarInf");
    struct string *s_huge = cstr_to_string("ScalarHuge");
    struct string *s_str = cstr_to_string("ScalarStr");
    struct string *s_list = cstr_to_string("UnitCoord");
    struct string *s_tbl = cstr_to_string("UnitTable");
    struct string *s_stbl = cstr_to_string("StrUnitTable");
    struct string *s_key = cstr_to_string("troll");
    struct string *s_col_x = cstr_to_string("OffX");
    struct string *s_col_y = cstr_to_string("OffY");
    struct string *s_col_huge = cstr_to_string("Huge");

    // 1. Legacy handle-based MainEXFile.c
    {{
        void (*init_fn)(void) = find_exported(&lib_MainEXFile, "_ModuleInit");
        void (*fini_fn)(void) = find_exported(&lib_MainEXFile, "_ModuleFini");
        int (*get_fn)(struct string *) = find_exported(&lib_MainEXFile, "Handle");
        bool (*int_fn)(int, int *) = find_exported(&lib_MainEXFile, "Int");
        bool (*aint_fn)(int, int, int *) = find_exported(&lib_MainEXFile, "AInt");
        bool (*a2int_fn)(int, int, int, int *) = find_exported(&lib_MainEXFile, "A2Int");
        assert(init_fn && fini_fn && get_fn && int_fn && aint_fn && a2int_fn);

        init_fn();
        int out = 777;
        assert(int_fn(get_fn(s_int), &out) && out == 42);
        assert(int_fn(get_fn(s_flt), &out) && out == -12);
        out = 777;
        assert(!int_fn(get_fn(s_nan), &out) && out == 777);
        assert(!int_fn(get_fn(s_inf), &out) && out == 777);
        assert(!int_fn(get_fn(s_huge), &out) && out == 777);
        assert(!int_fn(get_fn(s_str), &out) && out == 777);

        int lh = get_fn(s_list);
        assert(aint_fn(lh, 0, &out) && out == -47);
        assert(aint_fn(lh, 1, &out) && out == -87);
        assert(aint_fn(lh, 2, &out) && out == 15);
        out = 777;
        assert(!aint_fn(lh, 3, &out) && out == 777);
        assert(!aint_fn(lh, 4, &out) && out == 777);
        assert(!aint_fn(lh, 5, &out) && out == 777);

        int th = get_fn(s_tbl);
        assert(a2int_fn(th, 0, 2, &out) && out == -47);
        assert(a2int_fn(th, 0, 3, &out) && out == -87);
        out = 777;
        assert(!a2int_fn(th, 0, 4, &out) && out == 777);
        fini_fn();
    }}

    // 2. MainEXFile_v12 value-returning Int / AInt / A2Int (Haharanman AIN v14).
    {{
        ain = ain_new(14, 0);
        ain->libraries = xcalloc(1, sizeof(struct ain_library));
        ain->nr_libraries = 1;
        ain->libraries[0].name = strdup("MainEXFile");
        enum ain_data_type int_args[] = {{ AIN_STRING, AIN_INT, AIN_INT }};
        add_hll_fun(&ain->libraries[0], "Int", AIN_INT, 3, int_args);

        mainex_v12_prelink(&lib_MainEXFile);
        void (*init_fn)(void) = find_exported(&lib_MainEXFile, "_ModuleInit");
        void (*fini_fn)(void) = find_exported(&lib_MainEXFile, "_ModuleFini");
        int (*int_fn)(struct string *, int, int) = find_exported(&lib_MainEXFile, "Int");
        int (*aint_fn)(struct string *, int, int, int) = find_exported(&lib_MainEXFile, "AInt");
        int (*a2int_fn)(struct string *, int, int, int, int) = find_exported(&lib_MainEXFile, "A2Int");
        assert(init_fn && fini_fn && int_fn && aint_fn && a2int_fn);

        init_fn();
        assert(int_fn(s_int, -999, 0) == 42);
        assert(int_fn(s_flt, -999, 0) == -12);
        assert(int_fn(s_nan, -999, 0) == -999);
        assert(int_fn(s_inf, -999, 0) == -999);
        assert(int_fn(s_huge, -999, 0) == -999);
        assert(int_fn(s_str, -999, 0) == -999);

        assert(aint_fn(s_list, 0, 0, 0) == -47);
        assert(aint_fn(s_list, 1, 0, 0) == -87);
        assert(aint_fn(s_list, 2, 0, 0) == 15);
        assert(aint_fn(s_list, 3, -999, 0) == -999);
        assert(aint_fn(s_list, 4, -999, 0) == -999);
        assert(aint_fn(s_list, 5, -999, 0) == -999);

        assert(a2int_fn(s_tbl, 0, 2, 0, 0) == -47);
        assert(a2int_fn(s_tbl, 0, 3, 0, 0) == -87);
        assert(a2int_fn(s_tbl, 0, 4, -999, 0) == -999);
        fini_fn();
        ain_free(ain);
        ain = NULL;
    }}

    // 3. MainEXFile_v12 ref out-parameter Int / AInt / A2Int / IA2Int / SA2Int / RA2Int.
    {{
        ain = ain_new(11, 0);
        ain->libraries = xcalloc(1, sizeof(struct ain_library));
        ain->nr_libraries = 1;
        ain->libraries[0].name = strdup("MainEXFile");
        enum ain_data_type ref_args[] = {{ AIN_STRING, AIN_REF_INT, AIN_INT }};
        add_hll_fun(&ain->libraries[0], "Int", AIN_BOOL, 3, ref_args);

        mainex_v12_prelink(&lib_MainEXFile);
        void (*init_fn)(void) = find_exported(&lib_MainEXFile, "_ModuleInit");
        void (*fini_fn)(void) = find_exported(&lib_MainEXFile, "_ModuleFini");
        bool (*int_fn)(struct string *, int *, int) = find_exported(&lib_MainEXFile, "Int");
        bool (*aint_fn)(struct string *, int, int *, int) = find_exported(&lib_MainEXFile, "AInt");
        bool (*a2int_fn)(struct string *, int, int, int *, int) = find_exported(&lib_MainEXFile, "A2Int");
        bool (*ia2int_fn)(struct string *, int, struct string *, int *, int) = find_exported(&lib_MainEXFile, "IA2Int");
        bool (*sa2int_fn)(struct string *, struct string *, struct string *, int *, int) = find_exported(&lib_MainEXFile, "SA2Int");
        bool (*ra2int_fn)(struct string *, int, struct string *, int *, int) = find_exported(&lib_MainEXFile, "RA2Int");
        assert(init_fn && fini_fn && int_fn && aint_fn && a2int_fn && ia2int_fn && sa2int_fn && ra2int_fn);

        init_fn();
        int out = 555;
        assert(int_fn(s_flt, &out, 0) && out == -12);
        out = 555;
        assert(!int_fn(s_nan, &out, 0) && out == 555);
        assert(!int_fn(s_huge, &out, 0) && out == 555);
        assert(aint_fn(s_list, 0, &out, 0) && out == -47);
        assert(aint_fn(s_list, 1, &out, 0) && out == -87);
        assert(a2int_fn(s_tbl, 0, 2, &out, 0) && out == -47);
        assert(ia2int_fn(s_tbl, 100, s_col_x, &out, 0) && out == -47);
        assert(sa2int_fn(s_stbl, s_key, s_col_y, &out, 0) && out == -87);
        assert(ra2int_fn(s_tbl, 0, s_col_x, &out, 0) && out == -47);
        out = 555;
        assert(!ra2int_fn(s_tbl, 0, s_col_huge, &out, 0) && out == 555);
        fini_fn();
        ain_free(ain);
        ain = NULL;
    }}

    free_string(s_int); free_string(s_flt); free_string(s_nan); free_string(s_inf);
    free_string(s_huge); free_string(s_str); free_string(s_list); free_string(s_tbl); free_string(s_stbl);
    free_string(s_key); free_string(s_col_x); free_string(s_col_y); free_string(s_col_huge);
    puts("OK");
    return 0;
}}
"""
            out = compile_and_run(
                harness,
                [
                    ROOT / "src" / "hll" / "MainEXFile.c",
                    ROOT / "src" / "hll" / "MainEXFile_v12.c",
                    *LIBSYS4_CORE,
                ],
                ["-lz", "-lm"],
            )
            self.assertEqual(out.strip(), "OK")


if __name__ == "__main__":
    unittest.main()

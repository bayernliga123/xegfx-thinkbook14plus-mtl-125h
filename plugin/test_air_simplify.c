// clang -O1 -g -fsanitize=address -Wall -Wextra -Werror test_air_simplify.c -o test_air_simplify
#include "nvmtl_air_simplify.h"
#include <assert.h>
#include <time.h>

static nvmtl_air_llvm llvm;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static int (*translate)(const char *, const char *, const uint32_t *, const uint32_t *,
                        const uint8_t *const *, size_t, uint8_t **, size_t *, char *, size_t);
static void (*release)(uint8_t *, size_t);
static nvmtl_air_stop stop_after;

static const char texture[] =
    "%struct.Box = type { i32, ptr addrspace(1) }\n"
    "declare i32 @air.get_width_texture_2d(ptr addrspace(1), i32)\n"
    "define internal void @fill(ptr %box, ptr addrspace(1) %t) noinline optnone {\n"
    "  %p = getelementptr inbounds %struct.Box, ptr %box, i32 0, i32 1\n"
    "  store ptr addrspace(1) %t, ptr %p\n"
    "  ret void\n"
    "}\n"
    "define internal i32 @read(%struct.Box %box) noinline {\n"
    "  %t = extractvalue %struct.Box %box, 1\n"
    "  %w = call i32 @air.get_width_texture_2d(ptr addrspace(1) %t, i32 0)\n"
    "  ret i32 %w\n"
    "}\n"
    "define void @kernel(ptr addrspace(1) %out, ptr addrspace(1) %t) {\n"
    "entry:\n"
    "  %box = alloca %struct.Box, align 8\n"
    "  call void @fill(ptr %box, ptr addrspace(1) %t)\n"
    "  %copy = load %struct.Box, ptr %box\n"
    "  %w = call i32 @read(%struct.Box %copy)\n"
    "  store i32 %w, ptr addrspace(1) %out\n"
    "  ret void\n"
    "}\n"
    "!air.kernel = !{!0}\n"
    "!0 = !{ptr @kernel, !1, !2}\n"
    "!1 = !{}\n"
    "!2 = !{!3, !4}\n"
    "!3 = !{i32 0, !\"air.buffer\", !\"air.location_index\", i32 0, i32 1, !\"air.read_write\", !\"air.arg_type_size\", i32 4, !\"air.arg_type_align_size\", i32 4, !\"air.arg_type_name\", !\"uint\", !\"air.arg_name\", !\"out\"}\n"
    "!4 = !{i32 1, !\"air.texture\", !\"air.location_index\", i32 0, i32 1, !\"air.sample\", !\"air.arg_type_name\", !\"texture2d<float, sample>\", !\"air.arg_name\", !\"t\"}\n";

static const char copy_union[] =
    "%union.Address = type { ptr addrspace(1) }\n"
    "declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1 immarg)\n"
    "define void @kernel(ptr addrspace(1) %out) {\n"
    "entry:\n"
    "  %a = alloca %union.Address, align 8\n"
    "  %b = alloca %union.Address, align 8\n"
    "  store ptr addrspace(1) %out, ptr %a\n"
    "  call void @llvm.memcpy.p0.p0.i64(ptr %b, ptr %a, i64 8, i1 false)\n"
    "  %bits = load %union.Address, ptr %b\n"
    "  %v = extractvalue %union.Address %bits, 0\n"
    "  store i32 13, ptr addrspace(1) %v\n"
    "  ret void\n"
    "}\n"
    "!air.kernel = !{!0}\n"
    "!0 = !{ptr @kernel, !1, !2}\n"
    "!1 = !{}\n"
    "!2 = !{!3}\n"
    "!3 = !{i32 0, !\"air.buffer\", !\"air.location_index\", i32 0, i32 1, !\"air.read_write\", !\"air.arg_type_size\", i32 4, !\"air.arg_type_align_size\", i32 4, !\"air.arg_type_name\", !\"uint\", !\"air.arg_name\", !\"out\"}\n";

static const char branch[] =
    "@flag.MTL_FC_INIT_5_b = internal addrspace(2) externally_initialized constant i1 undef\n"
    "declare void @air.unsupported.operation()\n"
    "define void @kernel() {\n"
    "entry:\n"
    "  %v = load i1, ptr addrspace(2) @flag.MTL_FC_INIT_5_b\n"
    "  br i1 %v, label %bad, label %ok\n"
    "bad:\n"
    "  call void @air.unsupported.operation()\n"
    "  br label %ok\n"
    "ok:\n"
    "  ret void\n"
    "}\n"
    "!air.kernel = !{!0}\n"
    "!0 = !{ptr @kernel, !1, !1}\n"
    "!1 = !{}\n";

static const char accepted[] =
    "define void @kernel() {\n"
    "entry:\n"
    "  ret void\n"
    "}\n"
    "!air.kernel = !{!0}\n"
    "!0 = !{ptr @kernel, !1, !1}\n"
    "!1 = !{}\n";

static const char ctor[] =
    "@x = internal global i32 0\n"
    "@llvm.global_ctors = appending global [1 x {i32, ptr, ptr}] [{i32, ptr, ptr} {i32 1, ptr @init, ptr null}]\n"
    "@llvm.used = appending global [1 x ptr] [ptr @x], section \"llvm.metadata\"\n"
    "@llvm.compiler.used = appending global [1 x ptr] [ptr @init], section \"llvm.metadata\"\n"
    "define internal void @init() {\n"
    "  store i32 73, ptr @x\n"
    "  ret void\n"
    "}\n"
    "define i32 @read() noinline optnone {\n"
    "  %r = load i32, ptr @x\n"
    "  ret i32 %r\n"
    "}\n";

// the texture's index and the buffer's presence are computed by a constructor, as Metal does for [[texture(a + b)]] and
// [[function_constant(x)]]; only metadata names the two globals. %s: the texture's index
#define COMPUTED(slot, globals) globals \
    "@step.MTL_FC_INIT_5_j = internal addrspace(2) externally_initialized constant i8 undef\n" \
    "declare i32 @air.get_width_texture_2d(ptr addrspace(1), i32)\n" \
    "define void @kernel(ptr addrspace(1) %out, ptr addrspace(1) %other, ptr addrspace(1) %t) {\n" \
    "  %w = call i32 @air.get_width_texture_2d(ptr addrspace(1) %t, i32 0)\n" \
    "  store i32 %w, ptr addrspace(1) %out\n" \
    "  ret void\n" \
    "}\n" \
    "!air.kernel = !{!0}\n" \
    "!0 = !{ptr @kernel, !1, !2}\n" \
    "!1 = !{}\n" \
    "!2 = !{!3, !4, !5}\n" \
    "!3 = !{i32 0, !\"air.buffer\", !\"air.location_index\", i32 0, i32 1, !\"air.read_write\", !\"air.address_space\", i32 1, !\"air.arg_type_size\", i32 4, !\"air.arg_type_align_size\", i32 4, !\"air.arg_type_name\", !\"uint\", !\"air.arg_name\", !\"out\"}\n" \
    "!4 = !{i32 1, !\"air.function_constant\", !6, !\"air.texture\", !\"air.location_index\", i32 3, i32 1, !\"air.sample\", !\"air.arg_type_name\", !\"texture2d<float, sample>\", !\"air.arg_name\", !\"other\"}\n" \
    "!5 = !{i32 2, !\"air.texture\", !\"air.location_index\", " slot ", i32 1, !\"air.sample\", !\"air.arg_type_name\", !\"texture2d<float, sample>\", !\"air.arg_name\", !\"t\"}\n" \
    "!6 = !{ptr addrspace(2) @present, !\"bool\", !\"has_other\"}\n"
static const char computed[] = COMPUTED("ptr addrspace(2) @index",
    "@index = internal addrspace(2) global i32 0\n"
    "@present = internal addrspace(2) global i8 1\n"
    "@llvm.global_ctors = appending global [1 x {i32, ptr, ptr}] [{i32, ptr, ptr} {i32 65535, ptr @init, ptr null}]\n"
    "@llvm.compiler.used = appending global [2 x ptr] [ptr addrspacecast (ptr addrspace(2) @index to ptr), "
    "ptr addrspacecast (ptr addrspace(2) @present to ptr)], section \"llvm.metadata\"\n"
    "declare i8 @air.normalize_function_constant_predicate.i8(i8)\n"
    "define internal void @init() section \"air.static_init\" {\n"
    "  %b = load i8, ptr addrspace(2) @step.MTL_FC_INIT_5_j\n"
    "  %p = call i8 @air.normalize_function_constant_predicate.i8(i8 %b)\n"
    "  store i8 %p, ptr addrspace(2) @present\n"
    "  %w = zext i8 %b to i32\n"
    "  %i = add i32 %w, 7\n"
    "  store i32 %i, ptr addrspace(2) @index\n"
    "  ret void\n"
    "}\n");
static const char stated[] = COMPUTED("i32 7", "@present = internal addrspace(2) constant i8 0\n");

static const char recursive[] =
    "define internal i32 @recur(i32 %x) noinline {\n"
    "  %v = call i32 @recur(i32 %x)\n"
    "  ret i32 %v\n"
    "}\n"
    "define i32 @f(i32 %x) {\n"
    "  %v = call i32 @recur(i32 %x)\n"
    "  ret i32 %v\n"
    "}\n";

static char *simplify(const char *ll, const uint32_t *idx, const uint32_t *sz,
                      const uint8_t *const *pay, size_t n, int ok) {
    char why[512] = {0};
    char *text = nvmtl_air_simplify(&llvm, ll, idx, sz, pay, n, why, sizeof why);
    if (!!text != ok) fprintf(stderr, "unexpected simplification result: %s\n", why);
    assert(!!text == ok && why[0]);
    return text;
}

static void test_translation(const char *ll, nvmtl_air_mode mode, int expected_calls, int success) {
    uint32_t index = 5, size = 1;
    const uint8_t zero = 0, *pay = &zero;
    size_t n = ll == branch || strlen(ll) > strlen(branch) + NVMTL_AIR_LARGE / 2;
    uint8_t *out = NULL;
    size_t len = 0;
    char error[1024] = {0};
    int calls = 0, runs = 0;
    nvmtl_air_job job = { &llvm, &lock, ll, &index, &size, &pay, n, 0, NULL, 0, NULL };
    int rc = NVMTL_AIR_TRY(mode, ll, error, sizeof error, stop_after,
        (++runs, job.why = air_why_, job.limit = sizeof air_why_, nvmtl_air_run_job(&job)),
        (++calls, translate(air_text_, "kernel", &index, &size, &pay, n,
                            &out, &len, air_error_, air_capacity_)));
    if (!!rc == success || calls != expected_calls)
        fprintf(stderr, "rc %d calls %d: %s\n", rc, calls, error);
    assert(calls == expected_calls && !!rc != success);
    assert(runs == (mode == NVMTL_AIR_ALWAYS || (mode == NVMTL_AIR_NORMAL && (!success || calls >= 2))));
    if (!success) {
        assert(error[0] && !out);
        assert(!nvmtl_air_stopped(error, sizeof error));
        if (calls >= 2) {
            char *sep = strstr(error, " | simplify: ");
            assert(sep && sep != error && sep[strlen(" | simplify: ")]);
        }
        return;
    }
    assert(!error[0] && out && len >= 20 && len % 4 == 0 && !memcmp(out, "\x03\x02\x23\x07", 4));
    if (ll == accepted && mode == NVMTL_AIR_NORMAL) {
        uint8_t *direct = NULL;
        size_t bytes = 0;
        assert(!translate(ll, "kernel", &index, &size, &pay, n, &direct, &bytes, error, sizeof error));
        assert(bytes == len && !memcmp(direct, out, bytes));
        release(direct, bytes);
    }
    release(out, len);
}

static void test_constants(void) {
    static const struct {
        const char *name;
        unsigned width;
        uint64_t raw;
        const char *value;
    } types[] = {
        {"i1", 1, 1, "true"}, {"i8", 1, 255, "-1"}, {"i16", 2, 513, "513"},
        {"i32", 4, 16909060, "16909060"}, {"i64", 8, 4294967297, "4294967297"},
        {"half", 2, 0x3c00, "0xH3C00"}, {"float", 4, 0x3fc00000, "1.500000e+00"}
    };
    for (size_t k = 0; k < sizeof types / sizeof *types; ++k) {
        const char *name = types[k].name;
        for (unsigned count = 1; count <= 4; ++count) {
            char ty[32], ll[512], want[256], lanes[192] = {0};
            if (count == 1) snprintf(ty, sizeof ty, "%s", name);
            else snprintf(ty, sizeof ty, "<%u x %s>", count, name);
            snprintf(ll, sizeof ll,
                "@x.MTL_FC_INIT_37_x = internal addrspace(2) externally_initialized constant %s undef\n"
                "define %s @get() {\n  %%v = load %s, ptr addrspace(2) @x.MTL_FC_INIT_37_x\n"
                "  ret %s %%v\n}\n", ty, ty, ty, ty);
            unsigned width = types[k].width;
            uint8_t bytes[32] = {0};
            for (unsigned i = 0; i < count; ++i) {
                if (!(i % 2)) memcpy(bytes + i * width, &types[k].raw, width);
                const char *zero = k == 0 ? "false" : k == 5 ? "0xH0000" : k == 6 ? "0.000000e+00" : "0";
                size_t used = strlen(lanes);
                snprintf(lanes + used, sizeof lanes - used, "%s%s %s", i ? ", " : "", name,
                         i % 2 ? zero : types[k].value);
            }
            if (count == 1) snprintf(want, sizeof want, "ret %s\n", lanes);
            else snprintf(want, sizeof want, "ret %s <%s>\n", ty, lanes);
            for (unsigned pad = 0; pad <= (count == 3); ++pad) {
                uint32_t index = 37, size = (count + pad) * width;
                uint8_t *data = malloc(size);
                assert(data);
                memset(bytes + count * width, 0xab, pad * width);
                memcpy(data, bytes, size);
                const uint8_t *pay = data;
                char *text = simplify(ll, &index, &size, &pay, 1, 1);
                if (!strstr(text, want)) fprintf(stderr, "expected %s in %s\n", want, text);
                assert(strstr(text, want));
                free(text);
                free(data);
            }
        }
    }
}

static void test_defined(void) {
    const char *ll =
        "@x.MTL_FC_INIT_42_i = internal addrspace(2) externally_initialized constant i32 undef\n"
        "declare i1 @air.is_function_constant_defined(ptr addrspace(2))\n"
        "define i1 @defined() {\n"
        "  %b = call i1 @air.is_function_constant_defined(ptr addrspace(2) @x.MTL_FC_INIT_42_i)\n"
        "  ret i1 %b\n}\n"
        "define i32 @value() {\n  %x = load i32, ptr addrspace(2) @x.MTL_FC_INIT_42_i\n  ret i32 %x\n}\n";
    uint32_t index = 42, size = 1;
    const uint8_t byte = 17, *pay = &byte;
    for (int i = 0; i < 2; ++i) {
        char *s = simplify(ll, &index, &size, &pay, i, 1);
        assert(strstr(s, i ? "ret i1 true" : "ret i1 false"));
        assert(strstr(s, i ? "ret i32 17" : "ret i32 0"));
        free(s);
    }
    char why[256];
    char *s = nvmtl_air_simplify_impl(NVMTL_AIR_KEEP_CONSTANTS, &llvm, ll, NULL, NULL, NULL, 0, why, sizeof why);
    assert(s && strstr(s, "externally_initialized") && strstr(s, "call i1 @air.is_function_constant_defined"));
    free(s);
}

// a name that LLVM has to escape, and a query whose operand is not the constant itself
static void test_names(void) {
    const char *ll =
        "@\"gr\\C3\\B6\\C3\\9Fe\" = internal addrspace(2) global i32 0\n"
        "define internal void @init() {\n  store i32 9, ptr addrspace(2) @\"gr\\C3\\B6\\C3\\9Fe\"\n  ret void\n}\n"
        "@llvm.global_ctors = appending global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 65535, ptr @init, ptr null }]\n"
        "define void @kernel() {\n  ret void\n}\n"
        "!named = !{!0}\n!0 = !{!\"air.location_index\", ptr addrspace(2) @\"gr\\C3\\B6\\C3\\9Fe\", i32 1}\n";
    char *s = simplify(ll, NULL, NULL, NULL, 0, 1);
    assert(strstr(s, "constant i32 9") && !strstr(s, "ptr addrspace(2) null"));
    free(s);
    const char *cast =
        "@x.MTL_FC_INIT_42_i = internal addrspace(2) externally_initialized constant i32 undef\n"
        "declare i1 @air.is_function_constant_defined(ptr)\n"
        "define i1 @defined() {\n"
        "  %b = call i1 @air.is_function_constant_defined(ptr addrspacecast (ptr addrspace(2) @x.MTL_FC_INIT_42_i to ptr))\n"
        "  ret i1 %b\n}\n";
    char why[256];
    assert(!nvmtl_air_simplify_impl(NVMTL_AIR_FULL, &llvm, cast, NULL, NULL, NULL, 0, why, sizeof why) && strstr(why, "query"));
}

static size_t spirv(char *ll, uint8_t **out) {
    size_t len = 0;
    char error[1024] = {0};
    int rc = translate(ll, "kernel", NULL, NULL, NULL, 0, out, &len, error, sizeof error);
    if (rc) fprintf(stderr, "%s\n", error);
    assert(!rc && len);
    free(ll);
    return len;
}

static void test_computed_bindings(void) {
    char why[256];
    uint32_t index = 5, size = 1;
    const uint8_t zero = 0, *pay = &zero;
    char *s = simplify(computed, &index, &size, &pay, 1, 1);
    assert(strstr(s, "@index = internal") && strstr(s, "constant i32 7") && strstr(s, "constant i8 0"));
    assert(strstr(s, "\"air.location_index\", ptr addrspace(2) @index,") && strstr(s, "!{ptr addrspace(2) @present, "));
    uint8_t *a = NULL, *b = NULL;
    size_t na = spirv(s, &a), nb = spirv(simplify(stated, &index, &size, &pay, 1, 1), &b);
    assert(na == nb && !memcmp(a, b, na));
    release(a, na);
    release(b, nb);
    s = nvmtl_air_simplify_impl(NVMTL_AIR_CONSTRUCTORS, &llvm, computed, &index, &size, &pay, 1, why, sizeof why);
    assert(s && strstr(s, "constant i32 7") && strstr(s, "constant i8 0") && strstr(s, "ptr addrspace(2) @index,"));
    free(s);
    // constants that are set later: the constructor stays, and so does what it writes
    s = nvmtl_air_simplify_impl(NVMTL_AIR_KEEP_CONSTANTS, &llvm, computed, NULL, NULL, NULL, 0, why, sizeof why);
    assert(s && strstr(s, "ptr addrspace(2) @index,") && strstr(s, "ptr addrspace(2) @index, align") && strstr(s, "@init"));
    free(s);
}

// the state of a constexpr sampler is numbered by its place among all of the module's, used or not
static void test_samplers(void) {
    static const char ll[] =
        "@__air_sampler_state = internal addrspace(2) constant [2 x i64] [i64 11, i64 0], align 8\n"
        "@\"__air_sampler_state.1\" = internal addrspace(2) constant [2 x i64] [i64 12, i64 0], align 8\n"
        "declare void @use(ptr addrspace(2))\n"
        "define void @f() {\n  call void @use(ptr addrspace(2) @__air_sampler_state.1)\n  ret void\n}\n"
        "!air.sampler_states = !{!0, !1}\n"
        "!0 = !{!\"air.sampler_state\", ptr addrspace(2) @__air_sampler_state}\n"
        "!1 = !{!\"air.sampler_state\", ptr addrspace(2) @__air_sampler_state.1}\n";
    char *s = simplify(ll, NULL, NULL, NULL, 0, 1);
    assert(strstr(s, "i64 11") && strstr(s, "i64 12") && strstr(s, "ptr addrspace(2) @__air_sampler_state}"));
    free(s);
}

// a refused module of the size whose rewrites take seconds: short try, simplified text; and all rewrites only when that fails too
static void test_large_refusal(int hopeless) {
    char *ll = malloc(NVMTL_AIR_LARGE * 2 + sizeof branch);
    assert(ll);
    memcpy(ll, branch, sizeof branch);
    if (hopeless) memcpy(strstr(ll, "%bad, label %ok"), "%ok, label %bad", 15);
    size_t len = strlen(ll);
    for (int i = 0; len < NVMTL_AIR_LARGE * 2 - 64; ++i) len += snprintf(ll + len, 64, "!note%d = !{!1}\n", i);
    test_translation(ll, NVMTL_AIR_NORMAL, hopeless ? 3 : 2, !hopeless);
    free(ll);
}

static void test_cases(void) {
    test_names();
    test_computed_bindings();
    test_samplers();
    if (stop_after) { test_large_refusal(0); test_large_refusal(1); }
    test_translation(texture, NVMTL_AIR_NORMAL, 2, 1);
    test_translation(copy_union, NVMTL_AIR_NORMAL, 2, 1);
    test_translation(branch, NVMTL_AIR_NORMAL, 2, 1);
    test_translation(accepted, NVMTL_AIR_NORMAL, 1, 1);
    test_translation(branch, nvmtl_air_mode_for("0"), 1, 0);
    test_translation(branch, nvmtl_air_mode_for("always"), 1, 1);
    test_translation("define void @broken(", NVMTL_AIR_NORMAL, 1, 0);
    test_translation("declare void @air.unsupported.operation()\n"
                     "define void @kernel() {\n  call void @air.unsupported.operation()\n  ret void\n}\n",
                     NVMTL_AIR_NORMAL, 2, 0);
    test_constants();
    test_defined();
    char *s = simplify(ctor, NULL, NULL, NULL, 0, 1);
    assert(strstr(s, "ret i32 73") && !strstr(s, "llvm.used") && !strstr(s, "llvm.compiler.used"));
    assert(!strstr(s, "noinline") && !strstr(s, "optnone") && !strstr(s, "alwaysinline"));
    free(s);
    // the stage-input layout is a comment on the last line, which LLVM would drop: the shader would read its attributes elsewhere
    static const char noted[] = "define i32 @f() {\n  ret i32 3\n}\n\n; nvmtl.stage_in 1 0 2 0 29 1 2 8 7 1 19 1\n";
    s = simplify(noted, NULL, NULL, NULL, 0, 1);
    assert(strlen(s) > 48 && !strcmp(s + strlen(s) - 44, "\n; nvmtl.stage_in 1 0 2 0 29 1 2 8 7 1 19 1\n"));
    free(s);
    simplify("define void @bad(", NULL, NULL, NULL, 0, 0);
    simplify("", NULL, NULL, NULL, 0, 0);
    simplify("; empty\n", NULL, NULL, NULL, 0, 0);
    simplify("define i32 @bad(i1 %b) { br i1 %b, label %a, label %c\n"
             "a: %v = add i32 1, 2\n br label %c\nc: ret i32 %v\n}", NULL, NULL, NULL, 0, 0);
    free(simplify(recursive, NULL, NULL, NULL, 0, 1));
}

static void test_large(size_t bytes) {
    char *ll = malloc(bytes + 1);
    assert(ll);
    size_t len = 0;
    for (int i = 0; len + 4096 < bytes; ++i) {
        len += snprintf(ll + len, bytes - len, "define i32 @test%d(i32 %%x0) {\n", i);
        for (int j = 1; j <= 100; ++j)
            len += snprintf(ll + len, bytes - len, "  %%x%d = add i32 %%x%d, %d\n", j, j - 1, j);
        len += snprintf(ll + len, bytes - len, "  ret i32 %%x100\n}\n");
    }
    memset(ll + len, ' ', bytes - len);
    ll[bytes] = 0;
    char why[512] = {0};
    nvmtl_air_job job = { &llvm, &lock, ll, NULL, NULL, NULL, 0, 0, why, sizeof why, NULL };
    uint64_t start = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    char *s = nvmtl_air_run_job(&job);
    assert(s && why[0]);
    if (bytes <= 1024 * 1024)
        printf("%zu bytes: %.2f ms\n", bytes, (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - start) / 1e6);
    free(s);
    free(ll);
}

static void *worker(void *arg) {
    (void)arg;
    test_cases();
    test_large(5 * 1024 * 1024);
    return NULL;
}

int main(void) {
    void *lib = dlopen("/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/air-runtime/libLLVM.dylib", RTLD_NOW | RTLD_LOCAL);
    assert(nvmtl_air_simplify_load(&llvm, lib));
    const char *path = getenv("NVMTL_XLATE_LIB");
    void *tr = dlopen(path ? path : "/Library/GPUBundles/nvmtl/libnvmtl_translate.dylib", RTLD_NOW | RTLD_LOCAL);
    assert(tr);
    stop_after = (nvmtl_air_stop)dlsym(tr, "nvmtl_translate_stop_after");
    translate = dlsym(tr, "nvmtl_translate_fc");
    release = dlsym(tr, "nvmtl_translate_free");
    assert(translate && release);
    nvmtl_air_llvm missing;
    assert(!nvmtl_air_simplify_load(&missing, tr));
    char why[256];
    assert(!nvmtl_air_simplify(&missing, accepted, NULL, NULL, NULL, 0, why, sizeof why) && why[0]);
    test_cases();
    puts("single-thread cases passed");
    test_large(1000000);
    test_large(1024 * 1024);
    pthread_t threads[8];
    for (int i = 0; i < 8; ++i) assert(!pthread_create(&threads[i], NULL, worker, NULL));
    for (int i = 0; i < 8; ++i) assert(!pthread_join(threads[i], NULL));
    puts("8 concurrent workers passed");
    return 0;
}

#pragma once

#include <ctype.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* The bundle supplies LLVM, independently of the SDK used to build the driver. */
#define NVMTL_SIM_API(X) \
    X(void *, ContextCreate, void) \
    X(void, ContextDispose, void *) \
    X(void, ContextSetDiagnosticHandler, void *, void (*)(void *, void *), void *) \
    X(int, GetDiagInfoSeverity, void *) \
    X(char *, GetDiagInfoDescription, void *) \
    X(void *, CreateMemoryBufferWithMemoryRangeCopy, const char *, size_t, const char *) \
    X(int, ParseIRInContext, void *, void *, void **, char **) \
    X(void, DisposeModule, void *) \
    X(void, DisposeMessage, char *) \
    X(void, SetTarget, void *, const char *) \
    X(int, VerifyModule, void *, int, char **) \
    X(char *, PrintModuleToString, void *) \
    X(void *, GetFirstGlobal, void *) \
    X(void *, GetNextGlobal, void *) \
    X(void *, GetNamedGlobal, void *, const char *) \
    X(const char *, GetValueName2, void *, size_t *) \
    X(void *, GlobalGetValueType, void *) \
    X(int, IsExternallyInitialized, void *) \
    X(int, IsGlobalConstant, void *) \
    X(void *, GetInitializer, void *) \
    X(int, IsUndef, void *) \
    X(void, SetInitializer, void *, void *) \
    X(void, SetExternallyInitialized, void *, int) \
    X(void, DeleteGlobal, void *) \
    X(int, GetTypeKind, void *) \
    X(unsigned, GetIntTypeWidth, void *) \
    X(unsigned, GetVectorSize, void *) \
    X(void *, GetElementType, void *) \
    X(void *, IntTypeInContext, void *, unsigned) \
    X(void *, ConstInt, void *, unsigned long long, int) \
    X(void *, ConstBitCast, void *, void *) \
    X(void *, ConstVector, void **, unsigned) \
    X(void *, GetFirstFunction, void *) \
    X(void *, GetNextFunction, void *) \
    X(void *, GetNamedFunction, void *, const char *) \
    X(void *, GetFirstUse, void *) \
    X(void *, GetNextUse, void *) \
    X(void *, IsAConstant, void *) \
    X(void *, IsALoadInst, void *) \
    X(void, SetGlobalConstant, void *, int) \
    X(void, SetLinkage, void *, int) \
    X(int, IsDeclaration, void *) \
    X(void *, GetReturnType, void *) \
    X(void *, GetParam, void *, unsigned) \
    X(unsigned, CountParams, void *) \
    X(void *, AppendBasicBlockInContext, void *, void *, const char *) \
    X(void *, CreateBuilderInContext, void *) \
    X(void, PositionBuilderAtEnd, void *, void *) \
    X(void *, BuildICmp, void *, int, void *, void *, const char *) \
    X(void *, BuildZExt, void *, void *, void *, const char *) \
    X(void *, BuildRet, void *, void *) \
    X(void, DisposeBuilder, void *) \
    X(void *, GetUser, void *) \
    X(void *, IsACallInst, void *) \
    X(void *, IsAGlobalVariable, void *) \
    X(void *, GetCalledValue, void *) \
    X(unsigned, GetNumArgOperands, void *) \
    X(void *, GetOperand, void *, unsigned) \
    X(void *, TypeOf, void *) \
    X(void, ReplaceAllUsesWith, void *, void *) \
    X(void, InstructionEraseFromParent, void *) \
    X(int, GetLinkage, void *) \
    X(unsigned, GetEnumAttributeKindForName, const char *, size_t) \
    X(void *, CreateEnumAttribute, void *, unsigned, uint64_t) \
    X(void, RemoveEnumAttributeAtIndex, void *, unsigned, unsigned) \
    X(void, AddAttributeAtIndex, void *, unsigned, void *) \
    X(void *, CreatePassBuilderOptions, void) \
    X(void, DisposePassBuilderOptions, void *) \
    X(void *, RunPasses, void *, const char *, void *, void *) \
    X(char *, GetErrorMessage, void *) \
    X(void, DisposeErrorMessage, char *)

typedef struct {
#define NVMTL_SIM_FIELD(ret, name, ...) ret (*name)(__VA_ARGS__);
    NVMTL_SIM_API(NVMTL_SIM_FIELD)
#undef NVMTL_SIM_FIELD
    int ready;
} nvmtl_air_llvm;

static int nvmtl_air_simplify_load(nvmtl_air_llvm *lib, void *handle) {
    lib->ready = 0;
    if (!handle) return 0;
#define NVMTL_SIM_LOAD(ret, name, ...) if (!(lib->name = dlsym(handle, "LLVM" #name))) return 0;
    NVMTL_SIM_API(NVMTL_SIM_LOAD)
#undef NVMTL_SIM_LOAD
    return lib->ready = 1;
}
#undef NVMTL_SIM_API

static int nvmtl_air_fc_index(const char *name, uint32_t *index) {
    if (!name) return 0;
    const char *p = strstr(name, "MTL_FC_INIT_");
    if (!p) return 0;
    p += sizeof("MTL_FC_INIT_") - 1;
    if (*p < '0' || *p > '9') return 0;
    uint64_t value = 0;
    while (*p >= '0' && *p <= '9') {
        value = value * 10 + (*p++ - '0');
        if (value > UINT32_MAX) return 0;
    }
    if (*p != '_' || !p[1]) return 0;
    *index = (uint32_t)value;
    return 1;
}

static void *nvmtl_air_constant(const nvmtl_air_llvm *l, void *ctx, void *type,
                                const uint8_t *bytes, size_t size) {
    enum { Half = 1, Float = 2, Integer = 8, Vector = 13 };
    int vector = l->GetTypeKind(type) == Vector;
    unsigned count = vector ? l->GetVectorSize(type) : 1;
    if (vector && (count < 2 || count > 4)) return NULL;
    void *elem = vector ? l->GetElementType(type) : type;
    int kind = l->GetTypeKind(elem);
    unsigned bits = kind == Integer ? l->GetIntTypeWidth(elem) : kind == Half ? 16 : kind == Float ? 32 : 0;
    if (bits != 1 && bits != 8 && bits != 16 && bits != 32 && bits != 64) return NULL;
    unsigned stride = (bits + 7) / 8;
    void *integer = l->IntTypeInContext(ctx, bits), *lanes[4];
    for (unsigned i = 0; i < count; ++i) {
        uint64_t raw = 0;
        for (unsigned b = 0; b < stride && i * stride + b < size; ++b)
            raw |= (uint64_t)bytes[i * stride + b] << (8 * b);
        lanes[i] = l->ConstInt(integer, bits == 1 ? !!raw : raw, 0);
        if (kind != Integer) lanes[i] = l->ConstBitCast(lanes[i], elem);
    }
    return vector ? l->ConstVector(lanes, count) : lanes[0];
}

/* Metadata names globals: constexpr samplers, and a binding index or an argument's presence that function constants decide, which a
   static constructor computes (`!"air.location_index", ptr @index`). LLVM does not count that as a use and would leave `null`, so
   such a global stays visible outside the module until the passes are done. */
typedef struct {
    void **global;
    size_t count, room;
} nvmtl_air_kept;

static int nvmtl_air_keep(const nvmtl_air_llvm *l, nvmtl_air_kept *kept, void *g) {
    enum { External = 0, Internal = 8 };
    if (!l->IsAGlobalVariable(g) || l->GetLinkage(g) != Internal || !l->GetInitializer(g)) return 1;
    if (kept->count == kept->room) {
        size_t room = kept->room ? kept->room * 2 : 64;
        void **more = realloc(kept->global, room * sizeof *more);
        if (!more) return 0;
        kept->global = more; kept->room = room;
    }
    kept->global[kept->count++] = g;
    l->SetLinkage(g, External);
    return 1;
}

/* Keeps every global that a metadata line of the text names: binding indices, the presence of arguments, constexpr samplers. */
static int nvmtl_air_keep_named(const nvmtl_air_llvm *l, void *mod, nvmtl_air_kept *kept, const char *ll) {
    for (const char *line = ll; line; line = strchr(line, '\n')) {
        if (*line == '\n') ++line;
        if (*line != '!') continue;
        int quoted = 0;   // a string of the metadata: `!"..."`; quotes inside are written \22
        for (const char *p = line; *p && *p != '\n'; ++p) {
            if (*p == '"') { quoted = !quoted; continue; }
            if (quoted || *p != '@') continue;
            const char *from = ++p;
            size_t n;
            if (*from == '"') n = strcspn(++from, "\"\n");
            else n = strspn(from, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789$._-");
            if (n) {
                char *name = malloc(n + 1);
                size_t to = 0;
                if (!name) return 0;
                for (size_t i = 0; i < n; ++to) {   // LLVM writes a byte that is not plain text as \\XX
                    unsigned byte;
                    if (from[i] == '\\' && i + 2 < n && isxdigit((unsigned char)from[i + 1]) && sscanf(from + i + 1, "%2x", &byte) == 1) { name[to] = (char)byte; i += 3; }
                    else name[to] = from[i++];
                }
                name[to] = 0;
                // a function constant that was filled in is one no longer: the translator would set it again
                uint32_t index;
                void *g = nvmtl_air_fc_index(name, &index) ? NULL : l->GetNamedGlobal(mod, name);
                free(name);
                if (g && !nvmtl_air_keep(l, kept, g)) return 0;
            }
            p = from + n;
            if (*p != '"') --p;
        }
    }
    return 1;
}

/* Nothing but loads reads the address: once its constructor has been evaluated, the global is a constant. */
static int nvmtl_air_only_loaded(const nvmtl_air_llvm *l, void *value) {
    for (void *use = l->GetFirstUse(value); use; use = l->GetNextUse(use)) {
        void *user = l->GetUser(use);
        if (l->IsALoadInst(user)) continue;
        if (!l->IsAConstant(user) || l->IsAGlobalVariable(user) || !nvmtl_air_only_loaded(l, user)) return 0;
    }
    return 1;
}

/* `air.normalize_function_constant_predicate.iN(x)` is x != 0. With a body, LLVM can evaluate the constructor that calls it. */
static void nvmtl_air_define_predicates(const nvmtl_air_llvm *l, void *ctx, void *mod) {
    enum { Integer = 8, NotEqual = 33, Internal = 8 };
    static const char prefix[] = "air.normalize_function_constant_predicate.";
    for (void *f = l->GetFirstFunction(mod); f; f = l->GetNextFunction(f)) {
        size_t length;
        const char *name = l->GetValueName2(f, &length);
        if (length < sizeof prefix || memcmp(name, prefix, sizeof prefix - 1) || !l->IsDeclaration(f) || l->CountParams(f) != 1) continue;
        void *x = l->GetParam(f, 0), *type = l->TypeOf(x);
        if (l->GetTypeKind(type) != Integer || l->GetReturnType(l->GlobalGetValueType(f)) != type) continue;
        void *b = l->CreateBuilderInContext(ctx);
        l->PositionBuilderAtEnd(b, l->AppendBasicBlockInContext(ctx, f, ""));
        void *set = l->BuildICmp(b, NotEqual, x, l->ConstInt(type, 0, 0), "");
        l->BuildRet(b, l->GetIntTypeWidth(type) == 1 ? set : l->BuildZExt(b, set, type, ""));
        l->DisposeBuilder(b);
        l->SetLinkage(f, Internal);
    }
}

// Inline, fold the constant tables, drop what is dead.
#define NVMTL_AIR_PASSES "globalopt,ipsccp,globaldce,always-inline,globaldce," \
    "function(sroa,simplifycfg,early-cse),ipsccp," \
    "function(simplifycfg,sroa,early-cse<memssa>,simplifycfg,adce),globaldce"

typedef struct {
    const nvmtl_air_llvm *lib;
    char *error;
} nvmtl_air_diagnostic;

static void nvmtl_air_diagnose(void *info, void *opaque) {
    nvmtl_air_diagnostic *d = opaque;
    if (!d->error && d->lib->GetDiagInfoSeverity(info) == 0)
        d->error = d->lib->GetDiagInfoDescription(info);
}

/* What a run does: everything; everything but the function constants, which are set later; or only the static constructors with
   the constants filled in, which leaves the binding indices and the presence of arguments as constants of the module. */
typedef enum { NVMTL_AIR_FULL, NVMTL_AIR_KEEP_CONSTANTS, NVMTL_AIR_CONSTRUCTORS } nvmtl_air_extent;

/* Returns a malloc-owned string. Each invocation has its own context. */
static char *nvmtl_air_simplify_impl(nvmtl_air_extent extent, const nvmtl_air_llvm *l, const char *ll, const uint32_t *idx,
                                const uint32_t *sizes, const uint8_t *const *payloads, size_t n,
                                char *why, size_t why_len) {
    enum { ReturnStatus = 2, InternalLinkage = 8 };
    nvmtl_air_diagnostic diag = { l, NULL };
    nvmtl_air_kept kept = { NULL, 0, 0 };
    const int preserve_fc = extent == NVMTL_AIR_KEEP_CONSTANTS;
    void *ctx = NULL, *mod = NULL;
    char *msg = NULL, *pass_error = NULL, *result = NULL;
    const char *reason = "LLVM simplifier unavailable";
    if (!l || !l->ready) goto done;
    reason = "empty or invalid AIR input";
    if (!ll || !*ll || (n && (!idx || !sizes || !payloads))) goto done;
    for (size_t i = 0; i < n; i++) if (sizes[i] && !payloads[i]) goto done;
    size_t len = strnlen(ll, 64u * 1024u * 1024u + 1);
    if (len > 64u * 1024u * 1024u) { reason = "AIR text exceeds 64 MiB"; goto done; }
    reason = "LLVM context or buffer allocation failed";
    if (!(ctx = l->ContextCreate())) goto done;
    l->ContextSetDiagnosticHandler(ctx, nvmtl_air_diagnose, &diag);
    void *buf = l->CreateMemoryBufferWithMemoryRangeCopy(ll, len, "air");
    if (!buf) goto done;
    // ParseIRInContext consumes the buffer even on failure.
    reason = "invalid AIR";
    if (l->ParseIRInContext(ctx, buf, &mod, &msg) || !mod || diag.error) goto done;
    l->SetTarget(mod, "");
    if (l->VerifyModule(mod, ReturnStatus, &msg)) goto done;
    if (msg) { l->DisposeMessage(msg); msg = NULL; }
    if (!l->GetFirstFunction(mod)) { reason = "AIR has no functions"; goto done; }

    void *query = l->GetNamedFunction(mod, "air.is_function_constant_defined");
    while (!preserve_fc && query && l->GetFirstUse(query)) {
        void *call = l->GetUser(l->GetFirstUse(query));
        reason = "unsupported function constant query";
        if (!l->IsACallInst(call) || l->GetCalledValue(call) != query || l->GetNumArgOperands(call) != 1 ||
            l->TypeOf(call) != l->IntTypeInContext(ctx, 1)) goto done;
        void *g = l->GetOperand(call, 0);
        uint32_t index;
        size_t length;
        int defined = 0;
        if (!l->IsAGlobalVariable(g) || !nvmtl_air_fc_index(l->GetValueName2(g, &length), &index)) goto done;
        for (size_t i = 0; i < n; ++i) if (idx[i] == index && sizes[i]) defined = 1;
        l->ReplaceAllUsesWith(call, l->ConstInt(l->TypeOf(call), defined, 0));
        l->InstructionEraseFromParent(call);
    }
    for (void *g = l->GetFirstGlobal(mod), *next; g; g = next) {
        next = l->GetNextGlobal(g);
        size_t length;
        const char *name = l->GetValueName2(g, &length);
        if (!length) continue;
        if (!strcmp(name, "llvm.used") || !strcmp(name, "llvm.compiler.used")) {
            if (l->GetFirstUse(g)) { reason = "referenced LLVM retention list"; goto done; }
            l->DeleteGlobal(g);
            continue;
        }
        uint32_t index;
        if (preserve_fc || !l->IsExternallyInitialized(g) || !l->IsGlobalConstant(g) || !l->GetInitializer(g) ||
            !l->IsUndef(l->GetInitializer(g)) || !nvmtl_air_fc_index(name, &index)) continue;
        size_t i = 0;
        while (i < n && idx[i] != index) ++i;
        void *value = nvmtl_air_constant(l, ctx, l->GlobalGetValueType(g),
                                         i < n ? payloads[i] : NULL, i < n ? sizes[i] : 0);
        if (!value) { reason = "unsupported function constant type"; goto done; }
        l->SetInitializer(g, value);
        l->SetExternallyInitialized(g, 0);
    }

    if (!nvmtl_air_keep_named(l, mod, &kept, ll)) { reason = "out of memory"; goto done; }
    nvmtl_air_define_predicates(l, ctx, mod);
    unsigned always = l->GetEnumAttributeKindForName("alwaysinline", 12);
    unsigned never = l->GetEnumAttributeKindForName("noinline", 8);
    unsigned none = l->GetEnumAttributeKindForName("optnone", 7);
    unsigned hint = l->GetEnumAttributeKindForName("inlinehint", 10);
    if (!always || !never || !none || !hint) { reason = "missing LLVM inline attributes"; goto done; }
    void *attr = l->CreateEnumAttribute(ctx, always, 0);
    for (void *f = l->GetFirstFunction(mod); f; f = l->GetNextFunction(f)) {
        l->RemoveEnumAttributeAtIndex(f, ~0u, never);
        l->RemoveEnumAttributeAtIndex(f, ~0u, none);
        if (l->GetLinkage(f) == InternalLinkage) {
            l->RemoveEnumAttributeAtIndex(f, ~0u, hint);
            l->AddAttributeAtIndex(f, ~0u, attr);
        }
    }
    reason = "invalid rewritten AIR";
    if (diag.error || l->VerifyModule(mod, ReturnStatus, &msg)) goto done;
    if (msg) { l->DisposeMessage(msg); msg = NULL; }
    void *opts = l->CreatePassBuilderOptions();
    if (!opts) { reason = "LLVM pass options unavailable"; goto done; }
    // The constructors run first: what they store is known afterwards, and a branch on it can go.
    void *err = l->RunPasses(mod, "globalopt,globaldce", NULL, opts);
    for (size_t i = 0; !err && i < kept.count; ++i)
        if (nvmtl_air_only_loaded(l, kept.global[i])) l->SetGlobalConstant(kept.global[i], 1);
    // Run the inliner once. A recursive call can legitimately survive it.
    if (!err && extent != NVMTL_AIR_CONSTRUCTORS) err = l->RunPasses(mod, NVMTL_AIR_PASSES, NULL, opts);
    l->DisposePassBuilderOptions(opts);
    reason = "LLVM pass failure";
    if (err) { pass_error = l->GetErrorMessage(err); goto done; }
    for (size_t i = 0; i < kept.count; ++i) l->SetLinkage(kept.global[i], InternalLinkage);
    if (diag.error || l->VerifyModule(mod, ReturnStatus, &msg)) goto done;
    char *text = l->PrintModuleToString(mod);
    static const char *const lost[] = { "!\"air.location_index\", null", "!{!\"air.sampler_state\", null" };
    for (size_t i = 0; text && i < sizeof lost / sizeof *lost; ++i)
        if (strstr(text, lost[i]) && !strstr(ll, lost[i])) {
            l->DisposeMessage(text);
            reason = "a binding was lost";
            goto done;
        }
    if (text) {
        // LLVM drops comments, and the driver states a compute function's stage-input layout in one: the last line.
        const char *note = strstr(ll, "\n; nvmtl.");
        size_t have = strlen(text), more = note ? strlen(note) : 0;
        if (!diag.error && (result = malloc(have + more + 1))) {
            memcpy(result, text, have);
            memcpy(result + have, note ? note : "", more + 1);
        }
        l->DisposeMessage(text);
    }
    reason = result ? "simplified" : "cannot print simplified AIR";
done:
    if (why && why_len) snprintf(why, why_len, "%s", pass_error ? pass_error : diag.error ? diag.error :
                                  msg && *msg ? msg : reason);
    if (msg) l->DisposeMessage(msg);
    if (pass_error) l->DisposeErrorMessage(pass_error);
    if (mod) l->DisposeModule(mod);
    if (ctx) l->ContextDispose(ctx);
    if (diag.error) l->DisposeMessage(diag.error);
    free(kept.global);
    return result;
}

static char *nvmtl_air_simplify(const nvmtl_air_llvm *l, const char *ll, const uint32_t *idx,
                                const uint32_t *sizes, const uint8_t *const *payloads, size_t n,
                                char *why, size_t why_len) {
    return nvmtl_air_simplify_impl(NVMTL_AIR_FULL, l, ll, idx, sizes, payloads, n, why, why_len);
}

typedef struct {
    const nvmtl_air_llvm *lib;
    pthread_mutex_t *lock;
    const char *ll;
    const uint32_t *idx, *sizes;
    const uint8_t *const *payloads;
    size_t n;
    nvmtl_air_extent extent;
    char *why;
    size_t limit;
    char *result;
} nvmtl_air_job;

static void *nvmtl_air_worker(void *opaque) {
    nvmtl_air_job *j = opaque;
    pthread_mutex_lock(j->lock);
    // A cached spec module must still be usable with other constant sets.
    j->result = j->extent == NVMTL_AIR_KEEP_CONSTANTS ?
        nvmtl_air_simplify_impl(j->extent, j->lib, j->ll, NULL, NULL, NULL, 0, j->why, j->limit) :
        nvmtl_air_simplify_impl(j->extent, j->lib, j->ll, j->idx, j->sizes, j->payloads, j->n, j->why, j->limit);
    pthread_mutex_unlock(j->lock);
    return NULL;
}

static inline char *nvmtl_air_run_job(nvmtl_air_job *job) {
    pthread_attr_t attr;
    pthread_t thread;
    if (!pthread_attr_init(&attr)) {
        int rc = pthread_attr_setstacksize(&attr, 8u * 1024u * 1024u);
        if (!rc) rc = pthread_create(&thread, &attr, nvmtl_air_worker, job);
        pthread_attr_destroy(&attr);
        if (!rc) {
            pthread_join(thread, NULL);
            return job->result;
        }
    }
    snprintf(job->why, job->limit, "cannot start LLVM worker");
    return NULL;
}

typedef enum { NVMTL_AIR_NORMAL, NVMTL_AIR_OFF, NVMTL_AIR_ALWAYS } nvmtl_air_mode;

static inline nvmtl_air_mode nvmtl_air_mode_for(const char *value) {
    if (value && !strcmp(value, "0")) return NVMTL_AIR_OFF;
    if (value && !strcmp(value, "always")) return NVMTL_AIR_ALWAYS;
    return NVMTL_AIR_NORMAL;
}

// nvmtl_translate_stop_after of the loaded translator, or NULL: the next translations on this thread end after so many refusals.
typedef void (*nvmtl_air_stop)(uint32_t refusals);

// The rewrites the translator tries on a refused module take seconds from this size on; a module of this size that it accepts at
// all needed at most NVMTL_AIR_LARGE_TRIES of them.
#define NVMTL_AIR_LARGE (128u * 1024u)
#define NVMTL_AIR_LARGE_TRIES 2u

static inline int nvmtl_air_stopped(const char *error, size_t capacity) {
    return capacity && strstr(error, "stopped here for the caller to simplify") != NULL;
}

// Order for a large module: a short try of the original, the simplified text, and all rewrites of the original last. Keep the
// original diagnostic in place until a retry succeeds.
#define NVMTL_AIR_TRY(mode, input, error, capacity, stop, simplify, attempt) ({ \
    const char *air_text_ = (input); \
    char *air_error_ = (error); \
    size_t air_capacity_ = (capacity); \
    nvmtl_air_stop air_stop_ = (stop); \
    int air_first_ = (mode) == NVMTL_AIR_ALWAYS; \
    int air_short_ = air_stop_ && (mode) == NVMTL_AIR_NORMAL && strnlen(air_text_, NVMTL_AIR_LARGE) == NVMTL_AIR_LARGE; \
    if (air_short_) air_stop_(NVMTL_AIR_LARGE_TRIES); \
    int air_rc_ = air_first_ ? 0 : (attempt); \
    if (air_short_) { air_stop_(0); air_short_ = air_rc_ && nvmtl_air_stopped(error, capacity); } \
    if (air_first_ || (air_rc_ && (mode) == NVMTL_AIR_NORMAL)) { \
        char air_why_[1024] = {0}; \
        char *air_new_ = (simplify); \
        if (air_new_ || air_first_) { \
            if (air_new_) air_text_ = air_new_; \
            if (!air_first_) { \
                air_error_ = air_why_; \
                air_capacity_ = sizeof air_why_; \
                air_why_[0] = 0; \
            } \
            air_rc_ = (attempt); \
            free(air_new_); \
            if (!air_rc_ && (capacity)) (error)[0] = 0; \
        } \
        if (air_rc_ && air_short_) { \
            air_text_ = (input); air_error_ = (error); air_capacity_ = (capacity); \
            air_error_[0] = 0; \
            air_rc_ = (attempt); \
            if (!air_rc_) air_error_[0] = 0; \
        } \
        if (!air_first_ && air_rc_ && air_why_[0] && (capacity)) { \
            strlcat(error, " | simplify: ", capacity); \
            strlcat(error, air_why_, capacity); \
        } \
    } \
    air_rc_; \
})

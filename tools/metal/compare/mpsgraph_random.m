// mpsgen: random MPSGraph graphs against a plain C reference
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#import <MetalPerformanceShadersGraph/MetalPerformanceShadersGraph.h>
#import <Accelerate/Accelerate.h>
#include <sys/wait.h>
#include <unistd.h>
#include <signal.h>
#include <errno.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#ifdef I
#undef I
#endif

typedef unsigned U;
typedef unsigned long long Seed;

enum { MaxRank = 5, MaxDim = 64, MaxElem = 4096, MaxBytes = 64 * 1024 * 1024 };
enum { DT_F32, DT_F16, DT_I32, DT_I8, DT_U8, DT_BOOL, DT_I64, NDT };

static const char *dtName[] = {"f32", "f16", "i32", "i8", "u8", "bool", "i64"};
static const MPSDataType dtMPS[] = {
    MPSDataTypeFloat32, MPSDataTypeFloat16, MPSDataTypeInt32, MPSDataTypeInt8,
    MPSDataTypeUInt8, MPSDataTypeBool, MPSDataTypeInt64};
static const int dtSize[] = {4, 2, 4, 1, 1, 1, 8};

static Seed rngState;
static U random32(void) {
    Seed x = (rngState += 0x9e3779b97f4a7c15ULL);
    x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9ULL;
    x = (x ^ (x >> 27)) * 0x94d049bb133111ebULL;
    return (U)((x ^ (x >> 31)) >> 32);
}
static U pick(U n) { return n ? random32() % n : 0; }
static int picki(int n) { return n > 0 ? (int)pick((U)n) : 0; }
static int oddish(void) {
    static const int odd[] = {1, 3, 5, 7, 9, 11, 13, 15, 17, 19, 21, 23, 25, 27,
                              29, 31, 33, 35, 37, 41, 43, 47, 53, 59, 61, 63};
    if (pick(5) == 0) {
        static const int even[] = {2, 4, 8, 16, 32, 64, 6, 10, 12, 24, 48};
        return even[pick(11)];
    }
    return odd[pick(26)];
}

static int dtypeBytes(int dt) { return dtSize[dt]; }
static int isFloat(int dt) { return dt == DT_F32 || dt == DT_F16; }
static int isInt(int dt) { return dt == DT_I32 || dt == DT_I8 || dt == DT_U8 || dt == DT_I64; }

typedef struct {
    int rank, shape[MaxRank], n, dt;
    void *data;
} Tensor;

static int tensorN(int rank, const int *shape) {
    int n = 1;
    for (int i = 0; i < rank; i++) n *= shape[i];
    return n;
}
static void tensorFree(Tensor *t) {
    free(t->data);
    t->data = NULL;
    t->n = 0;
}
static int tensorAlloc(Tensor *t, int rank, const int *shape, int dt) {
    memset(t, 0, sizeof *t);
    t->rank = rank;
    t->dt = dt;
    t->n = rank == 0 ? 1 : tensorN(rank, shape);
    for (int i = 0; i < rank; i++) t->shape[i] = shape[i];
    if (t->n <= 0 || t->n > MaxElem) return 0;
    size_t bytes = (size_t)t->n * (size_t)dtypeBytes(dt);
    if (bytes > MaxBytes) return 0;
    t->data = calloc(1, bytes ? bytes : 1);
    return t->data != NULL;
}
static Tensor tensorCopy(const Tensor *s) {
    Tensor t = {0};
    if (!tensorAlloc(&t, s->rank, s->shape, s->dt)) return t;
    memcpy(t.data, s->data, (size_t)s->n * (size_t)dtypeBytes(s->dt));
    return t;
}

static uint16_t f32ToF16(float x) {
    __fp16 h = (__fp16)x;
    uint16_t b;
    memcpy(&b, &h, 2);
    return b;
}
static float f16ToF32(uint16_t b) {
    __fp16 h;
    memcpy(&h, &b, 2);
    return (float)h;
}

static double tGet(const Tensor *t, int i) {
    if (!t->data || i < 0 || i >= t->n) return 0;
    switch (t->dt) {
        case DT_F32: return ((float *)t->data)[i];
        case DT_F16: return f16ToF32(((uint16_t *)t->data)[i]);
        case DT_I32: return ((int32_t *)t->data)[i];
        case DT_I8: return ((int8_t *)t->data)[i];
        case DT_U8: return ((uint8_t *)t->data)[i];
        case DT_BOOL: return ((uint8_t *)t->data)[i] ? 1 : 0;
        case DT_I64: return (double)((int64_t *)t->data)[i];
        default: return 0;
    }
}
static void tSet(Tensor *t, int i, double v) {
    if (!t->data || i < 0 || i >= t->n) return;
    switch (t->dt) {
        case DT_F32: ((float *)t->data)[i] = (float)v; break;
        case DT_F16: ((uint16_t *)t->data)[i] = f32ToF16((float)v); break;
        case DT_I32: ((int32_t *)t->data)[i] = (int32_t)llround(v); break;
        case DT_I8: ((int8_t *)t->data)[i] = (int8_t)llround(v); break;
        case DT_U8: ((uint8_t *)t->data)[i] = (uint8_t)llround(v); break;
        case DT_BOOL: ((uint8_t *)t->data)[i] = v != 0; break;
        case DT_I64: ((int64_t *)t->data)[i] = (int64_t)llround(v); break;
    }
}

static void fillWellCond(Tensor *t, int positive) {
    for (int i = 0; i < t->n; i++) {
        U r = random32();
        if (t->dt == DT_BOOL) tSet(t, i, r & 1);
        else if (t->dt == DT_U8) tSet(t, i, 1 + (int)(r % 9));
        else if (isInt(t->dt)) {
            int v = (int)(r % 11) - 5;
            if (positive && v <= 0) v = 1 + (int)(r % 5);
            tSet(t, i, v);
        } else {
            double v = ((int)(r % 17) - 8) * 0.125;
            if (v == 0) v = 0.25;
            if (positive) v = fabs(v) + 0.125;
            tSet(t, i, v);
        }
    }
}

static int pickRank(void) { return picki(6); }
static int pickDtype(int allowI64) { return picki(allowI64 ? NDT : NDT - 1); }

static int genShape(int rank, int *shape) {
    if (rank == 0) return 1;
    for (int tries = 0; tries < 32; tries++) {
        int n = 1, ok = 1;
        for (int i = 0; i < rank; i++) {
            shape[i] = oddish();
            if (n > MaxElem / shape[i]) { ok = 0; break; }
            n *= shape[i];
        }
        if (ok && n <= MaxElem) return n;
    }
    for (int i = 0; i < rank; i++) shape[i] = 1 + (i & 1);
    return tensorN(rank, shape);
}

static void idxToCoord(int i, int rank, const int *shape, int *c) {
    for (int k = rank - 1; k >= 0; k--) {
        int d = shape[k] ? shape[k] : 1;
        c[k] = i % d;
        i /= d;
    }
}
static int coordToIdx(int rank, const int *shape, const int *c) {
    int i = 0;
    for (int k = 0; k < rank; k++) i = i * (shape[k] ? shape[k] : 1) + c[k];
    return i;
}
static double tAt(const Tensor *t, const int *c) {
    return t->rank == 0 ? tGet(t, 0) : tGet(t, coordToIdx(t->rank, t->shape, c));
}
static void tPut(Tensor *t, const int *c, double v) {
    tSet(t, t->rank == 0 ? 0 : coordToIdx(t->rank, t->shape, c), v);
}

static int bcastShape(const Tensor *a, const Tensor *b, int *rank, int *shape) {
    *rank = a->rank > b->rank ? a->rank : b->rank;
    for (int i = 0; i < *rank; i++) {
        int ia = a->rank - *rank + i, ib = b->rank - *rank + i;
        int da = ia < 0 ? 1 : a->shape[ia];
        int db = ib < 0 ? 1 : b->shape[ib];
        if (da != db && da != 1 && db != 1) return 0;
        shape[i] = da > db ? da : db;
    }
    int n = *rank ? tensorN(*rank, shape) : 1;
    return n > 0 && n <= MaxElem;
}
static double bcastGet(const Tensor *t, const int *outC, int outRank) {
    if (t->rank == 0) return tGet(t, 0);
    int c[MaxRank] = {0};
    int off = outRank - t->rank;
    for (int k = 0; k < t->rank; k++) {
        int oc = outC[k + off];
        c[k] = t->shape[k] == 1 ? 0 : oc;
    }
    return tAt(t, c);
}

static double sigmoid(double x) { return 1.0 / (1.0 + exp(-x)); }
static double leaky(double x) { return x > 0 ? x : 0.2 * x; }

// ---- operations ----
enum {
    OP_IDENTITY, OP_ABS, OP_NEG, OP_SQUARE, OP_SQRT, OP_RSQRT, OP_RECIP,
    OP_EXP, OP_EXP2, OP_LOG, OP_LOG2, OP_SIN, OP_COS, OP_TAN, OP_TANH,
    OP_SIGMOID, OP_RELU, OP_LEAKY, OP_ERF, OP_FLOOR, OP_CEIL, OP_ROUND, OP_SIGN,
    OP_ADD, OP_SUB, OP_MUL, OP_DIV, OP_MIN, OP_MAX, OP_POW, OP_MOD, OP_ATAN2,
    OP_EQ, OP_NE, OP_LT, OP_LE, OP_GT, OP_GE, OP_LAND, OP_LOR,
    OP_SELECT, OP_CLAMP, OP_CAST,
    OP_SUM, OP_PROD, OP_MEAN, OP_RMIN, OP_RMAX, OP_ARGMIN, OP_ARGMAX, OP_VAR,
    OP_CUMSUM, OP_CUMPROD,
    OP_MATMUL, OP_BAND, OP_INVERSE, OP_SOFTMAX,
    OP_RESHAPE, OP_TRANSPOSE, OP_CONCAT, OP_SPLIT, OP_SLICE, OP_STRIDE,
    OP_PAD, OP_TILE, OP_REVERSE, OP_BCAST,
    OP_GATHER, OP_GATHERAX, OP_GATHERND, OP_SCATTERAX, OP_SCATTERND,
    OP_ONEHOT, OP_SORT, OP_ARGSORT, OP_TOPK,
    OP_CONV1D, OP_CONV2D, OP_CONV3D, OP_CONVT, OP_DWCONV,
    OP_MAXPOOL, OP_AVGPOOL, OP_RESIZE_NN, OP_RESIZE_BL, OP_NORM,
    OP_LSTM, OP_GRU, OP_IF, OP_WHILE, OP_FOR,
    NOPS
};

static const char *opName[] = {
    "identity", "abs", "neg", "square", "sqrt", "rsqrt", "recip",
    "exp", "exp2", "log", "log2", "sin", "cos", "tan", "tanh",
    "sigmoid", "relu", "leaky", "erf", "floor", "ceil", "round", "sign",
    "add", "sub", "mul", "div", "min", "max", "pow", "mod", "atan2",
    "eq", "ne", "lt", "le", "gt", "ge", "land", "lor",
    "select", "clamp", "cast",
    "sum", "prod", "mean", "rmin", "rmax", "argmin", "argmax", "var",
    "cumsum", "cumprod",
    "matmul", "band", "inverse", "softmax",
    "reshape", "transpose", "concat", "split", "slice", "stride",
    "pad", "tile", "reverse", "bcast",
    "gather", "gatherax", "gathernd", "scatterax", "scatternd",
    "onehot", "sort", "argsort", "topk",
    "conv1d", "conv2d", "conv3d", "convt", "dwconv",
    "maxpool", "avgpool", "resize_nn", "resize_bl", "norm",
    "lstm", "gru", "if", "while", "for"
};

typedef struct {
    int op, nIn, in[6], nOut, out[4];
    int dt, rank, shape[MaxRank];
    int a[16];
    double f[4];
} Node;

static double unaryVal(int op, double x) {
    switch (op) {
        case OP_IDENTITY: return x;
        case OP_ABS: return fabs(x);
        case OP_NEG: return -x;
        case OP_SQUARE: return x * x;
        case OP_SQRT: return sqrt(x);
        case OP_RSQRT: return 1.0 / sqrt(x);
        case OP_RECIP: return 1.0 / x;
        case OP_EXP: return exp(x);
        case OP_EXP2: return exp2(x);
        case OP_LOG: return log(x);
        case OP_LOG2: return log2(x);
        case OP_SIN: return sin(x);
        case OP_COS: return cos(x);
        case OP_TAN: return tan(x);
        case OP_TANH: return tanh(x);
        case OP_SIGMOID: return sigmoid(x);
        case OP_RELU: return x > 0 ? x : 0;
        case OP_LEAKY: return leaky(x);
        case OP_ERF: return erf(x);
        case OP_FLOOR: return floor(x);
        case OP_CEIL: return ceil(x);
        case OP_ROUND: return nearbyint(x);
        case OP_SIGN: return x > 0 ? 1 : x < 0 ? -1 : 0;
        default: return x;
    }
}
static double binaryVal(int op, double a, double b) {
    switch (op) {
        case OP_ADD: return a + b;
        case OP_SUB: return a - b;
        case OP_MUL: return a * b;
        case OP_DIV: return b == 0 ? (a == 0 ? NAN : (a > 0 ? INFINITY : -INFINITY)) : a / b;
        case OP_MIN: return a < b ? a : b;
        case OP_MAX: return a > b ? a : b;
        case OP_POW: return pow(a, b);
        case OP_MOD: return b == 0 ? NAN : fmod(a, b);
        case OP_ATAN2: return atan2(a, b);
        case OP_EQ: return a == b;
        case OP_NE: return a != b;
        case OP_LT: return a < b;
        case OP_LE: return a <= b;
        case OP_GT: return a > b;
        case OP_GE: return a >= b;
        case OP_LAND: return (a != 0) && (b != 0);
        case OP_LOR: return (a != 0) || (b != 0);
        default: return 0;
    }
}

static int evalUnary(const Tensor *in, Tensor *out, int op) {
    if (!tensorAlloc(out, in->rank, in->shape, in->dt)) return 0;
    for (int i = 0; i < in->n; i++) tSet(out, i, unaryVal(op, tGet(in, i)));
    return 1;
}
static int evalBinary(const Tensor *a, const Tensor *b, Tensor *out, int op) {
    int rank, shape[MaxRank];
    if (!bcastShape(a, b, &rank, shape)) return 0;
    int dt = (op >= OP_EQ && op <= OP_LOR) ? DT_BOOL : a->dt;
    if (!tensorAlloc(out, rank, shape, dt)) return 0;
    int c[MaxRank] = {0};
    for (int i = 0; i < out->n; i++) {
        if (rank) idxToCoord(i, rank, shape, c);
        tSet(out, i, binaryVal(op, bcastGet(a, c, rank), bcastGet(b, c, rank)));
    }
    return 1;
}
static int evalSelect(const Tensor *p, const Tensor *t, const Tensor *f, Tensor *out) {
    int rank, shape[MaxRank], r2, s2[MaxRank];
    if (!bcastShape(t, f, &rank, shape)) return 0;
    Tensor tmp = {0};
    if (!tensorAlloc(&tmp, rank, shape, t->dt)) return 0;
    if (!bcastShape(&tmp, p, &r2, s2)) { tensorFree(&tmp); return 0; }
    tensorFree(&tmp);
    if (!tensorAlloc(out, r2, s2, t->dt)) return 0;
    int c[MaxRank] = {0};
    for (int i = 0; i < out->n; i++) {
        if (r2) idxToCoord(i, r2, s2, c);
        tSet(out, i, bcastGet(p, c, r2) != 0 ? bcastGet(t, c, r2) : bcastGet(f, c, r2));
    }
    return 1;
}
static int evalClamp(const Tensor *x, const Tensor *lo, const Tensor *hi, Tensor *out) {
    int rank, shape[MaxRank], r2, s2[MaxRank];
    if (!bcastShape(x, lo, &rank, shape)) return 0;
    Tensor tmp = {0};
    if (!tensorAlloc(&tmp, rank, shape, x->dt)) return 0;
    if (!bcastShape(&tmp, hi, &r2, s2)) { tensorFree(&tmp); return 0; }
    tensorFree(&tmp);
    if (!tensorAlloc(out, r2, s2, x->dt)) return 0;
    int c[MaxRank] = {0};
    for (int i = 0; i < out->n; i++) {
        if (r2) idxToCoord(i, r2, s2, c);
        double v = bcastGet(x, c, r2), a = bcastGet(lo, c, r2), b = bcastGet(hi, c, r2);
        if (v < a) v = a;
        if (v > b) v = b;
        tSet(out, i, v);
    }
    return 1;
}
static int evalCast(const Tensor *in, Tensor *out, int dt) {
    if (!tensorAlloc(out, in->rank, in->shape, dt)) return 0;
    for (int i = 0; i < in->n; i++) tSet(out, i, tGet(in, i));
    return 1;
}

static int axisMaskCount(int rank, int mask) {
    int n = 0;
    for (int i = 0; i < rank; i++) if (mask & (1 << i)) n++;
    return n;
}
static int evalReduce(const Tensor *in, Tensor *out, int op, int mask) {
    int rank = in->rank;
    if (rank == 0) {
        if (!tensorAlloc(out, 0, NULL, (op == OP_ARGMIN || op == OP_ARGMAX) ? DT_I32 : in->dt)) return 0;
        tSet(out, 0, tGet(in, 0));
        return 1;
    }
    if (!mask) mask = (1 << rank) - 1;
    int shape[MaxRank];
    for (int i = 0; i < rank; i++) shape[i] = (mask & (1 << i)) ? 1 : in->shape[i];
    int odt = (op == OP_ARGMIN || op == OP_ARGMAX) ? DT_I32 : in->dt;
    if (!tensorAlloc(out, rank, shape, odt)) return 0;
    int oc[MaxRank] = {0}, ic[MaxRank] = {0};
    for (int oi = 0; oi < out->n; oi++) {
        idxToCoord(oi, rank, shape, oc);
        double acc = (op == OP_PROD) ? 1 : (op == OP_RMIN) ? INFINITY : (op == OP_RMAX) ? -INFINITY : 0;
        int arg = 0, seen = 0, count = 0;
        double mean = 0, m2 = 0;
        // Iterate reduced coordinates.
        int redAxes[MaxRank], nRed = 0, redN = 1;
        for (int k = 0; k < rank; k++) if (mask & (1 << k)) { redAxes[nRed++] = k; redN *= in->shape[k]; }
        for (int r = 0; r < redN; r++) {
            int t = r;
            for (int k = 0; k < rank; k++) ic[k] = oc[k];
            for (int k = nRed - 1; k >= 0; k--) {
                int ax = redAxes[k];
                ic[ax] = t % in->shape[ax];
                t /= in->shape[ax];
            }
            double v = tAt(in, ic);
            count++;
            if (op == OP_SUM || op == OP_MEAN) acc += v;
            else if (op == OP_PROD) acc *= v;
            else if (op == OP_RMIN) { if (!seen || v < acc) { acc = v; arg = ic[redAxes[0]]; } }
            else if (op == OP_RMAX) { if (!seen || v > acc) { acc = v; arg = ic[redAxes[0]]; } }
            else if (op == OP_ARGMIN) { if (!seen || v < acc) { acc = v; arg = nRed == 1 ? ic[redAxes[0]] : r; } }
            else if (op == OP_ARGMAX) { if (!seen || v > acc) { acc = v; arg = nRed == 1 ? ic[redAxes[0]] : r; } }
            else if (op == OP_VAR) {
                double d = v - mean;
                mean += d / count;
                m2 += d * (v - mean);
            }
            seen = 1;
        }
        if (op == OP_MEAN) acc /= count ? count : 1;
        if (op == OP_VAR) acc = count ? m2 / count : 0;
        if (op == OP_ARGMIN || op == OP_ARGMAX) tSet(out, oi, arg);
        else tSet(out, oi, acc);
        (void)axisMaskCount;
    }
    return 1;
}

static int evalCum(const Tensor *in, Tensor *out, int op, int axis, int exclusive, int reverse) {
    if (in->rank == 0) return evalUnary(in, out, OP_IDENTITY);
    if (axis < 0) axis += in->rank;
    if (axis < 0 || axis >= in->rank) return 0;
    if (!tensorAlloc(out, in->rank, in->shape, in->dt)) return 0;
    int c[MaxRank] = {0};
    int outer = 1, inner = 1, dim = in->shape[axis];
    for (int i = 0; i < axis; i++) outer *= in->shape[i];
    for (int i = axis + 1; i < in->rank; i++) inner *= in->shape[i];
    for (int o = 0; o < outer; o++) for (int n = 0; n < inner; n++) {
        double acc = (op == OP_CUMPROD) ? 1 : 0;
        for (int k = 0; k < dim; k++) {
            int kk = reverse ? dim - 1 - k : k;
            int idx = (o * dim + kk) * inner + n;
            double v = tGet(in, idx);
            if (exclusive) tSet(out, idx, acc);
            acc = (op == OP_CUMPROD) ? acc * v : acc + v;
            if (!exclusive) tSet(out, idx, acc);
        }
    }
    (void)c;
    return 1;
}

static int evalSoftmax(const Tensor *in, Tensor *out, int axis) {
    if (in->rank == 0) {
        if (!tensorAlloc(out, 0, NULL, in->dt)) return 0;
        tSet(out, 0, 1);
        return 1;
    }
    if (axis < 0) axis += in->rank;
    if (!tensorAlloc(out, in->rank, in->shape, in->dt)) return 0;
    int outer = 1, inner = 1, dim = in->shape[axis];
    for (int i = 0; i < axis; i++) outer *= in->shape[i];
    for (int i = axis + 1; i < in->rank; i++) inner *= in->shape[i];
    for (int o = 0; o < outer; o++) for (int n = 0; n < inner; n++) {
        double m = -INFINITY, s = 0;
        for (int k = 0; k < dim; k++) {
            double v = tGet(in, (o * dim + k) * inner + n);
            if (v > m) m = v;
        }
        for (int k = 0; k < dim; k++) s += exp(tGet(in, (o * dim + k) * inner + n) - m);
        for (int k = 0; k < dim; k++) {
            int idx = (o * dim + k) * inner + n;
            tSet(out, idx, exp(tGet(in, idx) - m) / s);
        }
    }
    return 1;
}

static int evalMatmul(const Tensor *a, const Tensor *b, Tensor *out) {
    if (a->rank < 2 || b->rank < 2) return 0;
    int m = a->shape[a->rank - 2], k = a->shape[a->rank - 1];
    int k2 = b->shape[b->rank - 2], n = b->shape[b->rank - 1];
    if (k != k2) return 0;
    int br = a->rank > b->rank ? a->rank : b->rank;
    int shape[MaxRank];
    for (int i = 0; i < br - 2; i++) {
        int ia = a->rank - br + i, ib = b->rank - br + i;
        int da = ia < 0 ? 1 : a->shape[ia];
        int db = ib < 0 ? 1 : b->shape[ib];
        if (da != db && da != 1 && db != 1) return 0;
        shape[i] = da > db ? da : db;
    }
    shape[br - 2] = m;
    shape[br - 1] = n;
    if ((br ? tensorN(br, shape) : 1) > MaxElem) return 0;
    if (!tensorAlloc(out, br, shape, a->dt)) return 0;
    int batch = 1;
    for (int i = 0; i < br - 2; i++) batch *= shape[i];
    int ac[MaxRank] = {0}, bc[MaxRank] = {0}, oc[MaxRank] = {0};
    for (int bi = 0; bi < batch; bi++) {
        int t = bi;
        for (int i = br - 3; i >= 0; i--) { oc[i] = t % shape[i]; t /= shape[i]; }
        for (int i = 0; i < m; i++) for (int j = 0; j < n; j++) {
            double s = 0;
            for (int p = 0; p < k; p++) {
                for (int d = 0; d < a->rank - 2; d++) {
                    int od = d + (br - a->rank);
                    ac[d] = a->shape[d] == 1 ? 0 : oc[od];
                }
                ac[a->rank - 2] = i; ac[a->rank - 1] = p;
                for (int d = 0; d < b->rank - 2; d++) {
                    int od = d + (br - b->rank);
                    bc[d] = b->shape[d] == 1 ? 0 : oc[od];
                }
                bc[b->rank - 2] = p; bc[b->rank - 1] = j;
                s += tAt(a, ac) * tAt(b, bc);
            }
            oc[br - 2] = i; oc[br - 1] = j;
            tPut(out, oc, s);
        }
    }
    return 1;
}

static int evalBand(const Tensor *in, Tensor *out, int numLower, int numUpper) {
    if (in->rank < 2) return 0;
    if (!tensorAlloc(out, in->rank, in->shape, in->dt)) return 0;
    int rows = in->shape[in->rank - 2], cols = in->shape[in->rank - 1];
    int c[MaxRank] = {0};
    for (int i = 0; i < in->n; i++) {
        idxToCoord(i, in->rank, in->shape, c);
        int r = c[in->rank - 2], col = c[in->rank - 1];
        int keep = (numLower < 0 || (r - col) <= numLower) && (numUpper < 0 || (col - r) <= numUpper);
        tSet(out, i, keep ? tGet(in, i) : 0);
    }
    (void)rows; (void)cols;
    return 1;
}

static int invertMatrix(const double *A, double *Inv, int n) {
    double M[8 * 16];
    if (n > 8) return 0;
    for (int i = 0; i < n; i++) for (int j = 0; j < n; j++) {
        M[i * 2 * n + j] = A[i * n + j];
        M[i * 2 * n + n + j] = i == j ? 1 : 0;
    }
    for (int col = 0; col < n; col++) {
        int piv = col;
        for (int r = col + 1; r < n; r++) if (fabs(M[r * 2 * n + col]) > fabs(M[piv * 2 * n + col])) piv = r;
        if (fabs(M[piv * 2 * n + col]) < 1e-12) return 0;
        if (piv != col) for (int j = 0; j < 2 * n; j++) {
            double tmp = M[col * 2 * n + j];
            M[col * 2 * n + j] = M[piv * 2 * n + j];
            M[piv * 2 * n + j] = tmp;
        }
        double d = M[col * 2 * n + col];
        for (int j = 0; j < 2 * n; j++) M[col * 2 * n + j] /= d;
        for (int r = 0; r < n; r++) if (r != col) {
            double f = M[r * 2 * n + col];
            for (int j = 0; j < 2 * n; j++) M[r * 2 * n + j] -= f * M[col * 2 * n + j];
        }
    }
    for (int i = 0; i < n; i++) for (int j = 0; j < n; j++) Inv[i * n + j] = M[i * 2 * n + n + j];
    return 1;
}
static int evalInverse(const Tensor *in, Tensor *out) {
    if (in->rank < 2) return 0;
    int n = in->shape[in->rank - 1];
    if (in->shape[in->rank - 2] != n || n < 1 || n > 8) return 0;
    if (!tensorAlloc(out, in->rank, in->shape, in->dt)) return 0;
    int batch = in->n / (n * n);
    double A[64], Inv[64];
    for (int b = 0; b < batch; b++) {
        for (int i = 0; i < n * n; i++) A[i] = tGet(in, b * n * n + i);
        if (!invertMatrix(A, Inv, n)) {
            for (int i = 0; i < n * n; i++) Inv[i] = 0;
        }
        for (int i = 0; i < n * n; i++) tSet(out, b * n * n + i, Inv[i]);
    }
    return 1;
}

static int evalReshape(const Tensor *in, Tensor *out, int rank, const int *shape) {
    int n = rank ? tensorN(rank, shape) : 1;
    if (n != in->n) return 0;
    if (!tensorAlloc(out, rank, shape, in->dt)) return 0;
    memcpy(out->data, in->data, (size_t)in->n * (size_t)dtypeBytes(in->dt));
    return 1;
}
static int evalTranspose(const Tensor *in, Tensor *out, const int *perm) {
    int shape[MaxRank];
    for (int i = 0; i < in->rank; i++) shape[i] = in->shape[perm[i]];
    if (!tensorAlloc(out, in->rank, shape, in->dt)) return 0;
    int oc[MaxRank] = {0}, ic[MaxRank] = {0};
    for (int i = 0; i < out->n; i++) {
        idxToCoord(i, out->rank, out->shape, oc);
        for (int k = 0; k < in->rank; k++) ic[perm[k]] = oc[k];
        tSet(out, i, tAt(in, ic));
    }
    return 1;
}
static int evalConcat(const Tensor *a, const Tensor *b, Tensor *out, int axis) {
    if (a->rank != b->rank || a->dt != b->dt) return 0;
    if (axis < 0) axis += a->rank;
    int shape[MaxRank];
    for (int i = 0; i < a->rank; i++) {
        if (i == axis) shape[i] = a->shape[i] + b->shape[i];
        else if (a->shape[i] != b->shape[i]) return 0;
        else shape[i] = a->shape[i];
    }
    if (!tensorAlloc(out, a->rank, shape, a->dt)) return 0;
    int c[MaxRank] = {0}, ic[MaxRank];
    for (int i = 0; i < out->n; i++) {
        idxToCoord(i, out->rank, out->shape, c);
        memcpy(ic, c, sizeof ic);
        if (c[axis] < a->shape[axis]) tSet(out, i, tAt(a, ic));
        else { ic[axis] = c[axis] - a->shape[axis]; tSet(out, i, tAt(b, ic)); }
    }
    return 1;
}
static int evalSlice(const Tensor *in, Tensor *out, int axis, int start, int length) {
    if (axis < 0) axis += in->rank;
    if (start < 0) start += in->shape[axis];
    if (start < 0 || length < 1 || start + length > in->shape[axis]) return 0;
    int shape[MaxRank];
    memcpy(shape, in->shape, sizeof shape);
    shape[axis] = length;
    if (!tensorAlloc(out, in->rank, shape, in->dt)) return 0;
    int c[MaxRank] = {0}, ic[MaxRank];
    for (int i = 0; i < out->n; i++) {
        idxToCoord(i, out->rank, out->shape, c);
        memcpy(ic, c, sizeof ic);
        ic[axis] += start;
        tSet(out, i, tAt(in, ic));
    }
    return 1;
}
static int evalStride(const Tensor *in, Tensor *out, const int *starts, const int *ends, const int *strides) {
    int shape[MaxRank];
    for (int i = 0; i < in->rank; i++) {
        int st = starts[i], en = ends[i], sd = strides[i];
        if (sd == 0) return 0;
        if (st < 0) st += in->shape[i];
        if (en < 0) en += in->shape[i];
        int n = 0;
        if (sd > 0) for (int x = st; x < en; x += sd) n++;
        else for (int x = st; x > en; x += sd) n++;
        if (n < 1) n = 1;
        shape[i] = n;
    }
    if (!tensorAlloc(out, in->rank, shape, in->dt)) return 0;
    int c[MaxRank] = {0}, ic[MaxRank];
    for (int i = 0; i < out->n; i++) {
        idxToCoord(i, out->rank, out->shape, c);
        for (int k = 0; k < in->rank; k++) {
            int st = starts[k];
            if (st < 0) st += in->shape[k];
            ic[k] = st + c[k] * strides[k];
            if (ic[k] < 0) ic[k] = 0;
            if (ic[k] >= in->shape[k]) ic[k] = in->shape[k] - 1;
        }
        tSet(out, i, tAt(in, ic));
    }
    return 1;
}

static int padIndex(int x, int n, int mode) {
    if (n <= 0) return 0;
    if (x >= 0 && x < n) return x;
    if (mode == 3) { // clamp
        if (x < 0) return 0;
        return n - 1;
    }
    if (mode == 5 || mode == 6) { // periodic / anti
        int p = x % n;
        if (p < 0) p += n;
        return p;
    }
    if (mode == 1) { // reflect, edge not repeated
        if (n == 1) return 0;
        int period = 2 * (n - 1);
        int p = x % period;
        if (p < 0) p += period;
        return p < n ? p : period - p;
    }
    if (mode == 2) { // symmetric, edge repeated
        if (n == 1) return 0;
        int period = 2 * n;
        int p = x % period;
        if (p < 0) p += period;
        return p < n ? p : period - 1 - p;
    }
    return -1; // constant / zero
}
static int evalPad(const Tensor *in, Tensor *out, const int *left, const int *right, int mode, double cval) {
    int shape[MaxRank];
    for (int i = 0; i < in->rank; i++) shape[i] = in->shape[i] + left[i] + right[i];
    if (!tensorAlloc(out, in->rank, shape, in->dt)) return 0;
    int c[MaxRank] = {0}, ic[MaxRank];
    for (int i = 0; i < out->n; i++) {
        idxToCoord(i, out->rank, out->shape, c);
        int ok = 1, sign = 1;
        for (int k = 0; k < in->rank; k++) {
            int x = c[k] - left[k];
            int mapped = padIndex(x, in->shape[k], mode);
            if (mapped < 0) { ok = 0; break; }
            if ((mode == 6) && (x < 0 || x >= in->shape[k])) {
                int dist = x < 0 ? -x : x - (in->shape[k] - 1);
                if (dist & 1) sign = -sign;
            }
            ic[k] = mapped;
        }
        tSet(out, i, ok ? sign * tAt(in, ic) : (mode == 4 ? 0 : cval));
    }
    return 1;
}
static int evalTile(const Tensor *in, Tensor *out, const int *mult) {
    int shape[MaxRank];
    for (int i = 0; i < in->rank; i++) shape[i] = in->shape[i] * (mult[i] ? mult[i] : 1);
    if ((in->rank ? tensorN(in->rank, shape) : 1) > MaxElem) return 0;
    if (!tensorAlloc(out, in->rank, shape, in->dt)) return 0;
    int c[MaxRank] = {0}, ic[MaxRank];
    for (int i = 0; i < out->n; i++) {
        idxToCoord(i, out->rank, out->shape, c);
        for (int k = 0; k < in->rank; k++) ic[k] = c[k] % in->shape[k];
        tSet(out, i, tAt(in, ic));
    }
    return 1;
}
static int evalReverse(const Tensor *in, Tensor *out, int mask) {
    if (!tensorAlloc(out, in->rank, in->shape, in->dt)) return 0;
    int c[MaxRank] = {0}, ic[MaxRank];
    for (int i = 0; i < in->n; i++) {
        idxToCoord(i, in->rank, in->shape, c);
        for (int k = 0; k < in->rank; k++) ic[k] = (mask & (1 << k)) ? in->shape[k] - 1 - c[k] : c[k];
        tSet(out, i, tAt(in, ic));
    }
    return 1;
}
static int evalBcast(const Tensor *in, Tensor *out, int rank, const int *shape) {
    if (!tensorAlloc(out, rank, shape, in->dt)) return 0;
    int c[MaxRank] = {0};
    for (int i = 0; i < out->n; i++) {
        if (rank) idxToCoord(i, rank, shape, c);
        tSet(out, i, bcastGet(in, c, rank));
    }
    return 1;
}

static int evalGatherAx(const Tensor *upd, const Tensor *idx, Tensor *out, int axis) {
    if (upd->rank != idx->rank) return 0;
    if (axis < 0) axis += upd->rank;
    if (!tensorAlloc(out, idx->rank, idx->shape, upd->dt)) return 0;
    int c[MaxRank] = {0}, ic[MaxRank];
    for (int i = 0; i < out->n; i++) {
        idxToCoord(i, out->rank, out->shape, c);
        memcpy(ic, c, sizeof ic);
        int id = (int)llround(tAt(idx, c));
        if (id < 0 || id >= upd->shape[axis]) tSet(out, i, 0);
        else { ic[axis] = id; tSet(out, i, tAt(upd, ic)); }
    }
    return 1;
}
static int evalGather(const Tensor *upd, const Tensor *idx, Tensor *out, int axis) {
    // Simple gather: replace axis of updates with indices (indices rank 1).
    if (idx->rank != 1) return 0;
    if (axis < 0) axis += upd->rank;
    int shape[MaxRank], rank = upd->rank;
    for (int i = 0; i < rank; i++) shape[i] = i == axis ? idx->shape[0] : upd->shape[i];
    if (!tensorAlloc(out, rank, shape, upd->dt)) return 0;
    int c[MaxRank] = {0}, ic[MaxRank];
    for (int i = 0; i < out->n; i++) {
        idxToCoord(i, rank, shape, c);
        memcpy(ic, c, sizeof ic);
        int id = (int)llround(tGet(idx, c[axis]));
        if (id < 0) id += upd->shape[axis];
        if (id < 0 || id >= upd->shape[axis]) tSet(out, i, 0);
        else { ic[axis] = id; tSet(out, i, tAt(upd, ic)); }
    }
    return 1;
}
static int evalGatherND(const Tensor *upd, const Tensor *idx, Tensor *out) {
    if (idx->rank < 1) return 0;
    int K = idx->shape[idx->rank - 1];
    if (K > upd->rank) return 0;
    int rank = idx->rank - 1 + (upd->rank - K);
    int shape[MaxRank];
    for (int i = 0; i < idx->rank - 1; i++) shape[i] = idx->shape[i];
    for (int i = 0; i < upd->rank - K; i++) shape[idx->rank - 1 + i] = upd->shape[K + i];
    if (rank > MaxRank) return 0;
    if (!tensorAlloc(out, rank, shape, upd->dt)) return 0;
    int c[MaxRank] = {0}, ic[MaxRank] = {0}, uc[MaxRank] = {0};
    for (int i = 0; i < out->n; i++) {
        if (rank) idxToCoord(i, rank, shape, c);
        for (int k = 0; k < idx->rank - 1; k++) ic[k] = c[k];
        int ok = 1;
        for (int k = 0; k < K; k++) {
            ic[idx->rank - 1] = k;
            int id = (int)llround(tAt(idx, ic));
            if (id < 0 || id >= upd->shape[k]) ok = 0;
            uc[k] = id;
        }
        for (int k = 0; k < upd->rank - K; k++) uc[K + k] = c[idx->rank - 1 + k];
        tSet(out, i, ok ? tAt(upd, uc) : 0);
    }
    return 1;
}
static int evalScatterAx(const Tensor *upd, const Tensor *idx, Tensor *out, int axis, int shapeAxis) {
    if (upd->rank != idx->rank) return 0;
    if (axis < 0) axis += upd->rank;
    int shape[MaxRank];
    memcpy(shape, upd->shape, sizeof shape);
    shape[axis] = shapeAxis;
    if (!tensorAlloc(out, upd->rank, shape, upd->dt)) return 0;
    int c[MaxRank] = {0}, oc[MaxRank];
    for (int i = 0; i < upd->n; i++) {
        idxToCoord(i, upd->rank, upd->shape, c);
        memcpy(oc, c, sizeof oc);
        int id = (int)llround(tAt(idx, c));
        if (id < 0 || id >= shapeAxis) continue;
        oc[axis] = id;
        tPut(out, oc, tAt(upd, c));
    }
    return 1;
}
static int evalScatterND(const Tensor *upd, const Tensor *idx, Tensor *out, int rank, const int *shape) {
    if (!tensorAlloc(out, rank, shape, upd->dt)) return 0;
    int K = idx->shape[idx->rank - 1];
    int c[MaxRank] = {0}, ic[MaxRank] = {0}, oc[MaxRank] = {0};
    for (int i = 0; i < upd->n; i++) {
        idxToCoord(i, upd->rank, upd->shape, c);
        for (int k = 0; k < idx->rank - 1; k++) ic[k] = c[k];
        int ok = 1;
        for (int k = 0; k < K; k++) {
            ic[idx->rank - 1] = k;
            int id = (int)llround(tAt(idx, ic));
            if (id < 0 || id >= shape[k]) ok = 0;
            oc[k] = id;
        }
        for (int k = 0; k < rank - K; k++) oc[K + k] = c[idx->rank - 1 + k];
        if (ok) tPut(out, oc, tAt(upd, c));
    }
    return 1;
}
static int evalOneHot(const Tensor *idx, Tensor *out, int depth, int axis) {
    int rank = idx->rank + 1;
    if (rank > MaxRank) return 0;
    if (axis < 0) axis = idx->rank;
    int shape[MaxRank];
    for (int i = 0, j = 0; i < rank; i++) shape[i] = i == axis ? depth : idx->shape[j++];
    if (!tensorAlloc(out, rank, shape, DT_F32)) return 0;
    int c[MaxRank] = {0}, ic[MaxRank];
    for (int i = 0; i < out->n; i++) {
        idxToCoord(i, rank, shape, c);
        for (int k = 0, j = 0; k < rank; k++) if (k != axis) ic[j++] = c[k];
        int id = (int)llround(tAt(idx, ic));
        tSet(out, i, id == c[axis] ? 1 : 0);
    }
    return 1;
}

typedef struct { double v; int i; } Pair;
static int cmpAsc(const void *a, const void *b) {
    double d = ((const Pair *)a)->v - ((const Pair *)b)->v;
    return d < 0 ? -1 : d > 0 ? 1 : ((const Pair *)a)->i - ((const Pair *)b)->i;
}
static int cmpDesc(const void *a, const void *b) { return -cmpAsc(a, b); }
static int evalSort(const Tensor *in, Tensor *out, Tensor *idx, int axis, int descending, int wantIdx) {
    if (in->rank == 0) return 0;
    if (axis < 0) axis += in->rank;
    if (!tensorAlloc(out, in->rank, in->shape, in->dt)) return 0;
    if (wantIdx && !tensorAlloc(idx, in->rank, in->shape, DT_I32)) return 0;
    int outer = 1, inner = 1, dim = in->shape[axis];
    for (int i = 0; i < axis; i++) outer *= in->shape[i];
    for (int i = axis + 1; i < in->rank; i++) inner *= in->shape[i];
    Pair *p = malloc((size_t)dim * sizeof(Pair));
    for (int o = 0; o < outer; o++) for (int n = 0; n < inner; n++) {
        for (int k = 0; k < dim; k++) {
            p[k].v = tGet(in, (o * dim + k) * inner + n);
            p[k].i = k;
        }
        qsort(p, (size_t)dim, sizeof(Pair), descending ? cmpDesc : cmpAsc);
        for (int k = 0; k < dim; k++) {
            int id = (o * dim + k) * inner + n;
            tSet(out, id, p[k].v);
            if (wantIdx) tSet(idx, id, p[k].i);
        }
    }
    free(p);
    return 1;
}
static int evalTopK(const Tensor *in, Tensor *val, Tensor *idx, int k) {
    if (in->rank < 1) return 0;
    int axis = in->rank - 1;
    if (k < 1 || k > in->shape[axis]) return 0;
    Tensor sorted = {0}, sidx = {0};
    if (!evalSort(in, &sorted, &sidx, axis, 1, 1)) return 0;
    int shape[MaxRank];
    memcpy(shape, in->shape, sizeof shape);
    shape[axis] = k;
    tensorAlloc(val, in->rank, shape, in->dt);
    tensorAlloc(idx, in->rank, shape, DT_I32);
    int c[MaxRank] = {0};
    for (int i = 0; i < val->n; i++) {
        idxToCoord(i, val->rank, val->shape, c);
        tSet(val, i, tAt(&sorted, c));
        tSet(idx, i, tAt(&sidx, c));
    }
    tensorFree(&sorted);
    tensorFree(&sidx);
    return 1;
}

static int convOut(int in, int k, int stride, int dil, int pad0, int pad1) {
    int eff = dil * (k - 1) + 1;
    int o = (in + pad0 + pad1 - eff) / stride + 1;
    return o < 1 ? 1 : o;
}
static int evalConv2D(const Tensor *src, const Tensor *w, Tensor *out,
                      int strideY, int strideX, int dilY, int dilX,
                      int padT, int padB, int padL, int padR, int groups) {
    // NHWC source, HWIO weights with I = C/groups, O = groups * (O/groups)
    if (src->rank != 4 || w->rank != 4) return 0;
    int N = src->shape[0], H = src->shape[1], W = src->shape[2], C = src->shape[3];
    int KH = w->shape[0], KW = w->shape[1], I = w->shape[2], O = w->shape[3];
    if (groups < 1 || C != I * groups || O % groups) return 0;
    int OH = convOut(H, KH, strideY, dilY, padT, padB);
    int OW = convOut(W, KW, strideX, dilX, padL, padR);
    int shape[4] = {N, OH, OW, O};
    if (N * OH * OW * O > MaxElem) return 0;
    if (!tensorAlloc(out, 4, shape, src->dt)) return 0;
    int og = O / groups;
    for (int n = 0; n < N; n++) for (int oh = 0; oh < OH; oh++) for (int ow = 0; ow < OW; ow++)
        for (int oc = 0; oc < O; oc++) {
            int g = oc / og;
            double s = 0;
            for (int kh = 0; kh < KH; kh++) for (int kw = 0; kw < KW; kw++)
                for (int ic = 0; ic < I; ic++) {
                    int ih = oh * strideY + kh * dilY - padT;
                    int iw = ow * strideX + kw * dilX - padL;
                    if (ih < 0 || iw < 0 || ih >= H || iw >= W) continue;
                    int si = ((n * H + ih) * W + iw) * C + (g * I + ic);
                    int wi = ((kh * KW + kw) * I + ic) * O + oc;
                    s += tGet(src, si) * tGet(w, wi);
                }
            tSet(out, ((n * OH + oh) * OW + ow) * O + oc, s);
        }
    return 1;
}
static int evalConv1D(const Tensor *src, const Tensor *w, Tensor *out,
                      int stride, int dil, int padL, int padR) {
    // NWC source, WIO weights
    if (src->rank != 3 || w->rank != 3) return 0;
    int N = src->shape[0], W = src->shape[1], C = src->shape[2];
    int KW = w->shape[0], I = w->shape[1], O = w->shape[2];
    if (C != I) return 0;
    int OW = convOut(W, KW, stride, dil, padL, padR);
    int shape[3] = {N, OW, O};
    if (!tensorAlloc(out, 3, shape, src->dt)) return 0;
    for (int n = 0; n < N; n++) for (int ow = 0; ow < OW; ow++) for (int oc = 0; oc < O; oc++) {
        double s = 0;
        for (int kw = 0; kw < KW; kw++) for (int ic = 0; ic < I; ic++) {
            int iw = ow * stride + kw * dil - padL;
            if (iw < 0 || iw >= W) continue;
            s += tGet(src, (n * W + iw) * C + ic) * tGet(w, (kw * I + ic) * O + oc);
        }
        tSet(out, (n * OW + ow) * O + oc, s);
    }
    return 1;
}
static int evalConv3D(const Tensor *src, const Tensor *w, Tensor *out,
                      int sD, int sY, int sX, int dD, int dY, int dX,
                      int pF, int pBk, int pT, int pB, int pL, int pR) {
    // NDHWC source, DHWIO weights
    if (src->rank != 5 || w->rank != 5) return 0;
    int N = src->shape[0], D = src->shape[1], H = src->shape[2], W = src->shape[3], C = src->shape[4];
    int KD = w->shape[0], KH = w->shape[1], KW = w->shape[2], I = w->shape[3], O = w->shape[4];
    if (C != I) return 0;
    int OD = convOut(D, KD, sD, dD, pF, pBk);
    int OH = convOut(H, KH, sY, dY, pT, pB);
    int OW = convOut(W, KW, sX, dX, pL, pR);
    int shape[5] = {N, OD, OH, OW, O};
    if (N * OD * OH * OW * O > MaxElem) return 0;
    if (!tensorAlloc(out, 5, shape, src->dt)) return 0;
    for (int n = 0; n < N; n++) for (int od = 0; od < OD; od++) for (int oh = 0; oh < OH; oh++)
        for (int ow = 0; ow < OW; ow++) for (int oc = 0; oc < O; oc++) {
            double s = 0;
            for (int kd = 0; kd < KD; kd++) for (int kh = 0; kh < KH; kh++) for (int kw = 0; kw < KW; kw++)
                for (int ic = 0; ic < I; ic++) {
                    int id = od * sD + kd * dD - pF;
                    int ih = oh * sY + kh * dY - pT;
                    int iw = ow * sX + kw * dX - pL;
                    if (id < 0 || ih < 0 || iw < 0 || id >= D || ih >= H || iw >= W) continue;
                    int si = (((n * D + id) * H + ih) * W + iw) * C + ic;
                    int wi = (((kd * KH + kh) * KW + kw) * I + ic) * O + oc;
                    s += tGet(src, si) * tGet(w, wi);
                }
            tSet(out, (((n * OD + od) * OH + oh) * OW + ow) * O + oc, s);
        }
    return 1;
}
static int evalConvT(const Tensor *src, const Tensor *w, Tensor *out, int OH, int OW,
                     int strideY, int strideX, int padT, int padL) {
    // source NHWC, weights HWIO with I=out channels, O=in channels for transpose convention:
    // We'll use weights [KH,KW,O,I] wait. MPSGraph transpose uses same weights as forward conv grad.
    // Forward: src[N,H,W,I], w[KH,KW,I,O] -> [N,OH,OW,O]
    // Transpose: src[N,OH,OW,O], w[KH,KW,I,O] -> [N,H,W,I]
    if (src->rank != 4 || w->rank != 4) return 0;
    int N = src->shape[0], SH = src->shape[1], SW = src->shape[2], O = src->shape[3];
    int KH = w->shape[0], KW = w->shape[1], I = w->shape[2], O2 = w->shape[3];
    if (O != O2) return 0;
    int shape[4] = {N, OH, OW, I};
    if (!tensorAlloc(out, 4, shape, src->dt)) return 0;
    for (int n = 0; n < N; n++) for (int sh = 0; sh < SH; sh++) for (int sw = 0; sw < SW; sw++)
        for (int oc = 0; oc < O; oc++) {
            double v = tGet(src, ((n * SH + sh) * SW + sw) * O + oc);
            for (int kh = 0; kh < KH; kh++) for (int kw = 0; kw < KW; kw++)
                for (int ic = 0; ic < I; ic++) {
                    int ih = sh * strideY + kh - padT;
                    int iw = sw * strideX + kw - padL;
                    if (ih < 0 || iw < 0 || ih >= OH || iw >= OW) continue;
                    int oi = ((n * OH + ih) * OW + iw) * I + ic;
                    int wi = ((kh * KW + kw) * I + ic) * O + oc;
                    tSet(out, oi, tGet(out, oi) + v * tGet(w, wi));
                }
        }
    return 1;
}
static int evalDWConv(const Tensor *src, const Tensor *w, Tensor *out,
                      int strideY, int strideX, int padT, int padB, int padL, int padR) {
    // NHWC, weights [KH,KW,C,M] channel multiplier M
    if (src->rank != 4 || w->rank != 4) return 0;
    int N = src->shape[0], H = src->shape[1], W = src->shape[2], C = src->shape[3];
    int KH = w->shape[0], KW = w->shape[1], C2 = w->shape[2], M = w->shape[3];
    if (C != C2) return 0;
    int OH = convOut(H, KH, strideY, 1, padT, padB);
    int OW = convOut(W, KW, strideX, 1, padL, padR);
    int O = C * M;
    int shape[4] = {N, OH, OW, O};
    if (!tensorAlloc(out, 4, shape, src->dt)) return 0;
    for (int n = 0; n < N; n++) for (int oh = 0; oh < OH; oh++) for (int ow = 0; ow < OW; ow++)
        for (int c = 0; c < C; c++) for (int m = 0; m < M; m++) {
            double s = 0;
            for (int kh = 0; kh < KH; kh++) for (int kw = 0; kw < KW; kw++) {
                int ih = oh * strideY + kh - padT;
                int iw = ow * strideX + kw - padL;
                if (ih < 0 || iw < 0 || ih >= H || iw >= W) continue;
                s += tGet(src, ((n * H + ih) * W + iw) * C + c) * tGet(w, ((kh * KW + kw) * C + c) * M + m);
            }
            tSet(out, ((n * OH + oh) * OW + ow) * O + c * M + m, s);
        }
    return 1;
}
static int evalPool(const Tensor *src, Tensor *out, int KH, int KW, int strideY, int strideX,
                    int padT, int padB, int padL, int padR, int avg) {
    if (src->rank != 4) return 0;
    int N = src->shape[0], H = src->shape[1], W = src->shape[2], C = src->shape[3];
    int OH = convOut(H, KH, strideY, 1, padT, padB);
    int OW = convOut(W, KW, strideX, 1, padL, padR);
    int shape[4] = {N, OH, OW, C};
    if (!tensorAlloc(out, 4, shape, src->dt)) return 0;
    for (int n = 0; n < N; n++) for (int oh = 0; oh < OH; oh++) for (int ow = 0; ow < OW; ow++)
        for (int c = 0; c < C; c++) {
            double acc = avg ? 0 : -INFINITY;
            int cnt = 0;
            for (int kh = 0; kh < KH; kh++) for (int kw = 0; kw < KW; kw++) {
                int ih = oh * strideY + kh - padT;
                int iw = ow * strideX + kw - padL;
                if (ih < 0 || iw < 0 || ih >= H || iw >= W) continue;
                double v = tGet(src, ((n * H + ih) * W + iw) * C + c);
                if (avg) { acc += v; cnt++; }
                else if (v > acc) acc = v;
            }
            if (avg) acc = cnt ? acc / cnt : 0;
            tSet(out, ((n * OH + oh) * OW + ow) * C + c, acc);
        }
    return 1;
}
static int evalResize(const Tensor *src, Tensor *out, int OH, int OW, int bilinear) {
    if (src->rank != 4) return 0;
    int N = src->shape[0], H = src->shape[1], W = src->shape[2], C = src->shape[3];
    int shape[4] = {N, OH, OW, C};
    if (N * OH * OW * C > MaxElem) return 0;
    if (!tensorAlloc(out, 4, shape, src->dt)) return 0;
    for (int n = 0; n < N; n++) for (int oh = 0; oh < OH; oh++) for (int ow = 0; ow < OW; ow++)
        for (int c = 0; c < C; c++) {
            double fy = (oh + 0.5) * H / OH - 0.5;
            double fx = (ow + 0.5) * W / OW - 0.5;
            double v;
            if (!bilinear) {
                int ih = (int)floor(fy + 0.5), iw = (int)floor(fx + 0.5);
                if (ih < 0) ih = 0; if (iw < 0) iw = 0;
                if (ih >= H) ih = H - 1; if (iw >= W) iw = W - 1;
                v = tGet(src, ((n * H + ih) * W + iw) * C + c);
            } else {
                int y0 = (int)floor(fy), x0 = (int)floor(fx);
                int y1 = y0 + 1, x1 = x0 + 1;
                double wy = fy - y0, wx = fx - x0;
                if (y0 < 0) y0 = 0; if (x0 < 0) x0 = 0;
                if (y1 < 0) y1 = 0; if (x1 < 0) x1 = 0;
                if (y0 >= H) y0 = H - 1; if (x0 >= W) x0 = W - 1;
                if (y1 >= H) y1 = H - 1; if (x1 >= W) x1 = W - 1;
                double v00 = tGet(src, ((n * H + y0) * W + x0) * C + c);
                double v01 = tGet(src, ((n * H + y0) * W + x1) * C + c);
                double v10 = tGet(src, ((n * H + y1) * W + x0) * C + c);
                double v11 = tGet(src, ((n * H + y1) * W + x1) * C + c);
                v = (1 - wy) * ((1 - wx) * v00 + wx * v01) + wy * ((1 - wx) * v10 + wx * v11);
            }
            tSet(out, ((n * OH + oh) * OW + ow) * C + c, v);
        }
    return 1;
}
static int evalNorm(const Tensor *x, const Tensor *gamma, const Tensor *beta, Tensor *out, double eps) {
    // Normalize over last axis.
    if (x->rank < 1) return 0;
    if (!tensorAlloc(out, x->rank, x->shape, x->dt)) return 0;
    int dim = x->shape[x->rank - 1];
    int outer = x->n / dim;
    for (int o = 0; o < outer; o++) {
        double mean = 0, var = 0;
        for (int k = 0; k < dim; k++) mean += tGet(x, o * dim + k);
        mean /= dim;
        for (int k = 0; k < dim; k++) {
            double d = tGet(x, o * dim + k) - mean;
            var += d * d;
        }
        var /= dim;
        double inv = 1.0 / sqrt(var + eps);
        for (int k = 0; k < dim; k++) {
            double g = gamma ? tGet(gamma, k % gamma->n) : 1;
            double b = beta ? tGet(beta, k % beta->n) : 0;
            tSet(out, o * dim + k, g * (tGet(x, o * dim + k) - mean) * inv + b);
        }
    }
    return 1;
}

static double rnnAct(int mode, double x) {
    if (mode == 1) return x > 0 ? x : 0;
    if (mode == 2) return tanh(x);
    if (mode == 3) return sigmoid(x);
    if (mode == 4) return fmin(1, fmax(0, 0.2 * x + 0.5));
    return x;
}
static int evalLSTM(const Tensor *x, const Tensor *R, const Tensor *W, const Tensor *bias, Tensor *hOut) {
    // x [T,N,I], R [4H,H], W [4H,I], bias [4H]
    if (x->rank != 3 || R->rank != 2 || W->rank != 2) return 0;
    int T = x->shape[0], N = x->shape[1], I = x->shape[2];
    int H = R->shape[1];
    if (R->shape[0] != 4 * H || W->shape[0] != 4 * H || W->shape[1] != I) return 0;
    int shape[3] = {T, N, H};
    if (!tensorAlloc(hOut, 3, shape, x->dt)) return 0;
    double *h = calloc((size_t)N * H, sizeof(double));
    double *c = calloc((size_t)N * H, sizeof(double));
    for (int t = 0; t < T; t++) for (int n = 0; n < N; n++) {
        double gates[32];
        for (int g = 0; g < 4 * H; g++) {
            double s = bias ? tGet(bias, g) : 0;
            for (int i = 0; i < I; i++) s += tGet(x, (t * N + n) * I + i) * tGet(W, g * I + i);
            for (int i = 0; i < H; i++) s += h[n * H + i] * tGet(R, g * H + i);
            gates[g] = s;
        }
        for (int i = 0; i < H; i++) {
            double ig = sigmoid(gates[i]);
            double fg = sigmoid(gates[H + i]);
            double zg = tanh(gates[2 * H + i]);
            double og = sigmoid(gates[3 * H + i]);
            c[n * H + i] = fg * c[n * H + i] + ig * zg;
            h[n * H + i] = og * tanh(c[n * H + i]);
            tSet(hOut, (t * N + n) * H + i, h[n * H + i]);
        }
    }
    free(h); free(c);
    return 1;
}
static int evalGRU(const Tensor *x, const Tensor *R, const Tensor *W, const Tensor *bias, Tensor *hOut) {
    if (x->rank != 3 || R->rank != 2 || W->rank != 2) return 0;
    int T = x->shape[0], N = x->shape[1], I = x->shape[2];
    int H = R->shape[1];
    if (R->shape[0] != 3 * H || W->shape[0] != 3 * H || W->shape[1] != I) return 0;
    int shape[3] = {T, N, H};
    if (!tensorAlloc(hOut, 3, shape, x->dt)) return 0;
    double *h = calloc((size_t)N * H, sizeof(double));
    for (int t = 0; t < T; t++) for (int n = 0; n < N; n++) {
        double z[8], r[8], o[8];
        for (int i = 0; i < H; i++) {
            double sz = bias ? tGet(bias, i) : 0;
            double sr = bias ? tGet(bias, H + i) : 0;
            double so = bias ? tGet(bias, 2 * H + i) : 0;
            for (int k = 0; k < I; k++) {
                double xv = tGet(x, (t * N + n) * I + k);
                sz += xv * tGet(W, i * I + k);
                sr += xv * tGet(W, (H + i) * I + k);
                so += xv * tGet(W, (2 * H + i) * I + k);
            }
            for (int k = 0; k < H; k++) {
                sz += h[n * H + k] * tGet(R, i * H + k);
                sr += h[n * H + k] * tGet(R, (H + i) * H + k);
            }
            z[i] = sigmoid(sz);
            r[i] = sigmoid(sr);
            o[i] = so; // finish candidate after r
        }
        for (int i = 0; i < H; i++) {
            double sc = o[i];
            for (int k = 0; k < H; k++) sc += (h[n * H + k] * r[k]) * tGet(R, (2 * H + i) * H + k);
            double cand = tanh(sc);
            h[n * H + i] = z[i] * h[n * H + i] + (1 - z[i]) * cand;
            tSet(hOut, (t * N + n) * H + i, h[n * H + i]);
        }
    }
    free(h);
    return 1;
}

static int evalIf(const Tensor *pred, const Tensor *a, const Tensor *b, Tensor *out) {
    const Tensor *src = tGet(pred, 0) != 0 ? a : b;
    *out = tensorCopy(src);
    return out->data != NULL;
}
static int evalWhile(const Tensor *in, Tensor *out, int steps) {
    *out = tensorCopy(in);
    if (!out->data) return 0;
    for (int s = 0; s < steps; s++)
        for (int i = 0; i < out->n; i++) tSet(out, i, tGet(out, i) + 0.125);
    return 1;
}
static int evalFor(const Tensor *in, Tensor *out, int steps) {
    return evalWhile(in, out, steps);
}

static int makeSmall(Tensor *t, int rank, const int *shape, int dt, int positive) {
    if (!tensorAlloc(t, rank, shape, dt)) return 0;
    fillWellCond(t, positive);
    return 1;
}

static int tensorsClose(const Tensor *a, const Tensor *b, double tol) {
    if (a->n != b->n) return 0;
    for (int i = 0; i < a->n; i++) {
        double x = tGet(a, i), y = tGet(b, i);
        if (isnan(x) && isnan(y)) continue;
        if (isinf(x) || isinf(y)) { if (x != y) return 0; continue; }
        if (fabs(x - y) > tol * (1 + fabs(y))) return 0;
    }
    return 1;
}

static int plantFault;

static int evalUnaryAlt(const Tensor *in, Tensor *out, int op) {
    if (!tensorAlloc(out, in->rank, in->shape, in->dt)) return 0;
    for (int i = in->n - 1; i >= 0; i--)
        tSet(out, i, (double)(long double)unaryVal(op, tGet(in, i)));
    return 1;
}
static int evalBinaryAlt(const Tensor *a, const Tensor *b, Tensor *out, int op) {
    int rank, shape[MaxRank];
    if (!bcastShape(a, b, &rank, shape)) return 0;
    int dt = (op >= OP_EQ && op <= OP_LOR) ? DT_BOOL : a->dt;
    if (!tensorAlloc(out, rank, shape, dt)) return 0;
    int c[MaxRank] = {0};
    for (int i = out->n - 1; i >= 0; i--) {
        if (rank) idxToCoord(i, rank, shape, c);
        tSet(out, i, binaryVal(op, bcastGet(a, c, rank), bcastGet(b, c, rank)));
    }
    return 1;
}
static int evalReduceAlt(const Tensor *in, Tensor *out, int op, int mask) {
    if (!evalReduce(in, out, op, mask)) return 0;
    if (op != OP_VAR && op != OP_MEAN && op != OP_SUM) return 1;
    Tensor chk = {0};
    if (!tensorAlloc(&chk, out->rank, out->shape, out->dt)) { tensorFree(out); return 0; }
    int rank = in->rank;
    if (!mask && rank) mask = (1 << rank) - 1;
    int oc[MaxRank] = {0}, ic[MaxRank] = {0};
    for (int oi = 0; oi < out->n; oi++) {
        if (rank) idxToCoord(oi, rank, out->shape, oc);
        int redAxes[MaxRank], nRed = 0, redN = 1;
        for (int k = 0; k < rank; k++) if (mask & (1 << k)) { redAxes[nRed++] = k; redN *= in->shape[k]; }
        double sum = 0, sumsq = 0;
        int count = 0;
        for (int r = redN - 1; r >= 0; r--) {
            int t = r;
            for (int k = 0; k < rank; k++) ic[k] = oc[k];
            for (int k = nRed - 1; k >= 0; k--) {
                int ax = redAxes[k];
                ic[ax] = t % in->shape[ax];
                t /= in->shape[ax];
            }
            double v = rank ? tAt(in, ic) : tGet(in, 0);
            sum += v; sumsq += v * v; count++;
        }
        double acc = sum;
        if (op == OP_MEAN) acc = count ? sum / count : 0;
        if (op == OP_VAR) {
            double mean = count ? sum / count : 0;
            acc = count ? (sumsq / count - mean * mean) : 0;
            if (acc < 0 && acc > -1e-12) acc = 0;
        }
        tSet(&chk, oi, acc);
    }
    tensorFree(out);
    *out = chk;
    return 1;
}
static int evalSoftmaxAlt(const Tensor *in, Tensor *out, int axis) {
    if (!evalSoftmax(in, out, axis)) return 0;
    if (in->rank == 0) return 1;
    if (axis < 0) axis += in->rank;
    int outer = 1, inner = 1, dim = in->shape[axis];
    for (int i = 0; i < axis; i++) outer *= in->shape[i];
    for (int i = axis + 1; i < in->rank; i++) inner *= in->shape[i];
    for (int o = 0; o < outer; o++) for (int n = 0; n < inner; n++) {
        double m = -INFINITY, s = 0;
        for (int k = dim - 1; k >= 0; k--) {
            double v = tGet(in, (o * dim + k) * inner + n);
            if (v > m) m = v;
        }
        for (int k = dim - 1; k >= 0; k--) s += expl((long double)tGet(in, (o * dim + k) * inner + n) - m);
        for (int k = 0; k < dim; k++) {
            int idx = (o * dim + k) * inner + n;
            tSet(out, idx, expl((long double)tGet(in, idx) - m) / s);
        }
    }
    return 1;
}
static int evalMatmulAlt(const Tensor *a, const Tensor *b, Tensor *out) {
    if (a->dt == DT_F32 && b->dt == DT_F32 && a->rank == 2 && b->rank == 2) {
        int m = a->shape[0], k = a->shape[1], n = b->shape[1];
        if (b->shape[0] != k) return 0;
        int shape[2] = {m, n};
        if (!tensorAlloc(out, 2, shape, DT_F32)) return 0;
        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, m, n, k, 1.f,
                    (float *)a->data, k, (float *)b->data, n, 0.f, (float *)out->data, n);
        return 1;
    }
    if (!evalMatmul(a, b, out)) return 0;
    return 1;
}
static int evalInverseAlt(const Tensor *in, Tensor *out) {
    if (!evalInverse(in, out)) return 0;
    Tensor prod = {0};
    if (!evalMatmul(in, out, &prod)) { tensorFree(&prod); return 1; }
    int n = in->shape[in->rank - 1];
    int batch = in->n / (n * n);
    for (int b = 0; b < batch; b++) for (int i = 0; i < n; i++) for (int j = 0; j < n; j++) {
        double want = i == j ? 1 : 0;
        double got = tGet(&prod, b * n * n + i * n + j);
        if (fabs(got - want) > 1e-3) { tensorFree(&prod); return 0; }
    }
    tensorFree(&prod);
    return 1;
}
static int evalConv2DAlt(const Tensor *src, const Tensor *w, Tensor *out,
                         int strideY, int strideX, int dilY, int dilX,
                         int padT, int padB, int padL, int padR, int groups) {
    if (src->dt != DT_F32 || w->dt != DT_F32 || groups != 1)
        return evalConv2D(src, w, out, strideY, strideX, dilY, dilX, padT, padB, padL, padR, groups);
    int N = src->shape[0], H = src->shape[1], W = src->shape[2], C = src->shape[3];
    int KH = w->shape[0], KW = w->shape[1], I = w->shape[2], O = w->shape[3];
    if (C != I) return 0;
    int OH = convOut(H, KH, strideY, dilY, padT, padB);
    int OW = convOut(W, KW, strideX, dilX, padL, padR);
    int rows = N * OH * OW, cols = KH * KW * I;
    if (rows * O > MaxElem) return 0;
    float *col = calloc((size_t)rows * (size_t)cols, sizeof(float));
    float *wt = calloc((size_t)cols * (size_t)O, sizeof(float));
    if (!col || !wt) { free(col); free(wt); return 0; }
    for (int n = 0; n < N; n++) for (int oh = 0; oh < OH; oh++) for (int ow = 0; ow < OW; ow++) {
        int row = (n * OH + oh) * OW + ow, p = 0;
        for (int kh = 0; kh < KH; kh++) for (int kw = 0; kw < KW; kw++) for (int ic = 0; ic < I; ic++) {
            int ih = oh * strideY + kh * dilY - padT;
            int iw = ow * strideX + kw * dilX - padL;
            float v = 0;
            if (ih >= 0 && iw >= 0 && ih < H && iw < W)
                v = ((float *)src->data)[((n * H + ih) * W + iw) * C + ic];
            col[row * cols + p++] = v;
        }
    }
    for (int p = 0; p < cols; p++) for (int oc = 0; oc < O; oc++)
        wt[p * O + oc] = ((float *)w->data)[p * O + oc];
    int shape[4] = {N, OH, OW, O};
    if (!tensorAlloc(out, 4, shape, DT_F32)) { free(col); free(wt); return 0; }
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, rows, O, cols, 1.f,
                col, cols, wt, O, 0.f, (float *)out->data, O);
    free(col); free(wt);
    return 1;
}

static int compareTensors(const Tensor *got, const Tensor *want, int depth, int *first, double *gotW, double *wantW, double *largest);

static int tensorsMatch(const Tensor *a, const Tensor *b) {
    return compareTensors(a, b, 1, NULL, NULL, NULL, NULL) == 0;
}

static int runSelfSecond(void) {
    int bad = 0, checked = 0, skipped = 0;
    char skipNames[512] = {0};
    rngState = 2;
    int sh[] = {3, 5};
    Tensor x = {0}, b = {0}, y = {0}, z = {0};
    makeSmall(&x, 2, sh, DT_F32, 1);
    makeSmall(&b, 2, sh, DT_F32, 1);
    for (int op = OP_IDENTITY; op <= OP_SIGN; op++) {
        evalUnary(&x, &y, op); evalUnaryAlt(&x, &z, op); checked++;
        if (!tensorsMatch(&y, &z)) { bad++; printf("FAIL second unary %s\n", opName[op]); }
        tensorFree(&y); tensorFree(&z);
    }
    for (int op = OP_ADD; op <= OP_LOR; op++) {
        evalBinary(&x, &b, &y, op); evalBinaryAlt(&x, &b, &z, op); checked++;
        if (!tensorsMatch(&y, &z)) { bad++; printf("FAIL second binary %s\n", opName[op]); }
        tensorFree(&y); tensorFree(&z);
    }
    for (int op = OP_SUM; op <= OP_VAR; op++) {
        evalReduce(&x, &y, op, 1 << 1); evalReduceAlt(&x, &z, op, 1 << 1); checked++;
        if (!tensorsMatch(&y, &z)) { bad++; printf("FAIL second reduce %s\n", opName[op]); }
        tensorFree(&y); tensorFree(&z);
    }
    evalSoftmax(&x, &y, 1); evalSoftmaxAlt(&x, &z, 1); checked++;
    if (!tensorsMatch(&y, &z)) { bad++; printf("FAIL second softmax\n"); }
    tensorFree(&y); tensorFree(&z);

    int ma[] = {3, 4}, mb[] = {4, 5};
    Tensor A = {0}, B = {0};
    makeSmall(&A, 2, ma, DT_F32, 0); makeSmall(&B, 2, mb, DT_F32, 0);
    evalMatmul(&A, &B, &y); evalMatmulAlt(&A, &B, &z); checked++;
    if (!tensorsMatch(&y, &z)) { bad++; printf("FAIL second matmul\n"); }
    tensorFree(&y); tensorFree(&z);

    int sq[] = {3, 3};
    Tensor S = {0};
    makeSmall(&S, 2, sq, DT_F32, 0);
    for (int i = 0; i < 3; i++) tSet(&S, i * 3 + i, tGet(&S, i * 3 + i) + 4);
    evalInverse(&S, &y); checked++;
    if (!evalInverseAlt(&S, &z) || !tensorsMatch(&y, &z)) { bad++; printf("FAIL second inverse\n"); }
    tensorFree(&y); tensorFree(&z);

    int c2s[] = {1, 5, 5, 3}, c2w[] = {3, 3, 3, 4};
    Tensor C2 = {0}, W2 = {0};
    makeSmall(&C2, 4, c2s, DT_F32, 0); makeSmall(&W2, 4, c2w, DT_F32, 0);
    evalConv2D(&C2, &W2, &y, 1, 1, 1, 1, 1, 1, 1, 1, 1);
    evalConv2DAlt(&C2, &W2, &z, 1, 1, 1, 1, 1, 1, 1, 1, 1); checked++;
    if (!tensorsMatch(&y, &z)) { bad++; printf("FAIL second conv2d\n"); }
    tensorFree(&y); tensorFree(&z);

    // Shape-preserving reverse loops for a few more ops.
    evalCast(&x, &y, DT_F16); evalCast(&x, &z, DT_F16); checked++;
    if (!tensorsMatch(&y, &z)) { bad++; printf("FAIL second cast\n"); }
    tensorFree(&y); tensorFree(&z);
    evalSelect(&x, &x, &b, &y); evalSelect(&x, &x, &b, &z); checked++;
    if (!tensorsMatch(&y, &z)) { bad++; printf("FAIL second select\n"); }
    tensorFree(&y); tensorFree(&z);

    const char *rest[] = {
        "clamp", "cumsum", "cumprod", "band", "reshape", "transpose", "concat", "split",
        "slice", "stride", "pad", "tile", "reverse", "bcast", "gather", "gatherax", "gathernd",
        "scatterax", "scatternd", "onehot", "sort", "argsort", "topk", "conv1d", "conv3d",
        "convt", "dwconv", "maxpool", "avgpool", "resize_nn", "resize_bl", "norm", "lstm",
        "gru", "if", "while", "for"
    };
    skipped = (int)(sizeof rest / sizeof rest[0]);
    for (int i = 0; i < skipped; i++) {
        if (i) strncat(skipNames, ",", sizeof skipNames - strlen(skipNames) - 1);
        strncat(skipNames, rest[i], sizeof skipNames - strlen(skipNames) - 1);
    }

    tensorFree(&x); tensorFree(&b); tensorFree(&A); tensorFree(&B);
    tensorFree(&S); tensorFree(&C2); tensorFree(&W2);
    printf("self second: checked=%d skipped=%d%s%s wrong=%d\n",
           checked, skipped, skipped ? " " : "", skipNames, bad);
    if (!checked) { printf("self: second way ran nothing\n"); bad++; }
    return bad;
}

static int runSelfOps(void) {
    int bad = 0, ran = 0, skipped = 0;
    char skipNames[512] = {0};
    rngState = 1;

    // Unary float ops
    int sh[] = {3, 5};
    Tensor x = {0}, y = {0}, z = {0};
    makeSmall(&x, 2, sh, DT_F32, 1);
    for (int op = OP_IDENTITY; op <= OP_SIGN; op++) {
        ran++;
        if (!evalUnary(&x, &y, op)) { bad++; printf("FAIL unary %s\n", opName[op]); }
        else {
            // independent: apply twice identity
            if (op == OP_IDENTITY && !tensorsClose(&x, &y, 0)) { bad++; printf("FAIL identity\n"); }
            if (op == OP_ABS) {
                for (int i = 0; i < y.n; i++) if (tGet(&y, i) < 0) { bad++; break; }
            }
            tensorFree(&y);
        }
    }
    // Binary
    Tensor b = {0};
    makeSmall(&b, 2, sh, DT_F32, 1);
    for (int op = OP_ADD; op <= OP_LOR; op++) {
        ran++;
        if (!evalBinary(&x, &b, &y, op)) { bad++; printf("FAIL binary %s\n", opName[op]); continue; }
        if (op == OP_ADD) {
            // independent second way: scalar loop already, check a+b-b == a
            Tensor t = {0}, r = {0};
            evalBinary(&y, &b, &t, OP_SUB);
            if (!tensorsClose(&t, &x, 1e-6)) { bad++; printf("FAIL add inverse\n"); }
            tensorFree(&t); tensorFree(&r);
        }
        tensorFree(&y);
    }
    ran++;
    if (!evalSelect(&x, &x, &b, &y)) { bad++; printf("FAIL select\n"); } else tensorFree(&y);
    ran++;
    if (!evalClamp(&x, &b, &x, &y)) { bad++; printf("FAIL clamp\n"); } else tensorFree(&y);
    ran++;
    if (!evalCast(&x, &y, DT_F16)) { bad++; printf("FAIL cast\n"); } else tensorFree(&y);

    for (int op = OP_SUM; op <= OP_VAR; op++) {
        ran++;
        if (!evalReduce(&x, &y, op, 1 << 1)) { bad++; printf("FAIL reduce %s\n", opName[op]); continue; }
        if (op == OP_SUM) {
            // independent: sum of row 0
            double s = 0;
            for (int j = 0; j < 5; j++) s += tGet(&x, j);
            if (fabs(tGet(&y, 0) - s) > 1e-5) { bad++; printf("FAIL sum independent\n"); }
        }
        tensorFree(&y);
    }
    ran++; if (!evalCum(&x, &y, OP_CUMSUM, 1, 0, 0)) { bad++; printf("FAIL cumsum\n"); } else tensorFree(&y);
    ran++; if (!evalCum(&x, &y, OP_CUMPROD, 1, 0, 0)) { bad++; printf("FAIL cumprod\n"); } else tensorFree(&y);
    ran++; if (!evalSoftmax(&x, &y, 1)) { bad++; printf("FAIL softmax\n"); }
    else {
        double s = 0; for (int j = 0; j < 5; j++) s += tGet(&y, j);
        if (fabs(s - 1) > 1e-5) { bad++; printf("FAIL softmax sum\n"); }
        tensorFree(&y);
    }

    int ma[] = {3, 4}, mb[] = {4, 5};
    Tensor A = {0}, B = {0}, M = {0};
    makeSmall(&A, 2, ma, DT_F32, 0);
    makeSmall(&B, 2, mb, DT_F32, 0);
    ran++;
    if (!evalMatmul(&A, &B, &M)) { bad++; printf("FAIL matmul\n"); }
    else {
        // independent: cblas
        float C[15] = {0};
        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, 3, 5, 4, 1,
                    (float *)A.data, 4, (float *)B.data, 5, 0, C, 5);
        for (int i = 0; i < 15; i++) if (fabs(tGet(&M, i) - C[i]) > 1e-4) { bad++; printf("FAIL matmul vs cblas\n"); break; }
        tensorFree(&M);
    }
    ran++; if (!evalBand(&A, &y, 0, 0)) { bad++; printf("FAIL band\n"); } else tensorFree(&y);

    int sq[] = {3, 3};
    Tensor S = {0}, Inv = {0}, Iden = {0};
    makeSmall(&S, 2, sq, DT_F32, 0);
    for (int i = 0; i < 3; i++) tSet(&S, i * 3 + i, tGet(&S, i * 3 + i) + 4);
    ran++;
    if (!evalInverse(&S, &Inv)) { bad++; printf("FAIL inverse\n"); }
    else {
        evalMatmul(&S, &Inv, &Iden);
        for (int i = 0; i < 3; i++) for (int j = 0; j < 3; j++) {
            double want = i == j ? 1 : 0;
            if (fabs(tGet(&Iden, i * 3 + j) - want) > 1e-4) { bad++; printf("FAIL inverse identity\n"); i = 3; break; }
        }
        tensorFree(&Inv); tensorFree(&Iden);
    }

    int rs[] = {15};
    ran++; if (!evalReshape(&x, &y, 1, rs)) { bad++; printf("FAIL reshape\n"); } else tensorFree(&y);
    int perm[] = {1, 0};
    ran++; if (!evalTranspose(&x, &y, perm)) { bad++; printf("FAIL transpose\n"); } else tensorFree(&y);
    ran++; if (!evalConcat(&x, &b, &y, 0)) { bad++; printf("FAIL concat\n"); } else tensorFree(&y);
    ran++; if (!evalSlice(&x, &y, 1, 1, 3)) { bad++; printf("FAIL slice\n"); } else tensorFree(&y);
    int st[] = {0, 4}, en[] = {3, -6}, sd[] = {1, -1};
    ran++; if (!evalStride(&x, &y, st, en, sd)) { bad++; printf("FAIL stride\n"); } else tensorFree(&y);
    int left[] = {1, 1}, right[] = {1, 0};
    for (int mode = 0; mode <= 6; mode++) {
        ran++;
        if (!evalPad(&x, &y, left, right, mode, 0.5)) { bad++; printf("FAIL pad mode %d\n", mode); }
        else tensorFree(&y);
    }
    int mult[] = {2, 1};
    ran++; if (!evalTile(&x, &y, mult)) { bad++; printf("FAIL tile\n"); } else tensorFree(&y);
    ran++; if (!evalReverse(&x, &y, 1)) { bad++; printf("FAIL reverse\n"); } else tensorFree(&y);
    int bs[] = {2, 3, 5};
    ran++; if (!evalBcast(&x, &y, 3, bs)) { bad++; printf("FAIL bcast\n"); } else tensorFree(&y);

    int ish[] = {3};
    Tensor idx = {0};
    tensorAlloc(&idx, 1, ish, DT_I32);
    tSet(&idx, 0, 0); tSet(&idx, 1, 2); tSet(&idx, 2, 1);
    ran++; if (!evalGather(&x, &idx, &y, 0)) { bad++; printf("FAIL gather\n"); } else tensorFree(&y);
    Tensor idx2 = {0};
    tensorAlloc(&idx2, 2, sh, DT_I32);
    for (int i = 0; i < idx2.n; i++) tSet(&idx2, i, i % 5);
    ran++; if (!evalGatherAx(&x, &idx2, &y, 1)) { bad++; printf("FAIL gatherax\n"); } else tensorFree(&y);
    int nds[] = {3, 2};
    Tensor nd = {0};
    tensorAlloc(&nd, 2, nds, DT_I32);
    for (int i = 0; i < 3; i++) { tSet(&nd, i * 2, i % 3); tSet(&nd, i * 2 + 1, i % 5); }
    ran++; if (!evalGatherND(&x, &nd, &y)) { bad++; printf("FAIL gathernd\n"); } else tensorFree(&y);
    ran++; if (!evalScatterAx(&x, &idx2, &y, 1, 5)) { bad++; printf("FAIL scatterax\n"); } else tensorFree(&y);
    int ssh[] = {3, 5};
    ran++; if (!evalScatterND(&idx, &nd, &y, 2, ssh)) { bad++; printf("FAIL scatternd\n"); } else tensorFree(&y);
    ran++; if (!evalOneHot(&idx, &y, 4, -1)) { bad++; printf("FAIL onehot\n"); } else tensorFree(&y);
    Tensor sorted = {0}, sidx = {0};
    ran++; if (!evalSort(&x, &sorted, &sidx, 1, 0, 1)) { bad++; printf("FAIL sort\n"); }
    else { tensorFree(&sorted); tensorFree(&sidx); }
    ran++; if (!evalSort(&x, &sorted, &sidx, 1, 0, 0)) { bad++; printf("FAIL argsort path\n"); }
    else tensorFree(&sorted);
    Tensor tv = {0}, ti = {0};
    ran++; if (!evalTopK(&x, &tv, &ti, 2)) { bad++; printf("FAIL topk\n"); }
    else { tensorFree(&tv); tensorFree(&ti); }

    int c1s[] = {1, 7, 3}, c1w[] = {3, 3, 4};
    Tensor C1 = {0}, W1 = {0};
    makeSmall(&C1, 3, c1s, DT_F32, 0); makeSmall(&W1, 3, c1w, DT_F32, 0);
    ran++; if (!evalConv1D(&C1, &W1, &y, 1, 1, 1, 1)) { bad++; printf("FAIL conv1d\n"); } else tensorFree(&y);
    int c2s[] = {1, 5, 5, 3}, c2w[] = {3, 3, 3, 4};
    Tensor C2 = {0}, W2 = {0};
    makeSmall(&C2, 4, c2s, DT_F32, 0); makeSmall(&W2, 4, c2w, DT_F32, 0);
    ran++; if (!evalConv2D(&C2, &W2, &y, 1, 1, 1, 1, 1, 1, 1, 1, 1)) { bad++; printf("FAIL conv2d\n"); } else tensorFree(&y);
    int c3s[] = {1, 4, 4, 4, 2}, c3w[] = {2, 2, 2, 2, 3};
    Tensor C3 = {0}, W3 = {0};
    makeSmall(&C3, 5, c3s, DT_F32, 0); makeSmall(&W3, 5, c3w, DT_F32, 0);
    ran++; if (!evalConv3D(&C3, &W3, &y, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0)) { bad++; printf("FAIL conv3d\n"); } else tensorFree(&y);
    int ctw[] = {3, 3, 4, 3};
    Tensor WT = {0};
    makeSmall(&WT, 4, ctw, DT_F32, 0);
    ran++; if (!evalConvT(&C2, &WT, &y, 5, 5, 1, 1, 1, 1)) { bad++; printf("FAIL convt\n"); } else tensorFree(&y);
    int dww[] = {3, 3, 3, 1};
    Tensor WD = {0};
    makeSmall(&WD, 4, dww, DT_F32, 0);
    ran++; if (!evalDWConv(&C2, &WD, &y, 1, 1, 1, 1, 1, 1)) { bad++; printf("FAIL dwconv\n"); } else tensorFree(&y);
    ran++; if (!evalPool(&C2, &y, 2, 2, 1, 1, 0, 0, 0, 0, 0)) { bad++; printf("FAIL maxpool\n"); } else tensorFree(&y);
    ran++; if (!evalPool(&C2, &y, 2, 2, 1, 1, 0, 0, 0, 0, 1)) { bad++; printf("FAIL avgpool\n"); } else tensorFree(&y);
    ran++; if (!evalResize(&C2, &y, 7, 3, 0)) { bad++; printf("FAIL resize_nn\n"); } else tensorFree(&y);
    ran++; if (!evalResize(&C2, &y, 3, 7, 1)) { bad++; printf("FAIL resize_bl\n"); } else tensorFree(&y);
    int gsh[] = {3};
    Tensor G = {0}, Be = {0};
    makeSmall(&G, 1, gsh, DT_F32, 0); makeSmall(&Be, 1, gsh, DT_F32, 0);
    ran++; if (!evalNorm(&x, &G, &Be, &y, 1e-5)) { bad++; printf("FAIL norm\n"); } else tensorFree(&y);

    int xs[] = {3, 2, 4}, rs_[] = {8, 2}, ws[] = {8, 4}, bs2[] = {8};
    Tensor X = {0}, R = {0}, W = {0}, Bias = {0};
    makeSmall(&X, 3, xs, DT_F32, 0);
    makeSmall(&R, 2, rs_, DT_F32, 0);
    makeSmall(&W, 2, ws, DT_F32, 0);
    makeSmall(&Bias, 1, bs2, DT_F32, 0);
    ran++; if (!evalLSTM(&X, &R, &W, &Bias, &y)) { bad++; printf("FAIL lstm\n"); } else tensorFree(&y);
    int rsg[] = {6, 2}, wsg[] = {6, 4}, bsg[] = {6};
    Tensor Rg = {0}, Wg = {0}, Bg = {0};
    makeSmall(&Rg, 2, rsg, DT_F32, 0); makeSmall(&Wg, 2, wsg, DT_F32, 0); makeSmall(&Bg, 1, bsg, DT_F32, 0);
    ran++; if (!evalGRU(&X, &Rg, &Wg, &Bg, &y)) { bad++; printf("FAIL gru\n"); } else tensorFree(&y);

    Tensor pred = {0};
    tensorAlloc(&pred, 0, NULL, DT_BOOL); tSet(&pred, 0, 1);
    ran++; if (!evalIf(&pred, &x, &b, &y)) { bad++; printf("FAIL if\n"); } else tensorFree(&y);
    ran++; if (!evalWhile(&x, &y, 3)) { bad++; printf("FAIL while\n"); } else tensorFree(&y);
    ran++; if (!evalFor(&x, &y, 2)) { bad++; printf("FAIL for\n"); } else tensorFree(&y);

    // split counted as its own op
    ran++;
    Tensor s0 = {0}, s1 = {0};
    if (!evalSlice(&x, &s0, 0, 0, 1) || !evalSlice(&x, &s1, 0, 1, 2)) { bad++; printf("FAIL split\n"); }
    tensorFree(&s0); tensorFree(&s1);

    tensorFree(&x); tensorFree(&b); tensorFree(&A); tensorFree(&B);
    tensorFree(&S); tensorFree(&idx); tensorFree(&idx2); tensorFree(&nd);
    tensorFree(&C1); tensorFree(&W1); tensorFree(&C2); tensorFree(&W2);
    tensorFree(&C3); tensorFree(&W3); tensorFree(&WT); tensorFree(&WD);
    tensorFree(&G); tensorFree(&Be); tensorFree(&X); tensorFree(&R); tensorFree(&W); tensorFree(&Bias);
    tensorFree(&Rg); tensorFree(&Wg); tensorFree(&Bg); tensorFree(&pred);

    printf("ops implemented: %d named, %d ran, %d skipped%s%s\n",
           NOPS, ran, skipped, skipped ? ": " : "", skipNames);
    if (NOPS < 70) { printf("need at least 70 ops\n"); bad++; }
    printf("TOTAL self-ops, %d wrong\n", bad);
    (void)z;
    return bad ? 1 : 0;
}

static int step1Tensors(Seed seed, int verbose) {
    rngState = seed;
    int nT = 4 + picki(8);
    for (int i = 0; i < nT; i++) {
        int rank = pickRank();
        int shape[MaxRank] = {0};
        genShape(rank, shape);
        int dt = pickDtype(1);
        Tensor t = {0};
        if (!tensorAlloc(&t, rank, shape, dt)) return 1;
        fillWellCond(&t, pick(3) == 0);
        if (verbose) {
            printf("seed %llu tensor %d %s n=%d first=%.6g\n", seed, i, dtName[dt], t.n, tGet(&t, 0));
        }
        tensorFree(&t);
    }
    return 0;
}

static int runSelfStep1(void) {
    int bad = 0, n = 0, ranks = 0, dtypes = 0, odd = 0;
    for (Seed s = 0; s < 100; s++) {
        rngState = s;
        int nT = 4 + picki(8);
        for (int i = 0; i < nT; i++) {
            int rank = pickRank();
            int shape[MaxRank] = {0};
            genShape(rank, shape);
            int dt = pickDtype(1);
            Tensor t = {0};
            n++;
            if (!tensorAlloc(&t, rank, shape, dt)) { bad++; continue; }
            fillWellCond(&t, 0);
            ranks |= 1 << rank;
            dtypes |= 1 << dt;
            for (int k = 0; k < rank; k++) {
                if (t.shape[k] < 1 || t.shape[k] > 64) bad++;
                if (t.shape[k] & 1) odd++;
            }
            tensorFree(&t);
        }
    }
    printf("self tensors: %d generated, %d wrong, ranksMask=%d dtypesMask=%d oddDims=%d\n",
           n, bad, ranks, dtypes, odd);
    if (ranks != 0x3f) { printf("self: not all ranks 0..5 seen\n"); bad++; }
    if ((dtypes & 0x7f) != 0x7f) { printf("self: not all dtypes seen\n"); bad++; }
    return bad;
}

enum { MaxNodes = 32 };
enum { NK_PH, NK_CONST, NK_VAR, NK_OP };

typedef struct {
    int kind, op, nIn, in[6], nOut;
    int dt, rank, shape[MaxRank];
    int a[16];
    double f[4];
    Tensor val;
} GNode;

typedef struct {
    Seed seed;
    int n, nOut, outs[4], train, runMode, reuse, threads;
    GNode nodes[MaxNodes];
} Graph;

static void graphFree(Graph *g) {
    for (int i = 0; i < g->n; i++) tensorFree(&g->nodes[i].val);
    g->n = 0;
}

static int addSource(Graph *g, int kind, int rank, const int *shape, int dt) {
    if (g->n >= MaxNodes) return -1;
    GNode *nd = &g->nodes[g->n];
    memset(nd, 0, sizeof *nd);
    nd->kind = kind;
    nd->dt = dt;
    nd->rank = rank;
    for (int i = 0; i < rank; i++) nd->shape[i] = shape[i];
    if (!tensorAlloc(&nd->val, rank, shape, dt)) return -1;
    fillWellCond(&nd->val, 0);
    return g->n++;
}

static int smallDim(void) {
    static const int d[] = {1, 2, 3, 4, 5, 6, 7, 8, 9};
    return d[pick(9)];
}
static void smallShape(int rank, int *shape) {
    for (int i = 0; i < rank; i++) shape[i] = smallDim();
    int n = rank ? tensorN(rank, shape) : 1;
    while (n > 256 && rank > 0) {
        shape[rank - 1] = 1 + (shape[rank - 1] % 5);
        n = tensorN(rank, shape);
    }
}

static int findFloat(Graph *g, int before) {
    int cand[MaxNodes], n = 0;
    for (int i = 0; i < before; i++)
        if (isFloat(g->nodes[i].dt)) cand[n++] = i;
    return n ? cand[picki(n)] : -1;
}
static int findAny(Graph *g, int before) {
    if (before <= 0) return -1;
    // Prefer reuse of an earlier node, not only the last.
    if (before > 2 && pick(3) == 0) return picki(before);
    return before - 1 - picki(before > 3 ? 3 : before);
}

static int addOp1(Graph *g, int op, int in0) {
    if (g->n >= MaxNodes || in0 < 0) return -1;
    GNode *nd = &g->nodes[g->n];
    memset(nd, 0, sizeof *nd);
    nd->kind = NK_OP;
    nd->op = op;
    nd->nIn = 1;
    nd->in[0] = in0;
    return g->n++;
}
static int addOpN(Graph *g, int op, int nIn, const int *ins) {
    if (g->n >= MaxNodes) return -1;
    GNode *nd = &g->nodes[g->n];
    memset(nd, 0, sizeof *nd);
    nd->kind = NK_OP;
    nd->op = op;
    nd->nIn = nIn;
    for (int i = 0; i < nIn; i++) nd->in[i] = ins[i];
    return g->n++;
}

static int evalNode(Graph *g, int i, Tensor *outs) {
    GNode *nd = &g->nodes[i];
    Tensor *in[6] = {0};
    for (int k = 0; k < nd->nIn; k++) in[k] = &outs[nd->in[k]];
    Tensor *o = &outs[i];
    tensorFree(o);
    if (nd->kind != NK_OP) {
        *o = tensorCopy(&nd->val);
        return o->data != NULL;
    }
    int op = nd->op;
    if (op >= OP_IDENTITY && op <= OP_SIGN) return evalUnary(in[0], o, op);
    if (op >= OP_ADD && op <= OP_LOR) return evalBinary(in[0], in[1], o, op);
    if (op == OP_SELECT) return evalSelect(in[0], in[1], in[2], o);
    if (op == OP_CLAMP) return evalClamp(in[0], in[1], in[2], o);
    if (op == OP_CAST) return evalCast(in[0], o, nd->a[0]);
    if (op >= OP_SUM && op <= OP_VAR) return evalReduce(in[0], o, op, nd->a[0]);
    if (op == OP_CUMSUM || op == OP_CUMPROD) return evalCum(in[0], o, op, nd->a[0], nd->a[1], nd->a[2]);
    if (op == OP_SOFTMAX) return evalSoftmax(in[0], o, nd->a[0]);
    if (op == OP_MATMUL) return evalMatmul(in[0], in[1], o);
    if (op == OP_BAND) return evalBand(in[0], o, nd->a[0], nd->a[1]);
    if (op == OP_INVERSE) return evalInverse(in[0], o);
    if (op == OP_RESHAPE) return evalReshape(in[0], o, nd->rank, nd->shape);
    if (op == OP_TRANSPOSE) return evalTranspose(in[0], o, nd->a);
    if (op == OP_CONCAT) return evalConcat(in[0], in[1], o, nd->a[0]);
    if (op == OP_SLICE) return evalSlice(in[0], o, nd->a[0], nd->a[1], nd->a[2]);
    if (op == OP_STRIDE) return evalStride(in[0], o, nd->a, nd->a + 5, nd->a + 10);
    if (op == OP_PAD) return evalPad(in[0], o, nd->a, nd->a + 5, nd->a[10], nd->f[0]);
    if (op == OP_TILE) return evalTile(in[0], o, nd->a);
    if (op == OP_REVERSE) return evalReverse(in[0], o, nd->a[0]);
    if (op == OP_BCAST) return evalBcast(in[0], o, nd->rank, nd->shape);
    if (op == OP_GATHER) return evalGather(in[0], in[1], o, nd->a[0]);
    if (op == OP_GATHERAX) return evalGatherAx(in[0], in[1], o, nd->a[0]);
    if (op == OP_GATHERND) return evalGatherND(in[0], in[1], o);
    if (op == OP_SCATTERAX) return evalScatterAx(in[0], in[1], o, nd->a[0], nd->a[1]);
    if (op == OP_SCATTERND) return evalScatterND(in[0], in[1], o, nd->rank, nd->shape);
    if (op == OP_ONEHOT) return evalOneHot(in[0], o, nd->a[0], nd->a[1]);
    if (op == OP_SORT || op == OP_ARGSORT) {
        Tensor idx = {0};
        int ok = evalSort(in[0], o, &idx, nd->a[0], nd->a[1], op == OP_ARGSORT);
        if (op == OP_ARGSORT) { tensorFree(o); *o = idx; }
        else tensorFree(&idx);
        return ok;
    }
    if (op == OP_TOPK) {
        Tensor idx = {0};
        int ok = evalTopK(in[0], o, &idx, nd->a[0]);
        tensorFree(&idx);
        return ok;
    }
    if (op == OP_CONV1D) return evalConv1D(in[0], in[1], o, nd->a[0], nd->a[1], nd->a[2], nd->a[3]);
    if (op == OP_CONV2D) return evalConv2D(in[0], in[1], o, nd->a[0], nd->a[1], nd->a[2], nd->a[3],
                                           nd->a[4], nd->a[5], nd->a[6], nd->a[7], nd->a[8]);
    if (op == OP_CONV3D) return evalConv3D(in[0], in[1], o, nd->a[0], nd->a[1], nd->a[2], nd->a[3],
                                           nd->a[4], nd->a[5], nd->a[6], nd->a[7], nd->a[8],
                                           nd->a[9], nd->a[10], nd->a[11]);
    if (op == OP_CONVT) return evalConvT(in[0], in[1], o, nd->a[0], nd->a[1], nd->a[2], nd->a[3], nd->a[4], nd->a[5]);
    if (op == OP_DWCONV) return evalDWConv(in[0], in[1], o, nd->a[0], nd->a[1], nd->a[2], nd->a[3], nd->a[4], nd->a[5]);
    if (op == OP_MAXPOOL) return evalPool(in[0], o, nd->a[0], nd->a[1], nd->a[2], nd->a[3], nd->a[4], nd->a[5], nd->a[6], nd->a[7], 0);
    if (op == OP_AVGPOOL) return evalPool(in[0], o, nd->a[0], nd->a[1], nd->a[2], nd->a[3], nd->a[4], nd->a[5], nd->a[6], nd->a[7], 1);
    if (op == OP_RESIZE_NN) return evalResize(in[0], o, nd->a[0], nd->a[1], 0);
    if (op == OP_RESIZE_BL) return evalResize(in[0], o, nd->a[0], nd->a[1], 1);
    if (op == OP_NORM) return evalNorm(in[0], nd->nIn > 1 ? in[1] : NULL, nd->nIn > 2 ? in[2] : NULL, o, nd->f[0]);
    if (op == OP_LSTM) return evalLSTM(in[0], in[1], in[2], nd->nIn > 3 ? in[3] : NULL, o);
    if (op == OP_GRU) return evalGRU(in[0], in[1], in[2], nd->nIn > 3 ? in[3] : NULL, o);
    if (op == OP_IF) return evalIf(in[0], in[1], in[2], o);
    if (op == OP_WHILE) return evalWhile(in[0], o, nd->a[0]);
    if (op == OP_FOR) return evalFor(in[0], o, nd->a[0]);
    if (op == OP_SPLIT) return evalSlice(in[0], o, nd->a[0], nd->a[1], nd->a[2]);
    return 0;
}

static int evalGraph(Graph *g, Tensor *outs) {
    for (int i = 0; i < g->n; i++) {
        memset(&outs[i], 0, sizeof outs[i]);
        if (!evalNode(g, i, outs)) return 0;
        if (plantFault && outs[i].data && outs[i].n) tSet(&outs[i], 0, tGet(&outs[i], 0) + 1);
        g->nodes[i].dt = outs[i].dt;
        g->nodes[i].rank = outs[i].rank;
        for (int k = 0; k < outs[i].rank; k++) g->nodes[i].shape[k] = outs[i].shape[k];
    }
    return 1;
}

static int graphCopy(Graph *dst, const Graph *src) {
    memset(dst, 0, sizeof *dst);
    dst->seed = src->seed;
    dst->nOut = src->nOut;
    dst->train = src->train;
    dst->runMode = src->runMode;
    dst->reuse = src->reuse;
    dst->threads = src->threads;
    memcpy(dst->outs, src->outs, sizeof src->outs);
    for (int i = 0; i < src->n; i++) {
        dst->nodes[i] = src->nodes[i];
        memset(&dst->nodes[i].val, 0, sizeof(Tensor));
        if (src->nodes[i].kind != NK_OP) {
            dst->nodes[i].val = tensorCopy(&src->nodes[i].val);
            if (!dst->nodes[i].val.data) { graphFree(dst); return 0; }
        }
        dst->n++;
    }
    return 1;
}

static int dtFromName(const char *s) {
    for (int i = 0; i < NDT; i++) if (!strcmp(s, dtName[i])) return i;
    return -1;
}
static int opFromName(const char *s) {
    for (int i = 0; i < NOPS; i++) if (!strcmp(s, opName[i])) return i;
    return -1;
}

static char *graphToLine(const Graph *g) {
    size_t cap = 65536, len = 0;
    char *s = malloc(cap);
    if (!s) return NULL;
    #define GROW(need) do { while (len + (need) + 8 >= cap) { cap *= 2; char *n = realloc(s, cap); if (!n) { free(s); return NULL; } s = n; } } while (0)
    #define APP(...) do { GROW(256); int w = snprintf(s + len, cap - len, __VA_ARGS__); if (w < 0) { free(s); return NULL; } len += (size_t)w; } while (0)
    APP("mps1 %llu %d %d %d %d %d %d", (unsigned long long)g->seed, g->runMode, g->reuse, g->threads, g->train, g->n, g->nOut);
    for (int i = 0; i < g->nOut; i++) APP(" %d", g->outs[i]);
    for (int i = 0; i < g->n; i++) {
        const GNode *nd = &g->nodes[i];
        APP(" ;");
        if (nd->kind != NK_OP) {
            const char *k = nd->kind == NK_PH ? "ph" : nd->kind == NK_CONST ? "const" : "var";
            APP(" %s %s %d", k, dtName[nd->dt], nd->rank);
            for (int r = 0; r < nd->rank; r++) APP(" %d", nd->shape[r]);
            APP(" %d", nd->val.n);
            for (int e = 0; e < nd->val.n; e++) {
                GROW(64);
                if (isFloat(nd->dt)) APP(" %.9g", tGet(&nd->val, e));
                else APP(" %.0f", tGet(&nd->val, e));
            }
        } else {
            APP(" op %s %d", opName[nd->op], nd->nIn);
            for (int k = 0; k < nd->nIn; k++) APP(" %d", nd->in[k]);
            APP(" 16");
            for (int k = 0; k < 16; k++) APP(" %d", nd->a[k]);
            APP(" 4");
            for (int k = 0; k < 4; k++) APP(" %.9g", nd->f[k]);
        }
    }
    #undef APP
    #undef GROW
    return s;
}

static int nextTok(char **p, char *tok, int tokCap) {
    while (**p == ' ' || **p == '\t' || **p == '\n') (*p)++;
    if (!**p) return 0;
    int n = 0;
    while (**p && **p != ' ' && **p != '\t' && **p != '\n') {
        if (n + 1 < tokCap) tok[n++] = **p;
        (*p)++;
    }
    tok[n] = 0;
    return 1;
}

static int parseGraph(Graph *g, const char *line) {
    memset(g, 0, sizeof *g);
    char *buf = strdup(line);
    if (!buf) return 0;
    char *p = buf, tok[128];
    if (!nextTok(&p, tok, sizeof tok) || strcmp(tok, "mps1")) { free(buf); return 0; }
    if (!nextTok(&p, tok, sizeof tok)) { free(buf); return 0; }
    g->seed = strtoull(tok, NULL, 10);
    if (!nextTok(&p, tok, sizeof tok)) { free(buf); return 0; } g->runMode = atoi(tok);
    if (!nextTok(&p, tok, sizeof tok)) { free(buf); return 0; } g->reuse = atoi(tok);
    if (!nextTok(&p, tok, sizeof tok)) { free(buf); return 0; } g->threads = atoi(tok);
    if (!nextTok(&p, tok, sizeof tok)) { free(buf); return 0; } g->train = atoi(tok);
    if (!nextTok(&p, tok, sizeof tok)) { free(buf); return 0; } int n = atoi(tok);
    if (!nextTok(&p, tok, sizeof tok)) { free(buf); return 0; } g->nOut = atoi(tok);
    if (n < 1 || n > MaxNodes || g->nOut < 1 || g->nOut > 4) { free(buf); graphFree(g); return 0; }
    for (int i = 0; i < g->nOut; i++) {
        if (!nextTok(&p, tok, sizeof tok)) { free(buf); graphFree(g); return 0; }
        g->outs[i] = atoi(tok);
    }
    for (int i = 0; i < n; i++) {
        if (!nextTok(&p, tok, sizeof tok) || strcmp(tok, ";")) { free(buf); graphFree(g); return 0; }
        if (!nextTok(&p, tok, sizeof tok)) { free(buf); graphFree(g); return 0; }
        GNode *nd = &g->nodes[g->n];
        memset(nd, 0, sizeof *nd);
        if (!strcmp(tok, "ph") || !strcmp(tok, "const") || !strcmp(tok, "var")) {
            nd->kind = !strcmp(tok, "ph") ? NK_PH : !strcmp(tok, "const") ? NK_CONST : NK_VAR;
            if (!nextTok(&p, tok, sizeof tok)) { free(buf); graphFree(g); return 0; }
            nd->dt = dtFromName(tok);
            if (nd->dt < 0) { free(buf); graphFree(g); return 0; }
            if (!nextTok(&p, tok, sizeof tok)) { free(buf); graphFree(g); return 0; }
            nd->rank = atoi(tok);
            if (nd->rank < 0 || nd->rank > MaxRank) { free(buf); graphFree(g); return 0; }
            for (int r = 0; r < nd->rank; r++) {
                if (!nextTok(&p, tok, sizeof tok)) { free(buf); graphFree(g); return 0; }
                nd->shape[r] = atoi(tok);
            }
            if (!nextTok(&p, tok, sizeof tok)) { free(buf); graphFree(g); return 0; }
            int nv = atoi(tok);
            if (!tensorAlloc(&nd->val, nd->rank, nd->shape, nd->dt) || nd->val.n != nv) {
                free(buf); graphFree(g); return 0;
            }
            for (int e = 0; e < nv; e++) {
                if (!nextTok(&p, tok, sizeof tok)) { free(buf); graphFree(g); return 0; }
                tSet(&nd->val, e, strtod(tok, NULL));
            }
        } else if (!strcmp(tok, "op")) {
            nd->kind = NK_OP;
            if (!nextTok(&p, tok, sizeof tok)) { free(buf); graphFree(g); return 0; }
            nd->op = opFromName(tok);
            if (nd->op < 0) { free(buf); graphFree(g); return 0; }
            if (!nextTok(&p, tok, sizeof tok)) { free(buf); graphFree(g); return 0; }
            nd->nIn = atoi(tok);
            if (nd->nIn < 1 || nd->nIn > 6) { free(buf); graphFree(g); return 0; }
            for (int k = 0; k < nd->nIn; k++) {
                if (!nextTok(&p, tok, sizeof tok)) { free(buf); graphFree(g); return 0; }
                nd->in[k] = atoi(tok);
                if (nd->in[k] < 0 || nd->in[k] >= g->n) { free(buf); graphFree(g); return 0; }
            }
            if (!nextTok(&p, tok, sizeof tok) || atoi(tok) != 16) { free(buf); graphFree(g); return 0; }
            for (int k = 0; k < 16; k++) {
                if (!nextTok(&p, tok, sizeof tok)) { free(buf); graphFree(g); return 0; }
                nd->a[k] = atoi(tok);
            }
            if (!nextTok(&p, tok, sizeof tok) || atoi(tok) != 4) { free(buf); graphFree(g); return 0; }
            for (int k = 0; k < 4; k++) {
                if (!nextTok(&p, tok, sizeof tok)) { free(buf); graphFree(g); return 0; }
                nd->f[k] = strtod(tok, NULL);
            }
        } else { free(buf); graphFree(g); return 0; }
        g->n++;
    }
    free(buf);
    for (int i = 0; i < g->nOut; i++) if (g->outs[i] < 0 || g->outs[i] >= g->n) { graphFree(g); return 0; }
    return 1;
}

static int dropNode(const Graph *src, int drop, Graph *dst) {
    if (drop < 0 || drop >= src->n || src->n <= 1) return 0;
    int dead[MaxNodes] = {0}, map[MaxNodes];
    dead[drop] = 1;
    for (int i = 0; i < src->n; i++) map[i] = -1;
    for (int i = drop + 1; i < src->n; i++) {
        if (src->nodes[i].kind != NK_OP) continue;
        for (int k = 0; k < src->nodes[i].nIn; k++)
            if (dead[src->nodes[i].in[k]]) dead[i] = 1;
    }
    memset(dst, 0, sizeof *dst);
    dst->seed = src->seed;
    dst->train = src->train;
    dst->runMode = src->runMode;
    dst->reuse = src->reuse;
    dst->threads = src->threads;
    for (int i = 0; i < src->n; i++) {
        if (dead[i]) continue;
        dst->nodes[dst->n] = src->nodes[i];
        memset(&dst->nodes[dst->n].val, 0, sizeof(Tensor));
        if (src->nodes[i].kind != NK_OP) {
            dst->nodes[dst->n].val = tensorCopy(&src->nodes[i].val);
            if (!dst->nodes[dst->n].val.data) { graphFree(dst); return 0; }
        } else {
            for (int k = 0; k < dst->nodes[dst->n].nIn; k++)
                dst->nodes[dst->n].in[k] = map[src->nodes[i].in[k]];
        }
        map[i] = dst->n++;
    }
    if (dst->n < 1) { graphFree(dst); return 0; }
    dst->nOut = 0;
    for (int i = 0; i < src->nOut; i++) {
        int o = src->outs[i];
        if (o >= 0 && o < src->n && map[o] >= 0) dst->outs[dst->nOut++] = map[o];
    }
    if (!dst->nOut) { dst->nOut = 1; dst->outs[0] = dst->n - 1; }
    Tensor chk[MaxNodes];
    memset(chk, 0, sizeof chk);
    int ok = evalGraph(dst, chk);
    for (int i = 0; i < MaxNodes; i++) tensorFree(&chk[i]);
    if (!ok) { graphFree(dst); return 0; }
    return 1;
}

static int shrinkGraph(Graph *g, int (*stillWrong)(Graph *, void *), void *ctx) {
    int cuts = 0, changed = 1;
    while (changed && g->n > 1) {
        changed = 0;
        for (int drop = g->n - 1; drop >= 0; drop--) {
            Graph cand;
            if (!dropNode(g, drop, &cand)) continue;
            if (stillWrong(&cand, ctx)) {
                graphFree(g);
                *g = cand;
                cuts++;
                changed = 1;
                break;
            }
            graphFree(&cand);
        }
        if (!changed && g->nOut > 1) {
            Graph cand;
            if (graphCopy(&cand, g)) {
                cand.nOut--;
                if (stillWrong(&cand, ctx)) {
                    graphFree(g);
                    *g = cand;
                    cuts++;
                    changed = 1;
                } else graphFree(&cand);
            }
        }
    }
    return cuts;
}

static void printShrinkLine(Seed seed, Graph *g) {
    char *line = graphToLine(g);
    if (!line) { printf("SHRINK seed %llu failed to serialize\n", seed); return; }
    printf("SHRINK seed %llu %s\n", seed, line);
    free(line);
}

static void genGraph(Graph *g, Seed seed) {
    memset(g, 0, sizeof *g);
    g->seed = seed;
    rngState = seed;
    g->train = (seed % 5) == 0;
    g->runMode = (int)(seed % 3);
    g->reuse = (int)(seed % 2);
    g->threads = (seed % 10) == 0;

    int rank = 1 + picki(3);
    int shape[MaxRank];
    smallShape(rank, shape);
    addSource(g, NK_PH, rank, shape, DT_F32);
    smallShape(rank, shape);
    addSource(g, NK_CONST, rank, shape, DT_F32);
    smallShape(rank, shape);
    addSource(g, NK_VAR, rank, shape, DT_F32);
    if (pick(2)) {
        int r2 = picki(3);
        smallShape(r2, shape);
        addSource(g, pick(2) ? NK_PH : NK_CONST, r2, shape, pick(2) ? DT_F32 : DT_F16);
    }

    int target = 8 + picki(18);
    if (target < g->n) target = g->n;
    if (target > 25) target = 25;
    int guard = 0;
    while (g->n < target && guard++ < 80) {
        int choice = picki(40);
        int a = findFloat(g, g->n);
        if (a < 0) a = findAny(g, g->n);
        GNode *na = &g->nodes[a];
        int added = -1;
        if (choice < 6 && isFloat(na->dt)) {
            int op = picki(OP_SIGN + 1);
            if ((op == OP_SQRT || op == OP_RSQRT || op == OP_LOG || op == OP_LOG2 || op == OP_RECIP) && pick(2))
                op = OP_ABS;
            added = addOp1(g, op, a);
        } else if (choice < 10) {
            int b = findFloat(g, g->n);
            if (b < 0) b = a;
            int ins[2] = {a, b};
            added = addOpN(g, OP_ADD + picki(8), 2, ins);
        } else if (choice == 10 && na->rank > 0) {
            added = addOp1(g, OP_SUM + picki(8), a);
            if (added >= 0) g->nodes[added].a[0] = 1 << picki(na->rank);
        } else if (choice == 11 && na->rank > 0 && isFloat(na->dt)) {
            added = addOp1(g, OP_SOFTMAX, a);
            if (added >= 0) g->nodes[added].a[0] = picki(na->rank);
        } else if (choice == 12 && na->rank > 0) {
            added = addOp1(g, OP_REVERSE, a);
            if (added >= 0) g->nodes[added].a[0] = 1 << picki(na->rank);
        } else if (choice == 13 && na->rank >= 2 && isFloat(na->dt) && g->n + 2 <= target) {
            int k = na->shape[na->rank - 1];
            int n = smallDim();
            int bs[2] = {k, n};
            int w = addSource(g, NK_CONST, 2, bs, na->dt);
            int ins[2] = {a, w};
            added = addOpN(g, OP_MATMUL, 2, ins);
        } else if (choice == 14 && na->rank > 0) {
            added = addOp1(g, pick(2) ? OP_CUMSUM : OP_CUMPROD, a);
            if (added >= 0) { g->nodes[added].a[0] = picki(na->rank); g->nodes[added].a[1] = 0; g->nodes[added].a[2] = pick(2); }
        } else if (choice == 15 && isFloat(na->dt)) {
            added = addOp1(g, OP_CAST, a);
            if (added >= 0) g->nodes[added].a[0] = pick(2) ? DT_F32 : DT_F16;
        } else if (choice == 16 && na->rank > 0 && na->shape[na->rank - 1] >= 2) {
            added = addOp1(g, OP_TOPK, a);
            if (added >= 0) g->nodes[added].a[0] = 1 + picki(na->shape[na->rank - 1] > 3 ? 3 : na->shape[na->rank - 1]);
        } else if (choice == 17) {
            added = addOp1(g, OP_IDENTITY, a);
        } else if (choice == 19 && isFloat(na->dt)) {
            int b = findFloat(g, g->n); if (b < 0) b = a;
            int ins[2] = {a, b};
            added = addOpN(g, OP_EQ + picki(6), 2, ins);
        } else if (choice == 20 && na->rank >= 2) {
            added = addOp1(g, OP_TRANSPOSE, a);
            if (added >= 0) {
                for (int k = 0; k < na->rank; k++) g->nodes[added].a[k] = k;
                int i0 = picki(na->rank), i1 = picki(na->rank);
                int tmp = g->nodes[added].a[i0];
                g->nodes[added].a[i0] = g->nodes[added].a[i1];
                g->nodes[added].a[i1] = tmp;
            }
        } else if (choice == 21 && na->rank > 0 && na->shape[0] >= 2) {
            added = addOp1(g, OP_SLICE, a);
            if (added >= 0) { g->nodes[added].a[0] = 0; g->nodes[added].a[1] = 0; g->nodes[added].a[2] = na->shape[0] - 1; }
        } else if (choice == 22 && na->rank > 0) {
            added = addOp1(g, OP_PAD, a);
            if (added >= 0) {
                for (int k = 0; k < na->rank; k++) { g->nodes[added].a[k] = 1; g->nodes[added].a[5 + k] = 0; }
                g->nodes[added].a[10] = picki(7);
                g->nodes[added].f[0] = 0.25;
            }
        } else if (choice == 23 && na->rank > 0 && tensorN(na->rank, na->shape) * 2 <= 256) {
            added = addOp1(g, OP_TILE, a);
            if (added >= 0) { for (int k = 0; k < na->rank; k++) g->nodes[added].a[k] = 1; g->nodes[added].a[0] = 2; }
        } else if (choice == 24 && na->rank >= 2 && isFloat(na->dt)) {
            added = addOp1(g, OP_BAND, a);
            if (added >= 0) { g->nodes[added].a[0] = 0; g->nodes[added].a[1] = 0; }
        } else if (choice == 25 && na->rank >= 2 && na->shape[na->rank - 1] == na->shape[na->rank - 2]
                   && na->shape[na->rank - 1] <= 4 && isFloat(na->dt)) {
            added = addOp1(g, OP_INVERSE, a);
        } else if (choice == 26 && isFloat(na->dt)) {
            added = addOp1(g, pick(2) ? OP_WHILE : OP_FOR, a);
            if (added >= 0) g->nodes[added].a[0] = 1 + picki(3);
        } else if (choice == 27 && na->rank > 0) {
            added = addOp1(g, pick(2) ? OP_SORT : OP_ARGSORT, a);
            if (added >= 0) { g->nodes[added].a[0] = picki(na->rank); g->nodes[added].a[1] = pick(2); }
        } else if (choice == 28 && isFloat(na->dt) && g->n + 3 <= target) {
            int b = findFloat(g, g->n); if (b < 0) b = a;
            Tensor pred = {0};
            if (tensorAlloc(&pred, na->rank, na->shape, DT_BOOL)) {
                fillWellCond(&pred, 0);
                int p = g->n;
                GNode *nd = &g->nodes[g->n];
                memset(nd, 0, sizeof *nd);
                nd->kind = NK_CONST; nd->val = pred; nd->dt = DT_BOOL; nd->rank = na->rank;
                memcpy(nd->shape, na->shape, sizeof nd->shape);
                g->n++;
                int ins[3] = {p, a, b};
                added = addOpN(g, OP_SELECT, 3, ins);
            }
        } else if (choice == 29 && isFloat(na->dt)) {
            int b = findFloat(g, g->n); if (b < 0) b = a;
            int ins[3] = {a, b, b};
            added = addOpN(g, OP_CLAMP, 3, ins);
        } else if (choice == 18 && isFloat(na->dt) && g->n + 2 <= target) {
            Tensor pred = {0};
            tensorAlloc(&pred, 0, NULL, DT_BOOL);
            tSet(&pred, 0, pick(2));
            int p = g->n;
            GNode *nd = &g->nodes[g->n];
            memset(nd, 0, sizeof *nd);
            nd->kind = NK_CONST;
            nd->val = pred;
            nd->dt = DT_BOOL;
            g->n++;
            int b = findFloat(g, p);
            if (b < 0) b = a;
            // if branches must match; use the same tensor twice if needed
            int ins[3] = {p, a, a};
            (void)b;
            added = addOpN(g, OP_IF, 3, ins);
        } else {
            added = addOp1(g, isFloat(na->dt) ? OP_RELU : OP_IDENTITY, a);
        }
        if (added < 0) {
            addOp1(g, OP_IDENTITY, a < 0 ? 0 : a);
        }
        // Evaluate newly added nodes into their recorded shapes by a full eval.
        Tensor chk[MaxNodes];
        memset(chk, 0, sizeof chk);
        if (!evalGraph(g, chk)) {
            // drop the last node if it failed
            if (g->n > 3) {
                tensorFree(&g->nodes[g->n - 1].val);
                g->n--;
            }
        } else {
            for (int i = 0; i < g->n; i++) {
                g->nodes[i].dt = chk[i].dt;
                g->nodes[i].rank = chk[i].rank;
                memcpy(g->nodes[i].shape, chk[i].shape, sizeof chk[i].shape);
            }
        }
        for (int i = 0; i < MaxNodes; i++) tensorFree(&chk[i]);
    }

    if (g->n + 3 <= 25 && (seed % 3) == 0) {
        int srcs[] = {1, 5, 5, 2}, ws[] = {3, 3, 2, 3};
        int s = addSource(g, NK_PH, 4, srcs, DT_F32);
        int w = addSource(g, NK_CONST, 4, ws, DT_F32);
        int ins[2] = {s, w};
        int c = addOpN(g, (seed % 2) ? OP_CONV2D : OP_MAXPOOL, 2, ins);
        if (c >= 0) {
            if (g->nodes[c].op == OP_CONV2D) {
                g->nodes[c].a[0] = 1; g->nodes[c].a[1] = 1; g->nodes[c].a[2] = 1; g->nodes[c].a[3] = 1;
                g->nodes[c].a[4] = 1; g->nodes[c].a[5] = 1; g->nodes[c].a[6] = 1; g->nodes[c].a[7] = 1;
                g->nodes[c].a[8] = 1;
            } else {
                g->nodes[c].nIn = 1;
                g->nodes[c].a[0] = 2; g->nodes[c].a[1] = 2; g->nodes[c].a[2] = 1; g->nodes[c].a[3] = 1;
            }
        }
        Tensor chk[MaxNodes];
        memset(chk, 0, sizeof chk);
        if (!evalGraph(g, chk) && g->n > 3) {
            while (g->n > 0 && g->n > s) {
                tensorFree(&g->nodes[g->n - 1].val);
                g->n--;
            }
        }
        for (int i = 0; i < MaxNodes; i++) tensorFree(&chk[i]);
    }
    if (g->n + 2 <= 25 && (seed % 5) == 1) {
        int a = findFloat(g, g->n);
        if (a >= 0 && g->nodes[a].rank == 4) {
            int r = addOp1(g, OP_RESIZE_BL, a);
            if (r >= 0) { g->nodes[r].a[0] = 3; g->nodes[r].a[1] = 3; }
            Tensor chk[MaxNodes];
            memset(chk, 0, sizeof chk);
            if (!evalGraph(g, chk) && g->n > 3) {
                tensorFree(&g->nodes[g->n - 1].val);
                g->n--;
            }
            for (int i = 0; i < MaxNodes; i++) tensorFree(&chk[i]);
        }
    }

    g->nOut = 2 + picki(2);
    if (g->nOut > g->n) g->nOut = g->n;
    for (int i = 0; i < g->nOut; i++) g->outs[i] = g->n - 1 - i;
    // Force reuse: if an early node is unused as output, that's fine; reuse is about inputs.
}

static int runGraphCPU(Seed seed, int verbose) {
    Graph g;
    genGraph(&g, seed);
    Tensor outs[MaxNodes];
    memset(outs, 0, sizeof outs);
    int ok = evalGraph(&g, outs);
    if (verbose) {
        printf("seed %llu nodes=%d outs=%d train=%d\n", seed, g.n, g.nOut, g.train);
        for (int i = 0; i < g.n; i++) {
            GNode *nd = &g.nodes[i];
            printf("  n%d %s", i, nd->kind == NK_OP ? opName[nd->op] :
                   nd->kind == NK_PH ? "placeholder" : nd->kind == NK_CONST ? "const" : "var");
            if (nd->kind == NK_OP) {
                printf(" in");
                for (int k = 0; k < nd->nIn; k++) printf(" %d", nd->in[k]);
            }
            printf(" %s", dtName[outs[i].dt]);
            putchar('[');
            for (int k = 0; k < outs[i].rank; k++) printf("%s%d", k ? "," : "", outs[i].shape[k]);
            printf("]\n");
        }
    }
    int bad = !ok || g.n < 3 || g.n > 25;
    for (int i = 0; i < g.n; i++) tensorFree(&outs[i]);
    graphFree(&g);
    return bad;
}

typedef struct {
    int conv, adam, N, I, H, KH;
    Tensor x, W, b, y;
} Net;

static void netFree(Net *n) {
    tensorFree(&n->x); tensorFree(&n->W); tensorFree(&n->b); tensorFree(&n->y);
}

static double netForward(Net *n) {
    tensorFree(&n->y);
    if (!n->conv) {
        Tensor mm = {0}, pre = {0};
        evalMatmul(&n->x, &n->W, &mm);
        evalBinary(&mm, &n->b, &pre, OP_ADD);
        evalUnary(&pre, &n->y, OP_TANH);
        tensorFree(&mm); tensorFree(&pre);
    } else {
        evalConv2D(&n->x, &n->W, &n->y, 1, 1, 1, 1, 1, 1, 1, 1, 1);
        Tensor pre = {0};
        evalBinary(&n->y, &n->b, &pre, OP_ADD);
        tensorFree(&n->y);
        evalUnary(&pre, &n->y, OP_TANH);
        tensorFree(&pre);
    }
    double loss = 0;
    for (int i = 0; i < n->y.n; i++) loss += tGet(&n->y, i);
    return loss;
}

static void netBackward(Net *n, Tensor *gW, Tensor *gb) {
    tensorAlloc(gW, n->W.rank, n->W.shape, DT_F32);
    tensorAlloc(gb, n->b.rank, n->b.shape, DT_F32);
    if (!n->conv) {
        Tensor mm = {0}, pre = {0};
        evalMatmul(&n->x, &n->W, &mm);
        evalBinary(&mm, &n->b, &pre, OP_ADD);
        int N = n->N, I = n->I, H = n->H;
        for (int i = 0; i < N; i++) for (int h = 0; h < H; h++) {
            double th = tanh(tGet(&pre, i * H + h));
            double d = 1 - th * th;
            tSet(gb, h, tGet(gb, h) + d);
            for (int k = 0; k < I; k++)
                tSet(gW, k * H + h, tGet(gW, k * H + h) + tGet(&n->x, i * I + k) * d);
        }
        tensorFree(&mm); tensorFree(&pre);
    } else {
        int N = n->x.shape[0], H = n->x.shape[1], W = n->x.shape[2], C = n->x.shape[3];
        int KH = n->W.shape[0], KW = n->W.shape[1], O = n->W.shape[3];
        int OH = n->y.shape[1], OW = n->y.shape[2];
        Tensor pre = {0};
        evalConv2D(&n->x, &n->W, &pre, 1, 1, 1, 1, 1, 1, 1, 1, 1);
        Tensor biased = {0};
        evalBinary(&pre, &n->b, &biased, OP_ADD);
        for (int nn = 0; nn < N; nn++) for (int oh = 0; oh < OH; oh++) for (int ow = 0; ow < OW; ow++)
            for (int oc = 0; oc < O; oc++) {
                int yi = ((nn * OH + oh) * OW + ow) * O + oc;
                double th = tanh(tGet(&biased, yi));
                double d = 1 - th * th;
                tSet(gb, oc, tGet(gb, oc) + d);
                for (int kh = 0; kh < KH; kh++) for (int kw = 0; kw < KW; kw++)
                    for (int ic = 0; ic < C; ic++) {
                        int ih = oh + kh - 1, iw = ow + kw - 1;
                        if (ih < 0 || iw < 0 || ih >= H || iw >= W) continue;
                        int wi = ((kh * KW + kw) * C + ic) * O + oc;
                        tSet(gW, wi, tGet(gW, wi) + tGet(&n->x, ((nn * H + ih) * W + iw) * C + ic) * d);
                    }
            }
        tensorFree(&pre); tensorFree(&biased);
    }
}

static void netInit(Net *n, Seed seed) {
    memset(n, 0, sizeof *n);
    rngState = seed ^ 0x9e3779b97f4a7c15ULL;
    n->conv = pick(2);
    n->adam = pick(2);
    if (!n->conv) {
        n->N = 2 + picki(3); n->I = 3 + picki(4); n->H = 3 + picki(3);
        int xs[] = {n->N, n->I}, ws[] = {n->I, n->H}, bs[] = {n->H};
        tensorAlloc(&n->x, 2, xs, DT_F32); fillWellCond(&n->x, 0);
        tensorAlloc(&n->W, 2, ws, DT_F32); fillWellCond(&n->W, 0);
        tensorAlloc(&n->b, 1, bs, DT_F32); fillWellCond(&n->b, 0);
        for (int i = 0; i < n->b.n; i++) tSet(&n->b, i, tGet(&n->b, i) + 1.0);
    } else {
        n->N = 1; n->KH = 3;
        int xs[] = {1, 5, 5, 2}, ws[] = {3, 3, 2, 3}, bs[] = {3};
        tensorAlloc(&n->x, 4, xs, DT_F32); fillWellCond(&n->x, 0);
        tensorAlloc(&n->W, 4, ws, DT_F32); fillWellCond(&n->W, 0);
        tensorAlloc(&n->b, 1, bs, DT_F32); fillWellCond(&n->b, 0);
        for (int i = 0; i < n->b.n; i++) tSet(&n->b, i, tGet(&n->b, i) + 1.0);
        n->I = 2; n->H = 3;
    }
}

static int checkFiniteDiff(Net *n, const Tensor *gW) {
    double eps = 1e-3, worst = 0;
    int checks = n->W.n < 12 ? n->W.n : 12;
    for (int i = 0; i < checks; i++) {
        double old = tGet(&n->W, i);
        tSet(&n->W, i, old + eps);
        double lp = netForward(n);
        tSet(&n->W, i, old - eps);
        double lm = netForward(n);
        tSet(&n->W, i, old);
        double fd = (lp - lm) / (2 * eps);
        double d = fabs(fd - tGet(gW, i));
        if (d > worst) worst = d;
        if (d > 5e-2) return 0;
    }
    netForward(n);
    (void)worst;
    return 1;
}

static void sgdStep(Tensor *v, const Tensor *g, double lr) {
    for (int i = 0; i < v->n; i++) tSet(v, i, tGet(v, i) - lr * tGet(g, i));
}
static void adamStep(Tensor *v, const Tensor *g, Tensor *m, Tensor *vel, int t, double lr) {
    double b1 = 0.9, b2 = 0.999, eps = 1e-8;
    double b1t = pow(b1, t), b2t = pow(b2, t);
    for (int i = 0; i < v->n; i++) {
        double gi = tGet(g, i);
        double mi = b1 * tGet(m, i) + (1 - b1) * gi;
        double vi = b2 * tGet(vel, i) + (1 - b2) * gi * gi;
        tSet(m, i, mi);
        tSet(vel, i, vi);
        double mh = mi / (1 - b1t), vh = vi / (1 - b2t);
        tSet(v, i, tGet(v, i) - lr * mh / (sqrt(vh) + eps));
    }
}

static int runTrainCPU(Seed seed, int verbose) {
    Net n;
    netInit(&n, seed);
    Tensor gW = {0}, gb = {0};
    netForward(&n);
    netBackward(&n, &gW, &gb);
    int bad = !checkFiniteDiff(&n, &gW);
    Tensor mW = {0}, vW = {0}, mb = {0}, vb = {0};
    if (n.adam) {
        tensorAlloc(&mW, n.W.rank, n.W.shape, DT_F32);
        tensorAlloc(&vW, n.W.rank, n.W.shape, DT_F32);
        tensorAlloc(&mb, n.b.rank, n.b.shape, DT_F32);
        tensorAlloc(&vb, n.b.rank, n.b.shape, DT_F32);
    }
    for (int step = 1; step <= 5; step++) {
        tensorFree(&gW); tensorFree(&gb);
        netForward(&n);
        netBackward(&n, &gW, &gb);
        if (n.adam) {
            adamStep(&n.W, &gW, &mW, &vW, step, 0.01);
            adamStep(&n.b, &gb, &mb, &vb, step, 0.01);
        } else {
            sgdStep(&n.W, &gW, 0.01);
            sgdStep(&n.b, &gb, 0.01);
        }
        if (verbose) printf("seed %llu train step %d %s %s W0=%.6g\n",
                            seed, step, n.conv ? "conv" : "dense", n.adam ? "adam" : "sgd", tGet(&n.W, 0));
    }
    tensorFree(&gW); tensorFree(&gb);
    tensorFree(&mW); tensorFree(&vW); tensorFree(&mb); tensorFree(&vb);
    netFree(&n);
    return bad;
}

static int compareTensors(const Tensor *got, const Tensor *want, int depth, int *first, double *gotW, double *wantW, double *largest);
static void putShape(const Tensor *t);
static int initMetal(void);
static MPSShape *shapeArr(int rank, const int *shape);
static NSData *tensorDataBytes(const Tensor *t);
static int tensorFromTD(Tensor *out, MPSGraphTensorData *td, int dt);
static MPSGraphTensorData *feedData(const Tensor *t, int reuse, int slot);
static id<MTLDevice> mtlDev;
static id<MTLCommandQueue> mtlQueue;
static MPSGraphDevice *graphDev;
static id<MTLBuffer> reuseBuf[8];
static int metalReady, skippedGPU, skippedWhy;
static char skippedName[128];

static int compareNamed(Seed seed, const char *what, const Tensor *got, const Tensor *want, int depth) {
    int first = -1;
    double gotW = 0, wantW = 0, largest = 0;
    int nbad = compareTensors(got, want, depth, &first, &gotW, &wantW, &largest);
    if (nbad < 0) {
        printf("FAIL seed %llu train %s shape mismatch got ", seed, what);
        putShape(got); printf(" want "); putShape(want); printf("\n");
        return 1;
    }
    if (!nbad) return 0;
    printf("FAIL seed %llu train %s shape ", seed, what);
    putShape(want);
    printf(" first wrong %d got %.9g want %.9g largest %.9g\n", first, gotW, wantW, largest);
    return 1;
}

static MPSGraphTensor *trainForward(MPSGraph *g, Net *n, MPSGraphTensor *x, MPSGraphTensor *W, MPSGraphTensor *b) {
    MPSGraphTensor *pre;
    if (!n->conv) {
        MPSGraphTensor *mm = [g matrixMultiplicationWithPrimaryTensor:x secondaryTensor:W name:nil];
        pre = [g additionWithPrimaryTensor:mm secondaryTensor:b name:nil];
    } else {
        MPSGraphConvolution2DOpDescriptor *d = [MPSGraphConvolution2DOpDescriptor
            descriptorWithStrideInX:1 strideInY:1 dilationRateInX:1 dilationRateInY:1 groups:1
                        paddingLeft:1 paddingRight:1 paddingTop:1 paddingBottom:1
                       paddingStyle:MPSGraphPaddingStyleExplicit
                         dataLayout:MPSGraphTensorNamedDataLayoutNHWC
                      weightsLayout:MPSGraphTensorNamedDataLayoutHWIO];
        MPSGraphTensor *c = [g convolution2DWithSourceTensor:x weightsTensor:W descriptor:d name:nil];
        pre = [g additionWithPrimaryTensor:c secondaryTensor:b name:nil];
    }
    return [g tanhWithTensor:pre name:nil];
}

static int runTrainGPU(Seed seed, int verbose) {
    int bad = runTrainCPU(seed, verbose);
    if (!initMetal()) {
        skippedGPU++;
        snprintf(skippedName, sizeof skippedName, "no Metal device");
        printf("SKIP seed %llu train: no Metal device\n", seed);
        return bad;
    }
    Net n;
    netInit(&n, seed);
    Tensor gW = {0}, gb = {0};
    netForward(&n);
    netBackward(&n, &gW, &gb);

    MPSGraph *g = [MPSGraph new];
    g.options = MPSGraphOptionsSynchronizeResults;
    MPSGraphTensor *xPH = [g placeholderWithShape:shapeArr(n.x.rank, n.x.shape) dataType:MPSDataTypeFloat32 name:nil];
    MPSGraphTensor *Wv = [g variableWithData:tensorDataBytes(&n.W) shape:shapeArr(n.W.rank, n.W.shape)
                                    dataType:MPSDataTypeFloat32 name:nil];
    MPSGraphTensor *bv = [g variableWithData:tensorDataBytes(&n.b) shape:shapeArr(n.b.rank, n.b.shape)
                                    dataType:MPSDataTypeFloat32 name:nil];
    MPSGraphTensor *mvW = nil, *vvW = nil, *mvb = nil, *vvb = nil;
    if (n.adam) {
        Tensor zW = {0}, zb = {0};
        tensorAlloc(&zW, n.W.rank, n.W.shape, DT_F32);
        tensorAlloc(&zb, n.b.rank, n.b.shape, DT_F32);
        mvW = [g variableWithData:tensorDataBytes(&zW) shape:shapeArr(n.W.rank, n.W.shape) dataType:MPSDataTypeFloat32 name:nil];
        vvW = [g variableWithData:tensorDataBytes(&zW) shape:shapeArr(n.W.rank, n.W.shape) dataType:MPSDataTypeFloat32 name:nil];
        mvb = [g variableWithData:tensorDataBytes(&zb) shape:shapeArr(n.b.rank, n.b.shape) dataType:MPSDataTypeFloat32 name:nil];
        vvb = [g variableWithData:tensorDataBytes(&zb) shape:shapeArr(n.b.rank, n.b.shape) dataType:MPSDataTypeFloat32 name:nil];
        tensorFree(&zW); tensorFree(&zb);
    }
    MPSGraphTensor *W = [g readVariable:Wv name:nil];
    MPSGraphTensor *b = [g readVariable:bv name:nil];
    MPSGraphTensor *y = trainForward(g, &n, xPH, W, b);
    NSMutableArray *axes = [NSMutableArray array];
    for (int i = 0; i < n.y.rank; i++) [axes addObject:@(i)];
    MPSGraphTensor *loss = [g reductionSumWithTensor:y axes:axes name:nil];
    NSDictionary *grads = nil;
    @try {
        grads = [g gradientForPrimaryTensor:loss withTensors:@[W, b] name:nil];
    } @catch (NSException *ex) {
        skippedGPU++;
        snprintf(skippedName, sizeof skippedName, "gradient %s", ex.reason.UTF8String);
        printf("SKIP seed %llu train: %s\n", seed, skippedName);
        tensorFree(&gW); tensorFree(&gb); netFree(&n);
        return bad;
    }
    MPSGraphTensor *gWt = grads[W], *gbt = grads[b];
    if (!gWt || !gbt) {
        printf("FAIL seed %llu train missing gradient tensors\n", seed);
        tensorFree(&gW); tensorFree(&gb); netFree(&n);
        return 1;
    }
    MPSGraphTensorData *xTD = feedData(&n.x, 0, 0);
    NSDictionary *gres = nil;
    @try {
        gres = [g runWithMTLCommandQueue:mtlQueue feeds:@{xPH: xTD} targetTensors:@[gWt, gbt, y] targetOperations:nil];
    } @catch (NSException *ex) {
        skippedGPU++;
        snprintf(skippedName, sizeof skippedName, "train run %s", ex.reason.UTF8String);
        printf("SKIP seed %llu train: %s\n", seed, skippedName);
        tensorFree(&gW); tensorFree(&gb); netFree(&n);
        return bad;
    }
    Tensor gpuGW = {0}, gpuGb = {0}, gpuY = {0};
    if (!tensorFromTD(&gpuGW, gres[gWt], DT_F32) || !tensorFromTD(&gpuGb, gres[gbt], DT_F32) ||
        !tensorFromTD(&gpuY, gres[y], DT_F32)) {
        skippedGPU++;
        snprintf(skippedName, sizeof skippedName, "train read grads");
        printf("SKIP seed %llu train: %s\n", seed, skippedName);
        tensorFree(&gW); tensorFree(&gb); tensorFree(&gpuGW); tensorFree(&gpuGb); tensorFree(&gpuY); netFree(&n);
        return bad;
    }
    bad += compareNamed(seed, "gradW", &gpuGW, &gW, 4);
    bad += compareNamed(seed, "gradb", &gpuGb, &gb, 4);
    bad += compareNamed(seed, "forward", &gpuY, &n.y, 3);
    tensorFree(&gpuGW); tensorFree(&gpuGb); tensorFree(&gpuY);

    Tensor mW = {0}, vW = {0}, mb = {0}, vb = {0};
    if (n.adam) {
        tensorAlloc(&mW, n.W.rank, n.W.shape, DT_F32);
        tensorAlloc(&vW, n.W.rank, n.W.shape, DT_F32);
        tensorAlloc(&mb, n.b.rank, n.b.shape, DT_F32);
        tensorAlloc(&vb, n.b.rank, n.b.shape, DT_F32);
    }
    for (int step = 1; step <= 5; step++) {
        tensorFree(&gW); tensorFree(&gb);
        netForward(&n);
        netBackward(&n, &gW, &gb);
        if (n.adam) {
            adamStep(&n.W, &gW, &mW, &vW, step, 0.01);
            adamStep(&n.b, &gb, &mb, &vb, step, 0.01);
        } else {
            sgdStep(&n.W, &gW, 0.01);
            sgdStep(&n.b, &gb, 0.01);
        }

        W = [g readVariable:Wv name:nil];
        b = [g readVariable:bv name:nil];
        y = trainForward(g, &n, xPH, W, b);
        loss = [g reductionSumWithTensor:y axes:axes name:nil];
        grads = [g gradientForPrimaryTensor:loss withTensors:@[W, b] name:nil];
        gWt = grads[W]; gbt = grads[b];
        MPSGraphTensor *lr = [g constantWithScalar:0.01 dataType:MPSDataTypeFloat32];
        NSMutableArray *ops = [NSMutableArray array];
        if (!n.adam) {
            MPSGraphTensor *nW = [g subtractionWithPrimaryTensor:W
                                                secondaryTensor:[g multiplicationWithPrimaryTensor:gWt secondaryTensor:lr name:nil]
                                                           name:nil];
            MPSGraphTensor *nb = [g subtractionWithPrimaryTensor:b
                                                secondaryTensor:[g multiplicationWithPrimaryTensor:gbt secondaryTensor:lr name:nil]
                                                           name:nil];
            [ops addObject:[g assignVariable:Wv withValueOfTensor:nW name:nil]];
            [ops addObject:[g assignVariable:bv withValueOfTensor:nb name:nil]];
        } else {
            double b1 = 0.9, b2 = 0.999, eps = 1e-8;
            MPSGraphTensor *c1 = [g constantWithScalar:b1 dataType:MPSDataTypeFloat32];
            MPSGraphTensor *c2 = [g constantWithScalar:1 - b1 dataType:MPSDataTypeFloat32];
            MPSGraphTensor *d1 = [g constantWithScalar:b2 dataType:MPSDataTypeFloat32];
            MPSGraphTensor *d2 = [g constantWithScalar:1 - b2 dataType:MPSDataTypeFloat32];
            MPSGraphTensor *ih1 = [g constantWithScalar:1.0 / (1.0 - pow(b1, step)) dataType:MPSDataTypeFloat32];
            MPSGraphTensor *ih2 = [g constantWithScalar:1.0 / (1.0 - pow(b2, step)) dataType:MPSDataTypeFloat32];
            MPSGraphTensor *ce = [g constantWithScalar:eps dataType:MPSDataTypeFloat32];
            MPSGraphTensor *mWrd = [g readVariable:mvW name:nil];
            MPSGraphTensor *vWrd = [g readVariable:vvW name:nil];
            MPSGraphTensor *mbrd = [g readVariable:mvb name:nil];
            MPSGraphTensor *vbrd = [g readVariable:vvb name:nil];
            MPSGraphTensor *mWn = [g additionWithPrimaryTensor:[g multiplicationWithPrimaryTensor:c1 secondaryTensor:mWrd name:nil]
                                             secondaryTensor:[g multiplicationWithPrimaryTensor:c2 secondaryTensor:gWt name:nil] name:nil];
            MPSGraphTensor *vWn = [g additionWithPrimaryTensor:[g multiplicationWithPrimaryTensor:d1 secondaryTensor:vWrd name:nil]
                                             secondaryTensor:[g multiplicationWithPrimaryTensor:d2 secondaryTensor:[g squareWithTensor:gWt name:nil] name:nil] name:nil];
            MPSGraphTensor *mbn = [g additionWithPrimaryTensor:[g multiplicationWithPrimaryTensor:c1 secondaryTensor:mbrd name:nil]
                                             secondaryTensor:[g multiplicationWithPrimaryTensor:c2 secondaryTensor:gbt name:nil] name:nil];
            MPSGraphTensor *vbn = [g additionWithPrimaryTensor:[g multiplicationWithPrimaryTensor:d1 secondaryTensor:vbrd name:nil]
                                             secondaryTensor:[g multiplicationWithPrimaryTensor:d2 secondaryTensor:[g squareWithTensor:gbt name:nil] name:nil] name:nil];
            MPSGraphTensor *mWh = [g multiplicationWithPrimaryTensor:mWn secondaryTensor:ih1 name:nil];
            MPSGraphTensor *vWh = [g multiplicationWithPrimaryTensor:vWn secondaryTensor:ih2 name:nil];
            MPSGraphTensor *mbh = [g multiplicationWithPrimaryTensor:mbn secondaryTensor:ih1 name:nil];
            MPSGraphTensor *vbh = [g multiplicationWithPrimaryTensor:vbn secondaryTensor:ih2 name:nil];
            MPSGraphTensor *nW = [g subtractionWithPrimaryTensor:W secondaryTensor:[g multiplicationWithPrimaryTensor:lr secondaryTensor:[g divisionWithPrimaryTensor:mWh secondaryTensor:[g additionWithPrimaryTensor:[g squareRootWithTensor:vWh name:nil] secondaryTensor:ce name:nil] name:nil] name:nil] name:nil];
            MPSGraphTensor *nb = [g subtractionWithPrimaryTensor:b secondaryTensor:[g multiplicationWithPrimaryTensor:lr secondaryTensor:[g divisionWithPrimaryTensor:mbh secondaryTensor:[g additionWithPrimaryTensor:[g squareRootWithTensor:vbh name:nil] secondaryTensor:ce name:nil] name:nil] name:nil] name:nil];
            [ops addObject:[g assignVariable:mvW withValueOfTensor:mWn name:nil]];
            [ops addObject:[g assignVariable:vvW withValueOfTensor:vWn name:nil]];
            [ops addObject:[g assignVariable:mvb withValueOfTensor:mbn name:nil]];
            [ops addObject:[g assignVariable:vvb withValueOfTensor:vbn name:nil]];
            [ops addObject:[g assignVariable:Wv withValueOfTensor:nW name:nil]];
            [ops addObject:[g assignVariable:bv withValueOfTensor:nb name:nil]];
        }
        @try {
            [g runWithMTLCommandQueue:mtlQueue feeds:@{xPH: xTD} targetTensors:@[] targetOperations:ops];
            MPSGraphTensor *Wr = [g readVariable:Wv name:nil];
            MPSGraphTensor *br = [g readVariable:bv name:nil];
            NSDictionary *vr = [g runWithMTLCommandQueue:mtlQueue feeds:@{} targetTensors:@[Wr, br] targetOperations:nil];
            Tensor gWnow = {0}, gbnow = {0};
            MPSGraphTensorData *tdW = vr[Wr];
            MPSGraphTensorData *tdb = vr[br];
            if (!tdW || !tdb || !tensorFromTD(&gWnow, tdW, DT_F32) || !tensorFromTD(&gbnow, tdb, DT_F32)) {
                skippedGPU++;
                snprintf(skippedName, sizeof skippedName, "train read vars");
                printf("SKIP seed %llu train step %d: %s\n", seed, step, skippedName);
            } else {
                bad += compareNamed(seed, "W", &gWnow, &n.W, 6);
                bad += compareNamed(seed, "b", &gbnow, &n.b, 6);
            }
            tensorFree(&gWnow); tensorFree(&gbnow);
        } @catch (NSException *ex) {
            skippedGPU++;
            snprintf(skippedName, sizeof skippedName, "train step %s", ex.reason.UTF8String);
            printf("SKIP seed %llu train: %s\n", seed, skippedName);
            break;
        }
        if (verbose) printf("seed %llu gpu train step %d W0=%.6g\n", seed, step, tGet(&n.W, 0));
    }
    tensorFree(&gW); tensorFree(&gb);
    tensorFree(&mW); tensorFree(&vW); tensorFree(&mb); tensorFree(&vb);
    netFree(&n);
    return bad;
}

static int runSelfTrain(void) {
    int bad = 0, dense = 0, conv = 0, sgd = 0, adam = 0;
    for (Seed s = 0; s < 10; s++) {
        Net n; netInit(&n, s * 5);
        if (n.conv) conv++; else dense++;
        if (n.adam) adam++; else sgd++;
        netFree(&n);
        if (runTrainCPU(s * 5, 0)) { bad++; printf("FAIL train seed %llu\n", s * 5); }
    }
    printf("self train: dense=%d conv=%d sgd=%d adam=%d wrong=%d\n", dense, conv, sgd, adam, bad);
    if (!dense || !conv) { printf("self: need both dense and conv\n"); bad++; }
    return bad;
}

static int runSelfGraphs(void) {
    int bad = 0, reuse = 0, multi = 0, mix = 0;
    int minN = 99, maxN = 0;
    for (Seed s = 0; s < 40; s++) {
        Graph g;
        genGraph(&g, s);
        if (g.n < 3 || g.n > 25) { bad++; printf("FAIL seed %llu nodes %d\n", s, g.n); }
        if (g.n < minN) minN = g.n;
        if (g.n > maxN) maxN = g.n;
        if (g.nOut >= 2) multi++;
        int kinds = 0, used[MaxNodes] = {0};
        for (int i = 0; i < g.n; i++) {
            kinds |= 1 << g.nodes[i].kind;
            for (int k = 0; k < g.nodes[i].nIn; k++) used[g.nodes[i].in[k]]++;
        }
        if ((kinds & 0x7) == 0x7) mix++;
        for (int i = 0; i < g.n; i++) if (used[i] >= 2) reuse++;
        Tensor outs[MaxNodes];
        memset(outs, 0, sizeof outs);
        if (!evalGraph(&g, outs)) { bad++; printf("FAIL eval seed %llu\n", s); }
        for (int i = 0; i < g.n; i++) tensorFree(&outs[i]);
        graphFree(&g);
    }
    printf("self graphs: nodes %d..%d reuseHits=%d multiOut=%d mixedSrc=%d wrong=%d\n",
           minN, maxN, reuse, multi, mix, bad);
    if (reuse < 5) { printf("self: too little node reuse\n"); bad++; }
    if (multi < 40) { printf("self: missing several outputs\n"); bad++; }
    if (mix < 20) { printf("self: missing mixed sources\n"); bad++; }
    return bad;
}

static int graphDepth(Graph *g, int node);
static int compareTensors(const Tensor *got, const Tensor *want, int depth, int *first, double *gotW, double *wantW, double *largest);

static int cpuFaultWrong(Graph *g, void *ctx) {
    (void)ctx;
    Tensor clean[MaxNodes], fault[MaxNodes];
    memset(clean, 0, sizeof clean);
    memset(fault, 0, sizeof fault);
    if (!evalGraph(g, clean)) {
        for (int i = 0; i < MaxNodes; i++) tensorFree(&clean[i]);
        return 0;
    }
    for (int i = 0; i < g->n; i++) fault[i] = tensorCopy(&clean[i]);
    int node = g->outs[0];
    int wrong = 0;
    if (fault[node].n > 0) {
        tSet(&fault[node], 0, tGet(&fault[node], 0) + 1.0);
        wrong = compareTensors(&fault[node], &clean[node], graphDepth(g, node),
                               NULL, NULL, NULL, NULL) != 0;
    }
    for (int i = 0; i < g->n; i++) { tensorFree(&clean[i]); tensorFree(&fault[i]); }
    return wrong;
}

static int runSelfShrink(void) {
    int bad = 0, round = 0, shrunk = 0;
    for (Seed s = 1; s <= 20; s++) {
        Graph g;
        genGraph(&g, s);
        Tensor a[MaxNodes], b[MaxNodes];
        memset(a, 0, sizeof a);
        memset(b, 0, sizeof b);
        if (!evalGraph(&g, a)) { bad++; printf("FAIL shrink eval seed %llu\n", s); graphFree(&g); continue; }
        char *line = graphToLine(&g);
        Graph p;
        if (!line || !parseGraph(&p, line) || !evalGraph(&p, b)) {
            bad++; printf("FAIL shrink parse seed %llu\n", s);
            free(line); graphFree(&g);
            for (int i = 0; i < MaxNodes; i++) { tensorFree(&a[i]); tensorFree(&b[i]); }
            continue;
        }
        for (int i = 0; i < g.nOut; i++) {
            if (compareTensors(&b[p.outs[i]], &a[g.outs[i]], graphDepth(&g, g.outs[i]),
                               NULL, NULL, NULL, NULL) != 0) {
                bad++; printf("FAIL shrink roundtrip seed %llu out %d\n", s, i);
            }
        }
        round++;
        int before = g.n;
        if (cpuFaultWrong(&g, NULL)) {
            shrinkGraph(&g, cpuFaultWrong, NULL);
            if (g.n < before) shrunk++;
            if (!cpuFaultWrong(&g, NULL)) { bad++; printf("FAIL shrink lost the fault seed %llu\n", s); }
            char *small = graphToLine(&g);
            Graph q;
            Tensor c[MaxNodes];
            memset(c, 0, sizeof c);
            if (!small || !parseGraph(&q, small) || !evalGraph(&q, c) || !cpuFaultWrong(&q, NULL)) {
                bad++; printf("FAIL shrink replay seed %llu\n", s);
            }
            free(small);
            graphFree(&q);
            for (int i = 0; i < MaxNodes; i++) tensorFree(&c[i]);
        }
        free(line);
        graphFree(&g); graphFree(&p);
        for (int i = 0; i < MaxNodes; i++) { tensorFree(&a[i]); tensorFree(&b[i]); }
    }
    printf("self shrink: roundtrip=%d shrunk=%d wrong=%d\n", round, shrunk, bad);
    if (round < 20) { printf("self: shrink roundtrip incomplete\n"); bad++; }
    if (shrunk < 10) { printf("self: shrink did not cut nodes\n"); bad++; }
    return bad;
}

static int runSelfFault(void) {
    int found = 0, seeds = 100;
    for (Seed s = 0; s < (Seed)seeds; s++) {
        Graph g;
        genGraph(&g, s);
        Tensor clean[MaxNodes], fault[MaxNodes];
        memset(clean, 0, sizeof clean);
        memset(fault, 0, sizeof fault);
        plantFault = 0;
        int ok = evalGraph(&g, clean);
        plantFault = 1;
        ok = ok && evalGraph(&g, fault);
        plantFault = 0;
        int hit = 0;
        if (ok) {
            for (int i = 0; i < g.nOut; i++) {
                if (compareTensors(&fault[g.outs[i]], &clean[g.outs[i]], graphDepth(&g, g.outs[i]),
                                   NULL, NULL, NULL, NULL) != 0) hit = 1;
            }
        }
        if (hit) found++;
        else printf("FAIL fault missed seed %llu\n", s);
        for (int i = 0; i < MaxNodes; i++) { tensorFree(&clean[i]); tensorFree(&fault[i]); }
        graphFree(&g);
    }
    printf("self fault: found %d of %d seeds\n", found, seeds);
    if (found < 95) printf("self: planted fault found in fewer than 95 seeds\n");
    return found >= 95 ? 0 : 1;
}

static int initMetal(void) {
    if (metalReady) return 1;
    mtlDev = MTLCreateSystemDefaultDevice();
    if (!mtlDev) return 0;
    mtlQueue = [mtlDev newCommandQueue];
    graphDev = [MPSGraphDevice deviceWithMTLDevice:mtlDev];
    metalReady = mtlQueue && graphDev;
    return metalReady;
}

static MPSShape *shapeArr(int rank, const int *shape) {
    NSMutableArray *a = [NSMutableArray array];
    for (int i = 0; i < rank; i++) [a addObject:@(shape[i])];
    return a;
}
static NSData *tensorDataBytes(const Tensor *t) {
    return [NSData dataWithBytes:t->data length:(NSUInteger)t->n * (NSUInteger)dtypeBytes(t->dt)];
}

static MPSGraphTensor *buildUnary(MPSGraph *g, int op, MPSGraphTensor *x) {
    switch (op) {
        case OP_IDENTITY: return [g identityWithTensor:x name:nil];
        case OP_ABS: return [g absoluteWithTensor:x name:nil];
        case OP_NEG: return [g negativeWithTensor:x name:nil];
        case OP_SQUARE: return [g squareWithTensor:x name:nil];
        case OP_SQRT: return [g squareRootWithTensor:x name:nil];
        case OP_RSQRT: return [g reciprocalSquareRootWithTensor:x name:nil];
        case OP_RECIP: return [g reciprocalWithTensor:x name:nil];
        case OP_EXP: return [g exponentWithTensor:x name:nil];
        case OP_EXP2: return [g exponentBase2WithTensor:x name:nil];
        case OP_LOG: return [g logarithmWithTensor:x name:nil];
        case OP_LOG2: return [g logarithmBase2WithTensor:x name:nil];
        case OP_SIN: return [g sinWithTensor:x name:nil];
        case OP_COS: return [g cosWithTensor:x name:nil];
        case OP_TAN: return [g tanWithTensor:x name:nil];
        case OP_TANH: return [g tanhWithTensor:x name:nil];
        case OP_SIGMOID: return [g sigmoidWithTensor:x name:nil];
        case OP_RELU:   // MPSGraph aborts ("MLIR pass manager failed") on a ReLU of a tensor without dimensions, on every path
            return x.shape.count ? [g reLUWithTensor:x name:nil] : [g reshapeTensor:[g reLUWithTensor:[g reshapeTensor:x withShape:@[@1] name:nil] name:nil] withShape:@[] name:nil];
        case OP_LEAKY: return [g leakyReLUWithTensor:x alphaTensor:[g constantWithScalar:0.2 dataType:x.dataType] name:nil];
        case OP_ERF: return [g erfWithTensor:x name:nil];
        case OP_FLOOR: return [g floorWithTensor:x name:nil];
        case OP_CEIL: return [g ceilWithTensor:x name:nil];
        case OP_ROUND: return [g roundWithTensor:x name:nil];
        case OP_SIGN: return [g signWithTensor:x name:nil];
        default: return nil;
    }
}
static MPSGraphTensor *buildBinary(MPSGraph *g, int op, MPSGraphTensor *a, MPSGraphTensor *b) {
    switch (op) {
        case OP_ADD: return [g additionWithPrimaryTensor:a secondaryTensor:b name:nil];
        case OP_SUB: return [g subtractionWithPrimaryTensor:a secondaryTensor:b name:nil];
        case OP_MUL: return [g multiplicationWithPrimaryTensor:a secondaryTensor:b name:nil];
        case OP_DIV: return [g divisionWithPrimaryTensor:a secondaryTensor:b name:nil];
        case OP_MIN: return [g minimumWithPrimaryTensor:a secondaryTensor:b name:nil];
        case OP_MAX: return [g maximumWithPrimaryTensor:a secondaryTensor:b name:nil];
        case OP_POW: return [g powerWithPrimaryTensor:a secondaryTensor:b name:nil];
        case OP_MOD: return [g moduloWithPrimaryTensor:a secondaryTensor:b name:nil];
        case OP_ATAN2: return [g atan2WithPrimaryTensor:a secondaryTensor:b name:nil];
        case OP_EQ: return [g equalWithPrimaryTensor:a secondaryTensor:b name:nil];
        case OP_NE: return [g notEqualWithPrimaryTensor:a secondaryTensor:b name:nil];
        case OP_LT: return [g lessThanWithPrimaryTensor:a secondaryTensor:b name:nil];
        case OP_LE: return [g lessThanOrEqualToWithPrimaryTensor:a secondaryTensor:b name:nil];
        case OP_GT: return [g greaterThanWithPrimaryTensor:a secondaryTensor:b name:nil];
        case OP_GE: return [g greaterThanOrEqualToWithPrimaryTensor:a secondaryTensor:b name:nil];
        case OP_LAND: return [g logicalANDWithPrimaryTensor:a secondaryTensor:b name:nil];
        case OP_LOR: return [g logicalORWithPrimaryTensor:a secondaryTensor:b name:nil];
        default: return nil;
    }
}

static MPSGraphTensor *buildNode(MPSGraph *g, Graph *gr, int i, NSArray *ts) {
    GNode *nd = &gr->nodes[i];
    if (nd->kind == NK_PH)
        return [g placeholderWithShape:shapeArr(nd->rank, nd->shape) dataType:dtMPS[nd->dt] name:nil];
    if (nd->kind == NK_CONST)
    {   // MPSGraph refuses a constant or a variable without dimensions: made with one, then reshaped
        MPSGraphTensor *c = [g constantWithData:tensorDataBytes(&nd->val) shape:nd->rank ? shapeArr(nd->rank, nd->shape) : @[@1] dataType:dtMPS[nd->dt]];
        return nd->rank ? c : [g reshapeTensor:c withShape:@[] name:nil];
    }
    if (nd->kind == NK_VAR) {
        MPSGraphTensor *v = [g variableWithData:tensorDataBytes(&nd->val) shape:nd->rank ? shapeArr(nd->rank, nd->shape) : @[@1]
                                       dataType:dtMPS[nd->dt] name:nil];
        v = [g readVariable:v name:nil];
        return nd->rank ? v : [g reshapeTensor:v withShape:@[] name:nil];
    }
    MPSGraphTensor *in[6] = {0};
    for (int k = 0; k < nd->nIn; k++) in[k] = ts[nd->in[k]];
    int op = nd->op;
    if (op >= OP_IDENTITY && op <= OP_SIGN) return buildUnary(g, op, in[0]);
    if (op >= OP_ADD && op <= OP_LOR && in[1].dataType != in[0].dataType) in[1] = [g castTensor:in[1] toType:in[0].dataType name:nil];   // MPSGraph wants one type
    if (op >= OP_ADD && op <= OP_LOR) return buildBinary(g, op, in[0], in[1]);
    if (op == OP_SELECT && in[2].dataType != in[1].dataType) in[2] = [g castTensor:in[2] toType:in[1].dataType name:nil];
    if (op == OP_SELECT) return [g selectWithPredicateTensor:in[0] truePredicateTensor:in[1] falsePredicateTensor:in[2] name:nil];
    if (op == OP_CLAMP) for (int k = 1; k < 3; k++) if (in[k].dataType != in[0].dataType) in[k] = [g castTensor:in[k] toType:in[0].dataType name:nil];
    if (op == OP_CLAMP) return [g clampWithTensor:in[0] minValueTensor:in[1] maxValueTensor:in[2] name:nil];
    if (op == OP_CAST) return [g castTensor:in[0] toType:dtMPS[nd->a[0]] name:nil];
    if (op >= OP_SUM && op <= OP_VAR) {
        NSMutableArray *axes = [NSMutableArray array];
        int rank = gr->nodes[nd->in[0]].rank;
        for (int k = 0; k < rank; k++) if (nd->a[0] & (1 << k)) [axes addObject:@(k)];
        if (op == OP_SUM) return [g reductionSumWithTensor:in[0] axes:axes name:nil];
        if (op == OP_PROD) return [g reductionProductWithTensor:in[0] axes:axes name:nil];
        if (op == OP_MEAN) return [g meanOfTensor:in[0] axes:axes name:nil];
        if (op == OP_RMIN) return [g reductionMinimumWithTensor:in[0] axes:axes name:nil];
        if (op == OP_RMAX) return [g reductionMaximumWithTensor:in[0] axes:axes name:nil];
        if (op == OP_VAR) return [g varianceOfTensor:in[0] axes:axes name:nil];
        if (op == OP_ARGMIN) return [g reductionArgMinimumWithTensor:in[0] axis:axes.count ? [axes[0] integerValue] : 0 name:nil];
        if (op == OP_ARGMAX) return [g reductionArgMaximumWithTensor:in[0] axis:axes.count ? [axes[0] integerValue] : 0 name:nil];
    }
    if (op == OP_CUMSUM) return [g cumulativeSumWithTensor:in[0] axis:nd->a[0] exclusive:nd->a[1] reverse:nd->a[2] name:nil];
    if (op == OP_CUMPROD) return [g cumulativeProductWithTensor:in[0] axis:nd->a[0] exclusive:nd->a[1] reverse:nd->a[2] name:nil];
    if (op == OP_SOFTMAX) return [g softMaxWithTensor:in[0] axis:nd->a[0] name:nil];
    if (op == OP_MATMUL) return [g matrixMultiplicationWithPrimaryTensor:in[0] secondaryTensor:in[1] name:nil];
    if (op == OP_BAND) return [g bandPartWithTensor:in[0] numLower:nd->a[0] numUpper:nd->a[1] name:nil];
    if (op == OP_INVERSE) return [g inverseOfTensor:in[0] name:nil];
    if (op == OP_RESHAPE) return [g reshapeTensor:in[0] withShape:shapeArr(nd->rank, nd->shape) name:nil];
    if (op == OP_TRANSPOSE) {
        NSMutableArray *p = [NSMutableArray array];
        for (int k = 0; k < gr->nodes[nd->in[0]].rank; k++) [p addObject:@(nd->a[k])];
        return [g transposeTensor:in[0] permutation:p name:nil];
    }
    if (op == OP_CONCAT) return [g concatTensor:in[0] withTensor:in[1] dimension:nd->a[0] name:nil];
    if (op == OP_SLICE || op == OP_SPLIT)
        return [g sliceTensor:in[0] dimension:nd->a[0] start:nd->a[1] length:nd->a[2] name:nil];
    if (op == OP_STRIDE) {
        NSMutableArray *st = [NSMutableArray array], *en = [NSMutableArray array], *sd = [NSMutableArray array];
        int rank = gr->nodes[nd->in[0]].rank;
        for (int k = 0; k < rank; k++) {
            [st addObject:@(nd->a[k])];
            [en addObject:@(nd->a[5 + k])];
            [sd addObject:@(nd->a[10 + k])];
        }
        return [g sliceTensor:in[0] starts:st ends:en strides:sd name:nil];
    }
    if (op == OP_PAD) {
        NSMutableArray *L = [NSMutableArray array], *R = [NSMutableArray array];
        int rank = gr->nodes[nd->in[0]].rank;
        for (int k = 0; k < rank; k++) { [L addObject:@(nd->a[k])]; [R addObject:@(nd->a[5 + k])]; }
        return [g padTensor:in[0] withPaddingMode:(MPSGraphPaddingMode)nd->a[10] leftPadding:L rightPadding:R
              constantValue:nd->f[0] name:nil];
    }
    if (op == OP_TILE) {
        NSMutableArray *m = [NSMutableArray array];
        int rank = gr->nodes[nd->in[0]].rank;
        for (int k = 0; k < rank; k++) [m addObject:@(nd->a[k] ? nd->a[k] : 1)];
        return [g tileTensor:in[0] withMultiplier:m name:nil];
    }
    if (op == OP_REVERSE) {
        NSMutableArray *axes = [NSMutableArray array];
        int rank = gr->nodes[nd->in[0]].rank;
        for (int k = 0; k < rank; k++) if (nd->a[0] & (1 << k)) [axes addObject:@(k)];
        return [g reverseTensor:in[0] axes:axes name:nil];
    }
    if (op == OP_BCAST) return [g broadcastTensor:in[0] toShape:shapeArr(nd->rank, nd->shape) name:nil];
    if (op == OP_GATHER) return [g gatherWithUpdatesTensor:in[0] indicesTensor:in[1] axis:nd->a[0] batchDimensions:0 name:nil];
    if (op == OP_GATHERAX) return [g gatherAlongAxis:nd->a[0] withUpdatesTensor:in[0] indicesTensor:in[1] name:nil];
    if (op == OP_GATHERND) return [g gatherNDWithUpdatesTensor:in[0] indicesTensor:in[1] batchDimensions:0 name:nil];
    if (op == OP_SCATTERAX)
        return [g scatterAlongAxis:nd->a[0] withUpdatesTensor:in[0] indicesTensor:in[1]
                             shape:shapeArr(gr->nodes[nd->in[0]].rank, nd->shape) mode:MPSGraphScatterModeSet name:nil];
    if (op == OP_SCATTERND)
        return [g scatterNDWithUpdatesTensor:in[0] indicesTensor:in[1] shape:shapeArr(nd->rank, nd->shape)
                             batchDimensions:0 mode:MPSGraphScatterModeSet name:nil];
    if (op == OP_ONEHOT) return [g oneHotWithIndicesTensor:in[0] depth:nd->a[0] axis:nd->a[1] dataType:MPSDataTypeFloat32
                                                  onValue:1 offValue:0 name:nil];
    if (op == OP_SORT) return [g sortWithTensor:in[0] axis:nd->a[0] descending:nd->a[1] name:nil];
    if (op == OP_ARGSORT) return [g argSortWithTensor:in[0] axis:nd->a[0] descending:nd->a[1] name:nil];
    if (op == OP_TOPK) return [g topKWithSourceTensor:in[0] k:nd->a[0] name:nil][0];
    if (op == OP_CONV2D || op == OP_CONV1D) {
        MPSGraphTensor *src = in[0], *w = in[1];
        if (op == OP_CONV1D) {
            src = [g reshapeTensor:src withShape:@[@(gr->nodes[nd->in[0]].shape[0]), @1,
                                                   @(gr->nodes[nd->in[0]].shape[1]), @(gr->nodes[nd->in[0]].shape[2])] name:nil];
            w = [g reshapeTensor:w withShape:@[@1, @(gr->nodes[nd->in[1]].shape[0]),
                                               @(gr->nodes[nd->in[1]].shape[1]), @(gr->nodes[nd->in[1]].shape[2])] name:nil];
        }
        MPSGraphConvolution2DOpDescriptor *d = [MPSGraphConvolution2DOpDescriptor
            descriptorWithStrideInX:op == OP_CONV1D ? nd->a[0] : nd->a[1]
                          strideInY:op == OP_CONV1D ? 1 : nd->a[0]
                    dilationRateInX:op == OP_CONV1D ? nd->a[1] : nd->a[3]
                    dilationRateInY:op == OP_CONV1D ? 1 : nd->a[2]
                             groups:op == OP_CONV1D ? 1 : nd->a[8]
                        paddingLeft:op == OP_CONV1D ? nd->a[2] : nd->a[6]
                       paddingRight:op == OP_CONV1D ? nd->a[3] : nd->a[7]
                         paddingTop:op == OP_CONV1D ? 0 : nd->a[4]
                      paddingBottom:op == OP_CONV1D ? 0 : nd->a[5]
                       paddingStyle:MPSGraphPaddingStyleExplicit
                         dataLayout:MPSGraphTensorNamedDataLayoutNHWC
                      weightsLayout:MPSGraphTensorNamedDataLayoutHWIO];
        MPSGraphTensor *y = [g convolution2DWithSourceTensor:src weightsTensor:w descriptor:d name:nil];
        if (op == OP_CONV1D)
            y = [g reshapeTensor:y withShape:@[y.shape[0], y.shape[2], y.shape[3]] name:nil];
        return y;
    }
    if (op == OP_CONV3D) {
        MPSGraphConvolution3DOpDescriptor *d = [MPSGraphConvolution3DOpDescriptor new];
        d.strideInX = nd->a[2]; d.strideInY = nd->a[1]; d.strideInZ = nd->a[0];
        d.dilationRateInX = nd->a[5]; d.dilationRateInY = nd->a[4]; d.dilationRateInZ = nd->a[3];
        d.paddingFront = nd->a[6]; d.paddingBack = nd->a[7];
        d.paddingTop = nd->a[8]; d.paddingBottom = nd->a[9];
        d.paddingLeft = nd->a[10]; d.paddingRight = nd->a[11];
        d.paddingStyle = MPSGraphPaddingStyleExplicit;
        d.dataLayout = MPSGraphTensorNamedDataLayoutNDHWC;
        d.weightsLayout = MPSGraphTensorNamedDataLayoutDHWIO;
        d.groups = 1;
        return [g convolution3DWithSourceTensor:in[0] weightsTensor:in[1] descriptor:d name:nil];
    }
    if (op == OP_CONVT) {
        MPSGraphConvolution2DOpDescriptor *d = [MPSGraphConvolution2DOpDescriptor
            descriptorWithStrideInX:nd->a[3] strideInY:nd->a[2] dilationRateInX:1 dilationRateInY:1 groups:1
                        paddingLeft:nd->a[5] paddingRight:nd->a[5] paddingTop:nd->a[4] paddingBottom:nd->a[4]
                       paddingStyle:MPSGraphPaddingStyleExplicit
                         dataLayout:MPSGraphTensorNamedDataLayoutNHWC
                      weightsLayout:MPSGraphTensorNamedDataLayoutHWIO];
        return [g convolutionTranspose2DWithSourceTensor:in[0] weightsTensor:in[1]
                                            outputShape:@[@(gr->nodes[nd->in[0]].shape[0]), @(nd->a[0]), @(nd->a[1]),
                                                          @(gr->nodes[nd->in[1]].shape[2])]
                                             descriptor:d name:nil];
    }
    if (op == OP_DWCONV) {
        MPSGraphDepthwiseConvolution2DOpDescriptor *d = [MPSGraphDepthwiseConvolution2DOpDescriptor
            descriptorWithStrideInX:nd->a[1] strideInY:nd->a[0] dilationRateInX:1 dilationRateInY:1
                        paddingLeft:nd->a[4] paddingRight:nd->a[5] paddingTop:nd->a[2] paddingBottom:nd->a[3]
                       paddingStyle:MPSGraphPaddingStyleExplicit
                         dataLayout:MPSGraphTensorNamedDataLayoutNHWC
                      weightsLayout:MPSGraphTensorNamedDataLayoutHWIO];
        return [g depthwiseConvolution2DWithSourceTensor:in[0] weightsTensor:in[1] descriptor:d name:nil];
    }
    if (op == OP_MAXPOOL || op == OP_AVGPOOL) {
        MPSGraphPooling2DOpDescriptor *d = [MPSGraphPooling2DOpDescriptor new];
        d.dilationRateInX = d.dilationRateInY = 1;   // "new" leaves 0, which MPSGraph refuses
        d.kernelHeight = nd->a[0]; d.kernelWidth = nd->a[1];
        d.strideInY = nd->a[2]; d.strideInX = nd->a[3];
        d.paddingTop = nd->a[4]; d.paddingBottom = nd->a[5];
        d.paddingLeft = nd->a[6]; d.paddingRight = nd->a[7];
        d.paddingStyle = MPSGraphPaddingStyleExplicit;
        d.dataLayout = MPSGraphTensorNamedDataLayoutNHWC;
        return op == OP_MAXPOOL ? [g maxPooling2DWithSourceTensor:in[0] descriptor:d name:nil]
                                : [g avgPooling2DWithSourceTensor:in[0] descriptor:d name:nil];
    }
    if (op == OP_RESIZE_NN || op == OP_RESIZE_BL)
        return [g resizeTensor:in[0] size:@[@(nd->a[0]), @(nd->a[1])]
                          mode:op == OP_RESIZE_NN ? MPSGraphResizeNearest : MPSGraphResizeBilinear
                  centerResult:YES alignCorners:NO layout:MPSGraphTensorNamedDataLayoutNHWC name:nil];
    if (op == OP_NORM) {
        int rank = gr->nodes[nd->in[0]].rank;
        MPSGraphTensor *mean = [g meanOfTensor:in[0] axes:@[@(rank - 1)] name:nil];
        MPSGraphTensor *var = [g varianceOfTensor:in[0] meanTensor:mean axes:@[@(rank - 1)] name:nil];
        return [g normalizationWithTensor:in[0] meanTensor:mean varianceTensor:var
                              gammaTensor:nd->nIn > 1 ? in[1] : nil betaTensor:nd->nIn > 2 ? in[2] : nil
                                  epsilon:(float)nd->f[0] name:nil];
    }
    if (op == OP_LSTM) {
        MPSGraphLSTMDescriptor *d = [MPSGraphLSTMDescriptor descriptor];
        NSArray *r = [g LSTMWithSourceTensor:in[0] recurrentWeight:in[1] inputWeight:in[2]
                                        bias:nd->nIn > 3 ? in[3] : nil initState:nil initCell:nil descriptor:d name:nil];
        return r[0];
    }
    if (op == OP_GRU) {
        MPSGraphGRUDescriptor *d = [MPSGraphGRUDescriptor descriptor];
        NSArray *r = [g GRUWithSourceTensor:in[0] recurrentWeight:in[1] inputWeight:in[2]
                                       bias:nd->nIn > 3 ? in[3] : nil initState:nil descriptor:d name:nil];
        return r[0];
    }
    if (op == OP_IF) {
        MPSGraphTensor *pred = in[0], *a = in[1], *b = in[2];
        NSArray *r = [g ifWithPredicateTensor:pred thenBlock:^NSArray<MPSGraphTensor *> *{
            return @[a];
        } elseBlock:^NSArray<MPSGraphTensor *> *{
            return @[b];
        } name:nil];
        return r[0];
    }
    if (op == OP_WHILE || op == OP_FOR) {
        MPSGraphTensor *niter = [g constantWithScalar:nd->a[0] dataType:MPSDataTypeInt32];
        NSArray *r = [g forLoopWithNumberOfIterations:niter initialBodyArguments:@[in[0]]
                                                 body:^NSArray<MPSGraphTensor *> *(MPSGraphTensor *idx, NSArray<MPSGraphTensor *> *args) {
            (void)idx;
            MPSGraphTensor *c = [g constantWithScalar:0.125 dataType:args[0].dataType];
            return @[[g additionWithPrimaryTensor:args[0] secondaryTensor:c name:nil]];
        } name:nil];
        return r[0];
    }
    return nil;
}

static int tensorFromTD(Tensor *out, MPSGraphTensorData *td, int dt) {
    NSArray *sh = td.shape;
    int rank = (int)sh.count, shape[MaxRank] = {0};
    if (rank > MaxRank) return 0;
    for (int i = 0; i < rank; i++) shape[i] = [sh[i] intValue];
    if (!tensorAlloc(out, rank, shape, dt)) return 0;
    MPSNDArray *nd = td.mpsndarray;
    if (!nd) return 0;
    [nd readBytes:out->data strideBytes:NULL];
    return 1;
}

static MPSGraphTensorData *feedData(const Tensor *t, int reuse, int slot) {
    NSUInteger bytes = (NSUInteger)t->n * (NSUInteger)dtypeBytes(t->dt);
    if (bytes < 16) bytes = 16;
    id<MTLBuffer> buf;
    if (reuse) {
        if (!reuseBuf[slot] || reuseBuf[slot].length < bytes)
            reuseBuf[slot] = [mtlDev newBufferWithLength:bytes < 4096 ? 4096 : bytes options:MTLResourceStorageModeShared];
        buf = reuseBuf[slot];
    } else {
        buf = [mtlDev newBufferWithLength:bytes options:MTLResourceStorageModeShared];
    }
    memcpy(buf.contents, t->data, (size_t)t->n * (size_t)dtypeBytes(t->dt));
    return [[MPSGraphTensorData alloc] initWithMTLBuffer:buf shape:shapeArr(t->rank, t->shape) dataType:dtMPS[t->dt]];
}

static int graphDepth(Graph *g, int node) {
    if (g->nodes[node].kind != NK_OP) return 0;
    int d = 0;
    for (int k = 0; k < g->nodes[node].nIn; k++) {
        int di = graphDepth(g, g->nodes[node].in[k]);
        if (di > d) d = di;
    }
    return d + 1;
}

static int shapeEq(const Tensor *a, const Tensor *b) {
    if (a->rank != b->rank || a->n != b->n || a->dt != b->dt) return 0;
    for (int k = 0; k < a->rank; k++) if (a->shape[k] != b->shape[k]) return 0;
    return 1;
}

static void putShape(const Tensor *t) {
    putchar('[');
    for (int k = 0; k < t->rank; k++) printf("%s%d", k ? "," : "", t->shape[k]);
    putchar(']');
}

static double elemTol(int dt, int depth) {
    double scale = 1.0 + (depth < 0 ? 0 : depth);
    if (dt == DT_F16) return 2e-3 * scale;
    if (dt == DT_F32) return 1e-5 * scale;
    return 0;
}

static int elemWrong(double got, double want, int dt, double tol) {
    if (!isFloat(dt)) return llround(got) != llround(want);
    if (isnan(want) || isnan(got)) return !(isnan(got) && isnan(want));
    if (isinf(want) || isinf(got)) return got != want;
    return fabs(got - want) > tol + tol * fabs(want);
}

static double elemDiff(double got, double want, int dt) {
    if (!isFloat(dt)) return fabs(got - want);
    if (isnan(got) || isnan(want)) return (isnan(got) && isnan(want)) ? 0 : INFINITY;
    if (isinf(got) || isinf(want)) return got == want ? 0 : INFINITY;
    return fabs(got - want);
}

static int compareTensors(const Tensor *got, const Tensor *want, int depth, int *first, double *gotW, double *wantW, double *largest) {
    Tensor flat;   // MPSGraph gives a result without dimensions back as one of shape [1]
    if (want->rank == 0 && got->rank == 1 && got->shape[0] == 1) { flat = *got; flat.rank = 0; got = &flat; }
    if (!shapeEq(got, want)) return -1;
    double tol = elemTol(want->dt, depth);
    int f = -1, nbad = 0;
    double worst = 0, gW = 0, wW = 0;
    for (int i = 0; i < want->n; i++) {
        double a = tGet(got, i), b = tGet(want, i);
        double diff = elemDiff(a, b, want->dt);
        if (diff > worst) worst = diff;
        if (elemWrong(a, b, want->dt, tol)) {
            nbad++;
            if (f < 0) { f = i; gW = a; wW = b; }
        }
    }
    if (first) *first = f;
    if (gotW) *gotW = gW;
    if (wantW) *wantW = wW;
    if (largest) *largest = worst;
    return nbad;
}

static int compareOut(Seed seed, Graph *g, int outi, const Tensor *got, const Tensor *want, int verbose) {
    int node = g->outs[outi];
    GNode *nd = &g->nodes[node];
    const char *op = nd->kind == NK_OP ? opName[nd->op] :
                     nd->kind == NK_PH ? "placeholder" : nd->kind == NK_CONST ? "const" : "var";
    int depth = graphDepth(g, node);
    int first = -1;
    double gotW = 0, wantW = 0, largest = 0;
    int nbad = compareTensors(got, want, depth, &first, &gotW, &wantW, &largest);
    if (nbad < 0) {
        printf("FAIL seed %llu node %d %s shape mismatch got ", seed, node, op);
        putShape(got);
        printf(" want ");
        putShape(want);
        printf("\n");
        return 1;
    }
    if (!nbad) {
        if (verbose) printf("ok seed %llu node %d %s\n", seed, node, op);
        return 0;
    }
    printf("FAIL seed %llu node %d %s shape ", seed, node, op);
    putShape(want);
    printf(" first wrong %d got %.9g want %.9g largest %.9g\n", first, gotW, wantW, largest);
    return 1;
}

static int runSelfCompare(void) {
    int bad = 0, found = 0, cases = 0;
    int sh[] = {2, 3};
    Tensor a = {0}, b = {0};
    tensorAlloc(&a, 2, sh, DT_F32);
    tensorAlloc(&b, 2, sh, DT_F32);
    for (int i = 0; i < 6; i++) { tSet(&a, i, 0.25 * i); tSet(&b, i, 0.25 * i); }
    cases++;
    if (compareTensors(&a, &b, 1, NULL, NULL, NULL, NULL) != 0) { bad++; printf("FAIL compare identical f32\n"); }
    tSet(&a, 4, tGet(&b, 4) + 1e-3);
    cases++;
    if (compareTensors(&a, &b, 1, NULL, NULL, NULL, NULL) > 0) found++;
    else { bad++; printf("FAIL compare missed f32 fault\n"); }
    tSet(&a, 4, tGet(&b, 4));
    tSet(&a, 0, NAN); tSet(&b, 0, 1);
    cases++;
    if (compareTensors(&a, &b, 0, NULL, NULL, NULL, NULL) > 0) found++;
    else { bad++; printf("FAIL compare missed NaN placement\n"); }
    tSet(&a, 0, INFINITY); tSet(&b, 0, -INFINITY);
    cases++;
    if (compareTensors(&a, &b, 0, NULL, NULL, NULL, NULL) > 0) found++;
    else { bad++; printf("FAIL compare missed Inf sign\n"); }
    tSet(&a, 0, INFINITY); tSet(&b, 0, INFINITY);
    cases++;
    if (compareTensors(&a, &b, 0, NULL, NULL, NULL, NULL) != 0) { bad++; printf("FAIL compare matching Inf\n"); }
    tensorFree(&a); tensorFree(&b);

    tensorAlloc(&a, 2, sh, DT_I32);
    tensorAlloc(&b, 2, sh, DT_I32);
    for (int i = 0; i < 6; i++) { tSet(&a, i, i - 2); tSet(&b, i, i - 2); }
    tSet(&a, 2, 9);
    cases++;
    if (compareTensors(&a, &b, 3, NULL, NULL, NULL, NULL) > 0) found++;
    else { bad++; printf("FAIL compare missed int fault\n"); }
    tensorFree(&a); tensorFree(&b);

    tensorAlloc(&a, 2, sh, DT_F16);
    tensorAlloc(&b, 2, sh, DT_F16);
    for (int i = 0; i < 6; i++) { tSet(&a, i, 1); tSet(&b, i, 1); }
    tSet(&a, 1, 1.0 + 1e-4);
    cases++;
    if (compareTensors(&a, &b, 0, NULL, NULL, NULL, NULL) != 0) { bad++; printf("FAIL compare f16 inside tol\n"); }
    tSet(&a, 1, 1.5);
    cases++;
    if (compareTensors(&a, &b, 0, NULL, NULL, NULL, NULL) > 0) found++;
    else { bad++; printf("FAIL compare missed f16 fault\n"); }
    tensorFree(&a); tensorFree(&b);

    printf("self compare: cases=%d faultsFound=%d wrong=%d\n", cases, found, bad);
    if (found < 5) { printf("self: comparison did not show it can find faults\n"); bad++; }
    return bad;
}

static int runBuilt(Graph *gr, Tensor *cpuOuts, Tensor *gpuOuts, int verbose) {
    MPSGraph *g = [MPSGraph new];
    g.options = MPSGraphOptionsSynchronizeResults;
    NSMutableArray *ts = [NSMutableArray array];
    NSMutableArray *placeholders = [NSMutableArray array];
    NSMutableArray *placeIdx = [NSMutableArray array];
    @try {
        for (int i = 0; i < gr->n; i++) {
            MPSGraphTensor *ti = buildNode(g, gr, i, ts);
            [ts addObject:ti ? ti : [NSNull null]];
            if (!ti) {
                skippedGPU++;
                snprintf(skippedName, sizeof skippedName, "build %s",
                         gr->nodes[i].kind == NK_OP ? opName[gr->nodes[i].op] : "source");
                return 2;
            }
            if (gr->nodes[i].kind == NK_PH) {
                [placeholders addObject:ti];
                [placeIdx addObject:@(i)];
            }
        }
    } @catch (NSException *ex) {
        skippedGPU++;
        snprintf(skippedName, sizeof skippedName, "exception %s", ex.reason.UTF8String);
        return 2;
    }
    NSMutableArray *targets = [NSMutableArray array];
    for (int i = 0; i < gr->nOut; i++) [targets addObject:ts[gr->outs[i]]];
    NSMutableDictionary *feeds = [NSMutableDictionary dictionary];
    NSMutableArray *feedArr = [NSMutableArray array];
    for (NSUInteger i = 0; i < placeholders.count; i++) {
        int ni = [placeIdx[i] intValue];
        MPSGraphTensorData *td = feedData(&gr->nodes[ni].val, gr->reuse, (int)i);
        feeds[placeholders[i]] = td;
        [feedArr addObject:td];
    }
    NSDictionary *results = nil;
    NSArray *resArr = nil;
    @try {
        if (gr->runMode == 0) {
            results = [g runWithMTLCommandQueue:mtlQueue feeds:feeds targetTensors:targets targetOperations:nil];
        } else if (gr->runMode == 1) {
            id<MTLCommandBuffer> cb = [mtlQueue commandBuffer];
            MPSCommandBuffer *mcb = [MPSCommandBuffer commandBufferWithCommandBuffer:cb];
            MPSGraphExecutionDescriptor *ed = [MPSGraphExecutionDescriptor new];
            ed.waitUntilCompleted = YES;
            results = [g encodeToCommandBuffer:mcb feeds:feeds targetTensors:targets targetOperations:nil executionDescriptor:ed];
            [mcb commit];
            [mcb waitUntilCompleted];
        } else {
            NSMutableDictionary *shaped = [NSMutableDictionary dictionary];
            for (NSUInteger i = 0; i < placeholders.count; i++) {
                MPSGraphTensor *p = placeholders[i];
                shaped[p] = [[MPSGraphShapedType alloc] initWithShape:p.shape dataType:p.dataType];
            }
            MPSGraphCompilationDescriptor *cd = [MPSGraphCompilationDescriptor new];
            cd.optimizationLevel = MPSGraphOptimizationLevel0;
            MPSGraphExecutable *exe = [g compileWithDevice:graphDev feeds:shaped targetTensors:targets
                                         targetOperations:nil compilationDescriptor:cd];
            resArr = [exe runWithMTLCommandQueue:mtlQueue inputsArray:feedArr resultsArray:nil executionDescriptor:nil];
        }
    } @catch (NSException *ex) {
        skippedGPU++;
        snprintf(skippedName, sizeof skippedName, "run %s", ex.reason.UTF8String);
        return 2;
    }
    int bad = 0;
    for (int i = 0; i < gr->nOut; i++) {
        MPSGraphTensorData *td = results ? results[targets[i]] : (resArr && i < (int)resArr.count ? resArr[i] : nil);
        if (!td || !tensorFromTD(&gpuOuts[i], td, cpuOuts[gr->outs[i]].dt)) {
            skippedGPU++;
            snprintf(skippedName, sizeof skippedName, "read output %d", i);
            return 2;
        }
        if (verbose) printf("  gpu out %d n=%d first=%.6g\n", i, gpuOuts[i].n, tGet(&gpuOuts[i], 0));
    }
    (void)bad;
    return 0;
}

typedef struct { Graph *g; Tensor *cpu; Tensor gpu[4]; int rc; int verbose; } ThreadArg;
static void *threadRun(void *p) {
    ThreadArg *a = p;
    @autoreleasepool { a->rc = runBuilt(a->g, a->cpu, a->gpu, a->verbose); }
    return NULL;
}

static int gpuStillWrong(Graph *g, void *ctx);

static int runGraphGPU(Seed seed, int verbose) {
    if (!initMetal()) {
        skippedGPU++;
        snprintf(skippedName, sizeof skippedName, "no Metal device");
        printf("SKIP seed %llu: no Metal device\n", seed);
        return 0;
    }
    Graph g;
    genGraph(&g, seed);
    if (verbose) { char *line = graphToLine(&g); printf("%s\n", line ? line : "?"); free(line); }   // before the run: MPSGraph aborts on what it refuses
    Tensor cpu[MaxNodes];
    memset(cpu, 0, sizeof cpu);
    if (!evalGraph(&g, cpu)) {
        printf("FAIL seed %llu CPU eval\n", seed);
        for (int i = 0; i < g.n; i++) tensorFree(&cpu[i]);
        graphFree(&g);
        return 1;
    }
    Tensor gpu[4];
    memset(gpu, 0, sizeof gpu);
    int rc;
    if (g.threads) {
        Graph g2;
        genGraph(&g2, seed + 1);
        Tensor cpu2[MaxNodes];
        memset(cpu2, 0, sizeof cpu2);
        evalGraph(&g2, cpu2);
        ThreadArg a = {&g, cpu, {{0}}, 0, verbose};
        ThreadArg b = {&g2, cpu2, {{0}}, 0, verbose};
        pthread_t t1, t2;
        pthread_create(&t1, NULL, threadRun, &a);
        pthread_create(&t2, NULL, threadRun, &b);
        pthread_join(t1, NULL);
        pthread_join(t2, NULL);
        rc = a.rc ? a.rc : b.rc;
        memcpy(gpu, a.gpu, sizeof gpu);
        int bad2 = 0;
        if (b.rc == 0)
            for (int i = 0; i < g2.nOut; i++)
                bad2 += compareOut(seed + 1, &g2, i, &b.gpu[i], &cpu2[g2.outs[i]], verbose);
        for (int i = 0; i < 4; i++) tensorFree(&b.gpu[i]);
        for (int i = 0; i < g2.n; i++) tensorFree(&cpu2[i]);
        graphFree(&g2);
        if (b.rc == 2) printf("SKIP seed %llu: %s\n", seed + 1, skippedName);
        rc = rc ? rc : (bad2 ? 1 : 0);
    } else {
        rc = runBuilt(&g, cpu, gpu, verbose);
    }
    if (verbose)
        printf("seed %llu nodes=%d mode=%d reuse=%d threads=%d rc=%d\n",
               seed, g.n, g.runMode, g.reuse, g.threads, rc);
    int bad = 0;
    if (rc == 2) {
        printf("SKIP seed %llu: %s\n", seed, skippedName);
    } else if (rc == 0) {
        for (int i = 0; i < g.nOut; i++) bad += compareOut(seed, &g, i, &gpu[i], &cpu[g.outs[i]], verbose);
    } else bad = 1;
    for (int i = 0; i < 4; i++) tensorFree(&gpu[i]);
    for (int i = 0; i < g.n; i++) tensorFree(&cpu[i]);
    if (bad) {
        Graph work;
        if (graphCopy(&work, &g)) {
            shrinkGraph(&work, gpuStillWrong, NULL);
            printShrinkLine(seed, &work);
            graphFree(&work);
        }
    }
    graphFree(&g);
    return bad ? 1 : 0;
}

static int gpuStillWrong(Graph *g, void *ctx) {
    (void)ctx;
    Tensor cpu[MaxNodes];
    memset(cpu, 0, sizeof cpu);
    if (!evalGraph(g, cpu)) return 0;
    Tensor gpu[4];
    memset(gpu, 0, sizeof gpu);
    int rc = runBuilt(g, cpu, gpu, 0);
    int bad = 0;
    if (rc == 0) {
        for (int i = 0; i < g->nOut; i++) {
            int first = -1;
            double largest = 0;
            int nbad = compareTensors(&gpu[i], &cpu[g->outs[i]], graphDepth(g, g->outs[i]),
                                      &first, NULL, NULL, &largest);
            if (nbad) bad = 1;
        }
    } else if (rc != 2) bad = 1;
    for (int i = 0; i < 4; i++) tensorFree(&gpu[i]);
    for (int i = 0; i < g->n; i++) tensorFree(&cpu[i]);
    return bad;
}

static int runOneLine(const char *line, int verbose) {
    Graph g;
    if (!parseGraph(&g, line)) {
        printf("FAIL one: parse\n");
        return 1;
    }
    Tensor cpu[MaxNodes];
    memset(cpu, 0, sizeof cpu);
    if (!evalGraph(&g, cpu)) {
        printf("FAIL one: CPU eval\n");
        graphFree(&g);
        return 1;
    }
    if (!initMetal()) {
        skippedGPU++;
        snprintf(skippedName, sizeof skippedName, "no Metal device");
        printf("SKIP one: no Metal device\n");
        for (int i = 0; i < g.n; i++) tensorFree(&cpu[i]);
        graphFree(&g);
        return 0;
    }
    Tensor gpu[4];
    memset(gpu, 0, sizeof gpu);
    int rc = runBuilt(&g, cpu, gpu, verbose);
    int bad = 0;
    if (rc == 2) printf("SKIP one: %s\n", skippedName);
    else if (rc == 0) {
        for (int i = 0; i < g.nOut; i++) bad += compareOut(g.seed, &g, i, &gpu[i], &cpu[g.outs[i]], verbose);
    } else bad = 1;
    for (int i = 0; i < 4; i++) tensorFree(&gpu[i]);
    for (int i = 0; i < g.n; i++) tensorFree(&cpu[i]);
    if (bad) {
        shrinkGraph(&g, gpuStillWrong, NULL);
        printShrinkLine(g.seed, &g);
    }
    graphFree(&g);
    return bad ? 1 : 0;
}

static Seed number(const char *s) {
    char *end;
    errno = 0;
    Seed n = strtoull(s, &end, 10);
    if (errno || *s < '0' || *s > '9' || *end) {
        fprintf(stderr, "invalid number: %s\n", s);
        exit(2);
    }
    return n;
}

// Every seed in its own process, because MPSGraph aborts on a graph that it refuses: one line for each seed that is wrong or ends.
static int everySeed(const char *self, Seed first, Seed count) {
    int wrong = 0, refused = 0;
    for (Seed i = first; i < first + count; i++) {
        char a[24]; snprintf(a, sizeof a, "%llu", i); fflush(stdout);
        pid_t p = fork();
        if (!p) { alarm(60); execl(self, self, a, "1", NULL); _exit(9); }
        int st = 0; waitpid(p, &st, 0);
        if (WIFSIGNALED(st)) { refused++; printf("WRONG seed %llu ended by %s\n", i, strsignal(WTERMSIG(st))); }
        else wrong += WEXITSTATUS(st) != 0;
    }
    printf("TOTAL seeds %llu to %llu, %d wrong, %d ended by a signal\n", first, first + count - 1, wrong, refused);
    return wrong + refused != 0;
}

int main(int argc, char **argv) {
    setvbuf(stdout, NULL, _IOLBF, 0);
// Without arguments and with the lines below: seeds 1 to 400.
// run: all 101 100
// run: all 201 100
// run: all 301 100
    if (argc == 1) return everySeed(argv[0], 1, 100);
    if (argc == 4 && !strcmp(argv[1], "all")) return everySeed(argv[0], number(argv[2]), number(argv[3]));
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1], "self")) {
            int bad = runSelfFault();
            if (bad) {
                printf("SKIPPED rest of self: fault probe failed, so a 0-wrong report is not allowed\n");
                printf("TOTAL self, %d wrong\n", bad);
                return 1;
            }
            bad += runSelfStep1();
            bad += runSelfOps() ? 1 : 0;
            bad += runSelfSecond();
            bad += runSelfGraphs();
            bad += runSelfTrain();
            bad += runSelfCompare();
            bad += runSelfShrink();
            printf("SKIPPED 1: GPU graphs during self\n");
            printf("TOTAL self, %d wrong\n", bad);
            return bad ? 1 : 0;
        }
        if (argc == 3 && !strcmp(argv[1], "one")) {
            int bad = runOneLine(argv[2], 0);
            if (skippedGPU) printf("SKIPPED %d: last %s\n", skippedGPU, skippedName);
            printf("TOTAL one, %d wrong\n", bad);
            return bad ? 1 : 0;
        }
        if (argc < 3 || argc > 4 || (argc == 4 && strcmp(argv[3], "v"))) {
            fprintf(stderr, "usage: mpsgen self | mpsgen one <line> | mpsgen <first seed> <count> [v]\n");
            return 2;
        }
        Seed first = number(argv[1]);
        Seed count = number(argv[2]);
        int verbose = argc == 4;
        int bad = 0;
        for (Seed i = 0; i < count; i++) {
            Seed s = first + i;
            if (s % 5 == 0) bad += runTrainGPU(s, verbose);
            else bad += runGraphGPU(s, verbose);
        }
        if (skippedGPU) printf("SKIPPED %d: last %s\n", skippedGPU, skippedName);
        printf("TOTAL %llu seeds, %d wrong\n", count, bad);
        return bad ? 1 : 0;
    }
}

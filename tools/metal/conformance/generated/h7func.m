/*
 * clang -fobjc-arc -std=gnu11 -Wall -Wextra -Werror h7func.m
 *     -framework Foundation -framework Metal -o h7func
 *
 * 18 scalar constant checks, 3 combined uint2/float4 constant checks,
 * and 11 function, pipeline, reflection and linking checks.
 */
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdbool.h>
#include <string.h>
#include <stddef.h>

typedef id<MTLComputePipelineState> Pipeline;
typedef id<MTLLibrary> Library;
typedef id<MTLFunction> Function;

static id<MTLDevice> dev;
static id<MTLCommandQueue> queue;
static Library baseLibrary;
static NSString *baseError;
static unsigned checks, bad;

static NSString *failure(uint64_t got, uint64_t want, NSUInteger index)
{
    return [NSString stringWithFormat:
        @"FAIL got %llu want %llu at %lu",
        (unsigned long long)got, (unsigned long long)want,
        (unsigned long)index];
}

static NSString *textFailure(NSString *got, NSString *want, NSUInteger index)
{
    return [NSString stringWithFormat:@"FAIL got %@ want %@ at %lu",
        got ?: @"nil", want ?: @"nil", (unsigned long)index];
}

static NSString *skip(NSString *reason)
{
    return [@"SKIP " stringByAppendingString:reason ?: @"unsupported"];
}

static NSString *unavailable(NSError *error, NSString *what)
{
    if (error)
        return skip([NSString stringWithFormat:@"%@: %@", what,
                     error.localizedDescription]);
    return textFailure(@"nil", what, 0);
}

static NSString *oneLine(NSString *s)
{
    return [[s componentsSeparatedByCharactersInSet:
             [NSCharacterSet newlineCharacterSet]]
             componentsJoinedByString:@" "];
}

static void report(const char *name, NSString *result)
{
    ++checks;
    if (!result) {
        printf("PASS %s\n", name);
    } else if ([result hasPrefix:@"SKIP "]) {
        printf("SKIP %s: %s\n", name,
               oneLine([result substringFromIndex:5]).UTF8String);
    } else {
        ++bad;
        NSString *s = [result hasPrefix:@"FAIL "]
            ? [result substringFromIndex:5] : result;
        printf("FAIL %s: %s\n", name, oneLine(s).UTF8String);
    }
}

static Library compileSource(NSString *source, NSError **error)
{
    MTLCompileOptions *options = [MTLCompileOptions new];
    options.languageVersion = MTLLanguageVersion3_0;
    return [dev newLibraryWithSource:source options:options error:error];
}

static Pipeline makePipeline(Function fn, MTLLinkedFunctions *linked,
                             BOOL multiple, NSUInteger maximum,
                             MTLComputePipelineReflection **reflection,
                             NSError **error)
{
    if (!fn)
        return nil;

    MTLComputePipelineDescriptor *d =
        [MTLComputePipelineDescriptor new];

    d.computeFunction = fn;
    d.threadGroupSizeIsMultipleOfThreadExecutionWidth = multiple;
    d.maxTotalThreadsPerThreadgroup = maximum;
    if (linked)
        d.linkedFunctions = linked;

    MTLPipelineOption options = MTLPipelineOptionNone;
    if (reflection) {
        options = MTLPipelineOptionBindingInfo |
                  MTLPipelineOptionBufferTypeInfo;
    }

    return [dev newComputePipelineStateWithDescriptor:d
                                             options:options
                                          reflection:reflection
                                               error:error];
}

static NSString *finish(id<MTLCommandBuffer> cb)
{
    [cb commit];
    [cb waitUntilCompleted];

    if (cb.status != MTLCommandBufferStatusCompleted) {
        return textFailure(
            [NSString stringWithFormat:@"%lu (%@)",
             (unsigned long)cb.status,
             cb.error.localizedDescription ?: @"no error text"],
            @"MTLCommandBufferStatusCompleted", 0);
    }
    return nil;
}

static NSString *execute(Pipeline p, const uint32_t *expected,
                         NSUInteger count, NSUInteger threads,
                         NSUInteger groupSize,
                         id<MTLBuffer> input,
                         id<MTLVisibleFunctionTable> table)
{
    if (!p)
        return textFailure(@"nil", @"pipeline", 0);

    if (!count || !threads || !groupSize ||
        threads % groupSize != 0 ||
        groupSize > p.maxTotalThreadsPerThreadgroup)
        return skip(@"unsupported dispatch dimensions");

    if (count > (16u * 1024u * 1024u) / sizeof(uint32_t))
        return skip(@"output exceeds test budget");

    NSUInteger bytes = count * sizeof(uint32_t);
    id<MTLBuffer> output =
        [dev newBufferWithLength:bytes
                         options:MTLResourceStorageModeShared];

    if (!output || !output.contents)
        return skip(@"shared output buffer unavailable");

    // A missing write cannot accidentally match its expected word.
    uint32_t *words = output.contents;
    for (NSUInteger i = 0; i < count; ++i)
        words[i] = ~expected[i];

    id<MTLCommandBuffer> cb = [queue commandBuffer];
    if (!cb)
        return textFailure(@"nil", @"command buffer", 0);

    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
    if (!enc)
        return textFailure(@"nil", @"compute encoder", 0);

    [enc setComputePipelineState:p];
    [enc setBuffer:output offset:0 atIndex:0];

    if (input)
        [enc setBuffer:input offset:0 atIndex:1];

    if (table)
        [enc setVisibleFunctionTable:table atBufferIndex:2];

    [enc dispatchThreadgroups:MTLSizeMake(threads / groupSize, 1, 1)
        threadsPerThreadgroup:MTLSizeMake(groupSize, 1, 1)];
    [enc endEncoding];

    NSString *error = finish(cb);
    if (error)
        return error;

    for (NSUInteger i = 0; i < count; ++i) {
        if (words[i] != expected[i])
            return failure(words[i], expected[i], i);
    }

    return nil;
}

static NSString *specializedRun(Library lib, NSString *name,
                                MTLFunctionConstantValues *values,
                                const uint32_t *expected,
                                NSUInteger count)
{
    NSError *error = nil;
    Function fn = [lib newFunctionWithName:name
                           constantValues:values
                                    error:&error];

    if (!fn)
        return unavailable(error, @"specialized function");

    error = nil;
    Pipeline p = makePipeline(fn, nil, NO, 0, NULL, &error);

    if (!p)
        return unavailable(error, @"compute pipeline");

    return execute(p, expected, count, 1, 1, nil, nil);
}

typedef struct {
    const char *name;
    const char *msl;
    MTLDataType type;
} ConstantKind;

static const ConstantKind kinds[] = {
    {"bool",   "bool",   MTLDataTypeBool},
    {"int",    "int",    MTLDataTypeInt},
    {"uint",   "uint",   MTLDataTypeUInt},
    {"float",  "float",  MTLDataTypeFloat},
    {"half",   "half",   MTLDataTypeHalf},
    {"short",  "short",  MTLDataTypeShort},
    {"uint2",  "uint2",  MTLDataTypeUInt2},
    {"float4", "float4", MTLDataTypeFloat4}
};

// Construct binary16 encodings of small positive powers of two.
// All floating-point inputs and conversions in this program are exact.
static uint16_t halfPower(unsigned exponent)
{
    return (uint16_t)((15u + exponent) << 10);
}

static NSString *makeBaseSource(void)
{
    NSMutableString *s = [NSMutableString stringWithString:
        @"#include <metal_stdlib>\n"
         "using namespace metal;\n"];

    for (unsigned k = 0; k < 8; ++k) {
        unsigned first = k * 2u;

        [s appendFormat:
            @"constant %s ca%u [[function_constant(%u)]];\n"
             "constant %s cb%u [[function_constant(%u)]];\n",
            kinds[k].msl, k, first,
            kinds[k].msl, k, first + 1u];
    }

    for (unsigned k = 0; k < 6; ++k) {
        [s appendFormat:
            @"kernel void test%u(device uint *out [[buffer(0)]]) {\n",
            k];

        if (k == 1 || k == 5) {
            [s appendFormat:
                @"    out[0]=as_type<uint>(int(ca%u));\n"
                 "    out[1]=as_type<uint>(int(cb%u));\n", k, k];
        } else {
            [s appendFormat:
                @"    out[0]=uint(ca%u);\n"
                 "    out[1]=uint(cb%u);\n", k, k];
        }

        [s appendString:@"}\n"];
    }

    [s appendString:
        @"kernel void testVectors(device uint *out [[buffer(0)]]) {\n"
         "    out[0]=ca6.x;\n"
         "    out[1]=ca6.y;\n"
         "    out[2]=cb6.x;\n"
         "    out[3]=cb6.y;\n"
         "    out[4]=uint(ca7.x);\n"
         "    out[5]=uint(ca7.y);\n"
         "    out[6]=uint(ca7.z);\n"
         "    out[7]=uint(ca7.w);\n"
         "    out[8]=uint(cb7.x);\n"
         "    out[9]=uint(cb7.y);\n"
         "    out[10]=uint(cb7.z);\n"
         "    out[11]=uint(cb7.w);\n"
         "}\n"
         "constant uint requiredValue [[function_constant(30)]];\n"
         "constant uint optionalValue [[function_constant(31)]];\n"
         "kernel void requiredTest(device uint *out [[buffer(0)]]) {\n"
         "    out[0]=requiredValue;\n"
         "}\n"
         "kernel void optionalTest(device uint *out [[buffer(0)]]) {\n"
         "    if (is_function_constant_defined(optionalValue)) {\n"
         "        out[0]=1u;\n"
         "        out[1]=optionalValue;\n"
         "    } else {\n"
         "        out[0]=0u;\n"
         "        out[1]=17u;\n"
         "    }\n"
         "}\n"
         "kernel void plain(device uint *out [[buffer(0)]],\n"
         "                  uint i [[thread_position_in_grid]]) {\n"
         "    out[i]=i*13u+7u;\n"
         "}\n"
         "struct Params {\n"
         "    uint first;\n"
         "    int second;\n"
         "    float third;\n"
         "    uint fourth;\n"
         "};\n"
         "kernel void inspect(device uint *result [[buffer(0)]],\n"
         "                    constant Params &params [[buffer(1)]]) {\n"
         "    result[0]=params.first+uint(params.second)\n"
         "             +uint(params.third)+params.fourth;\n"
         "}\n"];

    return s;
}

static void setConstantPair(MTLFunctionConstantValues *values,
                            unsigned kind, unsigned method,
                            const void *data, size_t stride)
{
    const ConstantKind *k = &kinds[kind];
    NSUInteger first = 2u * kind;

    if (method == 2) {
        [values setConstantValues:data
                            type:k->type
                       withRange:NSMakeRange(first, 2)];
        return;
    }

    for (unsigned i = 0; i < 2; ++i) {
        const void *value =
            (const unsigned char *)data + (size_t)i * stride;

        if (method == 0) {
            [values setConstantValue:value
                               type:k->type
                            atIndex:first + i];
        } else {
            NSString *name = [NSString stringWithFormat:
                              i ? @"cb%u" : @"ca%u", kind];
            [values setConstantValue:value
                               type:k->type
                           withName:name];
        }
    }
}

// Checks 1-18: six scalar types and three setter interfaces.
static NSString *constantCheck(unsigned kind, unsigned method)
{
    if (!baseLibrary)
        return skip(baseError);

    uint32_t expected[2] = {0, 0};

    bool bv[2] = {
        method != 1,
        method == 1
    };

    int32_t iv[2] = {
        -(int32_t)(113u + method * 7u),
        (int32_t)(291u + method * 13u)
    };

    uint32_t uv[2] = {
        UINT32_C(0x81234567) + method,
        UINT32_C(0xf1357924) - method
    };

    float fv[2] = {
        (float)(37u + method * 3u),
        (float)(1025u + method * 5u)
    };

    uint16_t hv[2] = {
        halfPower(2u + method),
        halfPower(7u + method)
    };

    int16_t sv[2] = {
        (int16_t)(-1200 - (int)method),
        (int16_t)(2300 + (int)method)
    };

    const void *data = NULL;
    size_t stride = 0;

    switch (kind) {
        case 0:
            data = bv;
            stride = sizeof(bv[0]);
            for (unsigned i = 0; i < 2; ++i)
                expected[i] = bv[i] ? 1u : 0u;
            break;

        case 1:
            data = iv;
            stride = sizeof(iv[0]);
            for (unsigned i = 0; i < 2; ++i)
                expected[i] = (uint32_t)iv[i];
            break;

        case 2:
            data = uv;
            stride = sizeof(uv[0]);
            memcpy(expected, uv, sizeof uv);
            break;

        case 3:
            data = fv;
            stride = sizeof(fv[0]);
            for (unsigned i = 0; i < 2; ++i)
                expected[i] = (uint32_t)fv[i];
            break;

        case 4:
            data = hv;
            stride = sizeof(hv[0]);
            expected[0] = 1u << (2u + method);
            expected[1] = 1u << (7u + method);
            break;

        case 5:
            data = sv;
            stride = sizeof(sv[0]);
            for (unsigned i = 0; i < 2; ++i)
                expected[i] = (uint32_t)(int32_t)sv[i];
            break;

        default:
            return skip(@"unknown scalar constant type");
    }

    MTLFunctionConstantValues *values =
        [MTLFunctionConstantValues new];

    setConstantPair(values, kind, method, data, stride);

    return specializedRun(baseLibrary,
        [NSString stringWithFormat:@"test%u", kind],
        values, expected, 2);
}

/*
 * Checks 19-21: both uint2 and float4 in every check.
 * Each range contains two adjacent constants of one type.
 * uint2 has an 8-byte stride; float4 has a 16-byte stride.
 * The output contains four uint2 components followed by eight
 * exactly representable float4 components converted to uint.
 */
static NSString *vectorCheck(unsigned method)
{
    if (!baseLibrary)
        return skip(baseError);

    _Alignas(8) uint32_t uv[4] = {
        23u + method,
        51u + method * 3u,
        UINT32_C(0xabcdef01) + method,
        UINT32_C(0x80000000) + method * 5u
    };

    _Alignas(16) float fv[8];
    uint32_t expected[12];

    for (unsigned i = 0; i < 4; ++i)
        expected[i] = uv[i];

    for (unsigned i = 0; i < 8; ++i) {
        uint32_t value = (i + 1u) * (i + 7u) * 13u +
                         method * 101u + 3u;
        fv[i] = (float)value;
        expected[4u + i] = (uint32_t)fv[i];
    }

    MTLFunctionConstantValues *values =
        [MTLFunctionConstantValues new];

    setConstantPair(values, 6, method, uv, 2u * sizeof(uint32_t));
    setConstantPair(values, 7, method, fv, 4u * sizeof(float));

    return specializedRun(baseLibrary, @"testVectors",
                          values, expected, 12);
}

// Check 22: a missing required constant must prevent specialization.
static NSString *missingRequired(void)
{
    if (!baseLibrary)
        return skip(baseError);

    MTLFunctionConstantValues *values =
        [MTLFunctionConstantValues new];

    NSError *error = nil;
    Function fn = [baseLibrary newFunctionWithName:@"requiredTest"
                                   constantValues:values
                                            error:&error];

    if (fn)
        return textFailure(@"function", @"nil", 0);

    if (!error)
        return textFailure(@"nil error", @"NSError", 1);

    return nil;
}

// Checks 23-24: optional constant absent and explicitly present.
static NSString *optionalCheck(BOOL present)
{
    if (!baseLibrary)
        return skip(baseError);

    MTLFunctionConstantValues *values =
        [MTLFunctionConstantValues new];

    uint32_t value = 19u * 23u + 11u;

    if (present)
        [values setConstantValue:&value
                           type:MTLDataTypeUInt
                        atIndex:31];

    uint32_t expected[2] = {
        present ? 1u : 0u,
        present ? value : 17u
    };

    return specializedRun(baseLibrary, @"optionalTest",
                          values, expected, 2);
}

// Check 25: inspect the unspecialized functions and all eight types.
static NSString *dictionaryCheck(void)
{
    if (!baseLibrary)
        return skip(baseError);

    for (unsigned k = 0; k < 8; ++k) {
        NSString *functionName = k < 6
            ? [NSString stringWithFormat:@"test%u", k]
            : @"testVectors";

        Function fn =
            [baseLibrary newFunctionWithName:functionName];

        if (!fn)
            return textFailure(@"nil", @"unspecialized function", k);

        NSDictionary<NSString *, MTLFunctionConstant *> *dict =
            fn.functionConstantsDictionary;

        for (unsigned i = 0; i < 2; ++i) {
            NSString *name = [NSString stringWithFormat:
                              i ? @"cb%u" : @"ca%u", k];
            MTLFunctionConstant *c = dict[name];
            NSUInteger index = 2u * k + i;

            if (!c)
                return textFailure(@"missing", name, index);
            if (![c.name isEqualToString:name])
                return textFailure(c.name, name, index);
            if (c.index != index)
                return failure(c.index, index, index);
            if (c.type != kinds[k].type)
                return failure(c.type, kinds[k].type, index);
            if (!c.required)
                return failure(0, 1, index);
        }
    }

    Function optional =
        [baseLibrary newFunctionWithName:@"optionalTest"];

    if (!optional)
        return textFailure(@"nil", @"optionalTest", 31);

    MTLFunctionConstant *c =
        optional.functionConstantsDictionary[@"optionalValue"];

    if (!c)
        return textFailure(@"missing", @"optionalValue", 31);
    if (c.required)
        return failure(1, 0, 31);
    if (c.index != 31)
        return failure(c.index, 31, 31);
    if (c.type != MTLDataTypeUInt)
        return failure(c.type, MTLDataTypeUInt, 31);

    return nil;
}

/*
 * Checks 26-27.
 * The multiple flag is an application promise, not an assertion that
 * the compiler must choose a particular execution width.
 */
static NSString *descriptorCheck(BOOL useMaximum)
{
    if (!baseLibrary)
        return skip(baseError);

    Function fn = [baseLibrary newFunctionWithName:@"plain"];

    if (!fn)
        return textFailure(@"nil", @"plain function", 0);

    NSError *error = nil;
    Pipeline reference = makePipeline(fn, nil, NO, 0, NULL, &error);

    if (!reference)
        return unavailable(error, @"reference pipeline");

    NSUInteger maximum = 0;

    if (useMaximum) {
        maximum = reference.threadExecutionWidth;

        if (!maximum ||
            maximum > reference.maxTotalThreadsPerThreadgroup ||
            maximum > dev.maxThreadsPerThreadgroup.width)
            return skip(@"no supported threadgroup width");
    }

    MTLComputePipelineDescriptor *d =
        [MTLComputePipelineDescriptor new];

    if (d.maxTotalThreadsPerThreadgroup != 0)
        return failure(d.maxTotalThreadsPerThreadgroup, 0, 0);

    d.computeFunction = fn;
    d.threadGroupSizeIsMultipleOfThreadExecutionWidth = !useMaximum;
    d.maxTotalThreadsPerThreadgroup = maximum;

    if (d.threadGroupSizeIsMultipleOfThreadExecutionWidth != !useMaximum)
        return failure(d.threadGroupSizeIsMultipleOfThreadExecutionWidth,
                       !useMaximum, 1);

    if (d.maxTotalThreadsPerThreadgroup != maximum)
        return failure(d.maxTotalThreadsPerThreadgroup, maximum, 2);

    error = nil;
    Pipeline p = [dev newComputePipelineStateWithDescriptor:d
                         options:MTLPipelineOptionNone
                      reflection:NULL
                           error:&error];

    if (!p)
        return unavailable(error, @"descriptor pipeline");

    NSUInteger groupSize = useMaximum
        ? maximum : p.threadExecutionWidth;

    if (!groupSize)
        return failure(0, 1, 3);

    if (groupSize > p.maxTotalThreadsPerThreadgroup ||
        groupSize > dev.maxThreadsPerThreadgroup.width)
        return skip(@"requested legal dispatch size unavailable");

    if (groupSize > 4096)
        return skip(@"threadgroup exceeds test budget");

    NSUInteger count = 2u * groupSize;
    uint32_t expected[8192];

    for (NSUInteger i = 0; i < count; ++i)
        expected[i] = (uint32_t)i * 13u + 7u;

    return execute(p, expected, count, count, groupSize, nil, nil);
}

typedef struct {
    uint32_t first;
    int32_t second;
    float third;
    uint32_t fourth;
} HostParams;

_Static_assert(sizeof(HostParams) == 4u * sizeof(uint32_t),
               "HostParams must contain no padding");

// Checks 28-29: binding metadata and individual structure members.
static NSString *reflectionCheck(BOOL members)
{
    if (!baseLibrary)
        return skip(baseError);

    Function fn = [baseLibrary newFunctionWithName:@"inspect"];

    if (!fn)
        return textFailure(@"nil", @"inspect function", 0);

    NSError *error = nil;
    MTLComputePipelineReflection *reflection = nil;
    Pipeline p = makePipeline(fn, nil, NO, 0, &reflection, &error);

    if (!p)
        return unavailable(error, @"reflection pipeline");

    if (!reflection)
        return textFailure(@"nil", @"pipeline reflection", 0);

    id<MTLBufferBinding> result = nil;
    id<MTLBufferBinding> params = nil;

    for (id<MTLBinding> b in reflection.bindings) {
        if ([b.name isEqualToString:@"result"]) {
            if (b.type != MTLBindingTypeBuffer)
                return failure(b.type, MTLBindingTypeBuffer, 0);
            result = (id<MTLBufferBinding>)b;
        }

        if ([b.name isEqualToString:@"params"]) {
            if (b.type != MTLBindingTypeBuffer)
                return failure(b.type, MTLBindingTypeBuffer, 1);
            params = (id<MTLBufferBinding>)b;
        }
    }

    if (!result)
        return textFailure(@"missing binding", @"result", 0);

    if (!params)
        return textFailure(@"missing binding", @"params", 1);

    if (!members) {
        if (result.index != 0)
            return failure(result.index, 0, 0);

        if (params.index != 1)
            return failure(params.index, 1, 1);

        if (params.bufferDataType != MTLDataTypeStruct)
            return failure(params.bufferDataType, MTLDataTypeStruct, 2);

        if (params.bufferDataSize != sizeof(HostParams))
            return failure(params.bufferDataSize, sizeof(HostParams), 3);
    } else {
        MTLStructType *st = params.bufferStructType;

        if (!st)
            return textFailure(@"nil", @"MTLStructType", 0);

        NSString *names[] = {
            @"first", @"second", @"third", @"fourth"
        };

        const NSUInteger offsets[] = {
            offsetof(HostParams, first),
            offsetof(HostParams, second),
            offsetof(HostParams, third),
            offsetof(HostParams, fourth)
        };

        const MTLDataType types[] = {
            MTLDataTypeUInt,
            MTLDataTypeInt,
            MTLDataTypeFloat,
            MTLDataTypeUInt
        };

        for (unsigned i = 0; i < 4; ++i) {
            MTLStructMember *m = [st memberByName:names[i]];

            if (!m)
                return textFailure(@"missing member", names[i], i);
            if (![m.name isEqualToString:names[i]])
                return textFailure(m.name, names[i], i);
            if (m.offset != offsets[i])
                return failure(m.offset, offsets[i], i);
            if (m.dataType != types[i])
                return failure(m.dataType, types[i], i);
        }
    }

    HostParams h = {23u, 19, 37.0f, 41u};
    uint32_t expected = h.first + (uint32_t)h.second +
                        (uint32_t)h.third + h.fourth;

    id<MTLBuffer> input =
        [dev newBufferWithBytes:&h
                         length:sizeof h
                        options:MTLResourceStorageModeShared];

    if (!input)
        return skip(@"shared parameter buffer unavailable");

    return execute(p, &expected, 1, 1, 1, input, nil);
}

/*
 * Check 30: visible function table with a run-time index.
 * The input buffer contains only valid indices; both slots are populated.
 */
static NSString *visibleCheck(void)
{
    if (![dev supportsFunctionPointers])
        return skip(@"supportsFunctionPointers is false");

    NSString *source =
        @"#include <metal_stdlib>\n"
         "using namespace metal;\n"
         "typedef uint (*Operation)(uint);\n"
         "[[visible]] uint opA(uint x) { return x*3u+5u; }\n"
         "[[visible]] uint opB(uint x) { return (x^91u)+17u; }\n"
         "kernel void indirect(\n"
         "    device uint *out [[buffer(0)]],\n"
         "    const device uint *indices [[buffer(1)]],\n"
         "    visible_function_table<Operation> functions [[buffer(2)]],\n"
         "    uint i [[thread_position_in_grid]]) {\n"
         "    uint k=indices[i];\n"
         "    out[i]=functions[k](i+11u);\n"
         "}\n";

    NSError *error = nil;
    Library lib = compileSource(source, &error);

    if (!lib)
        return unavailable(error, @"visible-function library");

    Function a = [lib newFunctionWithName:@"opA"];
    Function b = [lib newFunctionWithName:@"opB"];
    Function kernel = [lib newFunctionWithName:@"indirect"];

    if (!a || !b || !kernel)
        return textFailure(@"nil", @"visible and kernel functions", 0);

    MTLLinkedFunctions *linked = [MTLLinkedFunctions new];
    linked.functions = @[a, b];

    error = nil;
    Pipeline p = makePipeline(kernel, linked, NO, 0, NULL, &error);

    if (!p)
        return unavailable(error, @"visible-function pipeline");

    MTLVisibleFunctionTableDescriptor *td =
        [MTLVisibleFunctionTableDescriptor new];
    td.functionCount = 2;

    id<MTLVisibleFunctionTable> table =
        [p newVisibleFunctionTableWithDescriptor:td];

    if (!table)
        return textFailure(@"nil", @"visible function table", 0);

    id<MTLFunctionHandle> ha = [p functionHandleWithFunction:a];
    id<MTLFunctionHandle> hb = [p functionHandleWithFunction:b];

    if (!ha || !hb)
        return textFailure(@"nil", @"linked function handles", 0);

    [table setFunction:ha atIndex:0];
    [table setFunction:hb atIndex:1];

    enum { N = 64 };
    uint32_t indices[N], expected[N];

    for (uint32_t i = 0; i < N; ++i) {
        indices[i] = ((i * 17u + 3u) ^ (i >> 2)) & 1u;
        uint32_t x = i + 11u;
        expected[i] = indices[i]
            ? (x ^ 91u) + 17u
            : x * 3u + 5u;
    }

    id<MTLBuffer> input =
        [dev newBufferWithBytes:indices
                         length:sizeof indices
                        options:MTLResourceStorageModeShared];

    if (!input)
        return skip(@"shared index buffer unavailable");

    return execute(p, expected, N, N, 1, input, table);
}

/*
 * Directly called private functions use a [[visible]] declaration.
 * The pipeline resolves the declaration through privateFunctions.
 * No dynamic-library extern declaration or function pointer is needed.
 */
static NSString *privateRun(Function target, NSString *functionName,
                            const uint32_t *expected, NSUInteger count)
{
    NSString *source = [NSString stringWithFormat:
        @"#include <metal_stdlib>\n"
         "using namespace metal;\n"
         "[[visible]] uint %@(uint);\n"
         "kernel void direct(device uint *out [[buffer(0)]],\n"
         "                   uint i [[thread_position_in_grid]]) {\n"
         "    out[i]=%@(i+9u);\n"
         "}\n", functionName, functionName];

    NSError *error = nil;
    Library caller = compileSource(source, &error);

    if (!caller)
        return unavailable(error, @"private caller library");

    Function kernel = [caller newFunctionWithName:@"direct"];

    if (!kernel)
        return textFailure(@"nil", @"direct kernel", 0);

    MTLLinkedFunctions *linked = [MTLLinkedFunctions new];
    linked.privateFunctions = @[target];

    error = nil;
    Pipeline p = makePipeline(kernel, linked, NO, 0, NULL, &error);

    if (!p)
        return unavailable(error, @"private-link pipeline");

    return execute(p, expected, count, count, 1, nil, nil);
}

// Check 31: direct AIR-level private linking, without a pointer gate.
static NSString *privateCheck(void)
{
    NSString *source =
        @"#include <metal_stdlib>\n"
         "using namespace metal;\n"
         "[[visible]] uint privateOp(uint x) {\n"
         "    return (x*7u+13u)^123u;\n"
         "}\n";

    NSError *error = nil;
    Library lib = compileSource(source, &error);

    if (!lib)
        return unavailable(error, @"private function library");

    Function target = [lib newFunctionWithName:@"privateOp"];

    if (!target)
        return textFailure(@"nil", @"privateOp", 0);

    enum { N = 48 };
    uint32_t expected[N];

    for (uint32_t i = 0; i < N; ++i) {
        uint32_t x = i + 9u;
        expected[i] = (x * 7u + 13u) ^ 123u;
    }

    return privateRun(target, @"privateOp", expected, N);
}

/*
 * Check 32: graph output = addStep(mulStep(input)).
 * The output node is separate from the graph's nodes array.
 * The stitched function is linked privately, without a pointer gate.
 */
static NSString *stitchCheck(void)
{
    NSString *source =
        @"#include <metal_stdlib>\n"
         "using namespace metal;\n"
         "[[stitchable]] uint mulStep(uint x) { return x*5u; }\n"
         "[[stitchable]] uint addStep(uint x) { return x+29u; }\n";

    NSError *error = nil;
    Library lib = compileSource(source, &error);

    if (!lib)
        return unavailable(error, @"stitchable-function library");

    Function mul = [lib newFunctionWithName:@"mulStep"];
    Function add = [lib newFunctionWithName:@"addStep"];

    if (!mul || !add)
        return textFailure(@"nil", @"stitchable functions", 0);

    MTLFunctionStitchingInputNode *input =
        [[MTLFunctionStitchingInputNode alloc]
            initWithArgumentIndex:0];

    MTLFunctionStitchingFunctionNode *n0 =
        [[MTLFunctionStitchingFunctionNode alloc]
            initWithName:@"mulStep"
               arguments:@[input]
     controlDependencies:@[]];

    MTLFunctionStitchingFunctionNode *n1 =
        [[MTLFunctionStitchingFunctionNode alloc]
            initWithName:@"addStep"
               arguments:@[n0]
     controlDependencies:@[]];

    MTLFunctionStitchingGraph *graph =
        [[MTLFunctionStitchingGraph alloc]
            initWithFunctionName:@"stitchedOp"
                           nodes:@[n0]
                      outputNode:n1
                      attributes:@[]];

    MTLStitchedLibraryDescriptor *d =
        [MTLStitchedLibraryDescriptor new];

    d.functions = @[mul, add];
    d.functionGraphs = @[graph];

    error = nil;

    // MTLDevice: newLibraryWithStitchedDescriptor:error:
    // https://developer.apple.com/documentation/metal/mtldevice/makelibrary(stitcheddescriptor:)
    Library stitched =
        [dev newLibraryWithStitchedDescriptor:d error:&error];

    if (!stitched)
        return unavailable(error, @"stitched library");

    Function target =
        [stitched newFunctionWithName:@"stitchedOp"];

    if (!target)
        return textFailure(@"nil", @"stitchedOp", 0);

    enum { N = 48 };
    uint32_t expected[N];

    for (uint32_t i = 0; i < N; ++i) {
        uint32_t x = i + 9u;
        uint32_t intermediate = x * 5u;
        expected[i] = intermediate + 29u;
    }

    return privateRun(target, @"stitchedOp", expected, N);
}

static NSString *runExtra(unsigned index)
{
    switch (index) {
        case 0:  return missingRequired();
        case 1:  return optionalCheck(NO);
        case 2:  return optionalCheck(YES);
        case 3:  return dictionaryCheck();
        case 4:  return descriptorCheck(NO);
        case 5:  return descriptorCheck(YES);
        case 6:  return reflectionCheck(NO);
        case 7:  return reflectionCheck(YES);
        case 8:  return visibleCheck();
        case 9:  return privateCheck();
        case 10: return stitchCheck();
        default: return skip(@"unknown check");
    }
}

int main(void)
{
    setvbuf(stdout, NULL, _IOLBF, 0);

    @autoreleasepool {
        dev = MTLCreateSystemDefaultDevice();

        if (dev)
            queue = [dev newCommandQueue];

        if (dev && queue) {
            NSError *error = nil;
            baseLibrary = compileSource(makeBaseSource(), &error);

            if (!baseLibrary)
                baseError = error.localizedDescription ?:
                            @"base shader library unavailable";
        }
    }

    static const char *const methods[] = {
        "index",
        "name",
        "range"
    };

    static const char *const extra[] = {
        "missing_required",
        "optional_absent",
        "optional_present",
        "constant_dictionary",
        "pipeline_multiple",
        "pipeline_maximum",
        "binding_reflection",
        "struct_reflection",
        "visible_table",
        "private_link",
        "stitch_graph"
    };

    _Static_assert(6u * 3u + 3u +
                   sizeof extra / sizeof extra[0] == 32u,
                   "Exactly 32 checks are required");

    for (unsigned k = 0; k < 6; ++k) {
        for (unsigned m = 0; m < 3; ++m) {
            @autoreleasepool {
                char name[64];
                snprintf(name, sizeof name, "%s_%s",
                         kinds[k].name, methods[m]);

                NSString *result;

                if (!dev)
                    result = skip(@"no Metal device");
                else if (!queue)
                    result = skip(@"no command queue");
                else
                    result = constantCheck(k, m);

                report(name, result);
            }
        }
    }

    for (unsigned m = 0; m < 3; ++m) {
        @autoreleasepool {
            char name[64];
            snprintf(name, sizeof name, "uint2_float4_%s", methods[m]);

            NSString *result;

            if (!dev)
                result = skip(@"no Metal device");
            else if (!queue)
                result = skip(@"no command queue");
            else
                result = vectorCheck(m);

            report(name, result);
        }
    }

    for (unsigned i = 0; i < sizeof extra / sizeof extra[0]; ++i) {
        @autoreleasepool {
            NSString *result;

            if (!dev)
                result = skip(@"no Metal device");
            else if (!queue)
                result = skip(@"no command queue");
            else
                result = runExtra(i);

            report(extra[i], result);
        }
    }

    printf("DONE %u checks, %u bad\n", checks, bad);
    return bad == 0 ? 0 : 1;
}

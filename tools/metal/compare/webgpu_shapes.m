// webgpu_shapes: shaders as the WebGPU compilers write them; runs the kernels with buffer 0 = 1,2,3.. and the others zero, one threadgroup; prints buffer 1
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
static struct { const char *n; NSString *s; } K[] = {
  {"ptr0", @R"MSL(#ifdef __clang__
#pragma clang diagnostic ignored "-Wall"
#endif

#pragma METAL fp math_mode(relaxed)
#include <metal_stdlib>
using namespace metal;

struct tint_module_vars_struct {
  const device int4* input;
  device array<array<array<int4, 2>, 3>, 2>* output;
};

void f2(thread array<int4, 2>* const p, tint_module_vars_struct tint_module_vars) {
  (*p)[1] = (*tint_module_vars.input);
}

void f1(thread array<array<int4, 2>, 3>* const p, tint_module_vars_struct tint_module_vars) {
  (f2((&(*p)[0]), tint_module_vars));
  (f2((&(*p)[2]), tint_module_vars));
}

void f0(thread array<array<array<int4, 2>, 3>, 2>* const p, tint_module_vars_struct tint_module_vars) {
  (f1((&(*p)[0]), tint_module_vars));
}

[[max_total_threads_per_threadgroup(1)]]
kernel void k(const device int4* input [[buffer(0)]], device array<array<array<int4, 2>, 3>, 2>* output [[buffer(1)]]) {
  tint_module_vars_struct const tint_module_vars = tint_module_vars_struct{.input=input, .output=output};
  array<array<array<int4, 2>, 3>, 2> v = {};
  (f0((&v), tint_module_vars));
  (*tint_module_vars.output) = v;
}
)MSL"},
  {"zero2", @R"MSL(#ifdef __clang__
#pragma clang diagnostic ignored "-Wall"
#endif

#pragma METAL fp math_mode(relaxed)
#include <metal_stdlib>
using namespace metal;

struct Output {
  /* 0x0000 */ atomic_uint failed;
};

struct TestType_ArrayElement {
  float2x2 member0;
};

struct tint_module_vars_struct {
  device Output* output;
  const constant uint* zero;
  threadgroup array<TestType_ArrayElement, 3>* testVar;
};

struct tint_symbol_1 {
  array<TestType_ArrayElement, 3> tint_symbol;
};

void main_inner(uint tint_local_index, tint_module_vars_struct tint_module_vars) {
  if ((tint_local_index < 3u)) {
    (*tint_module_vars.testVar)[tint_local_index] = TestType_ArrayElement{};
  }
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  {
    uint2 tint_loop_idx = uint2(4294967295u);
    uint i0 = 0u;
    while(true) {
      if (all((tint_loop_idx == uint2(0u)))) {
        break;
      }
      if ((i0 < (3u + (*tint_module_vars.zero)))) {
      } else {
        break;
      }
      {
        uint2 tint_loop_idx_1 = uint2(4294967295u);
        uint c2 = 0u;
        while(true) {
          if (all((tint_loop_idx_1 == uint2(0u)))) {
            break;
          }
          if ((c2 < (2u + (*tint_module_vars.zero)))) {
          } else {
            break;
          }
          {
            uint r2 = 0u;
            while(true) {
              if ((r2 < 2u)) {
              } else {
                break;
              }
              if (((*tint_module_vars.testVar)[min(i0, 2u)].member0[min(c2, 1u)][r2] != 0.0f)) {
                (atomic_store_explicit((&(*tint_module_vars.output).failed), 1u, memory_order_relaxed));
              }
              {
                r2 = (r2 + 1u);
              }
            }
          }
          {
            uint const tint_low_inc_1 = (tint_loop_idx_1.x - 1u);
            tint_loop_idx_1.x = tint_low_inc_1;
            uint const tint_carry_1 = uint((tint_low_inc_1 == 4294967295u));
            tint_loop_idx_1.y = (tint_loop_idx_1.y - tint_carry_1);
            c2 = (c2 + 1u);
          }
        }
      }
      {
        uint const tint_low_inc = (tint_loop_idx.x - 1u);
        tint_loop_idx.x = tint_low_inc;
        uint const tint_carry = uint((tint_low_inc == 4294967295u));
        tint_loop_idx.y = (tint_loop_idx.y - tint_carry);
        i0 = (i0 + 1u);
      }
    }
  }
}

[[max_total_threads_per_threadgroup(47)]]
kernel void k(uint tint_local_index [[thread_index_in_threadgroup]], device Output* output [[buffer(0)]], const constant uint* zero [[buffer(1)]], threadgroup tint_symbol_1* v_1 [[threadgroup(0)]]) {
  tint_module_vars_struct const tint_module_vars = tint_module_vars_struct{.output=output, .zero=zero, .testVar=(&(*v_1).tint_symbol)};
  (main_inner(tint_local_index, tint_module_vars));
}
)MSL"},
  {"zero9", @R"MSL(#ifdef __clang__
#pragma clang diagnostic ignored "-Wall"
#endif

#pragma METAL fp math_mode(relaxed)
#include <metal_stdlib>
using namespace metal;

struct Output {
  /* 0x0000 */ atomic_uint failed;
};

struct TestType_ArrayElement {
  float3x4 member0;
};

struct tint_module_vars_struct {
  device Output* output;
  const constant uint* zero;
  threadgroup array<TestType_ArrayElement, 3>* testVar;
};

struct tint_symbol_1 {
  array<TestType_ArrayElement, 3> tint_symbol;
};

void main_inner(uint tint_local_index, tint_module_vars_struct tint_module_vars) {
  if ((tint_local_index < 3u)) {
    (*tint_module_vars.testVar)[tint_local_index] = TestType_ArrayElement{};
  }
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  {
    uint2 tint_loop_idx = uint2(4294967295u);
    uint i0 = 0u;
    while(true) {
      if (all((tint_loop_idx == uint2(0u)))) {
        break;
      }
      if ((i0 < (3u + (*tint_module_vars.zero)))) {
      } else {
        break;
      }
      {
        uint2 tint_loop_idx_1 = uint2(4294967295u);
        uint c2 = 0u;
        while(true) {
          if (all((tint_loop_idx_1 == uint2(0u)))) {
            break;
          }
          if ((c2 < (3u + (*tint_module_vars.zero)))) {
          } else {
            break;
          }
          {
            uint r2 = 0u;
            while(true) {
              if ((r2 < 4u)) {
              } else {
                break;
              }
              if (((*tint_module_vars.testVar)[min(i0, 2u)].member0[min(c2, 2u)][r2] != 0.0f)) {
                (atomic_store_explicit((&(*tint_module_vars.output).failed), 1u, memory_order_relaxed));
              }
              {
                r2 = (r2 + 1u);
              }
            }
          }
          {
            uint const tint_low_inc_1 = (tint_loop_idx_1.x - 1u);
            tint_loop_idx_1.x = tint_low_inc_1;
            uint const tint_carry_1 = uint((tint_low_inc_1 == 4294967295u));
            tint_loop_idx_1.y = (tint_loop_idx_1.y - tint_carry_1);
            c2 = (c2 + 1u);
          }
        }
      }
      {
        uint const tint_low_inc = (tint_loop_idx.x - 1u);
        tint_loop_idx.x = tint_low_inc;
        uint const tint_carry = uint((tint_low_inc == 4294967295u));
        tint_loop_idx.y = (tint_loop_idx.y - tint_carry);
        i0 = (i0 + 1u);
      }
    }
  }
}

[[max_total_threads_per_threadgroup(47)]]
kernel void k(uint tint_local_index [[thread_index_in_threadgroup]], device Output* output [[buffer(0)]], const constant uint* zero [[buffer(1)]], threadgroup tint_symbol_1* v_1 [[threadgroup(0)]]) {
  tint_module_vars_struct const tint_module_vars = tint_module_vars_struct{.output=output, .zero=zero, .testVar=(&(*v_1).tint_symbol)};
  (main_inner(tint_local_index, tint_module_vars));
}
)MSL"},
  {"zero14", @R"MSL(#ifdef __clang__
#pragma clang diagnostic ignored "-Wall"
#endif

#pragma METAL fp math_mode(relaxed)
#include <metal_stdlib>
using namespace metal;

struct Output {
  /* 0x0000 */ atomic_uint failed;
};

struct TestType_ArrayElement {
  float member0;
  float4 member1;
  float2x2 member2;
};

struct tint_module_vars_struct {
  device Output* output;
  const constant uint* zero;
  threadgroup array<TestType_ArrayElement, 3>* testVar;
};

struct tint_symbol_1 {
  array<TestType_ArrayElement, 3> tint_symbol;
};

void main_inner(uint tint_local_index, tint_module_vars_struct tint_module_vars) {
  if ((tint_local_index < 3u)) {
    (*tint_module_vars.testVar)[tint_local_index] = TestType_ArrayElement{};
  }
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  {
    uint2 tint_loop_idx = uint2(4294967295u);
    uint i0 = 0u;
    while(true) {
      if (all((tint_loop_idx == uint2(0u)))) {
        break;
      }
      if ((i0 < (3u + (*tint_module_vars.zero)))) {
      } else {
        break;
      }
      if (((*tint_module_vars.testVar)[min(i0, 2u)].member0 != 0.0f)) {
        (atomic_store_explicit((&(*tint_module_vars.output).failed), 1u, memory_order_relaxed));
      }
      {
        uint2 tint_loop_idx_1 = uint2(4294967295u);
        uint i2 = 0u;
        while(true) {
          if (all((tint_loop_idx_1 == uint2(0u)))) {
            break;
          }
          if ((i2 < (4u + (*tint_module_vars.zero)))) {
          } else {
            break;
          }
          if (((*tint_module_vars.testVar)[min(i0, 2u)].member1[min(i2, 3u)] != 0.0f)) {
            (atomic_store_explicit((&(*tint_module_vars.output).failed), 1u, memory_order_relaxed));
          }
          {
            uint const tint_low_inc_1 = (tint_loop_idx_1.x - 1u);
            tint_loop_idx_1.x = tint_low_inc_1;
            uint const tint_carry_1 = uint((tint_low_inc_1 == 4294967295u));
            tint_loop_idx_1.y = (tint_loop_idx_1.y - tint_carry_1);
            i2 = (i2 + 1u);
          }
        }
      }
      {
        uint2 tint_loop_idx_2 = uint2(4294967295u);
        uint c2 = 0u;
        while(true) {
          if (all((tint_loop_idx_2 == uint2(0u)))) {
            break;
          }
          if ((c2 < (2u + (*tint_module_vars.zero)))) {
          } else {
            break;
          }
          {
            uint r2 = 0u;
            while(true) {
              if ((r2 < 2u)) {
              } else {
                break;
              }
              if (((*tint_module_vars.testVar)[min(i0, 2u)].member2[min(c2, 1u)][r2] != 0.0f)) {
                (atomic_store_explicit((&(*tint_module_vars.output).failed), 1u, memory_order_relaxed));
              }
              {
                r2 = (r2 + 1u);
              }
            }
          }
          {
            uint const tint_low_inc_2 = (tint_loop_idx_2.x - 1u);
            tint_loop_idx_2.x = tint_low_inc_2;
            uint const tint_carry_2 = uint((tint_low_inc_2 == 4294967295u));
            tint_loop_idx_2.y = (tint_loop_idx_2.y - tint_carry_2);
            c2 = (c2 + 1u);
          }
        }
      }
      {
        uint const tint_low_inc = (tint_loop_idx.x - 1u);
        tint_loop_idx.x = tint_low_inc;
        uint const tint_carry = uint((tint_low_inc == 4294967295u));
        tint_loop_idx.y = (tint_loop_idx.y - tint_carry);
        i0 = (i0 + 1u);
      }
    }
  }
}

[[max_total_threads_per_threadgroup(47)]]
kernel void k(uint tint_local_index [[thread_index_in_threadgroup]], device Output* output [[buffer(0)]], const constant uint* zero [[buffer(1)]], threadgroup tint_symbol_1* v_1 [[threadgroup(0)]]) {
  tint_module_vars_struct const tint_module_vars = tint_module_vars_struct{.output=output, .zero=zero, .testVar=(&(*v_1).tint_symbol)};
  (main_inner(tint_local_index, tint_module_vars));
}
)MSL"},
  {"alias0", @R"MSL(#ifdef __clang__
#pragma clang diagnostic ignored "-Wall"
#endif

#pragma METAL fp math_mode(relaxed)
#include <metal_stdlib>
using namespace metal;

struct SI {
  /* 0x0000 */ int a;
  /* 0x0004 */ int b;
  /* 0x0008 */ int c;
  /* 0x000c */ int d;
};

struct In {
  /* 0x0000 */ array<int, 32> a;
  /* 0x0080 */ array<int, 32> b;
  /* 0x0100 */ array<int, 4> p;
};

struct Out {
  /* 0x0000 */ array<int, 4> r;
  /* 0x0010 */ array<int, 32> a;
  /* 0x0090 */ array<int, 32> b;
};

struct tint_module_vars_struct {
  const device In* input;
  device Out* output;
  threadgroup array<uchar, 128>* A;
  threadgroup array<uchar, 128>* B;
};
typedef array<SI, 1> __attribute__((__may_alias__)) tint_aliased_array_SI;
typedef SI __attribute__((__may_alias__)) tint_aliased_SI;
typedef array<float2, 1> __attribute__((__may_alias__)) tint_aliased_array_vec2_f32;
typedef float2 __attribute__((__may_alias__)) tint_aliased_vec2_f32;
typedef array<int, 32> __attribute__((__may_alias__)) tint_aliased_array_i32_32;

struct tint_symbol_2 {
  array<uchar, 128> tint_symbol;
  array<uchar, 128> tint_symbol_1;
};

SI f(int va, float vf, int n, tint_module_vars_struct tint_module_vars) {
  threadgroup tint_aliased_array_SI* const v = reinterpret_cast<threadgroup array<SI, 1>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.A) + 0u);
  threadgroup tint_aliased_SI* const pi = (&(*v)[min(uint((*tint_module_vars.input).p[3]), (2u - 1u))]);
  threadgroup tint_aliased_array_vec2_f32* const v_1 = reinterpret_cast<threadgroup array<float2, 1>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.B) + 8u);
  threadgroup tint_aliased_vec2_f32* const pf = (&(*v_1)[min(uint((*tint_module_vars.input).p[3]), (4u - 1u))]);
  int const v_2 = int(va);
  int const v_3 = as_type<int>((as_type<uint>(int(va)) + 1u));
  int const v_4 = as_type<int>((as_type<uint>(int(va)) + 2u));
  (*pi) = SI{.a=v_2, .b=v_3, .c=v_4, .d=as_type<int>((as_type<uint>(int(va)) + 3u))};
  float const v_5 = float(vf);
  (*pf) = float2(v_5, (float(vf) + 1.0f));
  return (*pi);
}

void main_inner(uint tint_local_index, tint_module_vars_struct tint_module_vars) {
  {
    uint idx = tint_local_index;
    while(true) {
      uint const v_6 = idx;
      if ((v_6 >= 128u)) {
        break;
      }
      (*tint_module_vars.A)[v_6] = 0u;
      (*tint_module_vars.B)[v_6] = 0u;
      {
        idx = (idx + 1u);
      }
    }
  }
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  threadgroup tint_aliased_array_i32_32* const v_7 = reinterpret_cast<threadgroup array<int, 32>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.A) + 0u);
  (*v_7) = (*tint_module_vars.input).a;
  threadgroup tint_aliased_array_i32_32* const v_8 = reinterpret_cast<threadgroup array<int, 32>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.B) + 0u);
  (*v_8) = (*tint_module_vars.input).b;
  int const v_9 = (*tint_module_vars.input).p[0];
  float const v_10 = float((*tint_module_vars.input).p[1]);
  SI const r = f(v_9, v_10, (*tint_module_vars.input).p[2], tint_module_vars);
  (*tint_module_vars.output).r[0] = as_type<int>(r.a);
  (*tint_module_vars.output).r[1] = as_type<int>(r.b);
  (*tint_module_vars.output).r[2] = as_type<int>(r.c);
  (*tint_module_vars.output).r[3] = as_type<int>(r.d);
  threadgroup tint_aliased_array_i32_32* const v_11 = reinterpret_cast<threadgroup array<int, 32>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.A) + 0u);
  (*tint_module_vars.output).a = (*v_11);
  threadgroup tint_aliased_array_i32_32* const v_12 = reinterpret_cast<threadgroup array<int, 32>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.B) + 0u);
  (*tint_module_vars.output).b = (*v_12);
}

[[max_total_threads_per_threadgroup(1)]]
kernel void k(uint tint_local_index [[thread_index_in_threadgroup]], const device In* input [[buffer(0)]], device Out* output [[buffer(1)]], threadgroup tint_symbol_2* v_14 [[threadgroup(0)]]) {
  tint_module_vars_struct const tint_module_vars = tint_module_vars_struct{.input=input, .output=output, .A=(&(*v_14).tint_symbol), .B=(&(*v_14).tint_symbol_1)};
  (main_inner(tint_local_index, tint_module_vars));
}
)MSL"},
  {"alias1", @R"MSL(#ifdef __clang__
#pragma clang diagnostic ignored "-Wall"
#endif

#pragma METAL fp math_mode(relaxed)
#include <metal_stdlib>
using namespace metal;

struct SI {
  /* 0x0000 */ int a;
  /* 0x0004 */ int b;
  /* 0x0008 */ int c;
  /* 0x000c */ int d;
};

struct In {
  /* 0x0000 */ array<int, 32> a;
  /* 0x0080 */ array<int, 32> b;
  /* 0x0100 */ array<int, 4> p;
};

struct Out {
  /* 0x0000 */ array<int, 4> r;
  /* 0x0010 */ array<int, 32> a;
  /* 0x0090 */ array<int, 32> b;
};

struct tint_module_vars_struct {
  const device In* input;
  device Out* output;
  threadgroup array<uchar, 128>* A;
  threadgroup array<uchar, 128>* B;
};
typedef array<SI, 1> __attribute__((__may_alias__)) tint_aliased_array_SI;
typedef SI __attribute__((__may_alias__)) tint_aliased_SI;
typedef array<float2, 1> __attribute__((__may_alias__)) tint_aliased_array_vec2_f32;
typedef float2 __attribute__((__may_alias__)) tint_aliased_vec2_f32;
typedef array<int, 32> __attribute__((__may_alias__)) tint_aliased_array_i32_32;

struct tint_symbol_2 {
  array<uchar, 128> tint_symbol;
  array<uchar, 128> tint_symbol_1;
};

SI f(int va, float vf, int n, tint_module_vars_struct tint_module_vars) {
  threadgroup tint_aliased_array_SI* const v = reinterpret_cast<threadgroup array<SI, 1>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.A) + 0u);
  threadgroup tint_aliased_SI* const pi = (&(*v)[min(uint((*tint_module_vars.input).p[3]), (2u - 1u))]);
  threadgroup tint_aliased_array_vec2_f32* const v_1 = reinterpret_cast<threadgroup array<float2, 1>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.B) + 8u);
  threadgroup tint_aliased_vec2_f32* const pf = (&(*v_1)[min(uint((*tint_module_vars.input).p[3]), (4u - 1u))]);
  float const v_2 = float(vf);
  (*pf) = float2(v_2, (float(vf) + 1.0f));
  return (*pi);
}

void main_inner(uint tint_local_index, tint_module_vars_struct tint_module_vars) {
  {
    uint idx = tint_local_index;
    while(true) {
      uint const v_3 = idx;
      if ((v_3 >= 128u)) {
        break;
      }
      (*tint_module_vars.A)[v_3] = 0u;
      (*tint_module_vars.B)[v_3] = 0u;
      {
        idx = (idx + 1u);
      }
    }
  }
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  threadgroup tint_aliased_array_i32_32* const v_4 = reinterpret_cast<threadgroup array<int, 32>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.A) + 0u);
  (*v_4) = (*tint_module_vars.input).a;
  threadgroup tint_aliased_array_i32_32* const v_5 = reinterpret_cast<threadgroup array<int, 32>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.B) + 0u);
  (*v_5) = (*tint_module_vars.input).b;
  int const v_6 = (*tint_module_vars.input).p[0];
  float const v_7 = float((*tint_module_vars.input).p[1]);
  SI const r = f(v_6, v_7, (*tint_module_vars.input).p[2], tint_module_vars);
  (*tint_module_vars.output).r[0] = as_type<int>(r.a);
  (*tint_module_vars.output).r[1] = as_type<int>(r.b);
  (*tint_module_vars.output).r[2] = as_type<int>(r.c);
  (*tint_module_vars.output).r[3] = as_type<int>(r.d);
  threadgroup tint_aliased_array_i32_32* const v_8 = reinterpret_cast<threadgroup array<int, 32>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.A) + 0u);
  (*tint_module_vars.output).a = (*v_8);
  threadgroup tint_aliased_array_i32_32* const v_9 = reinterpret_cast<threadgroup array<int, 32>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.B) + 0u);
  (*tint_module_vars.output).b = (*v_9);
}

[[max_total_threads_per_threadgroup(1)]]
kernel void k(uint tint_local_index [[thread_index_in_threadgroup]], const device In* input [[buffer(0)]], device Out* output [[buffer(1)]], threadgroup tint_symbol_2* v_11 [[threadgroup(0)]]) {
  tint_module_vars_struct const tint_module_vars = tint_module_vars_struct{.input=input, .output=output, .A=(&(*v_11).tint_symbol), .B=(&(*v_11).tint_symbol_1)};
  (main_inner(tint_local_index, tint_module_vars));
}
)MSL"},
  {"alias2", @R"MSL(#ifdef __clang__
#pragma clang diagnostic ignored "-Wall"
#endif

#pragma METAL fp math_mode(relaxed)
#include <metal_stdlib>
using namespace metal;

struct SI {
  /* 0x0000 */ int a;
  /* 0x0004 */ int b;
  /* 0x0008 */ int c;
  /* 0x000c */ int d;
};

struct In {
  /* 0x0000 */ array<int, 32> a;
  /* 0x0080 */ array<int, 32> b;
  /* 0x0100 */ array<int, 4> p;
};

struct Out {
  /* 0x0000 */ array<int, 4> r;
  /* 0x0010 */ array<int, 32> a;
  /* 0x0090 */ array<int, 32> b;
};

struct tint_module_vars_struct {
  const device In* input;
  device Out* output;
  threadgroup array<uchar, 128>* A;
  threadgroup array<uchar, 128>* B;
};
typedef array<SI, 1> __attribute__((__may_alias__)) tint_aliased_array_SI;
typedef SI __attribute__((__may_alias__)) tint_aliased_SI;
typedef array<float2, 1> __attribute__((__may_alias__)) tint_aliased_array_vec2_f32;
typedef float2 __attribute__((__may_alias__)) tint_aliased_vec2_f32;
typedef array<int, 32> __attribute__((__may_alias__)) tint_aliased_array_i32_32;

struct tint_symbol_2 {
  array<uchar, 128> tint_symbol;
  array<uchar, 128> tint_symbol_1;
};

SI mixed_sub(SI a, SI b) {
  SI r = {};
  r.a = as_type<int>((as_type<uint>(a.a) - as_type<uint>(b.a)));
  r.b = as_type<int>((as_type<uint>(a.b) - as_type<uint>(b.b)));
  r.c = as_type<int>((as_type<uint>(a.c) - as_type<uint>(b.c)));
  r.d = as_type<int>((as_type<uint>(a.d) - as_type<uint>(b.d)));
  return r;
}

SI f(int va, float vf, int n, tint_module_vars_struct tint_module_vars) {
  threadgroup tint_aliased_array_SI* const v = reinterpret_cast<threadgroup array<SI, 1>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.A) + 0u);
  threadgroup tint_aliased_SI* const pi = (&(*v)[min(uint((*tint_module_vars.input).p[3]), (2u - 1u))]);
  threadgroup tint_aliased_array_vec2_f32* const v_1 = reinterpret_cast<threadgroup array<float2, 1>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.B) + 8u);
  threadgroup tint_aliased_vec2_f32* const pf = (&(*v_1)[min(uint((*tint_module_vars.input).p[3]), (4u - 1u))]);
  SI const before = (*pi);
  float const v_2 = float(vf);
  (*pf) = float2(v_2, (float(vf) + 1.0f));
  return mixed_sub((*pi), before);
}

void main_inner(uint tint_local_index, tint_module_vars_struct tint_module_vars) {
  {
    uint idx = tint_local_index;
    while(true) {
      uint const v_3 = idx;
      if ((v_3 >= 128u)) {
        break;
      }
      (*tint_module_vars.A)[v_3] = 0u;
      (*tint_module_vars.B)[v_3] = 0u;
      {
        idx = (idx + 1u);
      }
    }
  }
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  threadgroup tint_aliased_array_i32_32* const v_4 = reinterpret_cast<threadgroup array<int, 32>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.A) + 0u);
  (*v_4) = (*tint_module_vars.input).a;
  threadgroup tint_aliased_array_i32_32* const v_5 = reinterpret_cast<threadgroup array<int, 32>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.B) + 0u);
  (*v_5) = (*tint_module_vars.input).b;
  int const v_6 = (*tint_module_vars.input).p[0];
  float const v_7 = float((*tint_module_vars.input).p[1]);
  SI const r = f(v_6, v_7, (*tint_module_vars.input).p[2], tint_module_vars);
  (*tint_module_vars.output).r[0] = as_type<int>(r.a);
  (*tint_module_vars.output).r[1] = as_type<int>(r.b);
  (*tint_module_vars.output).r[2] = as_type<int>(r.c);
  (*tint_module_vars.output).r[3] = as_type<int>(r.d);
  threadgroup tint_aliased_array_i32_32* const v_8 = reinterpret_cast<threadgroup array<int, 32>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.A) + 0u);
  (*tint_module_vars.output).a = (*v_8);
  threadgroup tint_aliased_array_i32_32* const v_9 = reinterpret_cast<threadgroup array<int, 32>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.B) + 0u);
  (*tint_module_vars.output).b = (*v_9);
}

[[max_total_threads_per_threadgroup(1)]]
kernel void k(uint tint_local_index [[thread_index_in_threadgroup]], const device In* input [[buffer(0)]], device Out* output [[buffer(1)]], threadgroup tint_symbol_2* v_11 [[threadgroup(0)]]) {
  tint_module_vars_struct const tint_module_vars = tint_module_vars_struct{.input=input, .output=output, .A=(&(*v_11).tint_symbol), .B=(&(*v_11).tint_symbol_1)};
  (main_inner(tint_local_index, tint_module_vars));
}
)MSL"},
  {"alias3", @R"MSL(#ifdef __clang__
#pragma clang diagnostic ignored "-Wall"
#endif

#pragma METAL fp math_mode(relaxed)
#include <metal_stdlib>
using namespace metal;

struct SI {
  /* 0x0000 */ int a;
  /* 0x0004 */ int b;
  /* 0x0008 */ int c;
  /* 0x000c */ int d;
};

struct In {
  /* 0x0000 */ array<int, 32> a;
  /* 0x0080 */ array<int, 32> b;
  /* 0x0100 */ array<int, 4> p;
};

struct Out {
  /* 0x0000 */ array<int, 4> r;
  /* 0x0010 */ array<int, 32> a;
  /* 0x0090 */ array<int, 32> b;
};

struct tint_module_vars_struct {
  const device In* input;
  device Out* output;
  threadgroup array<uchar, 128>* A;
  threadgroup array<uchar, 128>* B;
};
typedef array<SI, 1> __attribute__((__may_alias__)) tint_aliased_array_SI;
typedef SI __attribute__((__may_alias__)) tint_aliased_SI;
typedef array<float2, 1> __attribute__((__may_alias__)) tint_aliased_array_vec2_f32;
typedef float2 __attribute__((__may_alias__)) tint_aliased_vec2_f32;
typedef array<int, 32> __attribute__((__may_alias__)) tint_aliased_array_i32_32;

struct tint_symbol_2 {
  array<uchar, 128> tint_symbol;
  array<uchar, 128> tint_symbol_1;
};

SI f(int va, float vf, int n, tint_module_vars_struct tint_module_vars) {
  threadgroup tint_aliased_array_SI* const v = reinterpret_cast<threadgroup array<SI, 1>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.A) + 0u);
  threadgroup tint_aliased_SI* const pi = (&(*v)[min(uint((*tint_module_vars.input).p[3]), (2u - 1u))]);
  threadgroup tint_aliased_array_vec2_f32* const v_1 = reinterpret_cast<threadgroup array<float2, 1>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.B) + 8u);
  threadgroup tint_aliased_vec2_f32* const pf = (&(*v_1)[min(uint((*tint_module_vars.input).p[3]), (4u - 1u))]);
  float const v_2 = float(vf);
  (*pf) = float2(v_2, (float(vf) + 1.0f));
  SI const tmp = (*pi);
  float const v_3 = float(va);
  (*pf) = float2(v_3, (float(va) + 1.0f));
  return tmp;
}

void main_inner(uint tint_local_index, tint_module_vars_struct tint_module_vars) {
  {
    uint idx = tint_local_index;
    while(true) {
      uint const v_4 = idx;
      if ((v_4 >= 128u)) {
        break;
      }
      (*tint_module_vars.A)[v_4] = 0u;
      (*tint_module_vars.B)[v_4] = 0u;
      {
        idx = (idx + 1u);
      }
    }
  }
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  threadgroup tint_aliased_array_i32_32* const v_5 = reinterpret_cast<threadgroup array<int, 32>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.A) + 0u);
  (*v_5) = (*tint_module_vars.input).a;
  threadgroup tint_aliased_array_i32_32* const v_6 = reinterpret_cast<threadgroup array<int, 32>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.B) + 0u);
  (*v_6) = (*tint_module_vars.input).b;
  int const v_7 = (*tint_module_vars.input).p[0];
  float const v_8 = float((*tint_module_vars.input).p[1]);
  SI const r = f(v_7, v_8, (*tint_module_vars.input).p[2], tint_module_vars);
  (*tint_module_vars.output).r[0] = as_type<int>(r.a);
  (*tint_module_vars.output).r[1] = as_type<int>(r.b);
  (*tint_module_vars.output).r[2] = as_type<int>(r.c);
  (*tint_module_vars.output).r[3] = as_type<int>(r.d);
  threadgroup tint_aliased_array_i32_32* const v_9 = reinterpret_cast<threadgroup array<int, 32>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.A) + 0u);
  (*tint_module_vars.output).a = (*v_9);
  threadgroup tint_aliased_array_i32_32* const v_10 = reinterpret_cast<threadgroup array<int, 32>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.B) + 0u);
  (*tint_module_vars.output).b = (*v_10);
}

[[max_total_threads_per_threadgroup(1)]]
kernel void k(uint tint_local_index [[thread_index_in_threadgroup]], const device In* input [[buffer(0)]], device Out* output [[buffer(1)]], threadgroup tint_symbol_2* v_12 [[threadgroup(0)]]) {
  tint_module_vars_struct const tint_module_vars = tint_module_vars_struct{.input=input, .output=output, .A=(&(*v_12).tint_symbol), .B=(&(*v_12).tint_symbol_1)};
  (main_inner(tint_local_index, tint_module_vars));
}
)MSL"},
  {"alias4", @R"MSL(#ifdef __clang__
#pragma clang diagnostic ignored "-Wall"
#endif

#pragma METAL fp math_mode(relaxed)
#include <metal_stdlib>
using namespace metal;

struct SI {
  /* 0x0000 */ int a;
  /* 0x0004 */ int b;
  /* 0x0008 */ int c;
  /* 0x000c */ int d;
};

struct In {
  /* 0x0000 */ array<int, 32> a;
  /* 0x0080 */ array<int, 32> b;
  /* 0x0100 */ array<int, 4> p;
};

struct Out {
  /* 0x0000 */ array<int, 4> r;
  /* 0x0010 */ array<int, 32> a;
  /* 0x0090 */ array<int, 32> b;
};

struct tint_module_vars_struct {
  const device In* input;
  device Out* output;
  threadgroup array<uchar, 128>* A;
  threadgroup array<uchar, 128>* B;
};
typedef array<SI, 1> __attribute__((__may_alias__)) tint_aliased_array_SI;
typedef SI __attribute__((__may_alias__)) tint_aliased_SI;
typedef array<float2, 1> __attribute__((__may_alias__)) tint_aliased_array_vec2_f32;
typedef float2 __attribute__((__may_alias__)) tint_aliased_vec2_f32;
typedef array<int, 32> __attribute__((__may_alias__)) tint_aliased_array_i32_32;

struct tint_symbol_2 {
  array<uchar, 128> tint_symbol;
  array<uchar, 128> tint_symbol_1;
};

SI mixed_xor(SI a, SI b) {
  SI r = {};
  r.a = (a.a ^ b.a);
  r.b = (a.b ^ b.b);
  r.c = (a.c ^ b.c);
  r.d = (a.d ^ b.d);
  return r;
}

SI f(int va, float vf, int n, tint_module_vars_struct tint_module_vars) {
  threadgroup tint_aliased_array_SI* const v = reinterpret_cast<threadgroup array<SI, 1>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.A) + 0u);
  threadgroup tint_aliased_SI* const pi = (&(*v)[min(uint((*tint_module_vars.input).p[3]), (2u - 1u))]);
  threadgroup tint_aliased_array_vec2_f32* const v_1 = reinterpret_cast<threadgroup array<float2, 1>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.B) + 8u);
  threadgroup tint_aliased_vec2_f32* const pf = (&(*v_1)[min(uint((*tint_module_vars.input).p[3]), (4u - 1u))]);
  SI acc = SI{};
  {
    uint2 tint_loop_idx = uint2(4294967295u);
    int i = 0;
    while(true) {
      if (all((tint_loop_idx == uint2(0u)))) {
        break;
      }
      if ((i < n)) {
      } else {
        break;
      }
      float const v_2 = float(i);
      (*pf) = float2(v_2, (float(i) + 1.0f));
      acc = mixed_xor(acc, (*pi));
      {
        uint const tint_low_inc = (tint_loop_idx.x - 1u);
        tint_loop_idx.x = tint_low_inc;
        uint const tint_carry = uint((tint_low_inc == 4294967295u));
        tint_loop_idx.y = (tint_loop_idx.y - tint_carry);
        i = as_type<int>((as_type<uint>(i) + 1u));
      }
    }
  }
  return acc;
}

void main_inner(uint tint_local_index, tint_module_vars_struct tint_module_vars) {
  {
    uint idx = tint_local_index;
    while(true) {
      uint const v_3 = idx;
      if ((v_3 >= 128u)) {
        break;
      }
      (*tint_module_vars.A)[v_3] = 0u;
      (*tint_module_vars.B)[v_3] = 0u;
      {
        idx = (idx + 1u);
      }
    }
  }
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  threadgroup tint_aliased_array_i32_32* const v_4 = reinterpret_cast<threadgroup array<int, 32>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.A) + 0u);
  (*v_4) = (*tint_module_vars.input).a;
  threadgroup tint_aliased_array_i32_32* const v_5 = reinterpret_cast<threadgroup array<int, 32>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.B) + 0u);
  (*v_5) = (*tint_module_vars.input).b;
  int const v_6 = (*tint_module_vars.input).p[0];
  float const v_7 = float((*tint_module_vars.input).p[1]);
  SI const r = f(v_6, v_7, (*tint_module_vars.input).p[2], tint_module_vars);
  (*tint_module_vars.output).r[0] = as_type<int>(r.a);
  (*tint_module_vars.output).r[1] = as_type<int>(r.b);
  (*tint_module_vars.output).r[2] = as_type<int>(r.c);
  (*tint_module_vars.output).r[3] = as_type<int>(r.d);
  threadgroup tint_aliased_array_i32_32* const v_8 = reinterpret_cast<threadgroup array<int, 32>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.A) + 0u);
  (*tint_module_vars.output).a = (*v_8);
  threadgroup tint_aliased_array_i32_32* const v_9 = reinterpret_cast<threadgroup array<int, 32>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.B) + 0u);
  (*tint_module_vars.output).b = (*v_9);
}

[[max_total_threads_per_threadgroup(1)]]
kernel void k(uint tint_local_index [[thread_index_in_threadgroup]], const device In* input [[buffer(0)]], device Out* output [[buffer(1)]], threadgroup tint_symbol_2* v_11 [[threadgroup(0)]]) {
  tint_module_vars_struct const tint_module_vars = tint_module_vars_struct{.input=input, .output=output, .A=(&(*v_11).tint_symbol), .B=(&(*v_11).tint_symbol_1)};
  (main_inner(tint_local_index, tint_module_vars));
}
)MSL"},
  {"m1", @R"MSL(#include <metal_stdlib>
using namespace metal;
kernel void k(device array<uchar, 1024>* out [[buffer(1)]], const device uint* in [[buffer(0)]]) { device array<uint, 1>* p = reinterpret_cast<device array<uint, 1>*>(out); (*p)[in[1]] = 7; }
)MSL"},
  {"m2", @R"MSL(#include <metal_stdlib>
using namespace metal;
kernel void k(device array<uchar, 1024>* out [[buffer(1)]], const device uint* in [[buffer(0)]]) { device array<uint, 1>* p = reinterpret_cast<device array<uint, 1>*>(out); for (int i = 0; i < 16; i++) (*p)[min(uint(i), 255u)] = in[i] + 1u; }
)MSL"},
  {"m3", @R"MSL(#include <metal_stdlib>
using namespace metal;
kernel void k(device array<uchar, 1024>* out [[buffer(1)]], threadgroup array<uchar, 1024>* w [[threadgroup(0)]], const device uint* in [[buffer(0)]]) { for (uint i = 0; i < 1024; i++) (*w)[i] = uchar(i); threadgroup_barrier(mem_flags::mem_threadgroup); device array<uint, 1>* p = reinterpret_cast<device array<uint, 1>*>(out); threadgroup array<uint, 1>* q = reinterpret_cast<threadgroup array<uint, 1>*>(w); for (int i = 0; i < 16; i++) (*p)[min(uint(i), 255u)] = (*q)[min(uint(i), 255u)]; }
)MSL"},
  {"m4", @R"MSL(#include <metal_stdlib>
using namespace metal;
struct S { array<uchar, 1024> t; }; kernel void k(device array<uchar, 1024>* out [[buffer(1)]], const device uint* in [[buffer(0)]], uint l [[thread_index_in_threadgroup]]) { threadgroup S w; for (uint i = l; i < 1024; i++) w.t[i] = uchar(i); threadgroup_barrier(mem_flags::mem_threadgroup); device array<uint, 1>* p = reinterpret_cast<device array<uint, 1>*>(out); threadgroup array<uint, 1>* q = reinterpret_cast<threadgroup array<uint, 1>*>(&w.t); for (int i = 0; i < 16; i++) (*p)[min(uint(i), 255u)] = (*q)[min(uint(i), 255u)]; }
)MSL"},
  {"m5", @R"MSL(#include <metal_stdlib>
using namespace metal;
kernel void k(device array<uchar, 1024>* out [[buffer(1)]], const device uint* in [[buffer(0)]]) { device uint* p = reinterpret_cast<device uint*>(out); for (int i = 0; i < 16; i++) p[i] = in[i] + 1u; }
)MSL"},
  {"m6", @R"MSL(#include <metal_stdlib>
using namespace metal;
kernel void k(device array<uchar, 1024>* out [[buffer(1)]], const device uint* in [[buffer(0)]], threadgroup array<uchar, 1024>* w [[threadgroup(0)]]) { threadgroup half* h = reinterpret_cast<threadgroup half*>(reinterpret_cast<threadgroup char*>(w) + 8); h[4] = half(in[0]); threadgroup_barrier(mem_flags::mem_threadgroup); threadgroup uint* q = reinterpret_cast<threadgroup uint*>(w); device uint* p = reinterpret_cast<device uint*>(out); for (int i = 0; i < 16; i++) p[i] = q[i]; }
)MSL"},
  {"wl8", @R"MSL(#ifdef __clang__
#pragma clang diagnostic ignored "-Wall"
#endif

#pragma METAL fp math_mode(relaxed)
#include <metal_stdlib>
using namespace metal;

struct tint_module_vars_struct {
  const device uint* in;
  device array<uchar, 1024>* out;
  threadgroup array<uchar, 1024>* wg_var;
};

struct S_mat2x2h_size {
  /* 0x0000 */ half2x2 x;
  /* 0x0008 */ half y;
  /* 0x000a */ array<int8_t, 2> tint_pad;
};
typedef S_mat2x2h_size __attribute__((__may_alias__)) tint_aliased_S_mat2x2h_size;
typedef array<uint, 1> __attribute__((__may_alias__)) tint_aliased_array_u32;
typedef uint __attribute__((__may_alias__)) tint_aliased_u32;

struct tint_symbol_1 {
  array<uchar, 1024> tint_symbol;
};

void main_inner(uint tint_local_index, tint_module_vars_struct tint_module_vars) {
  {
    uint idx = tint_local_index;
    while(true) {
      uint const v = idx;
      if ((v >= 1024u)) {
        break;
      }
      (*tint_module_vars.wg_var)[v] = 0u;
      {
        idx = (idx + 1u);
      }
    }
  }
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  half const val = half((*tint_module_vars.in));
  threadgroup tint_aliased_S_mat2x2h_size* const v_1 = reinterpret_cast<threadgroup S_mat2x2h_size*>(reinterpret_cast<threadgroup char*>(tint_module_vars.wg_var) + 0u);
  threadgroup tint_aliased_S_mat2x2h_size* const ptr = v_1;
  (*ptr).y = val;
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  device tint_aliased_array_u32* const v_2 = reinterpret_cast<device array<uint, 1>*>(reinterpret_cast<device char*>(tint_module_vars.out) + 0u);
  device tint_aliased_array_u32* const out_ptr = v_2;
  threadgroup tint_aliased_array_u32* const v_3 = reinterpret_cast<threadgroup array<uint, 1>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.wg_var) + 0u);
  threadgroup tint_aliased_array_u32* const wg_ptr = v_3;
  {
    int i = 0;
    while(true) {
      if ((i < 256)) {
      } else {
        break;
      }
      device tint_aliased_u32* const v_4 = (&(*out_ptr)[min(uint(i), (256u - 1u))]);
      (*v_4) = (*wg_ptr)[min(uint(i), (256u - 1u))];
      {
        i = as_type<int>((as_type<uint>(i) + 1u));
      }
    }
  }
}

[[max_total_threads_per_threadgroup(1)]]
kernel void k(uint tint_local_index [[thread_index_in_threadgroup]], const device uint* in [[buffer(0)]], device array<uchar, 1024>* out [[buffer(1)]], threadgroup tint_symbol_1* v_6 [[threadgroup(0)]]) {
  tint_module_vars_struct const tint_module_vars = tint_module_vars_struct{.in=in, .out=out, .wg_var=(&(*v_6).tint_symbol)};
  (main_inner(tint_local_index, tint_module_vars));
}
)MSL"},
  {"wl9", @R"MSL(#ifdef __clang__
#pragma clang diagnostic ignored "-Wall"
#endif

#pragma METAL fp math_mode(relaxed)
#include <metal_stdlib>
using namespace metal;

struct tint_module_vars_struct {
  const device uint* in;
  device array<uchar, 1024>* out;
  threadgroup array<uchar, 1024>* wg_var;
};

struct S_mat2x2h_size {
  /* 0x0000 */ half2x2 x;
  /* 0x0008 */ half y;
  /* 0x000a */ array<int8_t, 2> tint_pad;
};
typedef S_mat2x2h_size __attribute__((__may_alias__)) tint_aliased_S_mat2x2h_size;
typedef array<uint, 1> __attribute__((__may_alias__)) tint_aliased_array_u32;
typedef uint __attribute__((__may_alias__)) tint_aliased_u32;

struct tint_symbol_1 {
  array<uchar, 1024> tint_symbol;
};

void main_inner(uint tint_local_index, tint_module_vars_struct tint_module_vars) {
  {
    uint idx = tint_local_index;
    while(true) {
      uint const v = idx;
      if ((v >= 1024u)) {
        break;
      }
      (*tint_module_vars.wg_var)[v] = 0u;
      {
        idx = (idx + 1u);
      }
    }
  }
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  half const val = half((*tint_module_vars.in));
  threadgroup tint_aliased_S_mat2x2h_size* const v_1 = reinterpret_cast<threadgroup S_mat2x2h_size*>(reinterpret_cast<threadgroup char*>(tint_module_vars.wg_var) + 4u);
  threadgroup tint_aliased_S_mat2x2h_size* const ptr = v_1;
  (*ptr).y = val;
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  device tint_aliased_array_u32* const v_2 = reinterpret_cast<device array<uint, 1>*>(reinterpret_cast<device char*>(tint_module_vars.out) + 0u);
  device tint_aliased_array_u32* const out_ptr = v_2;
  threadgroup tint_aliased_array_u32* const v_3 = reinterpret_cast<threadgroup array<uint, 1>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.wg_var) + 0u);
  threadgroup tint_aliased_array_u32* const wg_ptr = v_3;
  {
    int i = 0;
    while(true) {
      if ((i < 256)) {
      } else {
        break;
      }
      device tint_aliased_u32* const v_4 = (&(*out_ptr)[min(uint(i), (256u - 1u))]);
      (*v_4) = (*wg_ptr)[min(uint(i), (256u - 1u))];
      {
        i = as_type<int>((as_type<uint>(i) + 1u));
      }
    }
  }
}

[[max_total_threads_per_threadgroup(1)]]
kernel void k(uint tint_local_index [[thread_index_in_threadgroup]], const device uint* in [[buffer(0)]], device array<uchar, 1024>* out [[buffer(1)]], threadgroup tint_symbol_1* v_6 [[threadgroup(0)]]) {
  tint_module_vars_struct const tint_module_vars = tint_module_vars_struct{.in=in, .out=out, .wg_var=(&(*v_6).tint_symbol)};
  (main_inner(tint_local_index, tint_module_vars));
}
)MSL"},
  {"wl10", @R"MSL(#ifdef __clang__
#pragma clang diagnostic ignored "-Wall"
#endif

#pragma METAL fp math_mode(relaxed)
#include <metal_stdlib>
using namespace metal;

struct tint_module_vars_struct {
  const device uint* in;
  device array<uchar, 1024>* out;
  threadgroup array<uchar, 1024>* wg_var;
};

struct S_mat2x2h_size {
  /* 0x0000 */ half2x2 x;
  /* 0x0008 */ half y;
  /* 0x000a */ array<int8_t, 2> tint_pad;
};
typedef S_mat2x2h_size __attribute__((__may_alias__)) tint_aliased_S_mat2x2h_size;
typedef array<uint, 1> __attribute__((__may_alias__)) tint_aliased_array_u32;
typedef uint __attribute__((__may_alias__)) tint_aliased_u32;

struct tint_symbol_1 {
  array<uchar, 1024> tint_symbol;
};

void main_inner(uint tint_local_index, tint_module_vars_struct tint_module_vars) {
  {
    uint idx = tint_local_index;
    while(true) {
      uint const v = idx;
      if ((v >= 1024u)) {
        break;
      }
      (*tint_module_vars.wg_var)[v] = 0u;
      {
        idx = (idx + 1u);
      }
    }
  }
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  half const val = half((*tint_module_vars.in));
  threadgroup tint_aliased_S_mat2x2h_size* const v_1 = reinterpret_cast<threadgroup S_mat2x2h_size*>(reinterpret_cast<threadgroup char*>(tint_module_vars.wg_var) + 8u);
  threadgroup tint_aliased_S_mat2x2h_size* const ptr = v_1;
  (*ptr).y = val;
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  device tint_aliased_array_u32* const v_2 = reinterpret_cast<device array<uint, 1>*>(reinterpret_cast<device char*>(tint_module_vars.out) + 0u);
  device tint_aliased_array_u32* const out_ptr = v_2;
  threadgroup tint_aliased_array_u32* const v_3 = reinterpret_cast<threadgroup array<uint, 1>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.wg_var) + 0u);
  threadgroup tint_aliased_array_u32* const wg_ptr = v_3;
  {
    int i = 0;
    while(true) {
      if ((i < 256)) {
      } else {
        break;
      }
      device tint_aliased_u32* const v_4 = (&(*out_ptr)[min(uint(i), (256u - 1u))]);
      (*v_4) = (*wg_ptr)[min(uint(i), (256u - 1u))];
      {
        i = as_type<int>((as_type<uint>(i) + 1u));
      }
    }
  }
}

[[max_total_threads_per_threadgroup(1)]]
kernel void k(uint tint_local_index [[thread_index_in_threadgroup]], const device uint* in [[buffer(0)]], device array<uchar, 1024>* out [[buffer(1)]], threadgroup tint_symbol_1* v_6 [[threadgroup(0)]]) {
  tint_module_vars_struct const tint_module_vars = tint_module_vars_struct{.in=in, .out=out, .wg_var=(&(*v_6).tint_symbol)};
  (main_inner(tint_local_index, tint_module_vars));
}
)MSL"},
  {"wl11", @R"MSL(#ifdef __clang__
#pragma clang diagnostic ignored "-Wall"
#endif

#pragma METAL fp math_mode(relaxed)
#include <metal_stdlib>
using namespace metal;

struct tint_module_vars_struct {
  const device uint* in;
  device array<uchar, 1024>* out;
  threadgroup array<uchar, 1024>* wg_var;
};

struct S_mat2x2h_size {
  /* 0x0000 */ half2x2 x;
  /* 0x0008 */ half y;
  /* 0x000a */ array<int8_t, 2> tint_pad;
};
typedef S_mat2x2h_size __attribute__((__may_alias__)) tint_aliased_S_mat2x2h_size;
typedef array<uint, 1> __attribute__((__may_alias__)) tint_aliased_array_u32;
typedef uint __attribute__((__may_alias__)) tint_aliased_u32;

struct tint_symbol_1 {
  array<uchar, 1024> tint_symbol;
};

void main_inner(uint tint_local_index, tint_module_vars_struct tint_module_vars) {
  {
    uint idx = tint_local_index;
    while(true) {
      uint const v = idx;
      if ((v >= 1024u)) {
        break;
      }
      (*tint_module_vars.wg_var)[v] = 0u;
      {
        idx = (idx + 1u);
      }
    }
  }
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  half const val = half((*tint_module_vars.in));
  threadgroup tint_aliased_S_mat2x2h_size* const v_1 = reinterpret_cast<threadgroup S_mat2x2h_size*>(reinterpret_cast<threadgroup char*>(tint_module_vars.wg_var) + 12u);
  threadgroup tint_aliased_S_mat2x2h_size* const ptr = v_1;
  (*ptr).y = val;
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  device tint_aliased_array_u32* const v_2 = reinterpret_cast<device array<uint, 1>*>(reinterpret_cast<device char*>(tint_module_vars.out) + 0u);
  device tint_aliased_array_u32* const out_ptr = v_2;
  threadgroup tint_aliased_array_u32* const v_3 = reinterpret_cast<threadgroup array<uint, 1>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.wg_var) + 0u);
  threadgroup tint_aliased_array_u32* const wg_ptr = v_3;
  {
    int i = 0;
    while(true) {
      if ((i < 256)) {
      } else {
        break;
      }
      device tint_aliased_u32* const v_4 = (&(*out_ptr)[min(uint(i), (256u - 1u))]);
      (*v_4) = (*wg_ptr)[min(uint(i), (256u - 1u))];
      {
        i = as_type<int>((as_type<uint>(i) + 1u));
      }
    }
  }
}

[[max_total_threads_per_threadgroup(1)]]
kernel void k(uint tint_local_index [[thread_index_in_threadgroup]], const device uint* in [[buffer(0)]], device array<uchar, 1024>* out [[buffer(1)]], threadgroup tint_symbol_1* v_6 [[threadgroup(0)]]) {
  tint_module_vars_struct const tint_module_vars = tint_module_vars_struct{.in=in, .out=out, .wg_var=(&(*v_6).tint_symbol)};
  (main_inner(tint_local_index, tint_module_vars));
}
)MSL"},
  {"wl12", @R"MSL(#ifdef __clang__
#pragma clang diagnostic ignored "-Wall"
#endif

#pragma METAL fp math_mode(relaxed)
#include <metal_stdlib>
using namespace metal;

struct tint_module_vars_struct {
  const device uint* in;
  device array<uchar, 1024>* out;
  threadgroup array<uchar, 1024>* wg_var;
};

struct S_mat2x2h_size {
  /* 0x0000 */ half2x2 x;
  /* 0x0008 */ half y;
  /* 0x000a */ array<int8_t, 2> tint_pad;
};
typedef S_mat2x2h_size __attribute__((__may_alias__)) tint_aliased_S_mat2x2h_size;
typedef array<uint, 1> __attribute__((__may_alias__)) tint_aliased_array_u32;
typedef uint __attribute__((__may_alias__)) tint_aliased_u32;

struct tint_symbol_1 {
  array<uchar, 1024> tint_symbol;
};

void main_inner(uint tint_local_index, tint_module_vars_struct tint_module_vars) {
  {
    uint idx = tint_local_index;
    while(true) {
      uint const v = idx;
      if ((v >= 1024u)) {
        break;
      }
      (*tint_module_vars.wg_var)[v] = 0u;
      {
        idx = (idx + 1u);
      }
    }
  }
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  half const val = half((*tint_module_vars.in));
  threadgroup tint_aliased_S_mat2x2h_size* const v_1 = reinterpret_cast<threadgroup S_mat2x2h_size*>(reinterpret_cast<threadgroup char*>(tint_module_vars.wg_var) + 16u);
  threadgroup tint_aliased_S_mat2x2h_size* const ptr = v_1;
  (*ptr).y = val;
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  device tint_aliased_array_u32* const v_2 = reinterpret_cast<device array<uint, 1>*>(reinterpret_cast<device char*>(tint_module_vars.out) + 0u);
  device tint_aliased_array_u32* const out_ptr = v_2;
  threadgroup tint_aliased_array_u32* const v_3 = reinterpret_cast<threadgroup array<uint, 1>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.wg_var) + 0u);
  threadgroup tint_aliased_array_u32* const wg_ptr = v_3;
  {
    int i = 0;
    while(true) {
      if ((i < 256)) {
      } else {
        break;
      }
      device tint_aliased_u32* const v_4 = (&(*out_ptr)[min(uint(i), (256u - 1u))]);
      (*v_4) = (*wg_ptr)[min(uint(i), (256u - 1u))];
      {
        i = as_type<int>((as_type<uint>(i) + 1u));
      }
    }
  }
}

[[max_total_threads_per_threadgroup(1)]]
kernel void k(uint tint_local_index [[thread_index_in_threadgroup]], const device uint* in [[buffer(0)]], device array<uchar, 1024>* out [[buffer(1)]], threadgroup tint_symbol_1* v_6 [[threadgroup(0)]]) {
  tint_module_vars_struct const tint_module_vars = tint_module_vars_struct{.in=in, .out=out, .wg_var=(&(*v_6).tint_symbol)};
  (main_inner(tint_local_index, tint_module_vars));
}
)MSL"},
  {"wl13", @R"MSL(#ifdef __clang__
#pragma clang diagnostic ignored "-Wall"
#endif

#pragma METAL fp math_mode(relaxed)
#include <metal_stdlib>
using namespace metal;

struct tint_module_vars_struct {
  const device uint* in;
  device array<uchar, 1024>* out;
  threadgroup array<uchar, 1024>* wg_var;
};

struct S_mat2x2h_size {
  /* 0x0000 */ half2x2 x;
  /* 0x0008 */ half y;
  /* 0x000a */ array<int8_t, 2> tint_pad;
};
typedef S_mat2x2h_size __attribute__((__may_alias__)) tint_aliased_S_mat2x2h_size;
typedef array<uint, 1> __attribute__((__may_alias__)) tint_aliased_array_u32;
typedef uint __attribute__((__may_alias__)) tint_aliased_u32;

struct tint_symbol_1 {
  array<uchar, 1024> tint_symbol;
};

void main_inner(uint tint_local_index, tint_module_vars_struct tint_module_vars) {
  {
    uint idx = tint_local_index;
    while(true) {
      uint const v = idx;
      if ((v >= 1024u)) {
        break;
      }
      (*tint_module_vars.wg_var)[v] = 0u;
      {
        idx = (idx + 1u);
      }
    }
  }
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  half const val = half((*tint_module_vars.in));
  threadgroup tint_aliased_S_mat2x2h_size* const v_1 = reinterpret_cast<threadgroup S_mat2x2h_size*>(reinterpret_cast<threadgroup char*>(tint_module_vars.wg_var) + 32u);
  threadgroup tint_aliased_S_mat2x2h_size* const ptr = v_1;
  (*ptr).y = val;
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  device tint_aliased_array_u32* const v_2 = reinterpret_cast<device array<uint, 1>*>(reinterpret_cast<device char*>(tint_module_vars.out) + 0u);
  device tint_aliased_array_u32* const out_ptr = v_2;
  threadgroup tint_aliased_array_u32* const v_3 = reinterpret_cast<threadgroup array<uint, 1>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.wg_var) + 0u);
  threadgroup tint_aliased_array_u32* const wg_ptr = v_3;
  {
    int i = 0;
    while(true) {
      if ((i < 256)) {
      } else {
        break;
      }
      device tint_aliased_u32* const v_4 = (&(*out_ptr)[min(uint(i), (256u - 1u))]);
      (*v_4) = (*wg_ptr)[min(uint(i), (256u - 1u))];
      {
        i = as_type<int>((as_type<uint>(i) + 1u));
      }
    }
  }
}

[[max_total_threads_per_threadgroup(1)]]
kernel void k(uint tint_local_index [[thread_index_in_threadgroup]], const device uint* in [[buffer(0)]], device array<uchar, 1024>* out [[buffer(1)]], threadgroup tint_symbol_1* v_6 [[threadgroup(0)]]) {
  tint_module_vars_struct const tint_module_vars = tint_module_vars_struct{.in=in, .out=out, .wg_var=(&(*v_6).tint_symbol)};
  (main_inner(tint_local_index, tint_module_vars));
}
)MSL"},
  {"wl14", @R"MSL(#ifdef __clang__
#pragma clang diagnostic ignored "-Wall"
#endif

#pragma METAL fp math_mode(relaxed)
#include <metal_stdlib>
using namespace metal;

struct tint_module_vars_struct {
  const device uint* in;
  device array<uchar, 1024>* out;
  threadgroup array<uchar, 1024>* wg_var;
};

struct S_mat2x2h_size {
  /* 0x0000 */ half2x2 x;
  /* 0x0008 */ half y;
  /* 0x000a */ array<int8_t, 2> tint_pad;
};
typedef S_mat2x2h_size __attribute__((__may_alias__)) tint_aliased_S_mat2x2h_size;
typedef array<uint, 1> __attribute__((__may_alias__)) tint_aliased_array_u32;
typedef uint __attribute__((__may_alias__)) tint_aliased_u32;

struct tint_symbol_1 {
  array<uchar, 1024> tint_symbol;
};

void main_inner(uint tint_local_index, tint_module_vars_struct tint_module_vars) {
  {
    uint idx = tint_local_index;
    while(true) {
      uint const v = idx;
      if ((v >= 1024u)) {
        break;
      }
      (*tint_module_vars.wg_var)[v] = 0u;
      {
        idx = (idx + 1u);
      }
    }
  }
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  half const val = half((*tint_module_vars.in));
  threadgroup tint_aliased_S_mat2x2h_size* const v_1 = reinterpret_cast<threadgroup S_mat2x2h_size*>(reinterpret_cast<threadgroup char*>(tint_module_vars.wg_var) + 100u);
  threadgroup tint_aliased_S_mat2x2h_size* const ptr = v_1;
  (*ptr).y = val;
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  device tint_aliased_array_u32* const v_2 = reinterpret_cast<device array<uint, 1>*>(reinterpret_cast<device char*>(tint_module_vars.out) + 0u);
  device tint_aliased_array_u32* const out_ptr = v_2;
  threadgroup tint_aliased_array_u32* const v_3 = reinterpret_cast<threadgroup array<uint, 1>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.wg_var) + 0u);
  threadgroup tint_aliased_array_u32* const wg_ptr = v_3;
  {
    int i = 0;
    while(true) {
      if ((i < 256)) {
      } else {
        break;
      }
      device tint_aliased_u32* const v_4 = (&(*out_ptr)[min(uint(i), (256u - 1u))]);
      (*v_4) = (*wg_ptr)[min(uint(i), (256u - 1u))];
      {
        i = as_type<int>((as_type<uint>(i) + 1u));
      }
    }
  }
}

[[max_total_threads_per_threadgroup(1)]]
kernel void k(uint tint_local_index [[thread_index_in_threadgroup]], const device uint* in [[buffer(0)]], device array<uchar, 1024>* out [[buffer(1)]], threadgroup tint_symbol_1* v_6 [[threadgroup(0)]]) {
  tint_module_vars_struct const tint_module_vars = tint_module_vars_struct{.in=in, .out=out, .wg_var=(&(*v_6).tint_symbol)};
  (main_inner(tint_local_index, tint_module_vars));
}
)MSL"},
  {"wl15", @R"MSL(#ifdef __clang__
#pragma clang diagnostic ignored "-Wall"
#endif

#pragma METAL fp math_mode(relaxed)
#include <metal_stdlib>
using namespace metal;

struct tint_module_vars_struct {
  const device uint* in;
  device array<uchar, 1024>* out;
  threadgroup array<uchar, 1024>* wg_var;
};

struct S_mat2x2h_size {
  /* 0x0000 */ half2x2 x;
  /* 0x0008 */ half y;
  /* 0x000a */ array<int8_t, 2> tint_pad;
};
typedef S_mat2x2h_size __attribute__((__may_alias__)) tint_aliased_S_mat2x2h_size;
typedef array<uint, 1> __attribute__((__may_alias__)) tint_aliased_array_u32;
typedef uint __attribute__((__may_alias__)) tint_aliased_u32;

struct tint_symbol_1 {
  array<uchar, 1024> tint_symbol;
};

void main_inner(uint tint_local_index, tint_module_vars_struct tint_module_vars) {
  {
    uint idx = tint_local_index;
    while(true) {
      uint const v = idx;
      if ((v >= 1024u)) {
        break;
      }
      (*tint_module_vars.wg_var)[v] = 0u;
      {
        idx = (idx + 1u);
      }
    }
  }
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  half const val = half((*tint_module_vars.in));
  threadgroup tint_aliased_S_mat2x2h_size* const v_1 = reinterpret_cast<threadgroup S_mat2x2h_size*>(reinterpret_cast<threadgroup char*>(tint_module_vars.wg_var) + 156u);
  threadgroup tint_aliased_S_mat2x2h_size* const ptr = v_1;
  (*ptr).y = val;
  (threadgroup_barrier(mem_flags::mem_threadgroup));
  device tint_aliased_array_u32* const v_2 = reinterpret_cast<device array<uint, 1>*>(reinterpret_cast<device char*>(tint_module_vars.out) + 0u);
  device tint_aliased_array_u32* const out_ptr = v_2;
  threadgroup tint_aliased_array_u32* const v_3 = reinterpret_cast<threadgroup array<uint, 1>*>(reinterpret_cast<threadgroup char*>(tint_module_vars.wg_var) + 0u);
  threadgroup tint_aliased_array_u32* const wg_ptr = v_3;
  {
    int i = 0;
    while(true) {
      if ((i < 256)) {
      } else {
        break;
      }
      device tint_aliased_u32* const v_4 = (&(*out_ptr)[min(uint(i), (256u - 1u))]);
      (*v_4) = (*wg_ptr)[min(uint(i), (256u - 1u))];
      {
        i = as_type<int>((as_type<uint>(i) + 1u));
      }
    }
  }
}

[[max_total_threads_per_threadgroup(1)]]
kernel void k(uint tint_local_index [[thread_index_in_threadgroup]], const device uint* in [[buffer(0)]], device array<uchar, 1024>* out [[buffer(1)]], threadgroup tint_symbol_1* v_6 [[threadgroup(0)]]) {
  tint_module_vars_struct const tint_module_vars = tint_module_vars_struct{.in=in, .out=out, .wg_var=(&(*v_6).tint_symbol)};
  (main_inner(tint_local_index, tint_module_vars));
}
)MSL"},
};
int main(void) { @autoreleasepool { id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; for (unsigned i = 0; i < sizeof K / sizeof *K; i++) { NSError *e = nil; NSString *s = K[i].s; id<MTLLibrary> l = [d newLibraryWithSource:s options:nil error:&e]; const char *n = K[i].n;
  if (!l) { printf("%s: NO LIBRARY %s\n", n, [e.localizedDescription substringToIndex:MIN(200, e.localizedDescription.length)].UTF8String); continue; }
  for (NSString *f in l.functionNames) { id<MTLFunction> fn = [l newFunctionWithName:f]; if (fn.functionType != MTLFunctionTypeKernel) { MTLRenderPipelineDescriptor *r = [MTLRenderPipelineDescriptor new]; r.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA32Float; if (fn.functionType == MTLFunctionTypeVertex) { r.vertexFunction = fn; r.rasterizationEnabled = NO; } else continue; e = nil; id p = [d newRenderPipelineStateWithDescriptor:r error:&e]; printf("%s: vertex %s\n", n, p ? "ok" : e.localizedDescription.UTF8String); continue; }
    e = nil; id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:fn error:&e]; if (!p) { printf("%s: REFUSED %s\n", n, [e.localizedDescription substringToIndex:MIN(330, e.localizedDescription.length)].UTF8String); continue; }
    id<MTLBuffer> b[31]; for (int k = 0; k < 31; k++) { b[k] = [d newBufferWithLength:65536 options:0]; if (!k || k == 30) for (int j = 0; j < 16384; j++) ((uint32_t *)b[k].contents)[j] = k ? 65536 : j + 1; } id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> en = [cb computeCommandEncoder]; [en setComputePipelineState:p]; for (int k = 0; k < 31; k++) [en setBuffer:b[k] offset:0 atIndex:k]; for (int k = 0; k < 4; k++) [en setThreadgroupMemoryLength:32768 / 4 atIndex:k];
    [en dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)]; [en endEncoding]; [cb commit]; [cb waitUntilCompleted]; printf("%s:", n); for (int j = 0; j < 48; j++) printf(" %d", ((int *)b[1].contents)[j]); printf(" | error %ld\n", (long)cb.error.code); } } } }

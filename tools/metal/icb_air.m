// compiles every command encoder call of MSL, to read the names and arguments the compiler gives them (SPY=dir)
#import <Metal/Metal.h>
#include <stdio.h>
int main(void) { @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); NSError *e = nil;
    NSArray *body = @[
      @"render_command c(a.cb, i); c.set_render_pipeline_state(a.ps); c.set_vertex_buffer(v, 1); c.set_vertex_buffer(v, 16, 2); c.set_fragment_buffer(v, 3); c.draw_primitives(primitive_type::triangle, 1, 3, 2, 4);",
      @"render_command c(a.cb, i); c.set_cull_mode(cull_mode::back); c.set_front_facing_winding(winding::counterclockwise); c.set_triangle_fill_mode(triangle_fill_mode::lines); c.set_depth_bias(1, 2, 3); c.set_depth_clip_mode(depth_clip_mode::clamp);",
      @"render_command c(a.cb, i); c.set_depth_stencil_state(a.ds);",
      @"render_command c(a.cb, i); c.draw_patches(4, 1, 2, ix, 3, 5, qf, 6); c.draw_indexed_patches(4, 1, 2, ix, ix, 3, 5, qf, 6);",
      @"render_command c(a.cb, i); c.draw_indexed_primitives(primitive_type::line, 6, ix, 2, 7, 4);",
      @"render_command c(a.cb, i); c.set_object_buffer(v, 1); c.set_mesh_buffer(v, 2); c.set_object_threadgroup_memory_length(32, 1); c.draw_mesh_threadgroups(uint3(1,2,3), uint3(4,5,6), uint3(7,8,9)); c.draw_mesh_threads(uint3(1,2,3), uint3(4,5,6), uint3(7,8,9));",
      @"render_command c(a.cb, i); c.set_barrier(); c.clear_barrier();",
      @"render_command c(a.cb, i); render_command s(a.cb, i + 1); c.copy_command(s); s.reset();",
      @"compute_command c(a.cb, i); compute_command s(a.cb, i + 1); c.copy_command(s); s.reset();",
      @"compute_command c(a.cb, i); c.set_compute_pipeline_state(a.cs); c.set_kernel_buffer(v, 1); c.set_kernel_buffer(v, 16, 2); c.set_barrier(); c.clear_barrier(); c.set_threadgroup_memory_length(64, 1); c.set_stage_in_region(uint3(1,2,3), uint3(4,5,6)); c.concurrent_dispatch_threadgroups(uint3(1,2,3), uint3(4,5,6)); c.concurrent_dispatch_threads(uint3(1,2,3), uint3(4,5,6));",
      @"compute_command c(a.cb, i); c.set_imageblock_size(ushort2(4, 5));"];
    int k = 0;
    for (NSString *b in body) {
        NSString *s = [NSString stringWithFormat:@"#include <metal_stdlib>\n#include <metal_command_buffer>\nusing namespace metal;\n"
          "struct A { command_buffer cb [[id(0)]]; render_pipeline_state ps [[id(1)]]; compute_pipeline_state cs [[id(2)]]; %s };\n"
          "kernel void k%d(constant A &a [[buffer(0)]], device float *v [[buffer(1)]], device uint *ix [[buffer(2)]], device MTLQuadTessellationFactorsHalf *qf [[buffer(3)]], uint i [[thread_position_in_grid]]) { %@ }\n",
          k == 2 ? "depth_stencil_state ds [[id(3)]];" : "", k, b];
        MTLCompileOptions *o = [MTLCompileOptions new]; 
        id<MTLLibrary> l = [d newLibraryWithSource:s options:o error:&e];
        if (!l) { printf("k%d MSL: %.300s\n", k, e.localizedDescription.UTF8String); k++; continue; }
        id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:[NSString stringWithFormat:@"k%d", k]] error:&e];
        printf("k%d %s\n", k, p ? "ok" : e.localizedDescription.UTF8String); k++;
    }
} return 0; }

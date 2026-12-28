#version 450
#extension GL_EXT_samplerless_texture_functions : require
layout(set=0, binding=32) uniform texture2DMS depthMS;
layout(set=0, binding=33) uniform utexture2DMS stencilMS;
layout(push_constant) uniform Resolve { int samples; int useMax; uint bit; };
void main() {
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    int winner = 0;
    float z = texelFetch(depthMS, pixel, 0).r;
    for (int i = 1; i < samples; ++i) {
        float d = texelFetch(depthMS, pixel, i).r;
        if (useMax != 0 ? d > z : d < z) {
            z = d;
            winner = i;
        }
    }
    if (bit != 0u && (texelFetch(stencilMS, pixel, winner).r & bit) == 0u) discard;
    gl_FragDepth = z;
}

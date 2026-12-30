# Metal test programs

Each file is one program that compares what the GPU did with a value computed on the CPU. The first lines of a file say what it checks. Build one from the root of the repository:

```bash
clang -fobjc-arc -Iplugin -framework Metal -framework Foundation -framework QuartzCore -framework IOSurface \
  tools/metal/mip_order.m -o /tmp/mip_order && /tmp/mip_order
```

`sampler_aniso.c` and `vkuse.c` also need `-I ~/src/deps/Vulkan-Headers/include`. `shared_surface.m` also needs the frameworks CoreGraphics, CoreImage, CoreText and CoreVideo.

> **Warning:** These programs draw on the GPU that runs your desktop. Several were written after an older build hung the GPU. Save your work before you run them on a driver you have changed.

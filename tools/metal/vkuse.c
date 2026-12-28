// vkuse <Vulkan library> [case] [queue family]: one command buffer per case that names a buffer on memory marked "listed by use" (or an image with a private BO) in one way.
// Case 20: the image of a bound but unused descriptor is destroyed before the submission and another marked memory gets its GEM handle; INTEL_DEBUG=submit must
// show one buffer called host-ptr (the ordinary one), not two.
// With a listing check in the library a missing entry is reported and the submission fails. Prints "case <n> <name>: submitted | LOST".
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#define VK_NO_PROTOTYPES
#include <vulkan/vulkan.h>
// a compute shader that does nothing; a vertex shader that passes one attribute on
static const uint32_t cs_spv[]={119734787,67072,458752,5,0,131089,1,196622,0,1,327695,5,1,1852399981,0,393232,1,17,1,1,1,131091,2,196641,3,2,327734,2,1,0,3,131320,4,65789,65592};
static const uint32_t vs_spv[]={119734787,67072,458752,12,0,131089,1,196622,0,1,458767,0,1,1852399981,0,2,3,262215,2,30,0,262215,3,11,0,131091,4,196641,5,4,196630,6,32,262167,7,6,4,262176,8,1,7,262176,9,3,7,262203,8,2,1,262203,9,3,3,327734,4,1,0,5,131320,10,262205,7,11,2,196670,3,11,65789,65592};
static PFN_vkGetInstanceProcAddr g; static VkInstance in;
#define F(n) ((PFN_##n)g(in, #n))
#define OK(e) do { VkResult r_ = (e); if (r_) { printf("line %d: %d\n", __LINE__, r_); return 2; } } while (0)
enum { SZ = 1 << 20 };
static VkPhysicalDevice pd; static VkDevice d;
static VkBuffer buffer(void) { VkExternalMemoryBufferCreateInfo x = {VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_BUFFER_CREATE_INFO, 0, VK_EXTERNAL_MEMORY_HANDLE_TYPE_HOST_ALLOCATION_BIT_EXT};
    VkBufferCreateInfo b = {VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, &x, 0, SZ, VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT | VK_BUFFER_USAGE_INDEX_BUFFER_BIT | VK_BUFFER_USAGE_VERTEX_BUFFER_BIT | VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT | VK_BUFFER_USAGE_STORAGE_BUFFER_BIT};
    VkBuffer r = 0; F(vkCreateBuffer)(d, &b, 0, &r); return r; }
static VkDeviceMemory import(int marked) { void *p = mmap(0, SZ, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0); memset(p, 0, SZ);
    VkMemoryHostPointerPropertiesEXT hp = {VK_STRUCTURE_TYPE_MEMORY_HOST_POINTER_PROPERTIES_EXT}; F(vkGetMemoryHostPointerPropertiesEXT)(d, VK_EXTERNAL_MEMORY_HANDLE_TYPE_HOST_ALLOCATION_BIT_EXT, p, &hp);
    VkBaseInStructure mk = {(VkStructureType)1000999108, 0}; VkImportMemoryHostPointerInfoEXT im = {VK_STRUCTURE_TYPE_IMPORT_MEMORY_HOST_POINTER_INFO_EXT, marked ? &mk : 0, VK_EXTERNAL_MEMORY_HANDLE_TYPE_HOST_ALLOCATION_BIT_EXT, p};
    VkMemoryAllocateInfo a = {VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, &im, SZ, __builtin_ctz(hp.memoryTypeBits)}; VkDeviceMemory m = 0; VkResult r = F(vkAllocateMemory)(d, &a, 0, &m); if (r) printf("import %d\n", r); return m; }
static VkImage image(int samples) { VkImageCreateInfo i = {VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, 0, 0, VK_IMAGE_TYPE_2D, VK_FORMAT_B8G8R8A8_UNORM, {256, 256, 1}, 1, 1, samples, VK_IMAGE_TILING_OPTIMAL, VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT};
    VkImage r = 0; if (F(vkCreateImage)(d, &i, 0, &r)) puts("image"); VkMemoryRequirements q; F(vkGetImageMemoryRequirements)(d, r, &q); VkMemoryAllocateInfo a = {VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, 0, q.size, __builtin_ctz(q.memoryTypeBits)}; VkDeviceMemory m;
    if (F(vkAllocateMemory)(d, &a, 0, &m) || F(vkBindImageMemory)(d, r, m, 0)) puts("image memory"); return r; }
static const char *names[] = {"nothing", "copy from", "copy to", "fill", "update", "buffer to image", "image to buffer", "index", "vertex", "draw indirect", "draw indexed indirect", "indirect count", "dispatch indirect", "query results", "clear image", "blit image", "resolve image", "render clear", "render load", "copy image", "stale descriptor"};
int main(int c, char **v) {
    int k = c > 2 ? atoi(v[2]) : 0; if (k < 0 || k >= (int)(sizeof names / sizeof *names)) return 9;
    void *h = dlopen(v[1], RTLD_NOW | RTLD_LOCAL); if (!h) { puts(dlerror()); return 1; } g = (PFN_vkGetInstanceProcAddr)dlsym(h, "vk_icdGetInstanceProcAddr");
    VkApplicationInfo a = {VK_STRUCTURE_TYPE_APPLICATION_INFO, 0, "t", 0, "t", 0, VK_API_VERSION_1_3}; VkInstanceCreateInfo ic = {VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, 0, 0, &a}; OK(F(vkCreateInstance)(&ic, 0, &in));
    uint32_t n = 1; if (F(vkEnumeratePhysicalDevices)(in, &n, &pd) < 0 || !n) return 3;
    float p = 1; const uint32_t fam = c > 3 ? atoi(v[3]) : 0; VkQueueFamilyProperties fp[8]; uint32_t nf = 8; F(vkGetPhysicalDeviceQueueFamilyProperties)(pd, &nf, fp); if (fam >= nf) { printf("no family %u\n", fam); return 8; }
    VkDeviceQueueCreateInfo q = {VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, 0, 0, fam, 1, &p}; const char *ext[] = {"VK_EXT_external_memory_host"};
    VkPhysicalDeviceVulkan13Features f13 = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES}; f13.dynamicRendering = f13.synchronization2 = 1; VkPhysicalDeviceVulkan12Features f12 = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES, &f13}; f12.drawIndirectCount = f12.descriptorIndexing = f12.descriptorBindingPartiallyBound = 1;
    VkDeviceCreateInfo dc = {VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, &f12, 0, 1, &q, 0, 0, 1, ext}; OK(F(vkCreateDevice)(pd, &dc, 0, &d));
    VkQueue qu; F(vkGetDeviceQueue)(d, fam, 0, &qu);
    VkBuffer M = buffer(), O = buffer(); OK(F(vkBindBufferMemory)(d, M, import(1), 0)); OK(F(vkBindBufferMemory)(d, O, import(0), 0)); VkImage I = image(1), J = image(1), S = image(4);
    VkPipelineLayoutCreateInfo li = {VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO}; VkPipelineLayout pl; OK(F(vkCreatePipelineLayout)(d, &li, 0, &pl));
    VkShaderModuleCreateInfo m1 = {VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, 0, 0, sizeof cs_spv, cs_spv}, m2 = {VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, 0, 0, sizeof vs_spv, vs_spv}; VkShaderModule cm, vm; OK(F(vkCreateShaderModule)(d, &m1, 0, &cm)); OK(F(vkCreateShaderModule)(d, &m2, 0, &vm));
    VkComputePipelineCreateInfo cp = {VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO, 0, 0, {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, 0, 0, VK_SHADER_STAGE_COMPUTE_BIT, cm, "main"}, pl}; VkPipeline pc, pg; OK(F(vkCreateComputePipelines)(d, 0, 1, &cp, 0, &pc));
    VkPipelineShaderStageCreateInfo vs = {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, 0, 0, VK_SHADER_STAGE_VERTEX_BIT, vm, "main"}; VkVertexInputBindingDescription vb = {0, 16, 0}; VkVertexInputAttributeDescription va = {0, 0, VK_FORMAT_R32G32B32A32_SFLOAT, 0};
    VkPipelineVertexInputStateCreateInfo vi = {VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO, 0, 0, 1, &vb, 1, &va}; VkPipelineInputAssemblyStateCreateInfo ia = {VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO, 0, 0, VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST};
    VkPipelineRasterizationStateCreateInfo rs = {VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO}; rs.rasterizerDiscardEnable = 1; rs.lineWidth = 1; VkPipelineRenderingCreateInfo ri = {VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO};
    VkGraphicsPipelineCreateInfo gp = {VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO, &ri, 0, 1, &vs, &vi, &ia, 0, 0, &rs, 0, 0, 0, 0, pl}; OK(F(vkCreateGraphicsPipelines)(d, 0, 1, &gp, 0, &pg));
    VkImageViewCreateInfo iv = {VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, 0, 0, I, VK_IMAGE_VIEW_TYPE_2D, VK_FORMAT_B8G8R8A8_UNORM, {0}, {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1}}; VkImageView V; OK(F(vkCreateImageView)(d, &iv, 0, &V));
    VkQueryPoolCreateInfo qi = {VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO, 0, 0, VK_QUERY_TYPE_TIMESTAMP, 1}; VkQueryPool qp; OK(F(vkCreateQueryPool)(d, &qi, 0, &qp));
    VkCommandPoolCreateInfo ci = {VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, 0, 0, fam}; VkCommandPool po; OK(F(vkCreateCommandPool)(d, &ci, 0, &po)); VkCommandBufferAllocateInfo ca = {VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, 0, po, 0, 1}; VkCommandBuffer cb; OK(F(vkAllocateCommandBuffers)(d, &ca, &cb));
    VkCommandBufferBeginInfo bi = {VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO}; OK(F(vkBeginCommandBuffer)(cb, &bi));
    const VkImageLayout G = VK_IMAGE_LAYOUT_GENERAL; const VkImageSubresourceLayers l = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1}; const VkImageSubresourceRange all = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1}; const VkBufferCopy bc = {0, 0, 65536}; const VkBufferImageCopy bic = {0, 0, 0, l, {0}, {256, 256, 1}}; const VkClearColorValue col = {{1, 0, 0, 1}};
    const VkOffset3D o0 = {0}, o1 = {256, 256, 1}; const VkImageBlit bl = {l, {o0, o1}, l, {o0, o1}}; const VkImageResolve rv = {l, o0, l, o0, {256, 256, 1}}; const VkImageCopy icp = {l, o0, l, o0, {256, 256, 1}};
    VkRenderingAttachmentInfo at = {VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO, 0, V, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, 0, 0, 0, k == 17 ? VK_ATTACHMENT_LOAD_OP_CLEAR : VK_ATTACHMENT_LOAD_OP_LOAD, VK_ATTACHMENT_STORE_OP_STORE}; VkRenderingInfo rd = {VK_STRUCTURE_TYPE_RENDERING_INFO, 0, 0, {{0, 0}, {256, 256}}, 1, 0, 0, 0}; const VkDeviceSize zero = 0;
    if (k >= 7 && k <= 11) { F(vkCmdBindPipeline)(cb, VK_PIPELINE_BIND_POINT_GRAPHICS, pg); F(vkCmdBeginRendering)(cb, &rd); F(vkCmdBindVertexBuffers)(cb, 0, 1, k == 8 ? &M : &O, &zero); F(vkCmdBindIndexBuffer)(cb, k == 7 ? M : O, 0, VK_INDEX_TYPE_UINT32); }
    switch (k) {
    case 1: F(vkCmdCopyBuffer)(cb, M, O, 1, &bc); break; case 2: F(vkCmdCopyBuffer)(cb, O, M, 1, &bc); break; case 3: F(vkCmdFillBuffer)(cb, M, 0, 65536, 7); break; case 4: F(vkCmdUpdateBuffer)(cb, M, 0, 64, cs_spv); break;
    case 5: F(vkCmdCopyBufferToImage)(cb, M, I, G, 1, &bic); break; case 6: F(vkCmdCopyImageToBuffer)(cb, I, G, M, 1, &bic); break;
    case 7: F(vkCmdDrawIndexed)(cb, 3, 1, 0, 0, 0); break; case 8: F(vkCmdDraw)(cb, 3, 1, 0, 0); break; case 9: F(vkCmdDrawIndirect)(cb, M, 0, 1, 16); break; case 10: F(vkCmdDrawIndexedIndirect)(cb, M, 0, 1, 20); break; case 11: F(vkCmdDrawIndirectCount)(cb, O, 0, M, 0, 1, 16); break;
    case 12: F(vkCmdBindPipeline)(cb, VK_PIPELINE_BIND_POINT_COMPUTE, pc); F(vkCmdDispatchIndirect)(cb, M, 0); break;
    case 13: F(vkCmdResetQueryPool)(cb, qp, 0, 1); F(vkCmdWriteTimestamp)(cb, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, qp, 0); F(vkCmdCopyQueryPoolResults)(cb, qp, 0, 1, M, 0, 8, VK_QUERY_RESULT_64_BIT); break;
    case 14: F(vkCmdClearColorImage)(cb, I, G, &col, 1, &all); break; case 15: F(vkCmdBlitImage)(cb, I, G, J, G, 1, &bl, VK_FILTER_LINEAR); break; case 16: F(vkCmdResolveImage)(cb, S, G, I, G, 1, &rv); break;
    case 17: case 18: rd.colorAttachmentCount = 1; rd.pColorAttachments = &at; F(vkCmdBeginRendering)(cb, &rd); F(vkCmdEndRendering)(cb); break;
    case 19: F(vkCmdCopyImage)(cb, I, G, J, G, 1, &icp); break; }
    if (k >= 7 && k <= 11) F(vkCmdEndRendering)(cb);
    if (k == 20) {
        VkDescriptorBindingFlags fl = VK_DESCRIPTOR_BINDING_PARTIALLY_BOUND_BIT; VkDescriptorSetLayoutBindingFlagsCreateInfo lf = {VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_BINDING_FLAGS_CREATE_INFO, 0, 1, &fl}; VkDescriptorSetLayoutBinding lb = {0, VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, 1, VK_SHADER_STAGE_COMPUTE_BIT};
        VkDescriptorSetLayoutCreateInfo lc = {VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, &lf, 0, 1, &lb}; VkDescriptorSetLayout sl; OK(F(vkCreateDescriptorSetLayout)(d, &lc, 0, &sl)); VkDescriptorPoolSize ps = {VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, 1}; VkDescriptorPoolCreateInfo dp = {VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO, 0, 0, 1, 1, &ps}; VkDescriptorPool dpool; OK(F(vkCreateDescriptorPool)(d, &dp, 0, &dpool));
        VkDescriptorSetAllocateInfo da = {VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, 0, dpool, 1, &sl}; VkDescriptorSet set; OK(F(vkAllocateDescriptorSets)(d, &da, &set)); li.setLayoutCount = 1; li.pSetLayouts = &sl; VkPipelineLayout p2; OK(F(vkCreatePipelineLayout)(d, &li, 0, &p2));
        VkImage X = image(1); iv.image = X; VkImageView W; OK(F(vkCreateImageView)(d, &iv, 0, &W)); VkDescriptorImageInfo di = {0, W, G}; VkWriteDescriptorSet wr = {VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, 0, set, 0, 0, 1, VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, &di}; F(vkUpdateDescriptorSets)(d, 1, &wr, 0, 0);
        F(vkCmdBindDescriptorSets)(cb, VK_PIPELINE_BIND_POINT_COMPUTE, p2, 0, 1, &set, 0, 0); F(vkCmdBindPipeline)(cb, VK_PIPELINE_BIND_POINT_COMPUTE, pc); F(vkCmdDispatch)(cb, 1, 1, 1); F(vkDestroyImageView)(d, W, 0); F(vkDestroyImage)(d, X, 0); import(1); }
    OK(F(vkEndCommandBuffer)(cb)); VkSubmitInfo si = {VK_STRUCTURE_TYPE_SUBMIT_INFO, 0, 0, 0, 0, 1, &cb}; VkResult r = F(vkQueueSubmit)(qu, 1, &si, 0); if (!r) r = F(vkQueueWaitIdle)(qu);
    printf("family %u (flags %x) case %d %s: %s (%d)\n", fam, fp[fam].queueFlags, k, names[k], r ? "LOST" : "submitted", r); return 0; }

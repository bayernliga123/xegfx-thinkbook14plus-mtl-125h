/* vkhost: one request per line on stdin: "<spv> <table-binding|-1> <push-offset|-1> <n> {<binding> <metal_index>}..."
   runs entry point k for c = 0..3 on a 1x1x1 dispatch and prints "R" + o[0..7] for each c, or "E <why>". */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <vulkan/vulkan.h>
#define CK(x) do { VkResult r_ = (x); if (r_) { snprintf(err, sizeof err, "%s -> %d", #x, r_); goto out; } } while (0)
static VkDevice dev; static VkQueue queue; static VkCommandPool pool;
static VkPhysicalDeviceMemoryProperties mp;
typedef struct { VkBuffer b; VkDeviceMemory m; void *p; VkDeviceAddress a; VkDeviceSize n; } Buf;
static Buf mk(VkDeviceSize n) {
    Buf x = {.n = n}; VkBufferCreateInfo bi = {VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, 0, 0, n, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT | VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT};
    vkCreateBuffer(dev, &bi, 0, &x.b); VkMemoryRequirements r; vkGetBufferMemoryRequirements(dev, x.b, &r); uint32_t t = 0;
    for (; t < mp.memoryTypeCount; t++) if ((r.memoryTypeBits >> t & 1) && (mp.memoryTypes[t].propertyFlags & 6) == 6) break;
    VkMemoryAllocateFlagsInfo f = {VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_FLAGS_INFO, 0, VK_MEMORY_ALLOCATE_DEVICE_ADDRESS_BIT};
    VkMemoryAllocateInfo ai = {VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, &f, r.size, t};
    vkAllocateMemory(dev, &ai, 0, &x.m); vkBindBufferMemory(dev, x.b, x.m, 0); vkMapMemory(dev, x.m, 0, VK_WHOLE_SIZE, 0, &x.p);
    VkBufferDeviceAddressInfo di = {VK_STRUCTURE_TYPE_BUFFER_DEVICE_ADDRESS_INFO, 0, x.b}; x.a = vkGetBufferDeviceAddress(dev, &di); return x;
}
int main(void) {
    VkApplicationInfo app = {VK_STRUCTURE_TYPE_APPLICATION_INFO, 0, "f", 1, "f", 1, VK_API_VERSION_1_3};
    VkInstanceCreateInfo ic = {VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, 0, 0, &app};
    VkInstance in; if (vkCreateInstance(&ic, 0, &in)) return 2;
    uint32_t n = 1; VkPhysicalDevice pd; vkEnumeratePhysicalDevices(in, &n, &pd); if (!n) return 3;
    vkGetPhysicalDeviceMemoryProperties(pd, &mp);
    static VkPhysicalDeviceWorkgroupMemoryExplicitLayoutFeaturesKHR wg = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_WORKGROUP_MEMORY_EXPLICIT_LAYOUT_FEATURES_KHR};
    static VkPhysicalDeviceVulkan13Features f13 = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES, &wg};
    static VkPhysicalDeviceVulkan12Features f12 = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES, &f13};
    static VkPhysicalDeviceVulkan11Features f11 = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES, &f12};
    static VkPhysicalDeviceFeatures2 f2 = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, &f11};
    vkGetPhysicalDeviceFeatures2(pd, &f2); f2.features.robustBufferAccess = 0;
    float pr = 1; VkDeviceQueueCreateInfo qi = {VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, 0, 0, 0, 1, &pr};
    const char *ext[] = {"VK_KHR_workgroup_memory_explicit_layout"};
    VkDeviceCreateInfo dc = {VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, &f2, 0, 1, &qi, 0, 0, 1, ext};
    if (vkCreateDevice(pd, &dc, 0, &dev)) return 4;
    vkGetDeviceQueue(dev, 0, 0, &queue);
    VkCommandPoolCreateInfo pi = {VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, 0, VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT, 0};
    vkCreateCommandPool(dev, &pi, 0, &pool);
    Buf mbuf[4] = {mk(512), mk(256), mk(1024), mk(64)}, table = mk(512);
    static char line[4096];
    while (fgets(line, sizeof line, stdin)) {
        char err[300] = "", path[1024]; int tab, push, nb, used, bind[16], mi[16]; char *q = line;
        uint32_t res[32];
        VkShaderModule mod = 0; VkDescriptorSetLayout dsl = 0; VkPipelineLayout pl = 0; VkPipeline pipe = 0; VkDescriptorPool dp = 0; VkCommandBuffer cb = 0; uint32_t *code = 0;
        if (sscanf(q, "%1023s %d %d %d%n", path, &tab, &push, &nb, &used) != 4 || nb > 8) { puts("E bad request"); fflush(stdout); continue; }
        q += used;
        for (int i = 0; i < nb; i++) { sscanf(q, "%d %d%n", &bind[i], &mi[i], &used); q += used; }
        FILE *fp = fopen(path, "rb"); if (!fp) { puts("E no file"); fflush(stdout); continue; }
        fseek(fp, 0, SEEK_END); long len = ftell(fp); rewind(fp); code = malloc(len); if (fread(code, 1, len, fp) != (size_t)len) len = 0; fclose(fp);
        VkShaderModuleCreateInfo sm = {VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, 0, 0, len, code};
        CK(vkCreateShaderModule(dev, &sm, 0, &mod));
        VkDescriptorSetLayoutBinding lb[9]; int nl = 0;
        for (int i = 0; i < nb; i++) lb[nl++] = (VkDescriptorSetLayoutBinding){bind[i], VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 1, VK_SHADER_STAGE_COMPUTE_BIT};
        if (tab >= 0) lb[nl++] = (VkDescriptorSetLayoutBinding){tab, VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 1, VK_SHADER_STAGE_COMPUTE_BIT};
        VkDescriptorSetLayoutCreateInfo dl = {VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, 0, 0, nl, lb};
        CK(vkCreateDescriptorSetLayout(dev, &dl, 0, &dsl));
        VkPushConstantRange pr_ = {VK_SHADER_STAGE_COMPUTE_BIT, 0, 128};
        VkPipelineLayoutCreateInfo li = {VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO, 0, 0, 1, &dsl, 1, &pr_};
        CK(vkCreatePipelineLayout(dev, &li, 0, &pl));
        uint32_t one[3] = {1, 1, 1}; VkSpecializationMapEntry me[3] = {{0, 0, 4}, {1, 4, 4}, {2, 8, 4}};
        VkSpecializationInfo si = {3, me, 12, one};
        VkComputePipelineCreateInfo cp = {VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO, 0, 0, {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, 0, 0, VK_SHADER_STAGE_COMPUTE_BIT, mod, "main", &si}, pl};
        CK(vkCreateComputePipelines(dev, 0, 1, &cp, 0, &pipe));
        VkDescriptorPoolSize ps = {VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 16};
        VkDescriptorPoolCreateInfo di = {VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO, 0, 0, 1, 1, &ps};
        CK(vkCreateDescriptorPool(dev, &di, 0, &dp));
        VkDescriptorSetAllocateInfo da = {VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, 0, dp, 1, &dsl}; VkDescriptorSet set; CK(vkAllocateDescriptorSets(dev, &da, &set));
        for (int i = 0; i < nl; i++) {
            Buf *b = i < nb ? &mbuf[mi[i] & 3] : &table;
            VkDescriptorBufferInfo bi = {b->b, 0, i < nb && mi[i] == 3 ? 4 : b->n};
            VkWriteDescriptorSet w = {VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, 0, set, lb[i].binding, 0, 1, VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 0, &bi};
            vkUpdateDescriptorSets(dev, 1, &w, 0, 0);
        }
        VkCommandBufferAllocateInfo ca = {VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, 0, pool, 0, 1}; CK(vkAllocateCommandBuffers(dev, &ca, &cb));
        VkCommandBufferBeginInfo be = {VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO}; CK(vkBeginCommandBuffer(cb, &be));
        vkCmdBindPipeline(cb, VK_PIPELINE_BIND_POINT_COMPUTE, pipe);
        vkCmdBindDescriptorSets(cb, VK_PIPELINE_BIND_POINT_COMPUTE, pl, 0, 1, &set, 0, 0);
        if (push >= 0 && push <= 116) vkCmdPushConstants(cb, pl, VK_SHADER_STAGE_COMPUTE_BIT, push, 12, one);
        vkCmdDispatch(cb, 1, 1, 1); CK(vkEndCommandBuffer(cb));
        for (uint32_t c = 0; c < 4; c++) {
            for (int k = 0; k < 512; k++) ((unsigned char *)mbuf[0].p)[k] = k * 7 + 3;
            for (int k = 0; k < 64; k++) ((uint32_t *)mbuf[1].p)[k] = k * 1000 + 17;
            memset(mbuf[2].p, 0, 1024); *(uint32_t *)mbuf[3].p = c;
            for (int k = 0; k < 4; k++) ((uint64_t *)table.p)[k] = mbuf[k].a;
            VkSubmitInfo su = {VK_STRUCTURE_TYPE_SUBMIT_INFO, 0, 0, 0, 0, 1, &cb};
            CK(vkQueueSubmit(queue, 1, &su, 0)); CK(vkQueueWaitIdle(queue));
            memcpy(res + 8 * c, mbuf[2].p, 32);
        }
    out:
        if (*err) printf("E %s\n", err);
        else { printf("R"); for (int i = 0; i < 32; i++) printf(" %u", res[i]); printf("\n"); }
        fflush(stdout);
        if (cb) vkFreeCommandBuffers(dev, pool, 1, &cb);
        if (dp) vkDestroyDescriptorPool(dev, dp, 0);
        if (pipe) vkDestroyPipeline(dev, pipe, 0);
        if (pl) vkDestroyPipelineLayout(dev, pl, 0);
        if (dsl) vkDestroyDescriptorSetLayout(dev, dsl, 0);
        if (mod) vkDestroyShaderModule(dev, mod, 0);
        free(code);
    }
    return 0;
}

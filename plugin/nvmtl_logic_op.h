#ifndef NVMTL_LOGIC_OP_H
#define NVMTL_LOGIC_OP_H

#include <stdint.h>

static inline int nvmtl_vk_logic_operation(uint64_t metal)
{
    /* VkLogicOp values in MTLLogicOperation order. */
    static const uint8_t vk[] = {
        0, 15, 3, 12, 5, 10,   /* clear, set, copy, copy inverted, noop, invert */
        1, 14, 7, 8, 6, 9,    /* and, nand, or, nor, xor, equiv */
        2, 4, 11, 13           /* and reverse, and inverted, or reverse, or inverted */
    };
    return metal < sizeof vk ? vk[metal] : -1;
}

#ifdef __OBJC__
#import <Metal/Metal.h>
@interface MTLRenderPipelineDescriptor (NVMTLLogicOperation)
@property (getter=isLogicOperationEnabled) BOOL logicOperationEnabled;
@property NSUInteger logicOperation;
@end

static inline BOOL nvmtl_logic_operation_enabled(MTLRenderPipelineDescriptor *d)
{
    return [d respondsToSelector:@selector(isLogicOperationEnabled)] && d.logicOperationEnabled;
}
#endif
#endif

#include <assert.h>
#include "nvmtl_ci_stitch_args.h"

int main(void)
{
    @autoreleasepool {
        NSDictionary *nodes = @{
            @"!1": @"i32 0, !\"air.texture\", !\"air.arg_name\", !\"s.texture\", !\"air.arg_type_name\", !\"texture2d<float>\"",
            @"!2": @"i32 1, !\"air.sampler\", !\"air.arg_name\", !\"s.sampler\", !\"air.arg_type_name\", !\"sampler\"",
            @"!3": @"i32 2, !\"air.arg_name\", !\"s.transform\", !\"air.arg_type_name\", !\"float3x3\"",
            @"!4": @"i32 3, !\"air.arg_name\", !\"off\", !\"air.arg_type_name\", !\"float\"",
            @"!5": @"i32 4, !\"air.arg_name\", !\"off2\", !\"air.arg_type_name\", !\"float2\"",
            @"!6": @"!\"air.float_type\", i32 4, i32 4",
            @"!7": @"!\"air.vector_type\", i32 8, i32 8, i32 0, !6, i32 2"
        };
        NSArray *inputs = @[@"!1", @"!2", @"!3", @"!4", @"!5"];
        assert([nvmtl_ci_stitch_arg_type_name(nodes, inputs, @"off") isEqualToString:@"float"]);
        assert([nvmtl_ci_stitch_arg_type_name(nodes, inputs, @"off2") isEqualToString:@"float2"]);
        assert(!nvmtl_ci_stitch_arg_type_name(nodes, inputs, @"s"));
        assert(nvmtl_ci_air_dtype(nodes, @"!6") == MTLDataTypeFloat);
        assert(nvmtl_ci_air_dtype(nodes, @"!7") == MTLDataTypeFloat2);
    }
}

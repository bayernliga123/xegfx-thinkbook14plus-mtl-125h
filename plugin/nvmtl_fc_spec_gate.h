/* Pure-C gate for NVMTL_FC_SPEC (default OFF matching Driver 3.2; enabled only when value starts with '1'). */
#ifndef NVMTL_FC_SPEC_GATE_H
#define NVMTL_FC_SPEC_GATE_H

#include <stddef.h>

static inline int nvmtl_fc_spec_env_on(const char *e)
{
    return e != NULL && e[0] == '1';
}

#endif /* NVMTL_FC_SPEC_GATE_H */

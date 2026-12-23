// SPDX-License-Identifier: MIT
#include "pxp/intel_pxp_tee.h"

int intel_pxp_tee_component_init(struct intel_pxp *pxp)
{
	return -ENODEV;
}

void intel_pxp_tee_component_fini(struct intel_pxp *pxp)
{
}

int intel_pxp_tee_cmd_create_arb_session(struct intel_pxp *pxp, int arb_session_id)
{
	return -ENODEV;
}

void intel_pxp_tee_end_arb_fw_session(struct intel_pxp *pxp, u32 session_id)
{
}

int intel_pxp_tee_stream_message(struct intel_pxp *pxp, u8 client_id, u32 fence_id,
				 void *msg_in, size_t msg_in_len,
				 void *msg_out, size_t msg_out_len)
{
	return -ENODEV;
}

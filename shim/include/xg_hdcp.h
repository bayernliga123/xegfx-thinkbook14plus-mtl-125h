// SPDX-License-Identifier: MIT
#ifndef XG_HDCP_H
#define XG_HDCP_H

#if __has_include(<stdint.h>)
#include <stdint.h>
#endif

#ifdef __cplusplus
extern "C" {
#endif

#define XG_HDCP_ABI_VERSION          0x58484401u /* 'XHD\x01' */
#define XG_HDCP_FN_GSC               "XeGfxHdcpGsc"
#define XG_HDCP_API_VERSION          0x00010000u
#define XG_HDCP_MAX_PAYLOAD          4060u       /* 4096 - 36B intel_gsc_mtl_header */
#define XG_HDCP_PORT_TYPE_INTEGRATED 1u
#define XG_HDCP_DDI_INVALID_PORT     0u
#define XG_HDCP_TRANSCODER_B         0x11u
#define XG_HDCP_PROTOCOL_HDMI        1u

enum xg_hdcp_cmd_id {
	XG_HDCP_CMD_STATUS_PROBE        = 0x00000000u,
	XG_HDCP_CMD_INITIATE_SESSION    = 0x00031000u,
	XG_HDCP_CMD_VERIFY_RECEIVER_CERT = 0x00031001u,
	XG_HDCP_CMD_AKE_SEND_HPRIME     = 0x00031002u,
	XG_HDCP_CMD_AKE_SEND_PAIRING    = 0x00031003u,
	XG_HDCP_CMD_INIT_LOCALITY_CHECK = 0x00031004u,
	XG_HDCP_CMD_VALIDATE_LOCALITY   = 0x00031005u,
	XG_HDCP_CMD_GET_SESSION_KEY     = 0x00031006u,
	XG_HDCP_CMD_ENABLE_AUTH         = 0x00031007u,
	XG_HDCP_CMD_VERIFY_REPEATER     = 0x00031008u,
	XG_HDCP_CMD_REPEATER_STREAM_REQ = 0x00031009u,
	XG_HDCP_CMD_CLOSE_SESSION       = 0x0003100Au
};

struct xg_hdcp_gsc_req {
	uint32_t abi_version;
	uint32_t cmd_id;
	const void *in_buf;
	uint32_t in_len;
	void *out_buf;
	uint32_t out_cap;
	uint32_t out_len;
	uint32_t fw_status;
	int32_t status;
};

int xg_hdcp_gsc_cmd(struct xg_hdcp_gsc_req *req);
int xg_hdcp_gsc_is_ready(void);
int xg_hdcp_gsc_is_ready_if_awake(void);
void xg_hdcp_gsc_fini(void);

#ifdef __cplusplus
}
#endif
#endif

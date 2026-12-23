#ifndef XG_MEI_H
#define XG_MEI_H
#if defined(__FreeBSD__) && defined(_KERNEL)
#include <sys/types.h>
#include <sys/stdint.h>
#else
#include <stdint.h>
#include <stddef.h>
#endif
#ifdef __cplusplus
extern "C" {
#endif
#define XG_MEI_PROXY_MAX_MSG 32768u
enum xg_mei_state {
    XG_MEI_STATE_ABSENT = 0, XG_MEI_STATE_PROBED = 1,
    XG_MEI_STATE_CONNECTING = 2, XG_MEI_STATE_CONNECTED = 3,
    XG_MEI_STATE_SUSPENDED = 4, XG_MEI_STATE_ERROR = -1
};
struct xg_mei_stats {
    uint16_t pci_vendor, pci_device;
    uint8_t pci_rev, irq_mode, hbm_major, hbm_minor, me_client_id, host_client_id;
    int32_t state, last_err;
    uint32_t max_msg_len, h_csr, me_csr_ha, hfs[6];
    uint64_t tx_msgs, rx_msgs, tx_bytes, rx_bytes, proxy_rounds, irqs,
             resets, timeouts, wake_reconnects;
};
int xg_mei_init(void);
void xg_mei_fini(void);
void xg_mei_prepare_sleep(void);
int xg_mei_suspend(void);
void xg_mei_resume_early(void);
int xg_mei_proxy_is_available(void);
/* Exact byte count or negative BSD errno. Short receives preserve the message. */
int xg_mei_proxy_send(const void *, size_t, uint32_t timeout_ms);
int xg_mei_proxy_recv(void *, size_t, uint32_t timeout_ms);
void xg_mei_get_stats(struct xg_mei_stats *);
void xg_kext_refresh_gsc_mei(void);
#ifdef __cplusplus
}
#endif
#endif

#ifndef XG_MEI_PROTO_H
#define XG_MEI_PROTO_H
#include "xg_mei.h"
#ifdef __cplusplus
extern "C" {
#endif
enum {
    H_CB_WW = 0, H_CSR = 4, ME_CB_RW = 8, ME_CSR_HA = 12, H_D0I3C = 0x800,
    H_IE = 1, H_IS = 2, H_IG = 4, H_RDY = 8, H_RST = 16,
    H_D0I3C_IE = 32, H_D0I3C_IS = 64,
    H_CSR_CONTROL_MASK = H_IE | H_RDY | H_RST | H_D0I3C_IE,
    H_CSR_IS_MASK = H_IS | H_D0I3C_IS,
    ME_RDY_HRA = 8, ME_RST_HRA = 16,
    D0_CIP = 1, D0_IR = 2, D0_I3 = 4, PCI_CFG_HIDM = 0xa0,
    HBM_START = 1, HBM_ENUM = 4, HBM_PROPS = 5, HBM_CONNECT = 6,
    HBM_DISCONNECT = 7, HBM_FC = 8, HBM_PG_ISOLATION_ENTRY = 10,
    HBM_PG_ISOLATION_EXIT = 11, HBM_CAPS = 0x13
};
#define XG_MEI_COMPLETE (1u << 31)
struct xg_mei_ops {
    uint32_t (*mmio_read32)(void *, uint32_t);
    void (*mmio_write32)(void *, uint32_t, uint32_t);
    uint32_t (*cfg_read32)(void *, uint16_t);
    uint8_t (*cfg_read8)(void *, uint16_t);
    void (*cfg_write8)(void *, uint16_t, uint8_t);
    int (*wait_irq)(void *, uint32_t);
    void (*udelay)(void *, uint32_t);
    uint64_t (*now_ms)(void *);
    void (*lock)(void *);
    void (*unlock)(void *);
};
/* One HECI1 instance. Platform serializes bind/unbind with device lifetime. */
int xg_mei_bind(const struct xg_mei_ops *, void *, unsigned irq_mode);
void xg_mei_unbind(void);
int xg_mei_irq(void);
int xg_mei_service(void);
int xg_mei_reconnect(void);
int xg_mei_core_suspend(void);
void xg_mei_gate(void);
void xg_mei_gate_waking(void);	/* on wake, before xg_mei_reconnect */
int xg_mei_sleeping(void);
#ifdef __cplusplus
}
#endif
#endif

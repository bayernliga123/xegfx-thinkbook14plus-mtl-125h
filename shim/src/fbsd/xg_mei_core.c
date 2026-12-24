#include "xg_mei_proto.h"
#include <sys/errno.h>

#define TRY(expr) do { int error_ = (expr); if (error_ < 0) return error_; } while (0)
#define LOAD(x) __atomic_load_n(&(x), __ATOMIC_ACQUIRE)
#define STORE(x,v) __atomic_store_n(&(x), (v), __ATOMIC_RELEASE)

static const struct xg_mei_ops *op;
static void *ctx;
static struct xg_mei_stats s, snapshot;
static unsigned busy, gate, irq_bits, readers;
static uint64_t irq_count, start;
static uint32_t budget, credits, used, enables;
static int shared, granted, complete, power_op, pg_exit;
static uint8_t rx[XG_MEI_PROXY_MAX_MSG], reply[36];

static uint32_t rd(unsigned reg) { return op->mmio_read32(ctx, reg); }
static void wr(unsigned reg, uint32_t v) { op->mmio_write32(ctx, reg, v); }
static unsigned filled(uint32_t v) { return (uint8_t)((v >> 16) - (v >> 8)); }

int xg_mei_irq(void)
{
    uint32_t h = rd(H_CSR);
    if (h == ~0u || !(h & H_CSR_IS_MASK)) return 0;
    wr(H_CSR, h & (H_RDY | H_RST | H_CSR_IS_MASK));
    __atomic_fetch_or(&irq_bits, h & H_CSR_IS_MASK, __ATOMIC_RELEASE);
    __atomic_fetch_add(&irq_count, 1, __ATOMIC_RELAXED);
    return 1;
}

int xg_mei_sleeping(void) { return LOAD(gate); }
void xg_mei_gate(void) { STORE(gate, 1); }
void xg_mei_gate_waking(void) { STORE(gate, 2); }

static int claim_ex(uint32_t ms, int pm, int wait_busy)
{
    const struct xg_mei_ops *ops = LOAD(op);
    if (!ops) return -ENODEV;
    uint64_t t0 = ops->now_ms(ctx);
    while (__atomic_exchange_n(&busy, 1, __ATOMIC_ACQUIRE)) {
        if (!wait_busy) return -EBUSY;
        ops = LOAD(op);
        if (!ops) return -ENODEV;
        if (!pm && LOAD(gate)) return -ESHUTDOWN;
        if (ops->now_ms(ctx) - t0 >= ms) return -EBUSY;
        ops->udelay(ctx, 200);
    }
    if (!LOAD(op)) {
        STORE(busy, 0);
        return -ENODEV;
    }
    if (!pm && LOAD(gate)) {
        STORE(busy, 0);
        return -ESHUTDOWN;
    }
    power_op = pm;
    start = t0;
    budget = ms;
    return 0;
}

static int claim(uint32_t ms, int pm)
{
    return claim_ex(ms, pm, 1);
}

static int finish(int result)
{
    if (result == -ETIMEDOUT) s.timeouts++;
    s.last_err = result < 0 ? result : 0;
    op->lock(ctx);
    snapshot = s;
    op->unlock(ctx);
    STORE(busy, 0);
    return result;
}

void xg_mei_get_stats(struct xg_mei_stats *out)
{
    if (!out) return;
    __atomic_fetch_add(&readers, 1, __ATOMIC_SEQ_CST);
    const struct xg_mei_ops *ops = __atomic_load_n(&op, __ATOMIC_SEQ_CST);
    if (ops) {
        ops->lock(ctx);
        *out = snapshot;
        ops->unlock(ctx);
        out->irqs = LOAD(irq_count);
    } else {
        *out = (struct xg_mei_stats){0};
    }
    __atomic_fetch_sub(&readers, 1, __ATOMIC_SEQ_CST);
}

int xg_mei_proxy_is_available(void)
{
    struct xg_mei_stats st;
    xg_mei_get_stats(&st);
    return !LOAD(gate) && st.state == XG_MEI_STATE_CONNECTED;
}

static int check_time(void)
{
    if ((!power_op && LOAD(gate)) || (power_op == 2 && LOAD(gate) != 2)) return -ESHUTDOWN;
    return op->now_ms(ctx) - start >= budget ? -ETIMEDOUT : 0;
}

static int wait_progress(void)
{
    TRY(check_time());
    if (power_op) {
        op->udelay(ctx, 1000);
        return 0;
    }
    int e = op->wait_irq(ctx, 1);
    return e == -ETIMEDOUT ? 0 : e;
}

static int ready(void)
{
    uint32_t h = s.h_csr = rd(H_CSR);
    uint32_t m = s.me_csr_ha = rd(ME_CSR_HA);
    if (h == ~0u || m == ~0u) return -ENODEV;
    if ((m & (ME_RDY_HRA | ME_RST_HRA)) != ME_RDY_HRA ||
        (h & (H_RDY | H_RST)) != H_RDY) return -ECONNRESET;
    if (filled(h) > (h >> 24) || filled(m) > (m >> 24) ||
        (h >> 24) < 3 || (m >> 24) < 2) return -EPROTO;
    return 0;
}

static void signal_me(void)
{
    wr(H_CSR, H_RDY | enables | H_IG);
}

static int put(unsigned addr, const uint8_t *p, unsigned n, int last)
{
    for (;;) {
        TRY(ready());
        if (1 + (n+3)/4 > (s.h_csr >> 24)) return -EMSGSIZE;
        if (!filled(s.h_csr)) break;
        TRY(wait_progress());
    }
    wr(H_CB_WW, addr | (n << 16) | (last ? XG_MEI_COMPLETE : 0));
    for (unsigned i = 0; i < n; i += 4) {
        uint32_t v = 0;
        for (unsigned j = 0; j < 4 && i+j < n; j++)
            v |= (uint32_t)p[i+j] << (8*j);
        wr(H_CB_WW, v);
    }
    signal_me();
    return ready();
}

static int command(unsigned cmd, unsigned me, unsigned host, unsigned arg)
{
    uint8_t b[8] = {(uint8_t)cmd, (uint8_t)me, (uint8_t)host, (uint8_t)arg};
    return put(0, b, cmd == HBM_FC ? 8 : 4, 1);
}

static int grant(void)
{
    TRY(command(HBM_FC, s.me_client_id, 1, 0));
    granted = 1;
    return 0;
}

/* Returns one for the requested HBM response, zero for interleaved traffic. */
static int pump(unsigned expected, unsigned size)
{
    TRY(ready());
    if (!filled(s.me_csr_ha)) return -EAGAIN;
    uint32_t h = rd(ME_CB_RW);
    unsigned n = (h >> 16) & 511, addr = h & 65535;
    int last = !!(h & XG_MEI_COMPLETE);
    if (!n || (h & 0x7e000000u) || 1+(n+3)/4 > (s.me_csr_ha >> 24))
        return -EPROTO;
    if (!addr) {
        if (!last || n > sizeof(reply)) return -EPROTO;
    } else {
        if (addr != (256u | s.me_client_id) || !granted || complete) return -EPROTO;
        if (n > s.max_msg_len-used) return -EMSGSIZE;
    }
    for (;;) {
        TRY(ready());
        if (filled(s.me_csr_ha) >= (n+3)/4) break;
        TRY(wait_progress());
    }
    uint8_t *p = addr ? rx+used : reply;
    for (unsigned i = 0; i < n; i += 4) {
        uint32_t v = rd(ME_CB_RW);
        for (unsigned j = 0; j < 4 && i+j < n; j++) p[i+j] = (uint8_t)(v >> (8*j));
    }
    signal_me();
    TRY(ready());
    if (addr) {
        used += n;
        complete = last;
        if (last) granted = 0;
        return 0;
    }
    if (expected && p[0] == expected) return n == size ? 1 : -EPROTO;
    switch (p[0]) {
    case HBM_FC:
        if (n != 8 || s.state != XG_MEI_STATE_CONNECTED ||
            p[1] != s.me_client_id || p[2] != !shared || credits == ~0u)
            return -EPROTO;
        credits++;
        return 0;
    case HBM_DISCONNECT:
        if (n != 4 || !s.me_client_id || p[1] != s.me_client_id || p[2] != 1)
            return -EPROTO;
        TRY(command(0x87, p[1], 1, 0));
        return -ENOTCONN;
    case HBM_PG_ISOLATION_EXIT:
        if (n != 4) return -EPROTO;
        TRY(command(0x8b, 0, 0, 0));
        pg_exit = 1;
        return 0;
    case 3:
        if (n != 4) return -EPROTO;
        TRY(command(2, 0, 0, 0));
        s.state = XG_MEI_STATE_ERROR;
        return -ESHUTDOWN;
    default: return -EPROTO;
    }
}

static int progress(unsigned expected, unsigned size)
{
    TRY(check_time());
    int e = pump(expected, size);
    if (e != -EAGAIN) return e;
    wr(H_CSR, H_RDY | enables);
    return wait_progress();
}

static int request(unsigned cmd, unsigned id, unsigned size)
{
    TRY(command(cmd, id, cmd == HBM_START ? 2 : cmd == HBM_CONNECT,
                cmd == HBM_START ? 2 : 0));
    int e;
    do { e = progress(cmd | 128, size); } while (!e);
    return e < 0 ? e : 0;
}

static int discover(void)
{
    static const uint8_t uuid[] = {4,0xdb,0x73,15,0xab,0x97,0x25,0x41,
        0xb8,0x93,0xe9,4,0xad,13,0x54,0x64};
    uint8_t map[32];
    TRY(request(HBM_START, 0, 4));
    s.hbm_major = 2;
    if (reply[1] == 1) {
        s.hbm_minor = 2;
        TRY(request(HBM_CAPS, 0, 4));
        if (reply[1] || reply[2] || reply[3]) return -EPROTO;
    } else if (!reply[1] && reply[2] == 1 && reply[3] == 2)
        s.hbm_minor = 1;
    else return -EPROTONOSUPPORT;
    TRY(request(HBM_ENUM, 0, 36));
    for (unsigned i = 0; i < 32; i++) map[i] = reply[i+4];
    for (unsigned id = 1; id < 256; id++) {
        if (!(map[id/8] & (1u << (id%8)))) continue;
        TRY(request(HBM_PROPS, id, 28));
        if (reply[1] != id) return -EPROTO;
        if (reply[2]) continue;
        unsigned j = 0;
        while (j < 16 && reply[j+4] == uuid[j]) j++;
        if (j != 16) continue;
        if (reply[22] || !reply[21]) return -EOPNOTSUPP;
        shared = reply[23] & 1;
        uint32_t mtu = 0;
        for (j = 0; j < 4; j++) mtu |= (uint32_t)reply[24+j] << (8*j);
        if (!mtu) return -EPROTO;
        s.max_msg_len = mtu < sizeof(rx) ? mtu : sizeof(rx);
        TRY(request(HBM_CONNECT, id, 4));
        if (reply[1] != id || reply[2] != 1 || reply[3]) return -ECONNREFUSED;
        s.me_client_id = (uint8_t)id;
        s.host_client_id = 1;
        TRY(grant());
        s.state = XG_MEI_STATE_CONNECTED;
        return 0;
    }
    return -ENOENT;
}

static int power_wait(unsigned mask, unsigned value)
{
    for (;;) {
        unsigned d = rd(H_D0I3C);
        if (d == ~0u) return -ENODEV;
        if ((d & mask) == value) return 0;
        TRY(wait_progress());
    }
}

static int boot(void)
{
    static const uint16_t offsets[] = {0x40,0x48,0x60,0x64,0x68,0x6c};
    int waking = s.state == XG_MEI_STATE_SUSPENDED;
    s.state = XG_MEI_STATE_CONNECTING;
    for (unsigned i = 0; i < 6; i++) s.hfs[i] = op->cfg_read32(ctx, offsets[i]);
    if (s.hfs[0] == ~0u || (s.hfs[0] & 15) == 4 || rd(H_CSR) == ~0u)
        return -ENODEV;
    unsigned mode = op->cfg_read8(ctx, PCI_CFG_HIDM);
    if (mode == 255) return -ENODEV;
    if (mode & 3) {
        if (mode & 4) return -EACCES;
        op->cfg_write8(ctx, PCI_CFG_HIDM, (uint8_t)(mode & ~3u));
        if (op->cfg_read8(ctx, PCI_CFG_HIDM) & 3) return -EIO;
    }
    if (s.hfs[0] & (1u << 31)) {
        TRY(power_wait(D0_CIP, 0));
        unsigned d = rd(H_D0I3C);
        if (d == ~0u) return -ENODEV;
        if (d & D0_I3) {
            wr(H_D0I3C, (d & ~D0_I3) | D0_IR);
            TRY(power_wait(D0_CIP | D0_I3, 0));
        }
    }
    if (waking && (s.hfs[0] & (1u << 31))) {
        uint64_t wake = op->now_ms(ctx);
        while (!pg_exit && !ready() && op->now_ms(ctx)-wake < 100) {
            TRY(check_time());
            if (filled(s.me_csr_ha)) TRY(pump(0, 0));
            else TRY(wait_progress());
        }
    }
    credits = used = granted = complete = pg_exit = 0;
    s.me_client_id = s.host_client_id = 0;
    s.max_msg_len = 0;
    wr(H_CSR, H_CSR_IS_MASK);
    if (rd(H_CSR) == ~0u) return -ENODEV;
    STORE(irq_bits, 0);
    s.resets++;
    wr(H_CSR, H_RST | H_IG | H_CSR_IS_MASK | (enables & H_IE));
    for (;;) {
        unsigned h = rd(H_CSR), m = rd(ME_CSR_HA);
        if (h == ~0u || m == ~0u) return -ENODEV;
        if (((h | LOAD(irq_bits)) & H_IS) &&
            (m & (ME_RDY_HRA | ME_RST_HRA)) == ME_RDY_HRA) break;
        TRY(wait_progress());
    }
    wr(H_CSR, H_CSR_IS_MASK);
    if (rd(H_CSR) == ~0u) return -ENODEV;
    signal_me();
    TRY(ready());
    return discover();
}

static int connect_me(void)
{
    int e = -ECONNRESET;
    for (int i = 0; i < 3 && e == -ECONNRESET; i++) e = boot();
    if (e) s.state = XG_MEI_STATE_ERROR;
    return e;
}

int xg_mei_bind(const struct xg_mei_ops *ops, void *cookie, unsigned mode)
{
    if (op) return -EBUSY;
    if (!ops || !ops->mmio_read32 || !ops->mmio_write32 || !ops->cfg_read32 ||
        !ops->cfg_read8 || !ops->cfg_write8 || !ops->wait_irq || !ops->udelay ||
        !ops->now_ms || !ops->lock || !ops->unlock) return -EINVAL;
    ctx = cookie;
    STORE(op, ops);
    STORE(gate, 0);
    STORE(irq_count, 0);
    enables = mode ? H_IE | H_D0I3C_IE : 0;
    TRY(claim(5000, 0));
    unsigned pci = op->cfg_read32(ctx, 0);
    s = (struct xg_mei_stats){ .pci_vendor = (uint16_t)pci, .pci_device = (uint16_t)(pci >> 16),
        .pci_rev = op->cfg_read8(ctx, 8), .irq_mode = (uint8_t)mode, .state = XG_MEI_STATE_PROBED };
    return finish(s.pci_vendor == 0x8086 ? connect_me() : -ENODEV);
}

void xg_mei_unbind(void)
{
    if (!op) return;
    xg_mei_gate();
    while (__atomic_exchange_n(&busy, 1, __ATOMIC_ACQUIRE)) op->udelay(ctx, 1000);
    if (s.resets && rd(H_CSR) != ~0u) wr(H_CSR, 0);
    const struct xg_mei_ops *old = __atomic_exchange_n(&op, 0, __ATOMIC_SEQ_CST);
    while (__atomic_load_n(&readers, __ATOMIC_SEQ_CST)) old->udelay(ctx, 1000);
    snapshot = (struct xg_mei_stats){0};
    STORE(busy, 0);
}

static int transfer(int send, const uint8_t *src, uint8_t *dst, size_t len)
{
    if (send) {
        while (!credits) TRY(progress(0, 0));
        unsigned off = 0;
        while (off < len) {
            int e = check_time();
            if (!e) e = ready();
            if (!e && filled(s.me_csr_ha)) {
                e = pump(0, 0);
                if (!e) continue;
            }
            if (!e) {
                unsigned n = ((s.h_csr >> 24)-1)*4;
                if (n > 508) n = 508;
                if (n > len-off) n = (unsigned)(len-off);
                e = put(256u | s.me_client_id, src+off, n, off+n == len);
                if (!e) {
                    if (!off) credits--;
                    off += n;
                    continue;
                }
            }
            /* A timeout after >=1 fragment written leaves ME mid-message: force reconnect. */
            return (e == -ETIMEDOUT && off > 0) ? -ECONNRESET : e;
        }
        s.tx_msgs++;
        s.tx_bytes += len;
        return (int)len;
    }
    while (!complete) TRY(progress(0, 0));
    TRY(ready());
    if (len < used) return -ENOBUFS;
    TRY(grant());
    unsigned count = used;
    for (unsigned i = 0; i < count; i++) dst[i] = rx[i];
    used = complete = 0;
    s.rx_msgs++;
    s.rx_bytes += count;
    s.proxy_rounds++;
    return (int)count;
}

static int end_io(int e)
{
    if (e == -ECONNRESET && !LOAD(gate)) {
        start = op->now_ms(ctx);
        budget = 5000;
        connect_me();
    } else if (e < 0 && e != -ENOBUFS && e != -ESHUTDOWN && e != -ETIMEDOUT && e != -EAGAIN) {
        s.state = XG_MEI_STATE_ERROR;
    }
    if (s.state == XG_MEI_STATE_CONNECTED && !LOAD(gate) && !ready())
        wr(H_CSR, H_RDY | enables);
    return finish(e);
}

static int begin_io(unsigned ms)
{
    TRY(claim(ms, 0));
    if (s.state != XG_MEI_STATE_CONNECTED) return finish(-ENOTCONN);
    return 0;
}

int xg_mei_proxy_send(const void *p, size_t n, uint32_t ms)
{
    if (!p || !n) return -EINVAL;
    TRY(begin_io(ms));
    if (n > s.max_msg_len) return finish(-EMSGSIZE);
    return end_io(transfer(1, p, 0, n));
}

int xg_mei_proxy_recv(void *p, size_t n, uint32_t ms)
{
    if (!p || !n) return -EINVAL;
    TRY(begin_io(ms));
    return end_io(transfer(0, 0, p, n));
}

int xg_mei_service(void)
{
    TRY(claim_ex(100, 0, 0));
    if (s.state != XG_MEI_STATE_CONNECTED) return finish(-ENOTCONN);
    int e;
    do {
        e = check_time();
        if (!e) e = pump(0, 0);
    } while (!e);
    return end_io(e == -EAGAIN ? 0 : e);
}

static int enter_sleep(void)
{
    if (!(s.hfs[0] & (1u << 31))) return 0;
    if (used) return -EBUSY;
    pg_exit = 0;
    TRY(request(HBM_PG_ISOLATION_ENTRY, 0, 4));
    if (pg_exit || used) return -EBUSY;
    wr(H_CSR, H_RDY);
    TRY(power_wait(D0_CIP, 0));
    wr(H_D0I3C, D0_I3);
    return power_wait(D0_CIP | D0_I3, D0_I3);
}

int xg_mei_core_suspend(void)
{
    xg_mei_gate();
    if (!op) return -ENODEV;
    uint64_t t = op->now_ms(ctx);
    while (LOAD(busy)) {
        if (op->now_ms(ctx)-t >= 500) return -EBUSY;
        op->udelay(ctx, 1000);
    }
    TRY(claim(500, 1));
    int e = s.state == XG_MEI_STATE_CONNECTED ? enter_sleep() : -ENOTCONN;
    uint32_t h = rd(H_CSR);
    if (h != ~0u) wr(H_CSR, h & (H_RDY | H_RST));
    s.state = e ? XG_MEI_STATE_ERROR : XG_MEI_STATE_SUSPENDED;
    return finish(e);
}

int xg_mei_reconnect(void)
{
    TRY(claim(5000, 2));
    /* only xg_mei_gate_waking() starts a wake: a late timer must not undo a suspend that closed the gate again */
    if (LOAD(gate) != 2) return finish(-ESHUTDOWN);
    int e = connect_me();
    if (!e) {
        s.wake_reconnects++;
        unsigned waking = 2;
        __atomic_compare_exchange_n(&gate, &waking, 0, 0, __ATOMIC_RELEASE, __ATOMIC_RELAXED);
    }
    return finish(e);
}

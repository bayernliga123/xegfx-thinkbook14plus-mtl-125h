#include "xg_mei_proto.h"
#include <assert.h>
#include <errno.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>

static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static _Thread_local int depth;
static void lock(void *c) { (void)c; assert(!depth); pthread_mutex_lock(&mutex); depth++; }
static void unlock(void *c) { (void)c; assert(depth == 1); depth--; pthread_mutex_unlock(&mutex); }

static struct {
    unsigned h, m, d, hidm, writes, resets, caps, grants, fragments, exits, disconnects;
    unsigned reset_loop, exit_delay, id, fallback, shared, absent, disabled, stall, inject, stuck, no_pg, mtu;
    uint64_t us;
    uint8_t hr, hw, mr, mw;
    uint32_t tx[128], rx[128];
    uint8_t msg[32768];
    unsigned used, pos, echo;
} f;

static void push(uint32_t v)
{
    assert((uint8_t)(f.mw-f.mr) < 128);
    f.rx[f.mw++ % 128] = v;
    f.h |= H_IS;
}

static void packet(unsigned addr, const void *data, unsigned n, int last)
{
    push(addr | (n << 16) | (last ? 0x80000000u : 0));
    for (unsigned i = 0; i < n; i += 4) {
        uint32_t v = 0;
        memcpy(&v, (const uint8_t *)data+i, n-i < 4 ? n-i : 4);
        push(v);
    }
}

static void fc(void)
{
    uint8_t b[8] = {8, f.id, !f.shared};
    packet(0, b, 8, 1);
}

static void firmware(void)
{
    uint32_t h = f.tx[f.hr++ % 128];
    unsigned n = (h >> 16) & 511;
    uint8_t b[512] = {0};
    assert(n && (n+3)/4 == (uint8_t)(f.hw-f.hr));
    for (unsigned i = 0; i < n; i += 4)
        memcpy(b+i, &f.tx[f.hr++ % 128], 4);
    for (unsigned i = n; i % 4; i++) assert(!b[i]);
    if (h & 65535) {
        assert((h & 65535) == 256+f.id && f.used+n <= sizeof(f.msg));
        memcpy(f.msg+f.used, b, n);
        f.used += n;
        if (++f.fragments == f.inject) {
            f.m = ME_RST_HRA;
            f.id++;
        } else if (h >> 31) {
            f.echo = 1;
            fc();
        }
        return;
    }
    assert(h >> 31);
    switch (b[0]) {
    case 1:
        if (f.reset_loop) { f.m = ME_RST_HRA; return; }
        assert(n == 4 && b[2] == 2 && b[3] == 2);
        b[1] = !f.fallback;
        if (f.fallback) b[2] = 1;
        break;
    case 0x13: assert(!f.fallback); f.caps++; break;
    case 4: b[4+f.id/8] |= 1u << (f.id%8); n = 36; break;
    case 5:
        assert(b[1] == f.id);
        memcpy(b+4, "\x04\xdb\x73\x0f\xab\x97\x25\x41\xb8\x93\xe9\x04\xad\x0d\x54\x64",16);
        b[21] = 1;
        b[23] = f.shared;
        memcpy(b+24, &f.mtu, 4);
        n = 28;
        break;
    case 6: assert(b[1] == f.id && b[2] == 1); break;
    case 8: assert(n == 8 && b[1] == f.id && b[2] == 1); f.grants++; return;
    case 10: if (f.no_pg) return; break;
    case 0x8b: f.exits++; return;
    case 0x87: f.disconnects++; return;
    default: assert(0);
    }
    b[0] |= 128;
    packet(0, b, n, 1);
    if (b[0] == 0x86) fc();
}

static uint32_t read32(void *c, uint32_t r)
{
    (void)c;
    if (f.absent) return ~0u;
    switch (r) {
    case H_CSR: return 0x80000000u | f.h | (f.hr<<8) | (f.hw<<16);
    case ME_CSR_HA: return 0x80000000u | f.m | (f.mr<<8) | (f.mw<<16);
    case ME_CB_RW: assert(f.mr != f.mw); return f.rx[f.mr++ % 128];
    case H_D0I3C: return f.d | (f.stuck ? 1 : 0);
    default: assert(0);
    }
}

static void write32(void *c, uint32_t r, uint32_t v)
{
    (void)c;
    assert(!f.absent);
    if (r == H_CB_WW) {
        assert((uint8_t)(f.hw-f.hr) < 128);
        f.tx[f.hw++ % 128] = v;
    } else if (r == H_D0I3C) {
        assert(v == 4 || v == 2);
        f.d = v & 4;
        if (!f.d) f.exit_delay = 3;
    } else {
        assert(r == H_CSR && !(v & ~127u));
        f.h = (f.h & ~v & H_CSR_IS_MASK) | (v & H_CSR_CONTROL_MASK);
        if (!(v & H_IG)) return;
        if (v & H_RST) {
            f.resets++;
            f.hr = f.hw = f.mr = f.mw = 250;
            f.used = f.pos = f.echo = 0;
            f.m = ME_RDY_HRA;
            if (!f.stall) f.h |= H_IS;
        } else if (f.hw != f.hr) firmware();
        else if (f.echo && f.mr == f.mw) {
            unsigned n = f.used-f.pos;
            if (n > 508) n = 508;
            packet(256+f.id, f.msg+f.pos, n, f.pos+n == f.used);
            f.pos += n;
            if (f.pos == f.used) f.echo = f.used = f.pos = 0;
        }
    }
}

static uint32_t cfg(void *c, uint16_t r)
{
    (void)c;
    if (!r) return 0x7e708086;
    return r == 0x40 ? (0x80000000u | (f.disabled ? 4 : 5)) : 0;
}
static uint8_t get8(void *c, uint16_t r) { (void)c; return r == 0xa0 ? f.hidm : 1; }
static void set8(void *c, uint16_t r, uint8_t v)
{
    (void)c;
    assert(r == 0xa0 && !(v & 7) && !(f.hidm & 4));
    f.hidm = v;
    f.writes++;
}
static void delay(void *c, uint32_t us)
{
    (void)c;
    assert(!depth);
    f.us += us;
    if (f.exit_delay && !--f.exit_delay) packet(0, (uint8_t[]){11,0,0,0}, 4, 1);
}
static int waitirq(void *c, uint32_t ms) { delay(c, ms*1000); return -ETIMEDOUT; }
static uint64_t now(void *c) { (void)c; return f.us/1000; }
static const struct xg_mei_ops ops = {read32,write32,cfg,get8,set8,waitirq,delay,now,lock,unlock};

static void reset(void)
{
    xg_mei_unbind();
    memset(&f,0,sizeof(f));
    f.mtu = 32768;
    f.id = 37;
}
static int boot(void) { return xg_mei_bind(&ops, NULL, 1); }
static struct xg_mei_stats stats(void)
{
    struct xg_mei_stats st;
    xg_mei_get_stats(&st);
    return st;
}
static uint8_t data[32769], result[32768];
static void exchange(unsigned n)
{
    unsigned g = f.grants, fragments = f.fragments;
    assert(xg_mei_proxy_send(data,n,100) == (int)n);
    assert(f.fragments-fragments == (n+507)/508);
    assert(xg_mei_proxy_recv(result,n,100) == (int)n);
    assert(!memcmp(data,result,n) && f.grants == g+1);
}
static void *worker(void *arg)
{
    (void)arg;
    for (int i = 0; i < 4000; i++) {
        assert(xg_mei_proxy_is_available());
        int e = xg_mei_service();
        assert(!e || e == -EBUSY);
    }
    return NULL;
}

int main(void)
{
    for (unsigned i = 0; i < sizeof(data); i++) data[i] = i*31+7;
    reset(); assert(!boot() && f.caps == 1 && !f.writes && f.grants == 1);
    assert(stats().hbm_minor == 2 && stats().max_msg_len == 32768);
    puts("boot / HBM 2.2");
    reset(); f.fallback = 1; f.hidm = 0x81;
    assert(!boot() && !f.caps && stats().hbm_minor == 1 && f.hidm == 128 && f.writes == 1);
    puts("2.1 fallback / unlocked HIDM");
    reset(); f.hidm = 5; assert(boot() == -EACCES && !f.writes);
    reset(); f.hidm = 4; assert(!boot() && !f.writes);
    puts("locked HIDM");
    reset(); f.shared = 1; assert(!boot());
    for (unsigned n = 1; n <= 32768; n++) exchange(n);
    puts("single_recv_buf / fragmentation / wrap");
    reset(); assert(!boot());
    for (int i = 0; i < 3; i++) exchange(48+i);
    assert(stats().proxy_rounds == 3);
    puts("three proxy rounds");
    assert(xg_mei_proxy_send(data,32769,100) == -EMSGSIZE);
    assert(xg_mei_proxy_send(data,5,100) == 5);
    assert(xg_mei_proxy_recv(result,4,100) == -ENOBUFS);
    assert(xg_mei_proxy_recv(result,5,100) == 5 && !memcmp(data,result,5));
    puts("size limits / preserved short receive");
    reset(); f.absent = 1; assert(boot() == -ENODEV && !xg_mei_irq());
    reset(); f.disabled = 1; assert(boot() == -ENODEV && !f.resets);
    puts("absent / disabled");
    reset(); f.stall = 1; assert(boot() == -ETIMEDOUT && stats().timeouts == 1);
    reset(); assert(!boot()); assert(xg_mei_proxy_recv(result,1,5) == -ETIMEDOUT);
    puts("stale ready / RX timeout");
    reset(); assert(!boot()); f.inject = 2;
    assert(xg_mei_proxy_send(data,2000,100) == -ECONNRESET);
    assert(f.resets == 2 && f.fragments == 2 && stats().me_client_id == 38);
    exchange(1024);
    puts("reset mid-TX / rediscovery without replay");
    reset(); assert(!boot()); f.reset_loop = 1; f.m = ME_RST_HRA;
    assert(xg_mei_service() == -ECONNRESET && f.resets == 4);
    assert(stats().state == XG_MEI_STATE_ERROR && !xg_mei_proxy_is_available());
    puts("three recovery attempts exhausted");
    reset(); f.mtu = 3; assert(!boot());
    packet(256+f.id,data,4,1);
    assert(xg_mei_proxy_recv(result,10,100) == -EMSGSIZE);
    reset(); assert(!boot()); push(0xa0040000u);
    assert(xg_mei_service() == -EPROTO);
    puts("oversize RX / DMA header");
    reset(); assert(!boot()); f.h |= 0x42;
    assert(xg_mei_irq() && !(f.h & 0x63) && !xg_mei_irq());
    fc(); packet(0,(uint8_t[]){11,0,0,0},4,1);
    assert(!xg_mei_service() && f.exits == 1 && stats().irqs == 1);
    packet(0,(uint8_t[]){7,f.id,1,0},4,1);
    assert(xg_mei_service() == -ENOTCONN && f.disconnects == 1);
    puts("IRQ W1C / unsolicited FC, EXIT, disconnect");
    reset(); assert(!boot()); xg_mei_gate();
    assert(xg_mei_proxy_send(data,1,1) == -ESHUTDOWN);
    assert(!xg_mei_core_suspend() && f.d == 4 && !(f.h & 0x21));
    /* a resume timer that fires after the suspend must leave the ME asleep */
    assert(xg_mei_reconnect() == -ESHUTDOWN && f.d == 4 && xg_mei_sleeping() && !stats().wake_reconnects);
    xg_mei_gate_waking();
    assert(xg_mei_proxy_send(data,1,1) == -ESHUTDOWN);
    assert(!xg_mei_reconnect() && !f.d && f.exits == 1 && stats().wake_reconnects == 1);
    exchange(64);
    puts("gate / D0i3 / wake reconnect");
    reset(); assert(!boot()); f.no_pg = 1;
    assert(xg_mei_core_suspend() == -ETIMEDOUT && f.us == 500000 && !f.d);
    reset(); assert(!boot());
    assert(xg_mei_proxy_recv(data, 64, 5) == -ETIMEDOUT);
    assert(xg_mei_proxy_is_available() == 1 && stats().state == XG_MEI_STATE_CONNECTED);
    reset(); f.stuck = 1; assert(boot() == -ETIMEDOUT && !f.resets);
    puts("PG timeout / stuck CIP / lock depth");
    reset(); assert(!boot());
    pthread_t threads[4];
    for (int i = 0; i < 4; i++) assert(!pthread_create(&threads[i],NULL,worker,NULL));
    for (int i = 0; i < 4; i++) assert(!pthread_join(threads[i],NULL));
    xg_mei_unbind();
    puts("concurrent service and snapshots passed");
}

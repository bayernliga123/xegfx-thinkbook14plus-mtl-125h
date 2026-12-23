// Host reference model. Only the public request ABI is shared with the kernel.
#if __has_include("../shim/include/xg_hdcp.h")
#include "../shim/include/xg_hdcp.h"
#else
#include "xg_hdcp.h"
#endif
#include <assert.h>
#include <errno.h>
#include <pthread.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#pragma pack(push, 1)
typedef struct {
    uint32_t marker;
    uint8_t client, reserved;
    uint16_t version;
    uint64_t host_session_handle, gsc_message_handle;
    uint32_t message_size, flags, status;
} Gsc;
typedef struct { uint32_t api, cmd, stream_id, buffer_len; } Header;
typedef struct { Header h; uint32_t protection_mode, sub_session_id, init_flags, rsvd[12]; } pxp43_create_arb_in;
typedef struct { Header h; uint32_t rsvd[8]; } pxp43_create_arb_out;
typedef struct { Header h; uint64_t huc_base_address; uint32_t huc_size; } pxp43_new_huc_auth_in;
typedef struct { Header h; uint64_t huc_base_address; } pxp43_start_huc_auth_in;
typedef struct { Header h; uint32_t rsvd[3]; } pxp42_inv_stream_key_in;
typedef struct { Header h; uint32_t rsvd; } pxp42_inv_stream_key_out;
typedef struct { Header h; uint8_t port[4], data[533]; } Wired;
#pragma pack(pop)

#define SIZE(T,n) _Static_assert(sizeof(T)==(n) && _Alignof(T)==1, #T)
#define OFFSET(T,f,n) _Static_assert(offsetof(T,f)==(n), #T "." #f)
SIZE(Gsc,36); OFFSET(Gsc,marker,0); OFFSET(Gsc,client,4); OFFSET(Gsc,reserved,5);
OFFSET(Gsc,version,6); OFFSET(Gsc,host_session_handle,8); OFFSET(Gsc,gsc_message_handle,16);
OFFSET(Gsc,message_size,24); OFFSET(Gsc,flags,28); OFFSET(Gsc,status,32);
SIZE(Header,16); OFFSET(Header,api,0); OFFSET(Header,cmd,4);
OFFSET(Header,stream_id,8); OFFSET(Header,buffer_len,12);
SIZE(pxp43_create_arb_in,76); SIZE(pxp43_create_arb_out,48);
OFFSET(pxp43_create_arb_in,protection_mode,16); OFFSET(pxp43_create_arb_in,sub_session_id,20);
OFFSET(pxp43_create_arb_in,init_flags,24); OFFSET(pxp43_create_arb_in,rsvd,28);
OFFSET(pxp43_create_arb_out,rsvd,16);
SIZE(pxp43_new_huc_auth_in,28); SIZE(pxp43_start_huc_auth_in,24);
OFFSET(pxp43_new_huc_auth_in,huc_base_address,16); OFFSET(pxp43_new_huc_auth_in,huc_size,24);
OFFSET(pxp43_start_huc_auth_in,huc_base_address,16);
SIZE(pxp42_inv_stream_key_in,28); SIZE(pxp42_inv_stream_key_out,20);
OFFSET(pxp42_inv_stream_key_in,rsvd,16); OFFSET(pxp42_inv_stream_key_out,rsvd,16);
SIZE(Wired,553);
typedef struct xg_hdcp_gsc_req Req;
_Static_assert(XG_HDCP_ABI_VERSION==0x58484401u && XG_HDCP_API_VERSION==0x10000u &&
               XG_HDCP_MAX_PAYLOAD==4060u, "HDCP ABI");
#if UINTPTR_MAX == UINT64_MAX
_Static_assert(sizeof(Req)==48, "native request");
OFFSET(Req,in_buf,8); OFFSET(Req,in_len,16); OFFSET(Req,out_buf,24);
OFFSET(Req,out_cap,32); OFFSET(Req,out_len,36); OFFSET(Req,fw_status,40); OFFSET(Req,status,44);
#endif

enum { API43=0x40003, PXP=17, HDCP=18, HUC=19 };
#define MARKER 0xa578875au
#define SINGLE (UINT64_C(1)<<60)

static int arb(pxp43_create_arb_in *p, unsigned id)
{
    if (id > UINT16_MAX) return -EINVAL;
    *p = (pxp43_create_arb_in){{API43,0x36,(id<<2)|1,60},2,0,0,{0}};
    return 0;
}

static int huc(pxp43_new_huc_auth_in *p, uint64_t addr, uint32_t n)
{
    if (!n || addr > UINT64_MAX-n) return -EINVAL;
    *p = (pxp43_new_huc_auth_in){{API43,0x3f,0,12},addr,n};
    return 0;
}

static int packet(Gsc *g, int op, size_t n, uint64_t session)
{
    if (n > (op==PXP ? 69596u : 4060u)) return -ENOSPC;
    session &= SINGLE-1;
    if (op==HUC) session=0;
    if (op==PXP && session) session |= SINGLE;
    *g = (Gsc){MARKER,op==HDCP ? 18 : 17,0,1,session,0,36+n,n ? 0 : 2,0};
    return 0;
}

static int reply(const Gsc *g, const void *body, size_t cap, size_t expected, uint32_t cmd)
{
    Header h;
    if (g->marker!=MARKER || g->status || g->message_size<36+sizeof h ||
        g->message_size>0xfffff || g->message_size-36>cap ||
        g->message_size-36!=expected) return -EPROTO;
    memcpy(&h,body,sizeof h);
    if (h.api!=API43 || h.cmd!=cmd || h.buffer_len!=expected-16) return -EPROTO;
    return h.stream_id ? -EIO : 0; // Response word 2 carries firmware status.
}

static void layouts(void)
{
    pxp43_create_arb_in a;
    memset(&a,0xa5,sizeof a);
    assert(!arb(&a,0) && !memcmp(&a,"\3\0\4\0",4));
    assert(a.h.cmd==0x36 && a.h.stream_id==1 && a.h.buffer_len==60 && a.protection_mode==2);
    assert(!memcmp((uint8_t *)&a+20,(uint8_t[56]){0},56));
    assert(!arb(&a,1) && a.h.stream_id==5);
    pxp42_inv_stream_key_in inv={{API43,7,a.h.stream_id,12},{0}};
    assert(inv.h.stream_id==5 && inv.h.cmd==7 && inv.h.api==API43 && inv.h.buffer_len==12);
    assert(!memcmp(inv.rsvd,(uint8_t[12]){0},12));
    assert(!arb(&a,65535) && a.h.stream_id==0x3fffd && arb(&a,65536)==-EINVAL);
    pxp43_new_huc_auth_in n;
    assert(huc(&n,0,0) && huc(&n,UINT64_MAX,1));
    assert(!huc(&n,0x1122334455667000ULL,0x20000));
    pxp43_start_huc_auth_in s={{API43,0x3a,0,8},n.huc_base_address};
    assert(n.h.cmd==0x3f && n.h.buffer_len==12 && !n.h.stream_id && n.huc_size==0x20000);
    assert(s.h.cmd==0x3a && s.h.buffer_len==8 && s.huc_base_address==0x1122334455667000ULL);
    const unsigned cmds[]={0x36,7,0x3a,0x3f}, sizes[]={48,20,16,16};
    for (unsigned i=0;i<4;i++) {
        Gsc g;
        unsigned len=sizes[i];
        assert(!packet(&g,PXP,len,1));
        Header h={API43,cmds[i],0,len-16};
        uint8_t bytes[49]={0};
        memcpy(bytes+1,&h,16);
        assert(!reply(&g,bytes+1,len,len,cmds[i]));
        assert(reply(&g,NULL,len-1,len,cmds[i])==-EPROTO);
        g.status=1;
        assert(reply(&g,NULL,len,len,cmds[i])==-EPROTO);
        g.status=0;
        g.marker^=1;
        assert(reply(&g,NULL,len,len,cmds[i])==-EPROTO);
        g.marker=MARKER;
        g.message_size|=1u<<20;
        assert(reply(&g,NULL,len,len,cmds[i])==-EPROTO);
        g.message_size=36+len;
        for (unsigned j=0;j<16;j+=4) {
            bytes[j+1]^=1;
            assert(reply(&g,bytes+1,len,len,cmds[i]));
            bytes[j+1]^=1;
        }
        for (unsigned j=0;j<36+len;j++) {
            g.message_size=j;
            assert(reply(&g,NULL,len,len,cmds[i])==-EPROTO);
        }
    }
}

// Wa_22016122933: separate CPU and device copies, including payload tails.
enum Event { CLFLUSH_INPUT, CLFLUSH_OUTPUT_PRE, WMB, SUBMIT, CLFLUSH_OUTPUT_POST, MB, READ_OUTPUT_HEADER };
typedef struct { Gsc g; uint8_t body[69596]; } Buffer;
static Buffer cpu_in, cpu_out, dev_in, dev_out;
static unsigned submits, delay_ms;

static int exchange(int op, unsigned pending, int error, size_t n)
{
    unsigned limit=op==PXP ? 40 : op==HDCP ? 20 : 5;
    submits=delay_ms=0;
    if (packet(&cpu_in.g,op,n,UINT64_MAX)) return -ENOSPC;
    memset(cpu_in.body,0x5a,n);
    while (submits<limit) {
        unsigned next=0;
#define EVENT(e) assert(next++==(unsigned)(e))
        size_t bytes=36+n;
        memset(&cpu_out,0,bytes);
        EVENT(CLFLUSH_INPUT);
        memcpy(&dev_in,&cpu_in,bytes);
        EVENT(CLFLUSH_OUTPUT_PRE);
        memcpy(&dev_out,&cpu_out,bytes);
        EVENT(WMB);
        EVENT(SUBMIT);
        assert(!dev_out.g.marker && dev_in.g.marker==MARKER && dev_in.g.version==1);
        assert(dev_in.g.client==(op==HDCP ? 18 : 17) && dev_in.g.message_size==bytes);
        assert(dev_in.g.host_session_handle==(op==HUC ? 0 : op==PXP ? 2*SINGLE-1 : SINGLE-1));
        assert(dev_in.g.gsc_message_handle==(submits ? 0x123456789abcdef0ULL+submits-1 : 0));
        assert(!n || dev_in.body[n-1]==0x5a);
        dev_out.g=dev_in.g;
        dev_out.g.flags=submits<pending;
        dev_out.g.gsc_message_handle=0x123456789abcdef0ULL+submits++;
        memset(dev_out.body,submits,n);
        assert(!cpu_out.g.marker);
        EVENT(CLFLUSH_OUTPUT_POST);
        memcpy(&cpu_out,&dev_out,bytes);
        EVENT(MB);
        if (error==-EIO) return error;
        EVENT(READ_OUTPUT_HEADER);
        assert(cpu_out.g.marker==MARKER && (!n || cpu_out.body[n-1]==submits));
        if (!(cpu_out.g.flags&1)) return 0;
        cpu_in.g.gsc_message_handle=cpu_out.g.gsc_message_handle;
        delay_ms+=50;
        if (error==-EAGAIN) return error;
#undef EVENT
    }
    return -ETIMEDOUT;
}

static void transport(void)
{
    for (int op=PXP;op<=HUC;op++) {
        unsigned max=op==PXP ? 69596 : 4060, limit=op==PXP ? 40 : op==HDCP ? 20 : 5;
        assert(exchange(op,0,0,max+1)==-ENOSPC && !submits);
        assert(exchange(op,0,0,SIZE_MAX)==-ENOSPC && !submits);
        assert(!exchange(op,0,0,max) && submits==1);
        assert(!exchange(op,limit-1,0,76) && submits==limit && delay_ms==50*(limit-1));
        assert(exchange(op,limit,0,76)==-ETIMEDOUT && submits==limit);
        assert(exchange(op,1,-EIO,76)==-EIO && submits==1 && !delay_ms);
        assert(exchange(op,2,-EAGAIN,76)==-EAGAIN && submits==1);
        assert(!exchange(op,1,0,76) && submits==2 && delay_ms==50);
    }
    Gsc g;
    assert(!packet(&g,PXP,0,0) && !g.host_session_handle && g.flags==2);
    uint64_t id=0xf123456789abcdefULL;
    assert(!packet(&g,PXP,76,id) && g.message_size==112 && !g.flags);
    assert(g.host_session_handle==0x1123456789abcdefULL);
    assert(!packet(&g,HDCP,21,id) && g.message_size==57 && !g.flags);
    assert(g.host_session_handle==0x0123456789abcdefULL);
    assert(!packet(&g,HUC,28,id) && !g.host_session_handle && g.message_size==64);
}

static const unsigned in_size[]={21,553,52,36,20,52,20,21,196,0,20};
static const unsigned out_size[]={31,152,20,20,28,20,44,20,37,20,20};
static const uint8_t port[]={1,0,0x11,0};

static int publish(Req *r, const Wired *out, size_t n)
{
    unsigned i=r->cmd_id-0x31000u;
    if (i>10 || n<20 || n>sizeof *out || out->h.api!=XG_HDCP_API_VERSION ||
        out->h.cmd!=r->cmd_id || out->h.buffer_len!=n-16 || memcmp(out->port,port,4))
        return -EPROTO;
    r->fw_status=out->h.stream_id;
    if (r->fw_status) return -EIO;
    if (i==1) {
        if (n<56 || n>152 || out->data[0]>1 || (!out->data[0] && n<152)) return -EPROTO;
    } else if (n!=out_size[i]) return -EPROTO;
    if (n>r->out_cap) return -ENOSPC;
    memcpy(r->out_buf,out,n);
    r->out_len=n;
    return 0;
}

enum Loss { Online, Disconnect, Sleep, Removed };
static struct {
    unsigned stage, running, sleeping, connected, provider, media_gt, generation, calls;
} gate={4,0,0,1,1,1,0,0};
static pthread_mutex_t admission=PTHREAD_MUTEX_INITIALIZER, state=PTHREAD_MUTEX_INITIALIZER;

static void invalidate(enum Loss loss)
{
    pthread_mutex_lock(&state);
    gate.generation++;
    gate.connected=loss!=Disconnect;
    gate.sleeping=loss==Sleep;
    gate.provider=loss!=Removed;
    pthread_mutex_unlock(&state);
}

static int ready(unsigned cmd)
{
    if (!gate.provider || !gate.media_gt) return -ENODEV;
    if (gate.stage<4 || gate.running || gate.sleeping) return -EAGAIN;
    if (!gate.connected && cmd!=XG_HDCP_CMD_CLOSE_SESSION) return -ENODEV;
    return 0;
}

static int dispatch(Req *r, enum Loss loss, unsigned fw)
{
    if (!r || r->abi_version!=XG_HDCP_ABI_VERSION) return -EINVAL;
    r->out_len=r->fw_status=0;
    unsigned i=r->cmd_id-0x31000u;
    if (i==8 || i==9) return r->status=-EOPNOTSUPP;
    if (r->cmd_id) {
        if (i>10 || !r->in_buf || !r->out_buf || r->in_len!=in_size[i] ||
            r->out_cap>XG_HDCP_MAX_PAYLOAD) return r->status=-EINVAL;
        Wired w={0};
        memcpy(&w,r->in_buf,r->in_len);
        if (w.h.api!=XG_HDCP_API_VERSION || w.h.cmd!=r->cmd_id ||
            w.h.buffer_len!=r->in_len-16 || memcmp(w.port,port,4)) return r->status=-EINVAL;
        if (r->out_cap<out_size[i]) return r->status=-ENOSPC;
    }
    pthread_mutex_lock(&admission);
    pthread_mutex_lock(&state);
    unsigned gen=gate.generation;
    int rc=ready(r->cmd_id);
    if (!rc && r->cmd_id) {
        gate.calls++;
        pthread_mutex_unlock(&state);
        rc=exchange(HDCP,0,0,r->in_len);
        if (loss) invalidate(loss);
        pthread_mutex_lock(&state);
        if (gen!=gate.generation) rc=-EAGAIN;
        else if (!rc) {
            Wired out={{XG_HDCP_API_VERSION,r->cmd_id,fw,out_size[i]-16},{1,0,0x11,0},{0}};
            rc=publish(r,&out,out_size[i]);
        }
    }
    pthread_mutex_unlock(&state);
    pthread_mutex_unlock(&admission);
    return r->status=rc;
}

static Req request(unsigned i, Wired *w, Wired *out)
{
    *w=(Wired){{XG_HDCP_API_VERSION,0x31000+i,0,in_size[i]-16},{1,0,0x11,0},{1}};
    return (Req){XG_HDCP_ABI_VERSION,w->h.cmd,w,in_size[i],out,out_size[i],0,0,0};
}

typedef struct { int nopxp, gsc, mei, failed; } Platform;

static int arb_status(Platform p)
{
    if (p.nopxp || p.failed) return -ENODEV;
    return p.gsc && p.mei ? 1 : 2;
}

static int arb_init(Platform p, unsigned session)
{
    int status=arb_status(p);
    if (status!=1) return status==2 ? -EAGAIN : status;
    if (session) return -EINVAL;
    return exchange(PXP,0,0,76);
}

static void contracts(void)
{
    const unsigned ids[]={XG_HDCP_CMD_INITIATE_SESSION,XG_HDCP_CMD_VERIFY_RECEIVER_CERT,
        XG_HDCP_CMD_AKE_SEND_HPRIME,XG_HDCP_CMD_AKE_SEND_PAIRING,XG_HDCP_CMD_INIT_LOCALITY_CHECK,
        XG_HDCP_CMD_VALIDATE_LOCALITY,XG_HDCP_CMD_GET_SESSION_KEY,XG_HDCP_CMD_ENABLE_AUTH,
        XG_HDCP_CMD_VERIFY_REPEATER,XG_HDCP_CMD_REPEATER_STREAM_REQ,XG_HDCP_CMD_CLOSE_SESSION};
    Wired w,out;
    assert(!strcmp(XG_HDCP_FN_GSC,"XeGfxHdcpGsc"));
    Platform p={0,1,0,0};
    assert(arb_status(p)==2 && arb_init(p,0)==-EAGAIN);
    p.mei=1;
    assert(arb_status(p)==1 && !arb_init(p,0) && arb_init(p,1)==-EINVAL);
    p.failed=1;
    assert(arb_status(p)==-ENODEV);
    p.failed=0;
    p.nopxp=1; // -xegfxnopxp
    assert(arb_status(p)==-ENODEV && arb_init(p,0)==-ENODEV);
    assert(p.gsc && p.mei && !exchange(HUC,0,0,28));
    Req probe={.abi_version=XG_HDCP_ABI_VERSION};
    assert(!dispatch(&probe,Online,0));
    invalidate(Sleep);
    assert(dispatch(&probe,Online,0)==-EAGAIN);
    invalidate(Online);
    assert(arb_status(p)==-ENODEV && !dispatch(&probe,Online,0));
    assert(dispatch(NULL,Online,0)==-EINVAL);
    for (unsigned i=0;i<=10;i++) {
        assert(ids[i]==0x31000+i);
        Req r=request(i,&w,&out);
        unsigned before=gate.calls;
        if (i==8 || i==9) {
            assert(dispatch(&r,Online,0)==-EOPNOTSUPP && gate.calls==before);
            continue;
        }
        assert(!dispatch(&r,Online,0) && r.out_len==out_size[i] && gate.calls==before+1);
        r.out_cap--;
        assert(dispatch(&r,Online,0)==-ENOSPC && !r.out_len);
        r.out_cap++;
        for (unsigned n=0;n<=in_size[i]+1;n++) {
            if (n==in_size[i]) continue;
            r.in_len=n;
            assert(dispatch(&r,Online,0)==-EINVAL);
        }
        assert(gate.calls==before+1);
    }
    Req cert=request(1,&w,&out);
    for (unsigned stored=0;stored<=1;stored++) {
        w.data[0]=stored;
        unsigned expected=stored ? 56 : 152;
        cert.out_len=0;
        for (unsigned n=16;n<expected;n++) {
            w.h.buffer_len=n-16;
            assert(publish(&cert,&w,n)==-EPROTO && !cert.out_len);
        }
        w.h.buffer_len=expected-16;
        w.port[2]++;
        assert(publish(&cert,&w,expected)==-EPROTO);
        w.port[2]--;
        w.h.cmd++;
        assert(publish(&cert,&w,expected)==-EPROTO);
        w.h.cmd--;
        assert(!publish(&cert,&w,expected) && cert.out_len==expected);
    }
    Req r=request(0,&w,&out);
    unsigned before=gate.calls;
#define REJECT(change,err) do { change; assert(dispatch(&r,Online,0)==-(err)); r=request(0,&w,&out); } while(0)
    REJECT(r.abi_version++,EINVAL); REJECT(r.in_buf=NULL,EINVAL); REJECT(r.out_buf=NULL,EINVAL);
    REJECT(r.cmd_id=0x36,EINVAL); REJECT(r.cmd_id=0x3100b,EINVAL);
    REJECT(r.in_len=UINT32_MAX,EINVAL); REJECT(r.out_cap=UINT32_MAX,EINVAL);
    REJECT(r.out_cap=4061,EINVAL); REJECT(w.h.api=API43,EINVAL);
    REJECT(w.h.cmd++,EINVAL); REJECT(w.h.buffer_len++,EINVAL);
    for (int j=0;j<4;j++) REJECT(w.port[j]++,EINVAL);
    REJECT(gate.stage=3,EAGAIN); gate.stage=4;
    REJECT(gate.running=1,EAGAIN); gate.running=0;
    REJECT(gate.sleeping=1,EAGAIN); gate.sleeping=0;
    REJECT(gate.media_gt=0,ENODEV); gate.media_gt=1;
#undef REJECT
    assert(before==gate.calls);
    for (int loss=Disconnect;loss<=Removed;loss++) {
        memset(&out,0xa5,sizeof out);
        assert(dispatch(&r,loss,0)==-EAGAIN && !r.out_len && out.port[0]==0xa5);
        assert(dispatch(&r,Online,0)==(loss==Sleep ? -EAGAIN : -ENODEV));
        if (loss==Disconnect) {
            Req close=request(10,&w,&out);
            assert(!dispatch(&close,Online,0));
            r=request(0,&w,&out);
        }
        invalidate(Online);
    }
    assert(dispatch(&r,Online,0x6006)==-EIO && !r.out_len && r.fw_status==0x6006);
}

static void *worker(void *arg)
{
    for (unsigned j=0;j<2000;j++) {
        if (!arg) {
            invalidate(1+j%3);
            invalidate(Online);
        } else {
            Wired w,out;
            Req r=request(j%8,&w,&out);
            int rc=dispatch(&r,Online,0);
            if (rc) assert((rc==-ENODEV || rc==-EAGAIN) && !r.out_len);
            else assert(out.h.cmd==r.cmd_id && r.out_len==r.out_cap);
        }
    }
    return NULL;
}

int main(int argc,char **argv)
{
    unsigned long count=5000;
    if (argc>3 || (argc>1 && strcmp(argv[1],"--fuzz"))) return 2;
    if (argc==3) {
        char *end;
        count=strtoul(argv[2],&end,10);
        if (*end || !*argv[2] || *argv[2]=='-' || count>UINT32_MAX) return 2;
    }
    layouts();
    transport();
    contracts();
    uint32_t seed=1583;
    for (unsigned long j=0;j<count;j++) {
        seed=seed*1664525u+1013904223u;
        unsigned i=(seed>>8)%8, n=seed%43;
        Wired w,out;
        Req r=request(i,&w,&out);
        switch ((seed>>16)%6) {
        case 0: r.in_len=seed; break;
        case 1: r.out_cap=seed%4100; break;
        case 2: w.h.buffer_len^=seed; break;
        case 3: w.port[i%4]^=1; break;
        case 4: r.cmd_id=seed|1; break;
        default: break;
        }
        int ok=r.in_len==in_size[i] && r.out_cap>=out_size[i] && r.out_cap<=4060 &&
            w.h.buffer_len+16==in_size[i] && !memcmp(w.port,port,4) && r.cmd_id==w.h.cmd;
        assert((dispatch(&r,Online,0)==0)==ok);
        int op=PXP+(seed>>24)%3;
        unsigned limit=op==HUC ? 5 : op==HDCP ? 20 : 40;
        assert(exchange(op,n,0,16+i)==(n<limit ? 0 : -ETIMEDOUT));
        assert(submits==(n<limit ? n+1 : limit));
    }
    pthread_t threads[4];
    for (int i=0;i<4;i++) assert(!pthread_create(&threads[i],NULL,worker,i ? &gate : NULL));
    for (int i=0;i<4;i++) assert(!pthread_join(threads[i],NULL));
    printf("PXP/HDCP host model passed (%lu fuzz cases)\n",count);
}

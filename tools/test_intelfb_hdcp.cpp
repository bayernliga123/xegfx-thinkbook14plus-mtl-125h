// Exercise the production state machine with opaque, deterministic wire payloads.
#if __has_include("../kexts/XeGfxIntelFB/HdmiHdcp.hpp")
#include "../kexts/XeGfxIntelFB/HdmiHdcp.hpp"
#else
#include "HdmiHdcp.hpp"
#endif
#include <cassert>
#include <cerrno>
#include <cstdlib>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <thread>
#include <vector>
using namespace HdmiHdcp;

static_assert(Machine::HDCP2_LC_RETRY_CNT==3);
static_assert(Machine::ctl==0x665b0 && Machine::status==0x665b4 &&
              Machine::func==0x61400 && Machine::workaround==0x614e0);
static_assert(Machine::encrypted==(1u<<20) && Machine::authenticated==(1u<<21));

struct Bus {
    static constexpr unsigned address=0x3a, overrideBit=1u<<6;
    unsigned programmed=0, control=0, clearedAt=0, bursts=0;
    uint8_t wire=0;

    void read(uint8_t *dst, const uint8_t *src, unsigned n) {
        assert(n && n<=767);
        wire=(address<<1)|1;
        programmed=n>511 ? 256+n%256 : n;
        if (n>511) { assert(programmed==278); control=overrideBit; ++bursts; }
        for (unsigned left=n;left;) {
            if (control && left==programmed-4) {
                clearedAt=left;
                control=0;
            }
            unsigned take=left<4 ? left : 4;
            memcpy(dst+n-left,src+n-left,take);
            left-=take;
        }
        assert(!control && wire==0x75);
    }
};

struct Sink {
    Machine m{};
    Bus bus{};
    uint64_t us=0, gen=1, enabledAt=0, ctlAt=0, drainUntil=0;
    unsigned limit=0, ctl=0, func=0, chicken=0, traffic=0, polls=0, closes=0;
    unsigned faultCmd=0, error=0, lcFailures=0, nonce=0, bar=0, unplug=0;
    unsigned encryptionMs=1, malformed=0, badRx=0, staleWrite=0;
    bool capable=true, stored=false, repeater=false, auth=true, lost=false, reauth=false, noDdc=false;
    State timeout=Disabled;
    std::vector<unsigned> trace;
    uint8_t msg[534]{};
    unsigned len=0;

    static Sink &get(void *p) { return *static_cast<Sink *>(p); }
    Sink() {
        m.host={this,
            [](void *p,uint8_t off,uint8_t *b,uint32_t n){return get(p).read(off,b,n);},
            [](void *p,uint8_t off,const uint8_t *b,uint32_t n){return get(p).write(off,b,n);},
            [](void *p,XgHdcpGscReq *r){return get(p).XeGfxHdcpGsc(*r);},
            [](void *p,uint32_t reg){return get(p).rd(reg);},
            [](void *p,uint32_t reg,uint32_t v){get(p).wr(reg,v);},
            [](void *p){return get(p).us/1000;},
            [](void *p,uint32_t delta){get(p).us+=delta;},
            [](void *p){return get(p).gen;}};
    }
    void queue(unsigned id,unsigned size) {
        len=size;
        for (unsigned i=0;i<len;i++) msg[i]=uint8_t(i*13+id);
        msg[0]=id;
        if (id==3) { msg[531]=2; msg[532]=0; msg[533]=repeater; }
    }
    bool read(unsigned off,uint8_t *b,unsigned n) {
        ++traffic;
        if (noDdc) return false;
        if (off==0x50) {
            assert(n==1);
            uint8_t version=capable ? 4 : 2;
            bus.read(b,&version,n);
        } else if (off==0x70) {
            assert(n==2);
            ++polls;
            unsigned size=m.state==timeout ? 0 : len;
            if (reauth) size|=1u<<11;
            uint8_t status[]={uint8_t(size),uint8_t(size>>8)};
            bus.read(b,status,n);
        } else {
            assert(off==0x80 && n==len);
            trace.push_back(msg[0]);
            bus.read(b,msg,n);
            if (badRx==msg[0]) b[0]^=1;
            len=0;
        }
        return true;
    }
    bool write(unsigned off,const uint8_t *b,unsigned n) {
        ++traffic;
        bus.wire=Bus::address<<1;
        assert(bus.wire==0x74 && off==0x60 && n);
        trace.push_back(b[0]);
        switch (b[0]) {
        case 2: assert(n==12); queue(3,534); break;
        case 4: case 5:
            assert(b[0]==(stored ? 5 : 4) && n==(stored ? 33u : 129u));
            queue(7,33); break;
        case 9: assert(n==9); queue(10,33); break;
        case 11: assert(n==25); break;
        default: assert(false);
        }
        for (unsigned i=1;i<n;i++) assert(b[i]==(b[0]==9 ? uint8_t(nonce) : 0x5a));
        return true;
    }
    int XeGfxHdcpGsc(XgHdcpGscReq &r) {
        ++traffic;
        unsigned i=r.cmd_id-0x31000;
        if (i==8 || i==9) return -EOPNOTSUPP;
        static constexpr unsigned in[]={21,553,52,36,20,52,20,21,0,0,20};
        static constexpr unsigned out[]={31,152,20,20,28,20,44,20,0,0,20};
        assert(i<=10 && r.abi_version==0x58484401 && r.in_len==in[i] && r.out_cap==out[i]);
        trace.push_back(r.cmd_id);
        Message request;
        memcpy(&request,r.in_buf,20);
        auto h=request.header;
        assert(h.api_version==0x10000 && h.command_id==r.cmd_id && !h.status && h.buffer_len==in[i]-16);
        assert(!memcmp(&request.port,"\1\0\21\0",4));
        auto body=static_cast<const uint8_t *>(r.in_buf)+20;
        if (!i) assert(*body==1);
        if (i==1 || i==2 || i==3 || i==5) assert(!memcmp(body,msg+1,in[i]-20));
        if (i==2 && !stored) queue(8,17);
        if (i==4) ++nonce;
        if (i==7) { assert(*body==m.type); enabledAt=m.now(); }
        if (i==10) ++closes;
        if (unplug==r.cmd_id) ++gen;
        if (r.cmd_id==faultCmd) r.fw_status=error;
        if (i==5 && nonce<=lcFailures) r.fw_status=0x600c;
        r.out_len=i==1 && stored ? 56 : out[i];
        request.header.buffer_len=r.out_len-16;
        auto dst=static_cast<uint8_t *>(r.out_buf);
        memcpy(dst,&request,20);
        memset(dst+20,i==4 ? nonce : 0x5a,r.out_len-20);
        if (i==1) {
            dst[20]=stored;
            if (malformed==1) { --r.out_len; --request.header.buffer_len; memcpy(dst,&request,20); }
            if (malformed==2) dst[20]=2;
            if (malformed==3) dst[4]^=1;
            if (malformed==4) ++r.out_len;
            if (malformed==5) dst[0]^=1;
            if (malformed==6) dst[12]^=1;
        }
        return 0;
    }
    uint32_t rd(unsigned reg) {
        ++traffic;
        if (reg==bar) return UINT32_MAX;
        switch (reg) {
        case 0x510a0:
            assert(m.now()==enabledAt+200);
            trace.push_back(reg);
            return (14u<<22)|12;
        case 0x614e0: return chicken;
        case 0x61400: return func;
        case 0x665b0: return ctl;
        case 0x665b4:
            if (m.state==EnableWait && func && !ctl) trace.push_back(reg);
            return (auth ? 1u<<21 : 0) |
                ((!lost && ctl && m.now()>=ctlAt+encryptionMs) || us<drainUntil ? 1u<<20 : 0);
        default: assert(false); return 0;
        }
    }
    void wr(unsigned reg,unsigned v) {
        ++traffic;
        assert(reg!=bar);
        trace.push_back(reg);
        switch (reg) {
        case 0x614e0: assert(v<=1 && !func); chicken=v; break;
        case 0x61400:
            assert(chicken && (!v || v==(1u<<9)) && !ctl && us>=drainUntil);
            func=v; break;
        case 0x665b0:
            assert(func && (!v || (auth && v==(1u<<31))));
            if (v) ctlAt=m.now();
            else if (ctl && m.state==Encrypted && !lost) drainUntil=us+300;
            ctl=v; break;
        default: assert(false);
        }
        if (v && reg==staleWrite) ++gen; // teardown starts between the write and change()'s generation check
    }
    // Reserved.hpp stopHdcpLocked(): the generation is bumped first, then the owner gets the lock and stops.
    void ownerStop() {
        m.startGen=gen;
        if (m.state!=Disabled) (void)m.stop();
        assert(m.state==Disabled && !m.session && !m.chicken && !m.signalling && !m.encryption);
        assert(!ctl && !func && !chicken);
    }
    void tick() {
        if (m.due>m.now()) us=m.due*1000;
        m.step(false,limit);
    }
    void run(State target=Encrypted) {
        for (int i=0;i<1500 && m.state!=target && m.state!=Failed && m.state!=Unsupported;i++) {
            tick();
            if (!m.current()) return;
        }
        assert(m.state==target || m.state==Failed || m.state==Unsupported);
    }
    void failed() {
        run();
        assert(m.state==Failed && !m.session && !ctl && closes==1);
    }
};

static void happy(bool stored,unsigned limit)
{
    Sink s;
    s.stored=stored;
    s.limit=limit;
    s.encryptionMs=50;
    s.run(EnableWait);
    assert(s.m.state==EnableWait && s.m.due==s.m.now()+200);
    s.us+=199000;
    unsigned before=s.traffic;
    s.m.step(false,limit);
    assert(s.traffic==before);
    s.run();
    assert(s.m.state==Encrypted && s.m.now()==s.ctlAt+50);
    assert(s.bus.bursts==1 && s.bus.clearedAt==274);
    assert(s.ctl==(1u<<31) && s.func==512 && s.chicken && s.m.type==(limit&4 ? 0 : 1));
    std::vector<unsigned> expected={0x31000,2,3,0x31001,stored ? 5u : 4u,7,0x31002};
    if (!stored) expected.insert(expected.end(),{8,0x31003});
    expected.insert(expected.end(),{0x31004,9,10,0x31005,0x31006,11,0x31007,
                                    0x510a0,0x614e0,0x61400,0x665b4,0x665b0});
    assert(s.trace==expected);
    unsigned polls=s.polls;
    assert(s.m.due==s.m.now()+500);
    before=s.traffic;
    s.tick();
    assert(s.traffic==before+2 && s.polls==polls+1 && s.m.state==Encrypted);
    s.m.stop();
    expected.insert(expected.end(),{0x665b0,0x61400,0x614e0,0x3100a});
    assert(s.trace==expected && s.m.state==Disabled && !s.ctl && !s.func && !s.chicken);
    assert(s.us>=s.drainUntil+10 && s.closes==1);
    ++s.gen;
    s.run();
    assert(s.m.state==Encrypted && s.m.startGen==s.gen);
    s.reauth=stored;
    s.lost=!stored;
    s.tick();
    assert(s.m.state==Failed && !s.ctl && s.closes==2);
}

static void policy()
{
    // kIOFBLimitHDCPAttribute ('hdcp'): a type switch tears down the old session.
    constexpr bool allowed[][2]={{1,1},{1,1},{0,1},{0,1},{1,0},{1,0},{0,0},{0,0}};
    for (unsigned limit=0;limit<8;limit++) {
        Sink bypass;
        bypass.m.step(true,limit);
        assert(!bypass.traffic && bypass.m.state==Disabled);
        for (unsigned type=0;type<2;type++) {
            Sink s;
            s.limit=type ? 2 : 4;
            s.run();
            assert(s.m.state==Encrypted && s.m.type==type);
            s.m.step(false,limit);
            bool retained=s.m.state==Encrypted && s.m.type==type;
            if (retained) assert(allowed[limit][type]);
            if (!allowed[limit][type]) assert(!s.ctl && s.closes==1);
            if (limit<6) {
                s.limit=limit;
                s.run();
                assert(s.m.state==Encrypted && allowed[limit][s.m.type]);
            } else assert(s.m.state==Disabled);
        }
    }
}

static void faults()
{
    Sink no;
    no.capable=false;
    no.run();
    assert(no.m.state==Unsupported && no.traffic==1 && no.trace.empty());
    Sink dead;
    dead.noDdc=true;
    dead.tick();
    assert(dead.m.state==Failed && dead.m.failInfo[0]==1 && dead.m.failInfo[1]==1);
    dead.tick();
    assert(dead.m.failInfo[0]==2);
    Sink repeater;
    repeater.repeater=true;
    repeater.failed();
    assert((repeater.trace==std::vector<unsigned>{0x31000,2,3,0x3100a}));
    for (unsigned id : {0x31008,0x31009}) {
        XgHdcpGscReq r{};
        r.cmd_id=id;
        assert(repeater.XeGfxHdcpGsc(r)==-EOPNOTSUPP);
    }
    for (bool stored : {false,true}) {
        for (State st : {Certificate,HPrime,Pairing,LPrime,EncryptWait}) {
            if (stored && st==Pairing) continue;
            Sink s;
            s.stored=stored;
            s.timeout=st;
            s.encryptionMs=51;
            s.run(st);
            unsigned ms=st==Certificate ? 100 : st==HPrime && !stored ? 1000 :
                        st==LPrime ? 20 : st==EncryptWait ? 50 : 200;
            assert(s.m.state==st && s.m.deadline==s.m.now()+ms);
            auto start=s.m.now();
            s.us+=(ms-1)*1000;
            s.tick();
            assert(s.m.state==st);
            s.failed();
            assert(s.m.now()==start+ms*(st==LPrime ? 3 : 1));
            if (st==LPrime) assert(s.nonce==3);
        }
        for (unsigned i=1;i<=6;i++) {
            Sink s;
            s.stored=stored;
            s.malformed=i;
            s.failed();
        }
    }
    for (unsigned code : {0x6006,0x6007,0x6008,0x600c,0x6015,0x600d}) {
        Sink s;
        s.error=code;
        s.faultCmd=code<=0x6007 ? 0x31001 : code==0x6008 ? 0x31002 :
                   code==0x600d ? 0x31006 : 0x31005;
        s.failed();
        assert(s.m.fwStatus==code && s.trace[s.trace.size()-2]==s.faultCmd);
        if (s.faultCmd==0x31005) assert(s.nonce==3);
    }
    Sink retry;
    retry.lcFailures=2;
    retry.run();
    assert(retry.m.state==Encrypted && retry.nonce==3);
    Sink unauth;
    unauth.auth=false;
    unauth.failed();
    for (unsigned reg : {0x510a0,0x614e0,0x61400,0x665b4,0x665b0}) {
        Sink s;
        s.bar=reg;
        s.failed();
        assert(s.m.due==UINT64_MAX);
    }
    for (unsigned i=0;i<8;i++) {
        Sink s;
        s.unplug=0x31000+i;
        s.run();
        assert(s.gen==2 && !s.closes && s.m.session && s.trace.back()==s.unplug);
        unsigned before=s.traffic;
        s.m.step(false,0);
        assert(s.traffic==before && s.m.session);
        s.ownerStop();
        assert(s.closes==1);
    }
    for (unsigned reg : {0x614e0,0x61400,0x665b0}) {
        Sink s;
        s.staleWrite=reg;
        s.run();
        assert(s.gen==2 && s.chicken);
        s.ownerStop();
        assert(s.closes==1);
    }
    for (State st : {EncryptWait,Encrypted}) {
        Sink s;
        s.encryptionMs=20;
        s.run(st);
        assert(s.ctl);
        ++s.gen;
        s.tick();
        s.ownerStop();
        assert(s.closes==1);
    }
}

static void fuzz(unsigned long count)
{
    uint32_t seed=1583;
    for (unsigned long j=0;j<count;j++) {
        seed=seed*1664525u+1013904223u;
        Sink s;
        s.stored=seed&1;
        s.limit=(seed>>1)%6;
        s.encryptionMs=1+(seed>>8)%50;
        s.lcFailures=(seed>>16)%3;
        unsigned mode=(seed>>24)%8;
        switch (mode) {
        case 0: s.repeater=true; break;
        case 1: s.malformed=1+(seed>>4)%6; break;
        case 2: s.unplug=0x31004+(seed>>6)%4; break;
        case 3: s.badRx=s.stored ? 7 : 8; break;
        case 4: s.encryptionMs+=50; break;
        case 5: s.lcFailures=3; break;
        }
        s.run();
        if (mode==2) { s.ownerStop(); assert(s.closes==1); }
        else if (mode<6) assert(s.m.state==Failed && !s.ctl && !s.m.session);
        else {
            assert(s.m.state==Encrypted && s.ctl && s.m.current() && s.m.type==(s.limit<4));
            s.m.stop();
            assert(!s.ctl && s.closes==1);
        }
    }
}

static void stress()
{
    Sink s;
    std::mutex owner;
    auto advance=[&] {
        for (int i=0;i<4000;i++) {
            std::lock_guard<std::mutex> lock(owner);
            s.tick();
            if (s.m.state==Encrypted) assert(s.m.current() && s.ctl);
        }
    };
    std::thread first(advance),second(advance);
    for (int i=0;i<2000;i++) {
        std::lock_guard<std::mutex> lock(owner);
        if (s.m.state==Disabled) s.tick();
        if (i%2 && !s.func) {
            ++s.gen;
            unsigned before=s.traffic;
            s.m.step(false,0);
            assert(before==s.traffic);
            s.ownerStop();
        } else {
            s.m.stop();
            ++s.gen;
        }
        assert(!s.ctl && !s.m.session);
    }
    first.join();
    second.join();
    s.m.stop();
}

int main(int argc,char **argv)
{
    unsigned long count=5000;
    if (argc>3 || (argc>1 && strcmp(argv[1],"--fuzz"))) return 2;
    if (argc==3) {
        char *end;
        count=std::strtoul(argv[2],&end,10);
        if (*end || !*argv[2] || *argv[2]=='-' || count>UINT32_MAX) return 2;
    }
    Bus bus;
    uint8_t src[534]{},dst[536]{};
    src[533]=42;
    dst[534]=dst[535]=0xa5;
    bus.read(dst,src,534);
    assert(dst[533]==42 && dst[534]==0xa5 && dst[535]==0xa5);
    for (bool stored : {false,true}) for (unsigned limit : {2,4}) happy(stored,limit);
    policy();
    faults();
    fuzz(count);
    stress();
    std::printf("IntelFB HDCP passed (%lu fuzz cases)\n",count);
}

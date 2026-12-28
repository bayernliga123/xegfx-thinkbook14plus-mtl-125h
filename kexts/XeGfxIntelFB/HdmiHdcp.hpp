#pragma once
#include <stdint.h>

// XeGfxHdcpGsc platform function. Native pointers, packed little-endian firmware messages.
enum : uint32_t {
    XG_HDCP_ABI_VERSION = 0x58484401u, XG_HDCP_API_VERSION = 0x00010000u,
    XG_HDCP_MAX_PAYLOAD = 4060u, XG_HDCP_PORT_TYPE_INTEGRATED = 1u,
    XG_HDCP_DDI_INVALID_PORT = 0u, XG_HDCP_TRANSCODER_B = 0x11u, XG_HDCP_PROTOCOL_HDMI = 1u,
    XG_HDCP_CMD_STATUS_PROBE = 0, XG_HDCP_CMD_INITIATE_SESSION = 0x31000,
    XG_HDCP_CMD_VERIFY_RECEIVER_CERT = 0x31001, XG_HDCP_CMD_AKE_SEND_HPRIME = 0x31002,
    XG_HDCP_CMD_AKE_SEND_PAIRING = 0x31003, XG_HDCP_CMD_INIT_LOCALITY_CHECK = 0x31004,
    XG_HDCP_CMD_VALIDATE_LOCALITY = 0x31005, XG_HDCP_CMD_GET_SESSION_KEY = 0x31006,
    XG_HDCP_CMD_ENABLE_AUTH = 0x31007, XG_HDCP_CMD_VERIFY_REPEATER = 0x31008,
    XG_HDCP_CMD_REPEATER_STREAM_REQ = 0x31009, XG_HDCP_CMD_CLOSE_SESSION = 0x3100a
};

struct XgHdcpGscReq {
    uint32_t abi_version, cmd_id;
    const void *in_buf;
    uint32_t in_len;
    void *out_buf;
    uint32_t out_cap, out_len, fw_status;
    int32_t status;
};

namespace HdmiHdcp {
#pragma pack(push, 1)
struct Header { uint32_t api_version, command_id, status, buffer_len; };
struct Port { uint8_t integrated_port_type, physical_port, attached_transcoder, reserved; };
struct Message { Header header; Port port; };
template<unsigned N> struct Payload { Message base; uint8_t bytes[N]; };
struct CertReply { Message base; uint8_t stored, reserved[3], km[128]; };
#pragma pack(pop)
static_assert(sizeof(Header) == 16 && sizeof(Port) == 4 && sizeof(Message) == 20);
static_assert(sizeof(Payload<1>) == 21 && sizeof(Payload<11>) == 31);
static_assert(sizeof(Payload<533>) == 553 && sizeof(CertReply) == 152 && sizeof(Payload<36>) == 56);
static_assert(sizeof(Payload<32>) == 52 && sizeof(Payload<16>) == 36);
static_assert(sizeof(Payload<8>) == 28 && sizeof(Payload<24>) == 44);

struct Host {
    void *ctx;
    bool (*ddcRead)(void *, uint8_t, uint8_t *, uint32_t);
    bool (*ddcWrite)(void *, uint8_t, const uint8_t *, uint32_t);
    int (*gscCall)(void *, XgHdcpGscReq *);
    uint32_t (*mmioRead32)(void *, uint32_t);
    void (*mmioWrite32)(void *, uint32_t, uint32_t);
    uint64_t (*nowMs)(void *);
    void (*delayUs)(void *, uint32_t);
    uint64_t (*currentGen)(void *);
};

enum State : uint8_t {
    Disabled, Unsupported, Certificate, HPrime, Pairing, Locality, LPrime,
    SessionKey, EnableWait, EncryptWait, Encrypted, Failed
};

struct Machine {
    Host host{};
    State state = Disabled;
    uint8_t type = 0, attempts = 0, failCount = 0;
    uint32_t fwStatus = 0;
    // XIFBHDCPFail, diagnostic only: failures since boot, site (1 read 0x50, 2 INITIATE_SESSION,
    // 3 AKE_Init write, 4 abortLink, else 5 + State), req.status/rc, GMBUS status of the last DDC transfer.
    uint32_t failInfo[4]{}, gmbus = 0;
    int32_t ioStatus = 0;
    uint64_t startGen = 0, due = 0, deadline = 0;
    bool session = false, stored = false, chicken = false, signalling = false, encryption = false;
    static constexpr uint32_t ctl = 0x665b0, status = 0x665b4, func = 0x61400, workaround = 0x614e0;
    static constexpr uint32_t encrypted = 1u << 20, authenticated = 1u << 21;
    static constexpr unsigned HDCP2_LC_RETRY_CNT = 3;

    uint64_t now() const { return host.nowMs(host.ctx); }
    bool current() const { return host.currentGen(host.ctx) == startGen; }
    void note(uint32_t site) {
        ++failInfo[0];
        failInfo[1] = site;
        failInfo[2] = uint32_t(ioStatus);
        failInfo[3] = gmbus;
    }
    void schedule(State next, unsigned ms) {
        state = next;
        due = now() + ms;
    }

    template<class Out>
    bool command(uint32_t id, Out &out, const uint8_t *src = nullptr, unsigned size = 0) {
        Payload<533> in{};
        if (size > sizeof(in.bytes) || !current()) return false;
        in.base.header = {XG_HDCP_API_VERSION, id, 0, 4u + size};
        in.base.port = {XG_HDCP_PORT_TYPE_INTEGRATED, XG_HDCP_DDI_INVALID_PORT, XG_HDCP_TRANSCODER_B, 0};
        for (unsigned i = 0; i < size; ++i) in.bytes[i] = src[i];
        XgHdcpGscReq req{XG_HDCP_ABI_VERSION, id, &in, 20u + size, &out, sizeof(out), 0, 0, 0};
        int rc = host.gscCall(host.ctx, &req);
        Header h{};
        __builtin_memcpy(&h, &out, sizeof(h));
        if (id != XG_HDCP_CMD_CLOSE_SESSION) {
            fwStatus = req.fw_status ? req.fw_status : h.status;
            ioStatus = req.status ? req.status : rc;
        }
        if (!current() || rc || req.status || req.fw_status || h.status ||
            h.api_version != XG_HDCP_API_VERSION || h.command_id != id ||
            req.out_len > sizeof(out) || req.out_len < sizeof(Message) ||
            h.buffer_len != req.out_len - sizeof(Header)) return false;
        if constexpr (sizeof(out) == sizeof(CertReply))
            return out.stored <= 1 && req.out_len >= (out.stored ? 56u : 152u);
        return req.out_len == sizeof(out);
    }

    bool read(uint32_t reg, uint32_t &v) {
        if (!current()) return false;
        v = host.mmioRead32(host.ctx, reg);
        return v != 0xffffffffu && current();
    }
    bool change(uint32_t reg, uint32_t mask, bool on) {
        uint32_t v;
        if (!read(reg, v)) return false;
        host.mmioWrite32(host.ctx, reg, on ? v | mask : v & ~mask);
        return current();
    }

    bool close() {
        bool ok = true;
        if (session && current()) {
            Message reply{};
            ok = command(XG_HDCP_CMD_CLOSE_SESSION, reply);
        }
        if (!current()) return false;
        session = false;
        return ok;
    }
    // A stale generation means the owner is waiting for hdcpLock to call stop(): keep every flag so it can undo the hardware.
    void abortLink() {
        if (!current()) return;
        note(4);
        (void)close();
        if (!current()) return;
        signalling = false;
        encryption = false;
        chicken = false;
        state = Failed;
        due = ~uint64_t(0);
    }
    // The owner serializes this bounded drain before removing the Pipe B clocks.
    bool stop() {
        if (!current()) { abortLink(); return false; }
        bool encCleared = true;
        if (signalling || encryption) {
            if (!change(ctl, 1u << 31, false)) { abortLink(); return false; }
            const uint64_t end = now() + 50;
            uint32_t v = 0;
            for (unsigned i = 0; i < 500; ++i) {
                if (!read(status, v)) { abortLink(); return false; }
                if (!(v & encrypted) || now() >= end) break;
                host.delayUs(host.ctx, 100);
            }
            encCleared = !(v & encrypted);
            encryption = false;
            host.delayUs(host.ctx, 10);
            if (!change(func, 1u << 9, false)) { abortLink(); return false; }
            signalling = false;
        }
        if (chicken && !change(workaround, 1, false)) { abortLink(); return false; }
        chicken = false;
        const bool closeOk = close();
        if (!current()) return false;
        state = Disabled;
        due = 0;
        return encCleared && closeOk;
    }
    void fail(uint32_t site = 0) {
        if (current()) note(site ? site : 5u + state);
        (void)stop();
        if (state == Disabled) {
            // Site 1: the first read failed. With GMBUS status 0x8a04 our own controller was still busy with an older read and the
            // display was never asked; that is not repaired. SCDC shares the bus. Try ever more rarely
            // (512 s at most); a replug, a mode switch or another content type starts again at once.
            const uint8_t most = site == 1u ? 9u : 3u;
            const uint32_t backoff = 1000u << (failCount < most ? failCount : most);
            if (failCount <= most) ++failCount;
            schedule(Failed, backoff);
        }
    }

    bool send(uint8_t id, const uint8_t *p, unsigned n) {
        uint8_t msg[129] = {id};
        if (!current() || n >= sizeof(msg)) return false;
        for (unsigned i = 0; i < n; ++i) msg[i + 1] = p[i];
        return host.ddcWrite(host.ctx, 0x60, msg, n + 1) && current();
    }
    void expect(State next, unsigned ms) {
        deadline = now() + ms;
        schedule(next, 1);
    }
    bool rxStatus(unsigned &v) {
        uint8_t b[2]{};
        if (!current() || !host.ddcRead(host.ctx, 0x70, b, 2) || !current()) return false;
        v = b[0] | (unsigned(b[1]) << 8);
        return !(v & (1u << 11));
    }
    void retryLocality() {
        if (attempts < HDCP2_LC_RETRY_CNT && current()) schedule(Locality, 0);
        else fail();
    }
    bool receive(uint8_t id, uint8_t *msg, unsigned n) {
        unsigned v;
        if (now() <= deadline && rxStatus(v)) {
            if (!(v & 1023u) && now() < deadline) { schedule(state, 1); return false; }
            if ((v & 1023u) == n && now() <= deadline && current() &&
                host.ddcRead(host.ctx, 0x80, msg, n) && current() && msg[0] == id &&
                now() <= deadline) return true;
        }
        if (state == LPrime) retryLocality();
        else fail();
        return false;
    }

    void step(bool disabled, unsigned limit) {
        if (disabled) { state = Disabled; due = 0; failCount = 0; return; }
        if (state != Disabled && !current()) return abortLink();
        if ((limit & 6u) == 6u) {
            if (state != Disabled) (void)stop();
            return;
        }
        const uint8_t selected = (limit & 4u) ? 0 : 1;
        if (state != Disabled && type != selected) { (void)stop(); failCount = 0; }
        if (state == Unsupported || now() < due) return;
        uint8_t msg[534]{};
        Message ack{};
        uint32_t v;
        switch (state) {
        case Disabled:
        case Failed: {
            startGen = host.currentGen(host.ctx);
            type = selected;
            fwStatus = attempts = 0;
            ioStatus = 0;
            if (!host.ddcRead(host.ctx, 0x50, msg, 1)) return fail(1);
            if (!(msg[0] & 4)) {
                state = Unsupported;
                return;
            }
            Payload<11> init{};
            const uint8_t protocol = XG_HDCP_PROTOCOL_HDMI;
            const bool opened = command(XG_HDCP_CMD_INITIATE_SESSION, init, &protocol, 1);
            session = opened || !current(); // the firmware may have opened it before the generation changed
            if (!opened) return fail(2);
            if (!send(2, init.bytes, 11)) return fail(3);
            return expect(Certificate, 100);
        }
        case Certificate: {
            if (!receive(3, msg, 534)) return;
            CertReply reply{};
            if ((msg[533] & 1u) || !command(XG_HDCP_CMD_VERIFY_RECEIVER_CERT, reply, msg + 1, 533))
                return fail();
            stored = reply.stored;
            if (!send(stored ? 5 : 4, reply.km, stored ? 32 : 128)) return fail();
            return expect(HPrime, stored ? 200 : 1000);
        }
        case HPrime:
            if (!receive(7, msg, 33)) return;
            if (!command(XG_HDCP_CMD_AKE_SEND_HPRIME, ack, msg + 1, 32)) return fail();
            if (!stored) return expect(Pairing, 200);
            return schedule(Locality, 0);
        case Pairing:
            if (!receive(8, msg, 17)) return;
            if (!command(XG_HDCP_CMD_AKE_SEND_PAIRING, ack, msg + 1, 16)) return fail();
            return schedule(Locality, 0);
        case Locality: {
            Payload<8> nonce{};
            ++attempts;
            if (!command(XG_HDCP_CMD_INIT_LOCALITY_CHECK, nonce) || !send(9, nonce.bytes, 8))
                return retryLocality();
            return expect(LPrime, 20);
        }
        case LPrime:
            if (!receive(10, msg, 33)) return;
            if (!command(XG_HDCP_CMD_VALIDATE_LOCALITY, ack, msg + 1, 32)) return retryLocality();
            return schedule(SessionKey, 0);
        case SessionKey: {
            Payload<24> key{};
            if (!command(XG_HDCP_CMD_GET_SESSION_KEY, key) || !send(11, key.bytes, 24) ||
                !command(XG_HDCP_CMD_ENABLE_AUTH, ack, &type, 1)) return fail();
            return schedule(EnableWait, 200);
        }
        case EnableWait:
            if (!read(0x510a0, v)) return abortLink();
            if ((v >> 22) == 14 && ((v >> 14) & 255u) == 0 && (v & 63u) >= 12) {
                chicken = true; // flags go first: change() can write and then report a stale generation
                if (!change(workaround, 1, true)) return abortLink();
            }
            signalling = true;
            if (!change(func, 1u << 9, true)) return abortLink();
            if (!read(status, v)) return abortLink();
            if (!(v & authenticated)) return fail();
            encryption = true;
            if (!change(ctl, 1u << 31, true)) return abortLink();
            return expect(EncryptWait, 50);
        case EncryptWait:
            if (!read(status, v)) return abortLink();
            if (now() <= deadline && (v & encrypted)) { failCount = 0; return schedule(Encrypted, 500); }
            if (now() >= deadline) return fail();
            return schedule(EncryptWait, 1);
        case Encrypted: {
            unsigned rx;
            if (!read(status, v)) return abortLink();
            if (!(v & encrypted) || !rxStatus(rx)) return fail();
            return schedule(Encrypted, 500);
        }
        case Unsupported: return;
        }
    }
};
} // namespace HdmiHdcp

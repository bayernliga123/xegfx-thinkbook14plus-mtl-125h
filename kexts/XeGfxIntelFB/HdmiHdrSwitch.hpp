// HDR on the HDMI framebuffer: the metadata attribute, and the change between SDR and HDR. Part of intelfb.cpp, after Reserved.hpp.
#pragma once

// The attribute carries a kernel address with no length. Wire just the SDK record before taking driver locks.
static bool readHdrMetadata(uintptr_t address, IOFBHDRMetaDataV1 &m) {
    if ((intptr_t)address >= 0 || address > UINTPTR_MAX - sizeof(m) || address % alignof(IOFBHDRMetaDataV1)) return false;
    auto *md = IOMemoryDescriptor::withAddressRange(address, sizeof(m), kIODirectionOut, kernel_task);
    if (!md) return false;
    bool ok = md->prepare() == kIOReturnSuccess;
    if (ok) {
        ok = md->readBytes(0, &m, sizeof(m)) == sizeof(m);
        md->complete();
    }
    md->release();
    return ok;
}

IOReturn XeGfxHDMIFramebuffer::setHdrMetadata(uintptr_t value) {
    if (!fStateLock || !fHooksLock || !fPresentLock) return kIOReturnNotReady;
    IOLockLock(fStateLock);
    const bool shown = active() && fHdrShown;
    IOLockLock(fPresentLock);
    const uint64_t generation = fGate.generation;
    IOLockUnlock(fPresentLock);
    IOLockUnlock(fStateLock);
    if (!shown) return kIOReturnUnsupported;

    IOFBHDRMetaDataV1 m{};
    if (!readHdrMetadata(value, m)) return kIOReturnBadArgument;
    for (auto reserved : m.__reservedA) if (reserved) return kIOReturnBadArgument;
    const uint16_t xy[] = {m.displayPrimary_X0, m.displayPrimary_Y0, m.displayPrimary_X1, m.displayPrimary_Y1,
                           m.displayPrimary_X2, m.displayPrimary_Y2, m.displayPrimary_X, m.displayPrimary_Y};
    for (unsigned i = 0; i < 8; i += 2)
        if (xy[i] + xy[i + 1] > 50000) return kIOReturnBadArgument;
    if ((m.desiredLuminance_Max && m.desiredLuminance_Min > 10000u * m.desiredLuminance_Max) ||
        (m.desiredLightLevel_Max && m.desiredLightLevel_Avg > m.desiredLightLevel_Max)) return kIOReturnBadArgument;
    uint32_t packet[8];
    HdmiB::packDrmInfoFrame(xy, m.desiredLuminance_Max, m.desiredLuminance_Min,
                            m.desiredLightLevel_Max, m.desiredLightLevel_Avg, packet);

    IOLockLock(fHooksLock);
    auto *mgr = static_cast<HdmiB::HdmiManager *>(fHooks.ctx);
    if (mgr) ++fHooksInFlight;
    IOLockUnlock(fHooksLock);
    if (!mgr) return kIOReturnNotReady;
    IOLockLock(mgr->hwLock);
    IOLockLock(fPresentLock);
    const bool same = generation == fGate.generation && fGate.online && !fGate.modeSwitching;
    IOLockUnlock(fPresentLock);
    auto &engine = mgr->engine;
    IOReturn ret = kIOReturnNotReady;
    if (same && gRegs && !mgr->stopping && !mgr->quarantined && engine.hdrActive && !engine.hdrDirty && engine.waitBlank()) {
        const uint32_t ctl = xr(HdmiB::dipCtlB);
        if (ctl != ~0u && (ctl & HdmiB::dipDrmEnable)) {
            xw(HdmiB::dipCtlB, ctl & ~HdmiB::dipDrmEnable);
            HdmiB::writeDip(HdmiB::dipDrmDataB, packet);
            xw(HdmiB::dipCtlB, ctl);
            bool ok = xr(HdmiB::dipCtlB) == ctl;
            for (unsigned i = 0; i < 8; ++i) ok &= xr(HdmiB::dipDrmDataB + 4*i) == packet[i];
            if (ok) bcopy(packet, fHdrPacket, sizeof(packet));
            else engine.hdrDirty = true;
            ret = ok ? kIOReturnSuccess : kIOReturnError;
        }
    }
    IOLockUnlock(mgr->hwLock);
    IOLockLock(fHooksLock);
    if (!--fHooksInFlight) IOLockWakeup(fHooksLock, (event_t)&fHooksDrainEvent, true);
    IOLockUnlock(fHooksLock);
    return ret;
}

// The manager calls bindActiveSlots under hwLock before opening the present
// gate, including on relink, wake, replug and rollback to the old timing.
void XeGfxHDMIFramebuffer::restoreHdrLocked(const HdmiB::ModeTiming &mode) {
    IOLockLock(fHooksLock);
    auto *mgr = static_cast<HdmiB::HdmiManager *>(fHooks.ctx);
    IOLockUnlock(fHooksLock);
    if (!mgr) return;
    if (!mgr->sinkCaps.hdr10()) { showHdrLocked(false); return; }      // the wish stays for the next display that can
    const unsigned base = fHdrRequest & ~HdmiB::kHdrOffset;
    bool requested = base < fModeCount && !bcmp(&mode, &fModes[base], sizeof(mode));
    bool want = requested ? fHdrRequest >= HdmiB::kHdrOffset : fResumeHdr;
    fResumeHdr = want && mgr->engine.setHdr(true, mgr->sinkCaps, fHdrPacket[0] ? fHdrPacket : nullptr);
    if (!showHdrLocked(fResumeHdr)) {
        // The accelerator cannot submit 10-bit pixels without the property.
        (void)mgr->engine.setHdr(false, mgr->sinkCaps);
        fResumeHdr = false;
    }
    if (fResumeHdr) {
        // The link came up on a black buffer. The other one is black as well, or holds the picture that a relink keeps.
        (void)showSlot((xr(0x711acu) & ~0xfffu) == HdmiB::kExternalSlot0, mgr->engine.plane.curFrameMs);
        mgr->keepSourceLocked();
    }
}

// Called with a live manager reference from invokeModeSwitch, never with fStateLock held.
bool XeGfxHDMIFramebuffer::switchHdr(void *ctx, unsigned idx, const HdmiB::ModeTiming &target) {
    auto *mgr = static_cast<HdmiB::HdmiManager *>(ctx);
    const bool want = idx >= HdmiB::kHdrOffset;
    const unsigned base = idx & ~HdmiB::kHdrOffset;
    IOLockLock(mgr->hwLock);
    IOLockLock(fStateLock);
    bool valid = active() && !mgr->stopping && !mgr->quarantined && mgr->engine.isUp() &&
                 mgr->sm.state == HdmiB::LinkState::Connected && fHdrRequest == ~0u &&
                 base < fModeCount && (!want || fTwins) && gRegs;
    if (valid) {
        auto expected = fModes[base];
        if (want) expected.preferred = 0;
        valid = !bcmp(&target, &expected, sizeof(target));
    }
    const bool same = base == fCurModeIdx;
    const bool change = want != fHdrShown;
    if (valid && !same) fHdrRequest = idx;
    if (valid && same && !change) fResumeHdr = want;
    IOLockUnlock(fStateLock);
    if (valid && same && change) {
        valid = beginModeSwitchDrain();
        if (valid) {
            // The newest picture, whose flip may still be on its way, fits the old curve only. Black fits both: it goes on first
            // and stays until macOS sends a frame. If the format is the old one in the end, the picture comes back. A surface of
            // WindowServer is copied first; if it cannot be, nothing changes.
            auto &engine = mgr->engine;
            const uint32_t surf = xr(0x7119cu) & ~0xfffu;
            const unsigned last = surf == HdmiB::kExternalSlot1, ms = engine.plane.curFrameMs;
            const bool own = last || surf == HdmiB::kExternalSlot0;
            const bool kept = own || HdmiB::gDirect.copyFront(mgr->surface.slots[0].map, HdmiB::modeStride(target.hActive) * target.vActive);
            valid = kept && (!own || showSlot(last, ms)) && clearSlot(1u - last) && showSlot(1u - last, ms) && engine.setHdr(want, mgr->sinkCaps);
            IOLockLock(fStateLock);
            fResumeHdr = engine.hdrActive && !engine.hdrDirty;
            if (!showHdrLocked(fResumeHdr)) {
                (void)engine.setHdr(false, mgr->sinkCaps);
                fResumeHdr = valid = false;
            }
            IOLockUnlock(fStateLock);
            if (kept && !valid && !engine.hdrDirty && engine.hdrActive != want) (void)showSlot(last, ms);
            mgr->keepSourceLocked();
        }
        cancelModeSwitch(mgr->engine.isAudioReady());
    }
    IOLockUnlock(mgr->hwLock);
    bool ok = valid && (same || mgr->handleModeSwitch(idx, target));
    IOLockLock(fStateLock);
    if (valid && !same) {
        fHdrRequest = ~0u;
        ok = ok && active() && fCurModeIdx == base && fHdrShown == want;
    }
    if (ok) fHdrTold = want;
    if (active()) checkHdrLocked();      // also after a success: the monitor may have changed the display since hwLock was free
    IOLockUnlock(fStateLock);
    return ok;
}

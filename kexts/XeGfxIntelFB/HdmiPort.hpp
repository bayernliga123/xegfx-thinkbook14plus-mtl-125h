// HdmiPort.hpp -- what the firmware's VBT says about HDMI on port B: block 2, i915's child_device_config
// (intel_bios.c, intel_vbt_defs.h). Freestanding, no IOKit, reads only inside [v, v + n); the same walk as
// XifbRestart::vbtPort (PanelRestart.hpp). As in i915 (intel_ddi_init, port_in_use) the first external child of port B
// decides. An internal panel listed there first is passed over: firmware tables name board variants, no panel answers, and
// i915 frees the port for the next child. A panel that is really lit there is refused later (DDI B not idle).
#pragma once
#include <stddef.h>
#include <stdint.h>

namespace XifbHdmi {

// nullptr: port B carries HDMI the way HdmiB.hpp drives it; limitKhz = the child's TMDS limit (0: none given).
// Otherwise a short reason; limitKhz is 0 then.
static inline const char *port(const uint8_t *v, size_t n, unsigned &limitKhz)
{
    auto w = [](const uint8_t *s) -> unsigned { return s[0] | s[1] << 8; };
    limitKhz = 0;
    if (!v || n < 48 || v[0] != '$' || v[1] != 'V' || v[2] != 'B' || v[3] != 'T') return "no VBT";
    if (w(v + 24) > n) return "VBT is cut";
    n = w(v + 24);
    const size_t off = w(v + 28) | (size_t)w(v + 30) << 16;
    if (off < 48 || off > n || n - off < 22) return "the BDB header is cut";
    const uint8_t *b = v + off;
    const unsigned ver = w(b + 16);
    if (ver < 155) return "no DDI port definitions before BDB 155";
    const size_t end = w(b + 20);
    if (end > n - off || w(b + 18) < 22 || w(b + 18) > end) return "invalid BDB size";
    for (size_t i = w(b + 18); i + 3 <= end;) {
        size_t len = w(b + i + 1);
        if (b[i] == 53 && i + 8 <= end && b[i + 3] >= 3) len = w(b + i + 4) | (size_t)w(b + i + 6) << 16;
        if (len > end - i - 3) return "a block is cut";
        if (b[i] != 2) { i += 3 + len; continue; }
        const unsigned size = len >= 5 ? b[i + 7] : 0;
        if (size < 33) return "child devices too small"; // i915 LEGACY_CHILD_DEVICE_CONFIG_SIZE
        const char *why = "no child on port B";
        for (size_t at = 5; at + size <= len; at += size) {
            const uint8_t *c = b + i + 3 + at;
            const unsigned type = w(c + 2);
            if (!type || (c[16] != 1 && c[16] != 7)) continue;          // i915 skips an empty child; 1 HDMI-B, 7 DP-B
            if (type & 1u << 12) { why = "port B is an internal connector"; continue; }
            if (!(type & 1u << 4)) return "the first external child of port B has no TMDS";
            if (type & 1u << 11) return "port B is DVI, not HDMI";
            if (c[19] != 2) return "port B's DDC is not GMBUS pin 2";
            if (ver >= 184 && (c[23] & 1u << 1)) return "lane_reversal is set";
            if (ver >= 192 && (c[23] & 1u << 2)) return "lspcon is set";
            if (ver >= 196 && (c[23] & 1u << 4)) return "hpd_invert is set";
            // i915 zero-fills short children and ignores TC flags on dedicated external ports.
            const unsigned tc = size >= 34 ? c[33] : 0;
            if (ver >= 264 && !(tc & 4) && (tc & 8)) return "dyn_port_over_tc is set";
            const bool dedicated = ver >= 264 && (tc & 4);
            if (!dedicated && ver >= 195 && (tc & 1)) return "dp_usb_type_c is set";
            if (!dedicated && ver >= 209 && (tc & 2)) return "tbt is set";
            if (ver >= 204) {
                // Codes 3..5 documented from 249, decoded from 204 by intel_bios_hdmi_max_tmds_clock.
                static const unsigned rate[8] = {0, 297000, 165000, 594000, 340000, 300000, 0, 0};
                limitKhz = rate[c[7] >> 5];                            // hdmi_max_data_rate, above hdmi_level_shifter_value
            }
            return nullptr;
        }
        return why;
    }
    return "no block 2";
}

} // namespace XifbHdmi

#pragma once

/* Display 14: PanelRate writes VTOTAL and matching fixed VRR VMAX as lines - 1. */
#define XF_VTOTAL_MASK 0x3fffu

static inline unsigned xf_checked_vtotal(unsigned vh, unsigned vt)
{
    return vt >= vh && vt <= XF_VTOTAL_MASK + 1u ? vt : vh + 72u;
}

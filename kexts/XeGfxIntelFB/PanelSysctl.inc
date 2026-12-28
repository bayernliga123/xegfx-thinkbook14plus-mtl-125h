// PanelSysctl.inc -- debug.xeintelfb_panel_hz: reads the running rate; written (root) it tries another EDID rate for 8 s.
// debug.xeintelfb_panel_keep: 1 after a trial that went well stores that for this panel, 0 forgets it; reads 2 while a
// trial runs, 1 when one has ended well and can be kept, else 0.
static int xifbSysHz SYSCTL_HANDLER_ARGS
{
    XeGfxIntelFramebuffer *f = XeGfxIntelFramebuffer::sPanel;
    int v = f ? f->panelHz() : 0;
    const int e = sysctl_handle_int(oidp, &v, 0, req);
    if (e || !req->newptr) return e;
    return f ? f->trial(v) : ENXIO;
}
static int xifbSysKeep SYSCTL_HANDLER_ARGS
{
    XeGfxIntelFramebuffer *f = XeGfxIntelFramebuffer::sPanel;
    int v = !f ? 0 : f->trialRuns() ? 2 : f->trialDone();
    const int e = sysctl_handle_int(oidp, &v, 0, req);
    if (e || !req->newptr) return e;
    return !f ? ENXIO : v == 0 || v == 1 ? f->trialKeep(v == 1) : EINVAL;
}
// debug.xeintelfb_panel_restart: written (root) 1 restarts the panel's link at the rate its best mode needs and shows that for
// 8 s, 2 does so even when the best mode runs already, 3 only checks, 0 goes back now. Reads LinkState; never waits.
static int xifbSysLink SYSCTL_HANDLER_ARGS
{
    XeGfxIntelFramebuffer *f = XeGfxIntelFramebuffer::sPanel;
    int v = f ? f->fLinkState : 0;
    const int e = sysctl_handle_int(oidp, &v, 0, req);
    if (e || !req->newptr) return e;
    return f ? f->linkCommand(v) : ENXIO;
}
SYSCTL_PROC(_debug, OID_AUTO, xeintelfb_panel_restart, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, nullptr, 0, xifbSysLink, "I",
            "0: firmware's picture, 1: new picture for 8 s, 2: dark, being tried again, 3: working, 4: the new picture stays; written by root: 1 or 2 try, 3 check, 0 back");
SYSCTL_PROC(_debug, OID_AUTO, xeintelfb_panel_hz, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, nullptr, 0, xifbSysHz, "I",
            "refresh rate of the built-in panel; written by root: try this one for 8 s");
SYSCTL_PROC(_debug, OID_AUTO, xeintelfb_panel_keep, CTLTYPE_INT | CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_KERN, nullptr, 0, xifbSysKeep, "I",
            "1: the trial showed a good picture, offer the rates from the next start on; 0: forget it");
void XeGfxIntelFramebuffer::panelSysctls(bool on)
{
    static bool is;
    if (on == is) return;
    is = on;
    if (on) { sysctl_register_oid(&sysctl__debug_xeintelfb_panel_hz); sysctl_register_oid(&sysctl__debug_xeintelfb_panel_keep); sysctl_register_oid(&sysctl__debug_xeintelfb_panel_restart); }
    else { sysctl_unregister_oid(&sysctl__debug_xeintelfb_panel_hz); sysctl_unregister_oid(&sysctl__debug_xeintelfb_panel_keep); sysctl_unregister_oid(&sysctl__debug_xeintelfb_panel_restart); }
}

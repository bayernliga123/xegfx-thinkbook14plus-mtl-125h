// Included after the driver's SPIR-V builder. The original texel may also feed linear stores.
static void nvmtl_srgb_texel(nvtc *c, uint32_t texel, uint32_t result, uint32_t enabled, bool decode)
{
    const uint32_t f = c->t_vec[NVT_F][1];
    uint32_t rgb[3];
    for (unsigned k = 0; k < 3; k++) {
        uint32_t x = nvt_ex(c, f, texel, k), v = x, lo, hi;
        if (decode) {
            lo = nvt_op2(c, 136, f, v, nvt_kf(c, 12.92f));
            hi = nvt_op2(c, 129, f, v, nvt_kf(c, .055f));
            hi = nvt_op2(c, 136, f, hi, nvt_kf(c, 1.055f));
            hi = nvt_ext2(c, f, 26, hi, nvt_kf(c, 2.4f));
        } else {
            // Ordered > rejects NaN as well as negative values.
            uint32_t zero = nvt_kf(c, 0);
            v = nvt_sel(c, f, nvt_op2(c, 186, c->t_bool, x, zero), x, zero);
            v = nvt_ext2(c, f, 37, v, nvt_kf(c, 1)); // FMin
            lo = nvt_op2(c, 133, f, v, nvt_kf(c, 12.92f));
            hi = nvt_ext2(c, f, 26, v, nvt_kf(c, 1.f / 2.4f)); // Pow
            hi = nvt_op2(c, 131, f, nvt_op2(c, 133, f, hi, nvt_kf(c, 1.055f)), nvt_kf(c, .055f));
        }
        uint32_t threshold = nvt_kf(c, decode ? .04045f : .0031308f);
        rgb[k] = nvt_sel(c, f, nvt_op2(c, 188, c->t_bool, v, threshold), lo, hi);
        if (enabled) rgb[k] = nvt_sel(c, f, enabled, rgb[k], x);
    }
    uint32_t alpha = nvt_ex(c, f, texel, 3);
    NVT(&c->fn, 80, c->t_vec[NVT_F][4], result, rgb[0], rgb[1], rgb[2], alpha);
}

// Element zero and ordinary array elements use their own slots. Level runs remap the others.
static int nvmtl_srgb_element(const uint64_t slots[2], const nvk_level_run *runs, uint32_t j)
{
    if (j >= 128) return 0;
    for (unsigned k = 0; j && k < NVK_LEVEL_RUNS && runs[k].count; k++) {
        uint32_t offset = j - runs[k].first;
        if (offset < runs[k].count * NVK_LEVEL_VIEWS) {
            j = runs[k].tex + offset / NVK_LEVEL_VIEWS;
            break;
        }
    }
    return (slots[j >> 6] >> (j & 63)) & 1;
}

static uint32_t *nvmtl_srgb_spirv(const uint32_t *w, size_t n, const uint64_t slots[2], size_t *outn)
{
    *outn = 0;
    if (!w || n < 5 || w[0] != 0x07230203 || !w[3] || w[3] >= (1u << 22)) return NULL;
    const uint32_t bound = w[3];
    typedef struct { uint32_t binding, index, type, value, bits, len; bool set0, variable, constant; } info;   // bits: of an integer type; len: of an array
    info *ids = calloc(bound, sizeof *ids);
    if (!ids) return NULL;
    nvtc c = { .id = bound };
    nvk_pipeline marks = {0};
    size_t functions = 0;
    for (size_t i = 5; i < n; ) {
        const uint32_t *p = w+i;
        uint32_t wc = p[0] >> 16, op = p[0] & 65535;
        if (!wc || wc > n-i) { free(ids); return NULL; }
        if (op == 54 && !functions) functions = i;
        if (op == 11 && wc == 6 && !memcmp(p+2, "GLSL.std.450", 13)) c.glsl = p[1];
        if (wc >= 2 && p[1] < bound) {
            if (op == 20) c.t_bool = p[1];
            if (op == 21 && wc == 4) { ids[p[1]].bits = p[2]; if (p[2] == 32 && !p[3]) c.t_vec[NVT_U][1] = p[1]; }
            if (op == 22 && wc == 3 && p[2] == 32) c.t_vec[NVT_F][1] = p[1];
            if (op == 23 && wc == 4 && p[2] == c.t_vec[NVT_F][1] && p[3] == 4) c.t_vec[NVT_F][4] = p[1];
            if (op == 71 && wc == 4) {
                if (p[2] == 34) ids[p[1]].set0 = p[3] == 0;
                if (p[2] == 33) ids[p[1]].binding = p[3];
            }
        }
        // the length goes from the array type through the pointer type to the variable
        if (op == 28 && wc == 4 && p[1] < bound && p[3] < bound) ids[p[1]].len = ids[p[3]].value;
        if (op == 32 && wc == 4 && p[1] < bound && p[3] < bound) ids[p[1]].len = ids[p[3]].len;
        if (op == 59 && wc >= 4 && p[1] < bound && p[2] < bound && p[3] == 0) { ids[p[2]].variable = true; ids[p[2]].len = ids[p[1]].len; }
        if (wc >= 3 && p[1] < bound && p[2] < bound &&
            (ids[p[1]].bits || p[1] == c.t_vec[NVT_F][4])) {
            ids[p[2]].type = p[1];
            if (op == 43 && (wc == 4 || wc == 5)) { ids[p[2]].constant = true; ids[p[2]].value = wc == 5 && p[4] ? 128 : p[3]; }
        }
        i += wc;
    }
    nvmtl_spirv_stage_marks(w, n*4, &marks, 0);
    if (!c.t_bool) { c.t_bool = nvt_id(&c); NVT(&c.glob, 20, c.t_bool); }
    int changed = 0;
    for (size_t i = 5; i < n; ) {
        const uint32_t *p = w+i;
        uint32_t wc = p[0] >> 16, op = p[0] & 65535, replacement = 0;
        if (op == 14 && !c.glsl) {
            c.glsl = nvt_id(&c);
            nvt_str(&c.caps, 11, &c.glsl, 1, "GLSL.std.450", NULL, 0);
        }
        // OpAccessChain / OpInBoundsAccessChain, OpLoad and OpCopyObject.
        if ((op == 61 || op == 83 || op == 65 || op == 66) && wc >= 4 && p[2] < bound && p[3] < bound) {
            info src = ids[p[3]];
            if (src.variable && src.set0 && src.binding >= 480 && src.binding < 608) {
                if (op == 65 || op == 66) {
                    if (wc != 5 || !p[4] || p[4] >= bound) { c.err = 1; break; }
                    src.index = p[4];
                }
                ids[p[2]] = src;
            }
        }
        const bool read = op == 98;
        uint32_t enabled = 0;
        if ((read && wc >= 5) || (op == 99 && wc >= 4)) {
            uint32_t image_id = p[read ? 3 : 1];
            if (image_id >= bound) { c.err = 1; break; }
            info image = ids[image_id];
            if (image.variable && image.set0 && image.binding >= 480 && image.binding < 608) {
                uint32_t j = image.binding - 480;
                info index = ids[image.index];
                int selected = (slots[j >> 6] >> (j & 63)) & 1;
                if (image.index && index.constant)
                    selected = nvmtl_srgb_element(slots, marks.levels[0], j + index.value);
                else if (image.index) {
                    if (!index.type) { c.err = 1; break; }
                    uint32_t at = image.index, type = index.type;
                    if (ids[type].bits != 32) {   // an index loaded from a buffer is widened to 64 bits by the translator
                        if (!c.t_vec[NVT_U][1]) { c.t_vec[NVT_U][1] = nvt_id(&c); NVT(&c.glob, 21, c.t_vec[NVT_U][1], 32, 0); }
                        type = c.t_vec[NVT_U][1]; at = nvt_op1(&c, 113, type, at);
                    }
                    for (uint32_t k = j; k < 128 && (!image.len || k - j < image.len); k++) if (nvmtl_srgb_element(slots, marks.levels[0], k)) {
                        uint32_t match = nvt_op2(&c, 170, c.t_bool, at, nvt_k2(&c, type, k-j, 0, 0));
                        enabled = enabled ? nvt_op2(&c, 166, c.t_bool, enabled, match) : match;
                    }
                    selected = enabled != 0;
                }
                if (selected) {
                    // The first pass recorded the original read result's type for subsequent stores.
                    uint32_t texel = p[read ? 2 : 3];
                    if (!functions || i < functions || !c.t_vec[NVT_F][4] || texel >= bound ||
                        ids[texel].type != c.t_vec[NVT_F][4]) { c.err = 1; break; }
                    replacement = nvt_id(&c);
                    changed = 1;
                    if (!read) nvmtl_srgb_texel(&c, texel, replacement, enabled, false);
                }
            }
        }
        for (uint32_t k = 0; k < wc; k++)
            nvt_put(i < functions ? &c.caps : &c.fn, replacement && k == (read ? 2 : 3) ? replacement : p[k]);
        if (read && replacement) nvmtl_srgb_texel(&c, replacement, p[2], enabled, true);
        i += wc;
    }
    free(ids);
    if (!changed || !c.glsl || c.id >= (1u << 22)) c.err = 1;
    uint32_t *out = nvt_link(&c, outn);
    if (out) { out[1] = w[1]; out[2] = w[2]; }
    return out;
}

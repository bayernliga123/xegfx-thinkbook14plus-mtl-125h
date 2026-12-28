//! GPU-side indirect command buffer encoding: `air.*_render_command` and `air.*_compute_command` become plain stores
//! into the command's record.
//!
//! The command buffer a shader holds is the address of its record array (the plugin hands that address out as the
//! buffer's resource id). The record of command `i` starts at `base + i * RECORD_BYTES`; the layout below is the
//! contract with the plugin's executor (plugin/nvmtl_icb_record.h repeats it and both sides test the same table).
//!
//! An encoder intrinsic that is not known here stays as it was and is refused by the translator, by name.

use super::air_text::{call_arguments, split_args, LineBuffer};

pub(crate) const RECORD_BYTES: u64 = 1472;
pub(crate) const OFF_FLAGS: u64 = 0;
pub(crate) const OFF_TYPE: u64 = 4;
pub(crate) const OFF_COUNT: u64 = 8;
pub(crate) const OFF_INSTANCES: u64 = 12;
pub(crate) const OFF_START: u64 = 16;
pub(crate) const OFF_BASE_INSTANCE: u64 = 20;
pub(crate) const OFF_BASE_VERTEX: u64 = 24;
pub(crate) const OFF_KIND: u64 = 28;
pub(crate) const OFF_PSO: u64 = 32;
pub(crate) const OFF_INDEX: u64 = 40;
pub(crate) const OFF_GRID: u64 = 48;
pub(crate) const OFF_STATE: u64 = 60;
pub(crate) const OFF_THREADGROUP: u64 = 64;
pub(crate) const OFF_PATCH_POINTS: u64 = 76;
pub(crate) const OFF_BUFFERS: u64 = 80;
pub(crate) const OFF_FRAGMENT_BUFFERS: u64 = 328;
pub(crate) const OFF_OBJECT_BUFFERS: u64 = 576;
pub(crate) const OFF_MESH_BUFFERS: u64 = 824;
pub(crate) const OFF_STRIDES: u64 = 1072;
pub(crate) const OFF_THREADGROUP_MEMORY: u64 = 1196;
pub(crate) const OFF_SET_BUFFERS: u64 = 1320;
pub(crate) const OFF_SET_FRAGMENT_BUFFERS: u64 = 1324;
pub(crate) const OFF_SET_OBJECT_BUFFERS: u64 = 1328;
pub(crate) const OFF_SET_MESH_BUFFERS: u64 = 1332;
pub(crate) const OFF_SET_THREADGROUP_MEMORY: u64 = 1336;
pub(crate) const OFF_BARRIER: u64 = 1340;
pub(crate) const OFF_OBJECT_THREADGROUP: u64 = 1344;
pub(crate) const OFF_TESS_STRIDE: u64 = 1356;
pub(crate) const OFF_PATCH_INDEX: u64 = 1360;
pub(crate) const OFF_TESS_FACTORS: u64 = 1368;
pub(crate) const OFF_DEPTH_STENCIL: u64 = 1376;
pub(crate) const OFF_CULL: u64 = 1384;
pub(crate) const OFF_WINDING: u64 = 1388;
pub(crate) const OFF_FILL: u64 = 1392;
pub(crate) const OFF_CLIP: u64 = 1396;
pub(crate) const OFF_DEPTH_BIAS: u64 = 1400;
pub(crate) const OFF_REGION: u64 = 1412;
pub(crate) const OFF_IMAGEBLOCK: u64 = 1436;
/// Buffer slots per table; the strides and the threadgroup memory lengths have as many.
pub(crate) const BUFFER_SLOTS: u64 = 31;
pub(crate) const FLAG_ARMED: u32 = 1;
pub(crate) const FLAG_COMPUTE: u32 = 2;
pub(crate) const FLAG_INDEXED: u32 = 4;
pub(crate) const FLAG_INDEX32: u32 = 8;
/// The grid counts threads, not threadgroups.
pub(crate) const FLAG_THREADS: u32 = 16;
pub(crate) const KIND_PRIMITIVES: u32 = 0;
pub(crate) const KIND_PATCHES: u32 = 1;
pub(crate) const KIND_MESH: u32 = 2;
pub(crate) const KIND_MESH_THREADS: u32 = 3;
pub(crate) const STATE_CULL: u32 = 1;
pub(crate) const STATE_WINDING: u32 = 2;
pub(crate) const STATE_FILL: u32 = 4;
pub(crate) const STATE_CLIP: u32 = 8;
pub(crate) const STATE_DEPTH_BIAS: u32 = 16;
pub(crate) const STATE_REGION: u32 = 32;
pub(crate) const STATE_IMAGEBLOCK: u32 = 64;

fn is_encoder_call(trimmed: &str) -> bool {
    trimmed.contains("call ") && (trimmed.contains("_render_command") || trimmed.contains("_compute_command"))
}

fn callee(trimmed: &str) -> Option<&str> {
    let at = trimmed.find('@')?;
    let rest = &trimmed[at + 1..];
    Some(&rest[..rest.find('(')?])
}

/// the value of an argument ("ptr addrspace(1) %6" -> "%6"; "<3 x i32> <i32 4, i32 1, i32 1>" -> the vector constant)
fn value_of(arg: &str) -> &str {
    let a = arg.trim();
    if a.starts_with('<') {
        let ty_end = a.find('>').map(|i| i + 1).unwrap_or(0);
        return a[ty_end..].trim();
    }
    a.rsplit(' ').next().unwrap_or("")
}
fn type_of(arg: &str) -> &str {
    let a = arg.trim();
    if a.starts_with('<') {
        return &a[..a.find('>').map(|i| i + 1).unwrap_or(0)];
    }
    // "ptr addrspace(1) nocapture readonly %cb": the parameter attributes are no part of the type
    match a.strip_prefix("ptr addrspace(").and_then(|r| r.find(')')) {
        Some(end) => &a[.."ptr addrspace(".len() + end + 1],
        None => a.split(' ').next().unwrap_or(""),
    }
}

struct Emit<'a> {
    out: &'a mut LineBuffer,
    indent: &'a str,
    n: usize,
    k: usize,
}
impl Emit<'_> {
    fn name(&mut self) -> String {
        self.k += 1;
        format!("%icbenc{}.{}", self.n, self.k)
    }
    fn line(&mut self, s: String) {
        self.out.push_fmt(format_args!("{}{}", self.indent, s));
    }
    /// the record address of command `idx` of the buffer `cb`
    fn record(&mut self, cb: &str, idx: &str) -> String {
        let (wide, off, rec) = (self.name(), self.name(), self.name());
        self.line(format!("{wide} = zext i32 {idx} to i64"));
        self.line(format!("{off} = mul i64 {wide}, {RECORD_BYTES}"));
        self.line(format!("{rec} = getelementptr i8, ptr addrspace(1) {cb}, i64 {off}"));
        rec
    }
    fn at(&mut self, rec: &str, off: &str) -> String {
        let p = self.name();
        self.line(format!("{p} = getelementptr i8, ptr addrspace(1) {rec}, i64 {off}"));
        p
    }
    fn store32(&mut self, rec: &str, off: u64, value: &str) {
        let p = self.at(rec, &off.to_string());
        self.line(format!("store i32 {value}, ptr addrspace(1) {p}, align 4"));
    }
    fn store64(&mut self, rec: &str, off: u64, value: &str) {
        let p = self.at(rec, &off.to_string());
        self.line(format!("store i64 {value}, ptr addrspace(1) {p}, align 8"));
    }
    fn address(&mut self, arg: &str) -> String {
        let a = self.name();
        self.line(format!("{a} = ptrtoint {} {} to i64", type_of(arg), value_of(arg)));
        a
    }
    /// `slot * width + base` in the record, for a slot that is a runtime value
    fn slot_place(&mut self, rec: &str, base: u64, slot: &str, width: u64) -> String {
        let (wide, ix, off, sum) = (self.name(), self.name(), self.name(), self.name());
        self.line(format!("{wide} = zext i32 {slot} to i64"));
        self.line(format!("{ix} = urem i64 {wide}, {BUFFER_SLOTS}"));
        self.line(format!("{off} = mul i64 {ix}, {width}"));
        self.line(format!("{sum} = add i64 {off}, {base}"));
        self.at(rec, &sum)
    }
    /// ors `bits` into the word at `off`; one thread encodes a command, so this needs no atomic
    fn or32(&mut self, rec: &str, off: u64, bits: &str) {
        let p = self.at(rec, &off.to_string());
        let (old, new) = (self.name(), self.name());
        self.line(format!("{old} = load i32, ptr addrspace(1) {p}, align 4"));
        self.line(format!("{new} = or i32 {old}, {bits}"));
        self.line(format!("store i32 {new}, ptr addrspace(1) {p}, align 4"));
    }
    fn mark_slot(&mut self, rec: &str, set: u64, slot: &str) {
        let (ix, bit) = (self.name(), self.name());
        self.line(format!("{ix} = urem i32 {slot}, {BUFFER_SLOTS}"));
        self.line(format!("{bit} = shl i32 1, {ix}"));
        self.or32(rec, set, &bit);
    }
    fn store_buffer(&mut self, rec: &str, table: u64, set: u64, slot: &str, buffer: &str) {
        let addr = self.address(buffer);
        let p = self.slot_place(rec, table, slot, 8);
        self.line(format!("store i64 {addr}, ptr addrspace(1) {p}, align 8"));
        self.mark_slot(rec, set, slot);
    }
    fn store_slot32(&mut self, rec: &str, table: u64, slot: &str, value: &str) {
        let p = self.slot_place(rec, table, slot, 4);
        self.line(format!("store i32 {value}, ptr addrspace(1) {p}, align 4"));
    }
    fn store_state(&mut self, rec: &str, off: u64, value: &str, bit: u32) {
        self.store32(rec, off, value);
        self.or32(rec, OFF_STATE, &bit.to_string());
    }
    fn store_lanes(&mut self, rec: &str, off: u64, vec: &str) {
        for k in 0..3u32 {
            let l = self.lane(vec, k);
            self.store32(rec, off + 4 * k as u64, &l);
        }
    }
    fn arm(&mut self, rec: &str, kind: u32, flags: u32) {
        self.store32(rec, OFF_KIND, &kind.to_string());
        self.store32(rec, OFF_FLAGS, &(FLAG_ARMED | flags).to_string());
    }
    fn lane(&mut self, vec: &str, k: u32) -> String {
        let v = self.name();
        self.line(format!("{v} = extractelement <3 x i32> {vec}, i32 {k}"));
        v
    }
}

/// Lowers every supported encoder call; returns None when there is nothing to do.
pub(crate) fn lower_command_encoders(san_ll: &str) -> std::borrow::Cow<'_, str> {
    if !san_ll.contains("_command") || !san_ll.lines().any(|l| is_encoder_call(l.trim_start())) {
        return std::borrow::Cow::Borrowed(san_ll);
    }
    let mut out = LineBuffer::with_capacity(san_ll.len() + san_ll.len() / 2);
    let mut n = 0usize;
    for line in san_ll.lines() {
        let trimmed = line.trim_start();
        let indent = &line[..line.len() - trimmed.len()];
        if !is_encoder_call(trimmed) {
            out.push(line);
            continue;
        }
        let (Some(name), Some(args)) = (callee(trimmed), call_arguments(trimmed)) else {
            out.push(line);
            continue;
        };
        let a = split_args(args);
        let v = |i: usize| a.get(i).map(|s| value_of(s).to_string());
        n += 1;
        let mut e = Emit { out: &mut out, indent, n, k: 0 };
        let (Some(cb), Some(idx)) = (v(0), v(1)) else {
            e.out.push(line);
            continue;
        };
        let base = name.split('.').take(2).collect::<Vec<_>>().join(".");
        match (base.as_str(), a.len()) {
            ("air.set_pipeline_state_render_command", 3) | ("air.set_pipeline_state_compute_command", 3) => {
                let rec = e.record(&cb, &idx);
                let p = e.address(&a[2]);
                e.store64(&rec, OFF_PSO, &p);
            }
            ("air.set_vertex_buffer_render_command", 5) | ("air.set_kernel_buffer_compute_command", 5) => {
                let rec = e.record(&cb, &idx);
                let slot = v(4).unwrap();
                e.store_buffer(&rec, OFF_BUFFERS, OFF_SET_BUFFERS, &slot, &a[2]);
                let stride = e.name();   // -1: the call names none
                e.line(format!("{stride} = trunc i64 {} to i32", value_of(&a[3])));
                e.store_slot32(&rec, OFF_STRIDES, &slot, &stride);
            }
            ("air.set_fragment_buffer_render_command", 4)
            | ("air.set_object_buffer_render_command", 4)
            | ("air.set_mesh_buffer_render_command", 4) => {
                let rec = e.record(&cb, &idx);
                let (table, set) = match base.as_str() {
                    "air.set_fragment_buffer_render_command" => (OFF_FRAGMENT_BUFFERS, OFF_SET_FRAGMENT_BUFFERS),
                    "air.set_object_buffer_render_command" => (OFF_OBJECT_BUFFERS, OFF_SET_OBJECT_BUFFERS),
                    _ => (OFF_MESH_BUFFERS, OFF_SET_MESH_BUFFERS),
                };
                e.store_buffer(&rec, table, set, &v(3).unwrap(), &a[2]);
            }
            ("air.set_threadgroup_memory_length_compute_command", 4)
            | ("air.set_object_threadgroup_memory_length_render_command", 4) => {
                let rec = e.record(&cb, &idx);
                let slot = v(3).unwrap();
                e.store_slot32(&rec, OFF_THREADGROUP_MEMORY, &slot, &v(2).unwrap());
                e.mark_slot(&rec, OFF_SET_THREADGROUP_MEMORY, &slot);
            }
            ("air.draw_primitives_render_command", 7) => {
                let rec = e.record(&cb, &idx);
                for (k, off) in [(2, OFF_TYPE), (3, OFF_START), (4, OFF_COUNT), (5, OFF_INSTANCES), (6, OFF_BASE_INSTANCE)] {
                    e.store32(&rec, off, &v(k).unwrap());
                }
                e.arm(&rec, KIND_PRIMITIVES, 0);
            }
            ("air.draw_indexed_primitives_render_command", 8) => {
                let rec = e.record(&cb, &idx);
                let ib = e.address(&a[4]);
                e.store64(&rec, OFF_INDEX, &ib);
                for (k, off) in [(2, OFF_TYPE), (3, OFF_COUNT), (5, OFF_INSTANCES), (6, OFF_BASE_VERTEX), (7, OFF_BASE_INSTANCE)] {
                    e.store32(&rec, off, &v(k).unwrap());
                }
                e.arm(&rec, KIND_PRIMITIVES, FLAG_INDEXED | if name.ends_with("i32") { FLAG_INDEX32 } else { 0 });
            }
            // the last argument is a scale of the factors that the language has no way to set
            ("air.draw_patches_render_command", 11) | ("air.draw_indexed_patches_render_command", 12)
                if a.last().is_some_and(|s| value_of(s) == "1.000000e+00") =>
            {
                let indexed = a.len() == 12;
                let rec = e.record(&cb, &idx);
                let patch_index = e.address(&a[5]);
                e.store64(&rec, OFF_PATCH_INDEX, &patch_index);
                if indexed {
                    let points = e.address(&a[6]);
                    e.store64(&rec, OFF_INDEX, &points);
                }
                let n = 6 + indexed as usize;
                let factors = e.address(&a[n + 2]);
                e.store64(&rec, OFF_TESS_FACTORS, &factors);
                for (k, off) in [
                    (2, OFF_PATCH_POINTS), (3, OFF_START), (4, OFF_COUNT), (n, OFF_INSTANCES), (n + 1, OFF_BASE_INSTANCE),
                    (n + 3, OFF_TESS_STRIDE),
                ] {
                    e.store32(&rec, off, &v(k).unwrap());
                }
                e.arm(&rec, KIND_PATCHES, if indexed { FLAG_INDEXED } else { 0 });
            }
            ("air.draw_mesh_threadgroups_render_command", 5) | ("air.draw_mesh_threads_render_command", 5) => {
                let rec = e.record(&cb, &idx);
                for (k, off) in [(2, OFF_GRID), (3, OFF_OBJECT_THREADGROUP), (4, OFF_THREADGROUP)] {
                    e.store_lanes(&rec, off, value_of(&a[k]));
                }
                let kind = if base.contains("threads_") { KIND_MESH_THREADS } else { KIND_MESH };
                e.arm(&rec, kind, 0);
            }
            ("air.concurrent_dispatch_threadgroups_compute_command", 4) | ("air.concurrent_dispatch_threads_compute_command", 4) => {
                let rec = e.record(&cb, &idx);
                e.store_lanes(&rec, OFF_GRID, value_of(&a[2]));
                e.store_lanes(&rec, OFF_THREADGROUP, value_of(&a[3]));
                let threads = if base.contains("threads_") { FLAG_THREADS } else { 0 };
                e.arm(&rec, KIND_PRIMITIVES, FLAG_COMPUTE | threads);
            }
            ("air.set_stage_in_region_compute_command", 4) => {
                let rec = e.record(&cb, &idx);
                e.store_lanes(&rec, OFF_REGION, value_of(&a[2]));
                e.store_lanes(&rec, OFF_REGION + 12, value_of(&a[3]));
                e.or32(&rec, OFF_STATE, &STATE_REGION.to_string());
            }
            ("air.set_imageblock_size_compute_command", 3) => {
                let rec = e.record(&cb, &idx);
                for k in 0..2u32 {
                    let (lane, wide) = (e.name(), e.name());
                    e.line(format!("{lane} = extractelement <2 x i16> {}, i32 {k}", value_of(&a[2])));
                    e.line(format!("{wide} = zext i16 {lane} to i32"));
                    e.store32(&rec, OFF_IMAGEBLOCK + 4 * k as u64, &wide);
                }
                e.or32(&rec, OFF_STATE, &STATE_IMAGEBLOCK.to_string());
            }
            ("air.set_cull_mode_render_command", 3) => {
                let rec = e.record(&cb, &idx);
                e.store_state(&rec, OFF_CULL, &v(2).unwrap(), STATE_CULL);
            }
            ("air.set_front_facing_winding_render_command", 3) => {
                let rec = e.record(&cb, &idx);
                e.store_state(&rec, OFF_WINDING, &v(2).unwrap(), STATE_WINDING);
            }
            ("air.set_triangle_fill_mode_render_command", 3) => {
                let rec = e.record(&cb, &idx);
                e.store_state(&rec, OFF_FILL, &v(2).unwrap(), STATE_FILL);
            }
            ("air.set_depth_clip_mode_render_command", 3) => {
                let rec = e.record(&cb, &idx);
                e.store_state(&rec, OFF_CLIP, &v(2).unwrap(), STATE_CLIP);
            }
            ("air.set_depth_bias_render_command", 5) => {
                let rec = e.record(&cb, &idx);
                for k in 0..3usize {
                    let p = e.at(&rec, &(OFF_DEPTH_BIAS + 4 * k as u64).to_string());
                    e.line(format!("store float {}, ptr addrspace(1) {p}, align 4", value_of(&a[2 + k])));
                }
                e.or32(&rec, OFF_STATE, &STATE_DEPTH_BIAS.to_string());
            }
            ("air.set_depth_stencil_state_render_command", 3) => {
                let rec = e.record(&cb, &idx);
                let p = e.address(&a[2]);
                e.store64(&rec, OFF_DEPTH_STENCIL, &p);
            }
            ("air.set_barrier_render_command", 2) | ("air.set_barrier_compute_command", 2) => {
                let rec = e.record(&cb, &idx);
                e.store32(&rec, OFF_BARRIER, "1");
            }
            ("air.clear_barrier_render_command", 2) | ("air.clear_barrier_compute_command", 2) => {
                let rec = e.record(&cb, &idx);
                e.store32(&rec, OFF_BARRIER, "0");
            }
            ("air.reset_render_command", 2) | ("air.reset_compute_command", 2) => {
                let rec = e.record(&cb, &idx);
                for off in [
                    OFF_FLAGS, OFF_STATE, OFF_SET_BUFFERS, OFF_SET_FRAGMENT_BUFFERS, OFF_SET_OBJECT_BUFFERS, OFF_SET_MESH_BUFFERS,
                    OFF_SET_THREADGROUP_MEMORY, OFF_BARRIER,
                ] {
                    e.store32(&rec, off, "0");
                }
                e.store64(&rec, OFF_PSO, "0");
                e.store64(&rec, OFF_DEPTH_STENCIL, "0");
            }
            ("air.copy_render_command", 4) | ("air.copy_compute_command", 4) => {
                let to = e.record(&cb, &idx);
                let from = e.record(&v(2).unwrap(), &v(3).unwrap());
                for off in (0..RECORD_BYTES).step_by(16) {
                    let (p, q, x) = (e.at(&from, &off.to_string()), e.at(&to, &off.to_string()), e.name());
                    e.line(format!("{x} = load <4 x i32>, ptr addrspace(1) {p}, align 4"));
                    e.line(format!("store <4 x i32> {x}, ptr addrspace(1) {q}, align 4"));
                }
            }
            _ => e.out.push(line),
        }
    }
    let mut text = out.text;
    if san_ll.ends_with('\n') {
        text.push('\n');
    }
    std::borrow::Cow::Owned(text)
}

#[cfg(test)]
mod tests {
    use super::*;

    const KERNEL: &str = r#"
define void @encode(ptr addrspace(1) %cb, ptr addrspace(1) %verts, ptr addrspace(1) %ib, ptr addrspace(1) %pso, i32 %i) {
entry:
  tail call void @air.set_pipeline_state_render_command(ptr addrspace(1) %cb, i32 %i, ptr addrspace(1) %pso)
  tail call void @air.set_vertex_buffer_render_command.p1i8(ptr addrspace(1) %cb, i32 %i, ptr addrspace(1) %verts, i64 -1, i32 0)
  tail call void @air.set_fragment_buffer_render_command.p1i8(ptr addrspace(1) %cb, i32 %i, ptr addrspace(1) %verts, i32 1)
  tail call void @air.draw_primitives_render_command(ptr addrspace(1) %cb, i32 %i, i32 3, i32 0, i32 3, i32 1, i32 %i)
  tail call void @air.draw_indexed_primitives_render_command.p1i32(ptr addrspace(1) %cb, i32 %i, i32 3, i32 6, ptr addrspace(1) %ib, i32 2, i32 0, i32 %i)
  tail call void @air.concurrent_dispatch_threadgroups_compute_command(ptr addrspace(1) %cb, i32 %i, <3 x i32> <i32 4, i32 1, i32 1>, <3 x i32> <i32 8, i32 1, i32 1>)
  tail call void @air.concurrent_dispatch_threads_compute_command(ptr addrspace(1) %cb, i32 %i, <3 x i32> <i32 100, i32 1, i32 1>, <3 x i32> <i32 8, i32 1, i32 1>)
  tail call void @air.draw_patches_render_command.p1i32.p1i8(ptr addrspace(1) nocapture %cb, i32 %i, i32 4, i32 1, i32 2, ptr addrspace(1) %ib, i32 3, i32 5, ptr addrspace(1) %verts, i32 6, float 1.000000e+00)
  tail call void @air.draw_indexed_patches_render_command.p1i32.p1i8.p1i8(ptr addrspace(1) %cb, i32 %i, i32 4, i32 1, i32 2, ptr addrspace(1) %ib, ptr addrspace(1) %ib, i32 3, i32 5, ptr addrspace(1) %verts, i32 6, float 1.000000e+00)
  tail call void @air.draw_mesh_threads_render_command(ptr addrspace(1) %cb, i32 %i, <3 x i32> <i32 1, i32 2, i32 3>, <3 x i32> <i32 4, i32 5, i32 6>, <3 x i32> <i32 7, i32 8, i32 9>)
  tail call void @air.set_object_buffer_render_command.p1i8(ptr addrspace(1) %cb, i32 %i, ptr addrspace(1) %verts, i32 2)
  tail call void @air.set_mesh_buffer_render_command.p1i8(ptr addrspace(1) %cb, i32 %i, ptr addrspace(1) %verts, i32 2)
  tail call void @air.set_threadgroup_memory_length_compute_command(ptr addrspace(1) %cb, i32 %i, i32 64, i32 1)
  tail call void @air.set_stage_in_region_compute_command(ptr addrspace(1) %cb, i32 %i, <3 x i32> <i32 1, i32 2, i32 3>, <3 x i32> <i32 4, i32 5, i32 6>)
  tail call void @air.set_imageblock_size_compute_command(ptr addrspace(1) %cb, i32 %i, <2 x i16> <i16 4, i16 5>)
  tail call void @air.set_cull_mode_render_command(ptr addrspace(1) %cb, i32 %i, i32 2)
  tail call void @air.set_front_facing_winding_render_command(ptr addrspace(1) %cb, i32 %i, i32 1)
  tail call void @air.set_triangle_fill_mode_render_command(ptr addrspace(1) %cb, i32 %i, i32 1)
  tail call void @air.set_depth_clip_mode_render_command(ptr addrspace(1) %cb, i32 %i, i32 1)
  tail call void @air.set_depth_bias_render_command(ptr addrspace(1) %cb, i32 %i, float 1.000000e+00, float 2.000000e+00, float 3.000000e+00)
  tail call void @air.set_depth_stencil_state_render_command(ptr addrspace(1) %cb, i32 %i, ptr addrspace(1) readonly %pso)
  tail call void @air.set_barrier_render_command(ptr addrspace(1) %cb, i32 %i)
  tail call void @air.clear_barrier_render_command(ptr addrspace(1) %cb, i32 %i)
  tail call void @air.copy_render_command(ptr addrspace(1) nocapture %cb, i32 %i, ptr addrspace(1) nocapture readonly %cb, i32 0)
  tail call void @air.reset_render_command(ptr addrspace(1) %cb, i32 %i)
  ret void
}
declare void @air.draw_patches_render_command.p1i32.p1i8(ptr addrspace(1), i32, i32, i32, i32, ptr addrspace(1), i32, i32, ptr addrspace(1), i32, float)
declare void @air.draw_indexed_patches_render_command.p1i32.p1i8.p1i8(ptr addrspace(1), i32, i32, i32, i32, ptr addrspace(1), ptr addrspace(1), i32, i32, ptr addrspace(1), i32, float)
declare void @air.draw_mesh_threads_render_command(ptr addrspace(1), i32, <3 x i32>, <3 x i32>, <3 x i32>)
declare void @air.set_object_buffer_render_command.p1i8(ptr addrspace(1), i32, ptr addrspace(1), i32)
declare void @air.set_mesh_buffer_render_command.p1i8(ptr addrspace(1), i32, ptr addrspace(1), i32)
declare void @air.set_threadgroup_memory_length_compute_command(ptr addrspace(1), i32, i32, i32)
declare void @air.set_stage_in_region_compute_command(ptr addrspace(1), i32, <3 x i32>, <3 x i32>)
declare void @air.set_imageblock_size_compute_command(ptr addrspace(1), i32, <2 x i16>)
declare void @air.set_cull_mode_render_command(ptr addrspace(1), i32, i32)
declare void @air.set_front_facing_winding_render_command(ptr addrspace(1), i32, i32)
declare void @air.set_triangle_fill_mode_render_command(ptr addrspace(1), i32, i32)
declare void @air.set_depth_clip_mode_render_command(ptr addrspace(1), i32, i32)
declare void @air.set_depth_bias_render_command(ptr addrspace(1), i32, float, float, float)
declare void @air.set_depth_stencil_state_render_command(ptr addrspace(1), i32, ptr addrspace(1))
declare void @air.set_barrier_render_command(ptr addrspace(1), i32)
declare void @air.clear_barrier_render_command(ptr addrspace(1), i32)
declare void @air.copy_render_command(ptr addrspace(1), i32, ptr addrspace(1), i32)
declare void @air.set_pipeline_state_render_command(ptr addrspace(1), i32, ptr addrspace(1))
declare void @air.set_vertex_buffer_render_command.p1i8(ptr addrspace(1), i32, ptr addrspace(1), i64, i32)
declare void @air.set_fragment_buffer_render_command.p1i8(ptr addrspace(1), i32, ptr addrspace(1), i32)
declare void @air.draw_primitives_render_command(ptr addrspace(1), i32, i32, i32, i32, i32, i32)
declare void @air.draw_indexed_primitives_render_command.p1i32(ptr addrspace(1), i32, i32, i32, ptr addrspace(1), i32, i32, i32)
declare void @air.concurrent_dispatch_threadgroups_compute_command(ptr addrspace(1), i32, <3 x i32>, <3 x i32>)
declare void @air.concurrent_dispatch_threads_compute_command(ptr addrspace(1), i32, <3 x i32>, <3 x i32>)
declare void @air.reset_render_command(ptr addrspace(1), i32)
"#;

    #[test]
    fn a_module_without_encoder_calls_is_borrowed() {
        let ll = "define void @k() {\nentry:\n  ret void\n}\n";
        assert!(matches!(lower_command_encoders(ll), std::borrow::Cow::Borrowed(_)));
    }

    #[test]
    fn every_supported_encoder_call_becomes_stores_and_no_call_remains() {
        let out = lower_command_encoders(KERNEL);
        assert!(!out.lines().any(|l| l.trim_start().starts_with("tail call void @air.") ), "a call survived:\n{out}");
        // every field of the layout is written at its offset from the record
        for off in SPANS.iter().map(|s| s.0).filter(|o| ![OFF_BUFFERS, OFF_FRAGMENT_BUFFERS, OFF_OBJECT_BUFFERS, OFF_MESH_BUFFERS, OFF_STRIDES, OFF_THREADGROUP_MEMORY].contains(o)) {
            assert!(out.contains(&format!(", i64 {off}\n")), "no store at offset {off}:\n{out}");
        }
        for table in [OFF_BUFFERS, OFF_FRAGMENT_BUFFERS, OFF_OBJECT_BUFFERS, OFF_MESH_BUFFERS, OFF_STRIDES, OFF_THREADGROUP_MEMORY] {
            assert!(out.lines().any(|l| l.contains(" = add i64 ") && l.ends_with(&format!(", {table}"))), "no store into the table at {table}");
        }
        assert!(out.contains(&format!("mul i64 %icbenc1.1, {RECORD_BYTES}")), "slot addressing is idx * record size");
        for flags in [FLAG_INDEXED | FLAG_INDEX32, FLAG_INDEXED, FLAG_COMPUTE, FLAG_COMPUTE | FLAG_THREADS] {
            assert!(out.contains(&format!("store i32 {}, ptr addrspace(1)", FLAG_ARMED | flags)), "flags {flags}");
        }
    }

    #[test]
    fn an_unsupported_command_is_left_for_the_translator_to_refuse() {
        let ll = KERNEL.replace(
            "  ret void",
            "  tail call void @air.set_something_new_render_command.p1i8(ptr addrspace(1) %cb, i32 %i, ptr addrspace(1) %verts, i32 2)\n  ret void",
        );
        let out = lower_command_encoders(&ll);
        assert!(out.contains("call void @air.set_something_new_render_command.p1i8"), "{out}");
    }

    /// Offset and size of every field: the same table as the static assertions of plugin/nvmtl_icb_record.h.
    const SPANS: [(u64, u64); 38] = [
        (OFF_FLAGS, 4), (OFF_TYPE, 4), (OFF_COUNT, 4), (OFF_INSTANCES, 4), (OFF_START, 4), (OFF_BASE_INSTANCE, 4), (OFF_BASE_VERTEX, 4),
        (OFF_KIND, 4), (OFF_PSO, 8), (OFF_INDEX, 8), (OFF_GRID, 12), (OFF_STATE, 4), (OFF_THREADGROUP, 12), (OFF_PATCH_POINTS, 4),
        (OFF_BUFFERS, 8 * BUFFER_SLOTS), (OFF_FRAGMENT_BUFFERS, 8 * BUFFER_SLOTS), (OFF_OBJECT_BUFFERS, 8 * BUFFER_SLOTS),
        (OFF_MESH_BUFFERS, 8 * BUFFER_SLOTS), (OFF_STRIDES, 4 * BUFFER_SLOTS), (OFF_THREADGROUP_MEMORY, 4 * BUFFER_SLOTS),
        (OFF_SET_BUFFERS, 4), (OFF_SET_FRAGMENT_BUFFERS, 4), (OFF_SET_OBJECT_BUFFERS, 4), (OFF_SET_MESH_BUFFERS, 4),
        (OFF_SET_THREADGROUP_MEMORY, 4), (OFF_BARRIER, 4), (OFF_OBJECT_THREADGROUP, 12), (OFF_TESS_STRIDE, 4), (OFF_PATCH_INDEX, 8),
        (OFF_TESS_FACTORS, 8), (OFF_DEPTH_STENCIL, 8), (OFF_CULL, 4), (OFF_WINDING, 4), (OFF_FILL, 4), (OFF_CLIP, 4),
        (OFF_DEPTH_BIAS, 12), (OFF_REGION, 24), (OFF_IMAGEBLOCK, 8),
    ];

    #[test]
    fn the_record_layout_has_no_gaps_and_fits() {
        assert_eq!(SPANS[0].0, 0);
        for w in SPANS.windows(2) { assert_eq!(w[0].0 + w[0].1, w[1].0, "{w:?}"); }
        for (off, size) in SPANS { assert_eq!(off % if size % 8 == 0 && off < OFF_CULL { 8 } else { 4 }, 0, "offset {off}"); }
        let last = SPANS[37];
        assert!(last.0 + last.1 <= RECORD_BYTES);
        assert_eq!(RECORD_BYTES % 16, 0);
    }

    #[test]
    fn the_lowered_encoder_kernel_translates_to_valid_spirv() {
        // lowered once on its own before the full pipeline below; the result itself is not inspected
        let _lowered = lower_command_encoders(KERNEL).into_owned();
        let tmp = std::env::temp_dir().join(format!("icb_encode_{}", std::process::id()));
        let _ = std::fs::create_dir_all(&tmp);
        // the full pipeline, which validates its own output: the encoder kernel with its buffers as plain arguments
        let ll = format!("{KERNEL}\n!air.kernel = !{{!0}}\n!0 = !{{ptr @encode, !1, !2}}\n!1 = !{{}}\n!2 = !{{!3, !4, !5, !6, !7}}\n\
            !3 = !{{i32 0, !\"air.buffer\", !\"air.location_index\", i32 0, i32 1, !\"air.read_write\", !\"air.address_space\", i32 1, !\"air.arg_type_size\", i32 8, !\"air.arg_type_align_size\", i32 8, !\"air.arg_type_name\", !\"uchar\", !\"air.arg_name\", !\"cb\"}}\n\
            !4 = !{{i32 1, !\"air.buffer\", !\"air.location_index\", i32 1, i32 1, !\"air.read\", !\"air.address_space\", i32 1, !\"air.arg_type_size\", i32 4, !\"air.arg_type_align_size\", i32 4, !\"air.arg_type_name\", !\"float\", !\"air.arg_name\", !\"verts\"}}\n\
            !5 = !{{i32 2, !\"air.buffer\", !\"air.location_index\", i32 2, i32 1, !\"air.read\", !\"air.address_space\", i32 1, !\"air.arg_type_size\", i32 4, !\"air.arg_type_align_size\", i32 4, !\"air.arg_type_name\", !\"uint\", !\"air.arg_name\", !\"ib\"}}\n\
            !6 = !{{i32 3, !\"air.buffer\", !\"air.location_index\", i32 3, i32 1, !\"air.read\", !\"air.address_space\", i32 1, !\"air.arg_type_size\", i32 8, !\"air.arg_type_align_size\", i32 8, !\"air.arg_type_name\", !\"uchar\", !\"air.arg_name\", !\"pso\"}}\n\
            !7 = !{{i32 4, !\"air.thread_position_in_grid\", !\"air.arg_type_name\", !\"uint\", !\"air.arg_name\", !\"i\"}}\n");
        let lowered_probe = lower_command_encoders(&ll);
        assert!(!lowered_probe.contains("tail call void @air.draw_primitives_render_command"));
        let bytes = crate::translate_sanitized_native(&ll, crate::passes::Stage::Kernel, &tmp).unwrap_or_else(|e| panic!("translate: {e}"));
        crate::tools::spirv_val_bytes(&bytes, &tmp).expect("spirv-val");
        let _ = std::fs::remove_dir_all(&tmp);
    }
}

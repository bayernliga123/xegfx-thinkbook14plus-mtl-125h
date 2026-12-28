//! The precise (not fast::) math functions. The GPU's own instructions and Mesa's expansions of the
//! others are far outside Metal's limits (tables 8.1 and 8.3): hundreds of ulp for log near 1, asin,
//! atan and tan, all digits for large sin/cos arguments. Half arguments are computed in float.
use super::*;
use spirv::GlslStd450Op::*;

const MIN_NORMAL: f32 = f32::MIN_POSITIVE;
/// Beyond this the three-part reduction loses digits and the reduction by 2/pi bits is taken.
const TRIG_LIMIT: f32 = 1.0e5;
const HALF_PI_PARTS: [f32; 3] = [1.570_796_4, -4.371_139e-8, -1.715_124_5e-15];
const SIN_POLY: [f32; 3] = [-1.951_529_6e-4, 8.332_161e-3, -1.666_665_5e-1];
const COS_POLY: [f32; 3] = [2.443_315_7e-5, -1.388_731_6e-3, 4.166_664_6e-2];
/// The first 224 bits of 2/pi after a zero word.
const TWO_OVER_PI: [u32; 8] = [
    0, 0xa2f9_836e, 0x4e44_1529, 0xfc27_57d1, 0xf534_ddc0, 0xdb62_9599, 0x3c43_9041, 0xfe51_63ab,
];

/// `None` when this module leaves the call alone.
pub(in crate::passes) fn lower_precise_math(
    ctx: &mut Ctx,
    name: &str,
    res: Word,
    rty: Word,
    args: &[Word],
) -> Option<Vec<Instruction>> {
    let rest = name.strip_prefix("air.")?;
    if rest.starts_with("fast_") || rest.starts_with("native_") {
        return None;
    }
    let function = rest.split('.').next()?;
    let half = is_half_scalar_or_vector(ctx, rty);
    // Fast math keeps the GPU's own instructions.
    if half && ctx.emit_sidecar.fast_callees.contains(name) {
        return None;
    }
    if !half && !is_f32_scalar_or_vector(ctx, rty) {
        return None;
    }
    let arity = match function {
        "atan2" | "pow" | "powr" | "sincos" | "fmod" => 2,
        "sin" | "cos" | "tan" | "asin" | "acos" | "atan" | "sinh" | "cosh" | "tanh" | "asinh"
        | "acosh" | "atanh" | "sinpi" | "cospi" | "tanpi" | "exp" | "exp10" | "log" | "log2"
        | "log10" | "sqrt" | "rsqrt" | "fract" => 1,
        _ => return None,
    };
    if args.len() != arity {
        return None;
    }
    // These are inside the half limits as they are. (The GPU's asin is too, but gives 0 for NaN.)
    if half
        && matches!(
            function,
            "acos" | "atan2" | "cospi" | "log2" | "log10" | "pow" | "powr" | "sqrt" | "rsqrt"
        )
    {
        return None;
    }
    if function == "pow" || function == "powr" {
        return Some(pow(ctx, res, rty, args[0], args[1], function == "powr"));
    }
    if function == "fract" {
        return Some(fract(ctx, res, rty, args[0], half));
    }
    let mut b = Builder::new(ctx, rty);
    let x = b.widen(args[0]);
    let value = match function {
        "sin" => b.trig(x, Trig::Sin),
        "cos" => b.trig(x, Trig::Cos),
        "tan" => b.trig(x, Trig::Tan),
        "sincos" => {
            let (r, quadrant) = b.reduce(x);
            let sin = b.trig_reduced(x, r, quadrant, Trig::Sin);
            let cos = b.trig_reduced(x, r, quadrant, Trig::Cos);
            let cos = b.narrow(cos, None);
            b.out.push(Instruction::new(
                Op::Store,
                None,
                None,
                vec![Operand::IdRef(args[1]), Operand::IdRef(cos)],
            ));
            sin
        }
        "sinpi" => b.trig_pi(x, Trig::Sin),
        "cospi" => b.trig_pi(x, Trig::Cos),
        "tanpi" => b.trig_pi(x, Trig::Tan),
        "exp" => b.exp(x, std::f64::consts::LOG2_E, 0.0),
        "exp10" => b.exp(x, std::f64::consts::LOG2_10, 0.0),
        "log" | "log2" | "log10" => b.log(x, function),
        "asin" => b.arcsine(x, false),
        "acos" => b.arcsine(x, true),
        "atan" => b.atan(x),
        "atan2" => {
            let second = b.widen(args[1]);
            b.atan2(x, second)
        }
        "sinh" => b.hyperbolic(x, false),
        "cosh" => b.hyperbolic(x, true),
        "tanh" => b.tanh(x),
        "asinh" => b.asinh(x),
        "acosh" => b.acosh(x),
        "atanh" => b.atanh(x),
        "sqrt" => b.sqrt(x),
        "rsqrt" => b.rsqrt(x),
        "fmod" => {
            let second = b.widen(args[1]);
            b.fmod(x, second, half)
        }
        _ => unreachable!("listed in the arity table"),
    };
    b.narrow(value, Some(res));
    Some(b.out)
}

/// x - floor(x) rounded to nearest and kept below 1. Mesa makes the GPU's FRC of the difference, which
/// truncates, so for [-1, 0) the sum x + 1 is taken.
fn fract(ctx: &mut Ctx, res: Word, rty: Word, x: Word, half: bool) -> Vec<Instruction> {
    let mut b = Builder::new(ctx, rty);
    let below_one = if half {
        1.0 - 1.0 / 2048.0
    } else {
        1.0 - 1.0 / 16_777_216.0
    };
    // In the argument's own type: a float difference rounded again would reach 1.
    b.float = rty;
    let below_one = splat_or_scalar(b.ctx, rty, below_one, b.lanes);
    let floor = b.glsl(Floor, &[x]);
    let difference = b.sub(x, floor);
    let minus_one = splat_or_scalar(b.ctx, rty, -1.0, b.lanes);
    let one = splat_or_scalar(b.ctx, rty, 1.0, b.lanes);
    let negative = b.eq(floor, minus_one);
    let sum = b.add(x, one);
    let difference = b.select(negative, sum, difference);
    let reaches = b.ge(difference, below_one);
    b.out.push(Instruction::new(
        Op::Select,
        Some(rty),
        Some(res),
        vec![
            Operand::IdRef(reaches),
            Operand::IdRef(below_one),
            Operand::IdRef(difference),
        ],
    ));
    b.out
}

/// The signs and special cases of `lower_metal_pow` around an accurate magnitude.
fn pow(
    ctx: &mut Ctx,
    res: Word,
    rty: Word,
    x: Word,
    y: Word,
    powr: bool,
) -> Vec<Instruction> {
    let mut b = Builder::new(ctx, rty);
    if powr {
        // The GPU's answers stay for everything but a positive finite base.
        let x = b.widen(x);
        let y = b.widen(y);
        let accurate = b.pow_magnitude(x, y);
        let hardware = b.glsl(Pow, &[x, y]);
        let inside = b.normal_positive(x);
        let finite = b.finite(y);
        let inside = b.and(inside, finite);
        let value = b.select(inside, accurate, hardware);
        b.narrow(value, Some(res));
        return b.out;
    }
    let mut out = lower_metal_pow(b.ctx, res, rty, x, y);
    let at = out.iter().position(|inst| {
        inst.class.opcode == Op::ExtInst
            && inst.operands.get(1) == Some(&Operand::LiteralExtInstInteger(Pow as u32))
    });
    let at = at.expect("lower_metal_pow raises the magnitude");
    let (Operand::IdRef(base), Operand::IdRef(exponent)) =
        (out[at].operands[2].clone(), out[at].operands[3].clone())
    else {
        unreachable!("pow takes two ids")
    };
    let magnitude = out[at].result_id.expect("pow has a result");
    let accurate = b.pow_magnitude(base, exponent);
    let inside = b.normal_positive(base);
    let finite = b.finite(exponent);
    let inside = b.and(inside, finite);
    let float = b.float;
    let other = out[at].clone();
    let mut hardware = other.clone();
    hardware.result_id = Some(b.ctx.module.fresh_id());
    let hardware_id = hardware.result_id.unwrap();
    b.out.push(hardware);
    b.out.push(Instruction::new(
        Op::Select,
        Some(float),
        Some(magnitude),
        vec![
            Operand::IdRef(inside),
            Operand::IdRef(accurate),
            Operand::IdRef(hardware_id),
        ],
    ));
    out.splice(at..=at, b.out);
    out
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Trig {
    Sin,
    Cos,
    Tan,
}

struct Builder<'a> {
    ctx: &'a mut Ctx,
    ext: Word,
    lanes: u32,
    rty: Word,
    float: Word,
    int: Word,
    uint: Word,
    boolean: Word,
    out: Vec<Instruction>,
}

impl<'a> Builder<'a> {
    fn new(ctx: &'a mut Ctx, rty: Word) -> Self {
        let float = float_equivalent(ctx, rty);
        let lanes = vector_len(ctx, float);
        let ext = ctx.glsl();
        let (int, uint, boolean) = if lanes == 1 {
            (ctx.ty_sint(), ctx.ty_uint(), ctx.ty_bool())
        } else {
            (
                ctx.ty_vec_sint(lanes),
                ctx.ty_vec_uint(lanes),
                ctx.ty_vec_bool(lanes),
            )
        };
        Builder {
            ctx,
            ext,
            lanes,
            rty,
            float,
            int,
            uint,
            boolean,
            out: Vec::new(),
        }
    }

    fn op(&mut self, op: Op, ty: Word, args: &[Word]) -> Word {
        let id = self.ctx.module.fresh_id();
        let operands = args.iter().map(|&a| Operand::IdRef(a)).collect::<Vec<_>>();
        self.out
            .push(Instruction::new(op, Some(ty), Some(id), operands));
        id
    }

    fn glsl_of(&mut self, instruction: GLSLstd450, ty: Word, args: &[Word]) -> Word {
        let id = self.ctx.module.fresh_id();
        let mut operands = vec![
            Operand::IdRef(self.ext),
            Operand::LiteralExtInstInteger(instruction as u32),
        ];
        operands.extend(args.iter().map(|&a| Operand::IdRef(a)));
        self.out
            .push(Instruction::new(Op::ExtInst, Some(ty), Some(id), operands));
        id
    }

    fn glsl(&mut self, instruction: GLSLstd450, args: &[Word]) -> Word {
        self.glsl_of(instruction, self.float, args)
    }

    /// Float arithmetic whose rounding errors the callers rely on: never reassociated or fused.
    fn exact(&mut self, op: Op, a: Word, b: Word) -> Word {
        let id = self.op(op, self.float, &[a, b]);
        self.no_contraction(id)
    }

    fn no_contraction(&mut self, id: Word) -> Word {
        self.ctx.module.annotations.push(Instruction::new(
            Op::Decorate,
            None,
            None,
            vec![
                Operand::IdRef(id),
                Operand::Decoration(Decoration::NoContraction),
            ],
        ));
        id
    }

    fn add(&mut self, a: Word, b: Word) -> Word {
        self.exact(Op::FAdd, a, b)
    }
    fn sub(&mut self, a: Word, b: Word) -> Word {
        self.exact(Op::FSub, a, b)
    }
    fn mul(&mut self, a: Word, b: Word) -> Word {
        self.exact(Op::FMul, a, b)
    }
    fn div(&mut self, a: Word, b: Word) -> Word {
        self.exact(Op::FDiv, a, b)
    }
    fn neg(&mut self, a: Word) -> Word {
        self.op(Op::FNegate, self.float, &[a])
    }
    fn fma(&mut self, a: Word, b: Word, c: Word) -> Word {
        // Without NoContraction Mesa folds a residual like fma(x, y, -(x * y)) to zero.
        let id = self.glsl(Fma, &[a, b, c]);
        self.no_contraction(id)
    }
    fn abs(&mut self, a: Word) -> Word {
        self.glsl(FAbs, &[a])
    }
    fn lt(&mut self, a: Word, b: Word) -> Word {
        self.op(Op::FOrdLessThan, self.boolean, &[a, b])
    }
    fn gt(&mut self, a: Word, b: Word) -> Word {
        self.op(Op::FOrdGreaterThan, self.boolean, &[a, b])
    }
    fn ge(&mut self, a: Word, b: Word) -> Word {
        self.op(Op::FOrdGreaterThanEqual, self.boolean, &[a, b])
    }
    fn eq(&mut self, a: Word, b: Word) -> Word {
        self.op(Op::FOrdEqual, self.boolean, &[a, b])
    }
    fn and(&mut self, a: Word, b: Word) -> Word {
        self.op(Op::LogicalAnd, self.boolean, &[a, b])
    }
    fn or(&mut self, a: Word, b: Word) -> Word {
        self.op(Op::LogicalOr, self.boolean, &[a, b])
    }
    fn select(&mut self, condition: Word, a: Word, b: Word) -> Word {
        self.op(Op::Select, self.float, &[condition, a, b])
    }

    fn splat_of(&mut self, ty: Word, scalar: Word) -> Word {
        if self.lanes == 1 {
            scalar
        } else {
            self.ctx
                .const_composite(ty, vec![scalar; self.lanes as usize])
        }
    }
    fn c(&mut self, v: f32) -> Word {
        let scalar = self.ctx.const_float(v);
        self.splat_of(self.float, scalar)
    }
    fn i(&mut self, v: u32) -> Word {
        let ty = self.ctx.ty_sint();
        let scalar = self.ctx.const_int_of(ty, i64::from(v as i32));
        self.splat_of(self.int, scalar)
    }
    fn u(&mut self, v: u32) -> Word {
        let scalar = self.ctx.const_uint(v);
        self.splat_of(self.uint, scalar)
    }

    fn widen(&mut self, x: Word) -> Word {
        if self.float == self.rty {
            x
        } else {
            self.op(Op::FConvert, self.float, &[x])
        }
    }

    /// The value in the result's type, under the result id when one is given.
    fn narrow(&mut self, value: Word, result: Option<Word>) -> Word {
        let op = if self.float == self.rty {
            if result.is_none() {
                return value;
            }
            Op::CopyObject
        } else {
            Op::FConvert
        };
        let id = result.unwrap_or_else(|| self.ctx.module.fresh_id());
        self.out.push(Instruction::new(
            op,
            Some(self.rty),
            Some(id),
            vec![Operand::IdRef(value)],
        ));
        id
    }

    fn bits(&mut self, x: Word) -> Word {
        self.op(Op::Bitcast, self.uint, &[x])
    }
    fn from_bits(&mut self, x: Word) -> Word {
        self.op(Op::Bitcast, self.float, &[x])
    }

    /// The magnitude of `value` with the sign bit of `sign`.
    fn copysign(&mut self, value: Word, sign: Word) -> Word {
        let sign = self.bits(sign);
        let top = self.u(0x8000_0000);
        let sign = self.op(Op::BitwiseAnd, self.uint, &[sign, top]);
        let value = self.bits(value);
        let rest = self.u(0x7fff_ffff);
        let value = self.op(Op::BitwiseAnd, self.uint, &[value, rest]);
        let both = self.op(Op::BitwiseOr, self.uint, &[value, sign]);
        self.from_bits(both)
    }

    fn finite(&mut self, x: Word) -> Word {
        let abs = self.abs(x);
        let inf = self.c(f32::INFINITY);
        self.lt(abs, inf)
    }

    fn normal_positive(&mut self, x: Word) -> Word {
        let min = self.c(MIN_NORMAL);
        let inf = self.c(f32::INFINITY);
        let low = self.ge(x, min);
        let high = self.lt(x, inf);
        self.and(low, high)
    }

    fn poly(&mut self, x: Word, coefficients: &[f32]) -> Word {
        let mut value = self.c(coefficients[0]);
        for &next in &coefficients[1..] {
            let next = self.c(next);
            value = self.fma(value, x, next);
        }
        value
    }

    /// x + x*z*p(z), the form of the odd series.
    fn odd_series(&mut self, x: Word, z: Word, coefficients: &[f32]) -> Word {
        let p = self.poly(z, coefficients);
        let zx = self.mul(z, x);
        self.fma(p, zx, x)
    }

    /// sin and cos of r in [-pi/4, pi/4].
    fn kernels(&mut self, r: Word) -> (Word, Word) {
        let r2 = self.mul(r, r);
        let r3 = self.mul(r2, r);
        let r4 = self.mul(r2, r2);
        let s = self.poly(r2, &SIN_POLY);
        let c = self.poly(r2, &COS_POLY);
        let s = self.fma(r3, s, r);
        let (minus_half, one) = (self.c(-0.5), self.c(1.0));
        let head = self.fma(r2, minus_half, one);
        let c = self.fma(r4, c, head);
        (s, c)
    }

    fn quadrant_value(&mut self, r: Word, quadrant: Word, which: Trig) -> Word {
        let (s, c) = self.kernels(r);
        let mut q = quadrant;
        let (zero, one, two) = (self.i(0), self.i(1), self.i(2));
        if which == Trig::Cos {
            q = self.op(Op::IAdd, self.int, &[q, one]);
        }
        let low = self.op(Op::BitwiseAnd, self.int, &[q, one]);
        let odd = self.op(Op::INotEqual, self.boolean, &[low, zero]);
        if which == Trig::Tan {
            let minus_c = self.neg(c);
            let top = self.select(odd, minus_c, s);
            let bottom = self.select(odd, s, c);
            return self.div(top, bottom);
        }
        let value = self.select(odd, c, s);
        let high = self.op(Op::BitwiseAnd, self.int, &[q, two]);
        let negate = self.op(Op::INotEqual, self.boolean, &[high, zero]);
        let negated = self.neg(value);
        self.select(negate, negated, value)
    }

    /// Payne and Hanek: |x| * 2/pi mod 4 from 96 bits of 2/pi chosen by the exponent. Returns the
    /// remainder in radians and the quadrant, both for the signed x.
    fn reduce_large(&mut self, x: Word) -> (Word, Word) {
        let bits = self.bits(x);
        let (c23, c31, c127, mask, hidden) = (
            self.u(23),
            self.u(31),
            self.u(0xff),
            self.u(0x007f_ffff),
            self.u(0x0080_0000),
        );
        let exponent = self.op(Op::ShiftRightLogical, self.uint, &[bits, c23]);
        let exponent = self.op(Op::BitwiseAnd, self.uint, &[exponent, c127]);
        let mantissa = self.op(Op::BitwiseAnd, self.uint, &[bits, mask]);
        let mantissa = self.op(Op::BitwiseOr, self.uint, &[mantissa, hidden]);
        // x = mantissa * 2^s with s = exponent - 150; the window starts at bit s - 2 of 2/pi,
        // which is bit s + 30 of the table.
        let bias = self.u(120);
        let position = self.op(Op::ISub, self.uint, &[exponent, bias]);
        let five = self.u(5);
        let word = self.op(Op::ShiftRightLogical, self.uint, &[position, five]);
        let shift = self.op(Op::BitwiseAnd, self.uint, &[position, c31]);
        let one = self.u(1);
        let back = self.op(Op::ISub, self.uint, &[c31, shift]);
        let mut words = [0; 4];
        for (i, slot) in words.iter_mut().enumerate() {
            let mut value = self.u(TWO_OVER_PI[i]);
            for k in 1..=4usize {
                let index = self.u(k as u32);
                let here = self.op(Op::IEqual, self.boolean, &[word, index]);
                let next = self.u(TWO_OVER_PI[k + i]);
                value = self.op(Op::Select, self.uint, &[here, next, value]);
            }
            *slot = value;
        }
        let mut window = [0; 3];
        for (i, slot) in window.iter_mut().enumerate() {
            let high = self.op(Op::ShiftLeftLogical, self.uint, &[words[i], shift]);
            let low = self.op(Op::ShiftRightLogical, self.uint, &[words[i + 1], one]);
            let low = self.op(Op::ShiftRightLogical, self.uint, &[low, back]);
            *slot = self.op(Op::BitwiseOr, self.uint, &[high, low]);
        }
        // The low 96 bits of mantissa * window; the binary point is at bit 94.
        let pair = self.ctx.module.fresh_id();
        self.ctx.new_globals.push(Instruction::new(
            Op::TypeStruct,
            None,
            Some(pair),
            vec![Operand::IdRef(self.uint); 2],
        ));
        let part = |b: &mut Self, value: Word, index: u32| {
            let id = b.ctx.module.fresh_id();
            b.out.push(Instruction::new(
                Op::CompositeExtract,
                Some(b.uint),
                Some(id),
                vec![Operand::IdRef(value), Operand::LiteralBit32(index)],
            ));
            id
        };
        let middle = self.op(Op::UMulExtended, pair, &[mantissa, window[1]]);
        let last = self.op(Op::UMulExtended, pair, &[mantissa, window[2]]);
        let top = self.op(Op::IMul, self.uint, &[mantissa, window[0]]);
        let middle_low = part(self, middle, 0);
        let middle_high = part(self, middle, 1);
        let carried = part(self, last, 1);
        let mid = self.op(Op::IAdd, self.uint, &[middle_low, carried]);
        let wrapped = self.op(Op::ULessThan, self.boolean, &[mid, middle_low]);
        let zero = self.u(0);
        let carry = self.op(Op::Select, self.uint, &[wrapped, one, zero]);
        let high = self.op(Op::IAdd, self.uint, &[top, middle_high]);
        let high = self.op(Op::IAdd, self.uint, &[high, carry]);
        // The fraction as a signed number in [-1/2, 1/2) and the quadrant rounded to match.
        let (two, thirty) = (self.u(2), self.u(30));
        let quadrant = self.op(Op::ShiftRightLogical, self.uint, &[high, thirty]);
        let upper = self.op(Op::ShiftLeftLogical, self.uint, &[high, two]);
        let shifted = self.op(Op::ShiftRightLogical, self.uint, &[mid, thirty]);
        let upper = self.op(Op::BitwiseOr, self.uint, &[upper, shifted]);
        let lower = self.op(Op::ShiftLeftLogical, self.uint, &[mid, two]);
        let round = self.op(Op::ShiftRightLogical, self.uint, &[upper, c31]);
        let quadrant = self.op(Op::IAdd, self.uint, &[quadrant, round]);
        let signed = self.op(Op::Bitcast, self.int, &[upper]);
        let coarse = self.op(Op::ConvertSToF, self.float, &[signed]);
        let fine = self.op(Op::ConvertUToF, self.float, &[lower]);
        let (scale32, scale64) = (self.c(2.0f32.powi(-32)), self.c(2.0f32.powi(-64)));
        let fine = self.mul(fine, scale64);
        let fraction = self.fma(coarse, scale32, fine);
        let (pio2, pio2_low) = (self.c(HALF_PI_PARTS[0]), self.c(HALF_PI_PARTS[1]));
        let tail = self.mul(fraction, pio2_low);
        let r = self.fma(fraction, pio2, tail);
        let quadrant = self.op(Op::Bitcast, self.int, &[quadrant]);
        let negative = self.c(0.0);
        let negative = self.lt(x, negative);
        let minus_r = self.neg(r);
        let r = self.select(negative, minus_r, r);
        let minus_q = self.op(Op::SNegate, self.int, &[quadrant]);
        let quadrant = self.op(Op::Select, self.int, &[negative, minus_q, quadrant]);
        (r, quadrant)
    }

    fn trig(&mut self, x: Word, which: Trig) -> Word {
        let (r, quadrant) = self.reduce(x);
        self.trig_reduced(x, r, quadrant, which)
    }

    /// x = quadrant * pi/2 + r.
    fn reduce(&mut self, x: Word) -> (Word, Word) {
        let two_over_pi = self.c(std::f32::consts::FRAC_2_PI);
        let scaled = self.mul(x, two_over_pi);
        let k = self.glsl(RoundEven, &[scaled]);
        let minus_k = self.neg(k);
        let mut near = x;
        for part in HALF_PI_PARTS {
            let part = self.c(part);
            near = self.fma(minus_k, part, near);
        }
        let near_quadrant = self.op(Op::ConvertFToS, self.int, &[k]);
        // Every half argument is below TRIG_LIMIT.
        if self.float != self.rty {
            return (near, near_quadrant);
        }
        let (far, far_quadrant) = self.reduce_large(x);
        let abs = self.abs(x);
        let limit = self.c(TRIG_LIMIT);
        let large = self.gt(abs, limit);
        let r = self.select(large, far, near);
        let quadrant = self.op(Op::Select, self.int, &[large, far_quadrant, near_quadrant]);
        (r, quadrant)
    }

    fn trig_reduced(&mut self, x: Word, r: Word, quadrant: Word, which: Trig) -> Word {
        let mut value = self.quadrant_value(r, quadrant, which);
        if which != Trig::Cos {
            let abs = self.abs(x);
            // sin(x) and tan(x) are x here; this also keeps the sign of -0.
            let tiny = self.c(2.441_406_2e-4);
            let is_tiny = self.lt(abs, tiny);
            value = self.select(is_tiny, x, value);
        }
        let finite = self.finite(x);
        let nan = self.c(f32::NAN);
        self.select(finite, value, nan)
    }

    /// sin/cos/tan of pi*x: the reduction is exact.
    fn trig_pi(&mut self, x: Word, which: Trig) -> Word {
        let (half, two) = (self.c(0.5), self.c(2.0));
        let halved = self.mul(x, half);
        let periods = self.glsl(RoundEven, &[halved]);
        let periods = self.mul(periods, two);
        let reduced = self.sub(x, periods);
        let doubled = self.mul(reduced, two);
        let k = self.glsl(RoundEven, &[doubled]);
        let offset = self.mul(k, half);
        let rest = self.sub(reduced, offset);
        let pi = self.c(std::f32::consts::PI);
        let r = self.mul(rest, pi);
        let quadrant = self.op(Op::ConvertFToS, self.int, &[k]);
        let mut value = self.quadrant_value(r, quadrant, which);
        if which == Trig::Cos {
            // cos at a half-integer is +0.
            let zero = self.c(0.0);
            let is_zero = self.eq(value, zero);
            value = self.select(is_zero, zero, value);
        }
        let finite = self.finite(x);
        let nan = self.c(f32::NAN);
        self.select(finite, value, nan)
    }

    /// 2^(x*log2_base - shift), with the rounding error of the product put back.
    fn exp(&mut self, x: Word, log2_base: f64, shift: f32) -> Word {
        let high = log2_base as f32;
        let low = (log2_base - f64::from(high)) as f32;
        let (high, low) = (self.c(high), self.c(low));
        let y = self.mul(x, high);
        let minus_y = self.neg(y);
        let error = self.fma(x, high, minus_y);
        let error = self.fma(x, low, error);
        let shift = self.c(shift);
        let shifted = self.sub(y, shift);
        let power = self.glsl(Exp2, &[shifted]);
        let ln2 = self.c(std::f32::consts::LN_2);
        let error = self.mul(error, ln2);
        let corrected = self.fma(power, error, power);
        let zero = self.c(0.0);
        let inf = self.c(f32::INFINITY);
        let above = self.gt(power, zero);
        let below = self.lt(power, inf);
        let inside = self.and(above, below);
        self.select(inside, corrected, power)
    }

    /// x = 2^e * (1 + f) with 1 + f in [sqrt(1/2), sqrt(2)).
    fn split(&mut self, x: Word) -> (Word, Word) {
        let bits = self.bits(x);
        let bias = self.u(0x3f80_0000 - 0x3f35_04f3);
        let ix = self.op(Op::IAdd, self.uint, &[bits, bias]);
        let c23 = self.u(23);
        let e = self.op(Op::ShiftRightLogical, self.uint, &[ix, c23]);
        let e = self.op(Op::Bitcast, self.int, &[e]);
        let c127 = self.i(127);
        let e = self.op(Op::ISub, self.int, &[e, c127]);
        let e = self.op(Op::ConvertSToF, self.float, &[e]);
        let mask = self.u(0x007f_ffff);
        let low = self.op(Op::BitwiseAnd, self.uint, &[ix, mask]);
        let base = self.u(0x3f35_04f3);
        let m = self.op(Op::IAdd, self.uint, &[low, base]);
        let m = self.from_bits(m);
        let one = self.c(1.0);
        let f = self.sub(m, one);
        (e, f)
    }

    /// The fdlibm single-precision logarithms. Outside the positive normal numbers the GPU's
    /// answer (-inf, NaN, inf) is right.
    fn log(&mut self, x: Word, function: &str) -> Word {
        let (e, f) = self.split(x);
        let two = self.c(2.0);
        let sum = self.add(two, f);
        let s = self.div(f, sum);
        let z = self.mul(s, s);
        let w = self.mul(z, z);
        let even = self.poly(w, &[0.242_790_79, 0.400_009_72]);
        let odd = self.poly(w, &[0.284_987_87, 0.666_666_6]);
        let even = self.mul(w, even);
        let odd = self.mul(z, odd);
        let series = self.add(odd, even);
        let half = self.c(0.5);
        let half_f = self.mul(half, f);
        let square = self.mul(half_f, f);
        let inner = self.add(square, series);
        let tail = self.mul(s, inner);
        let value = if function == "log" {
            let (ln2_high, ln2_low) = (self.c(6.931_381e-1), self.c(9.058_001e-6));
            let low = self.mul(e, ln2_low);
            let value = self.add(tail, low);
            let value = self.sub(value, square);
            let value = self.add(value, f);
            let high = self.mul(e, ln2_high);
            self.add(value, high)
        } else {
            // f - square split so that the product with 1/ln(base) keeps its digits.
            let high = self.sub(f, square);
            let high = self.bits(high);
            let mask = self.u(0xffff_f000);
            let high = self.op(Op::BitwiseAnd, self.uint, &[high, mask]);
            let high = self.from_bits(high);
            let low = self.sub(f, high);
            let low = self.sub(low, square);
            let low = self.add(low, tail);
            let both = self.add(low, high);
            let (inv_high, inv_low, e_high, e_low) = if function == "log2" {
                (1.442_871_1, -1.760_528_5e-4, 1.0, 0.0)
            } else {
                (4.343_261_7e-1, -3.168_997_1e-5, 3.010_292e-1, 7.903_415e-7)
            };
            let (inv_high, inv_low) = (self.c(inv_high), self.c(inv_low));
            let mut value = self.mul(both, inv_low);
            if e_low != 0.0 {
                let e_low = self.c(e_low);
                let part = self.mul(e, e_low);
                value = self.add(part, value);
            }
            let part = self.mul(low, inv_high);
            value = self.add(value, part);
            let part = self.mul(high, inv_high);
            value = self.add(value, part);
            let e_high = self.c(e_high);
            let part = self.mul(e, e_high);
            self.add(value, part)
        };
        let which = match function {
            "log" => Log,
            _ => Log2,
        };
        let hardware = self.glsl(which, &[x]);
        let inside = self.normal_positive(x);
        self.select(inside, value, hardware)
    }

    /// ln(1 + u) for u >= 0: the digits that 1 + u drops are added back.
    fn log1p(&mut self, u: Word) -> Word {
        let (w, correction) = self.log1p_parts(u);
        let value = self.log(w, "log");
        self.add(value, correction)
    }

    /// ln(1 + u) as ln(w) + correction.
    fn log1p_parts(&mut self, u: Word) -> (Word, Word) {
        let one = self.c(1.0);
        let w = self.add(one, u);
        let v = self.sub(w, one);
        let back = self.sub(w, v);
        let lost_one = self.sub(one, back);
        let lost_u = self.sub(u, v);
        let lost = self.add(lost_one, lost_u);
        let correction = self.div(lost, w);
        let (finite, zero) = (self.finite(u), self.c(0.0));
        (w, self.select(finite, correction, zero))
    }

    fn arcsine(&mut self, x: Word, cosine: bool) -> Word {
        let a = self.abs(x);
        let (half, one, two) = (self.c(0.5), self.c(1.0), self.c(2.0));
        let big = self.gt(a, half);
        let rest = self.sub(one, a);
        let folded = self.mul(half, rest);
        let square = self.mul(a, a);
        let z = self.select(big, folded, square);
        let root = self.glsl(Sqrt, &[folded]);
        let q = self.select(big, root, a);
        let p = self.odd_series(
            q,
            z,
            &[
                4.216_32e-2,
                2.418_131_1e-2,
                4.547_002_6e-2,
                7.495_3e-2,
                1.666_675_2e-1,
            ],
        );
        let (pio2, pio2_low) = (self.c(HALF_PI_PARTS[0]), self.c(HALF_PI_PARTS[1]));
        let twice = self.mul(two, p);
        let value = if cosine {
            let (pi, pi_low) = (self.add(pio2, pio2), self.add(pio2_low, pio2_low));
            let zero = self.c(0.0);
            let negative = self.lt(x, zero);
            let rest = self.sub(twice, pi_low);
            let mirrored = self.sub(pi, rest);
            let far = self.select(negative, mirrored, twice);
            let signed = self.copysign(p, x);
            let rest = self.sub(signed, pio2_low);
            let near = self.sub(pio2, rest);
            self.select(big, far, near)
        } else {
            let rest = self.sub(twice, pio2_low);
            let far = self.sub(pio2, rest);
            let value = self.select(big, far, p);
            self.copysign(value, x)
        };
        let outside = self.gt(a, one);
        let unordered = self.op(Op::IsNan, self.boolean, &[x]);
        let outside = self.or(outside, unordered);
        let nan = self.c(f32::NAN);
        self.select(outside, nan, value)
    }

    /// atan of t >= 0 (Cephes).
    fn atan_positive(&mut self, t: Word) -> Word {
        let one = self.c(1.0);
        let (upper, lower) = (self.c(2.414_213_5), self.c(0.414_213_57));
        let big = self.gt(t, upper);
        let middle = self.gt(t, lower);
        let minus_one = self.c(-1.0);
        let inverted = self.div(minus_one, t);
        let top = self.sub(t, one);
        let bottom = self.add(t, one);
        let shifted = self.div(top, bottom);
        let x = self.select(middle, shifted, t);
        let x = self.select(big, inverted, x);
        let zero = self.c(0.0);
        let (quarter, quarter_low) = (
            self.c(std::f32::consts::FRAC_PI_4),
            self.c(HALF_PI_PARTS[1] / 2.0),
        );
        let (pio2, pio2_low) = (self.c(HALF_PI_PARTS[0]), self.c(HALF_PI_PARTS[1]));
        let base = self.select(middle, quarter, zero);
        let base = self.select(big, pio2, base);
        let base_low = self.select(middle, quarter_low, zero);
        let base_low = self.select(big, pio2_low, base_low);
        let z = self.mul(x, x);
        let y = self.odd_series(
            x,
            z,
            &[
                8.053_744_5e-2,
                -1.387_768_6e-1,
                1.997_771e-1,
                -3.333_295e-1,
            ],
        );
        let y = self.add(y, base_low);
        self.add(base, y)
    }

    fn atan(&mut self, x: Word) -> Word {
        let a = self.abs(x);
        let value = self.atan_positive(a);
        self.copysign(value, x)
    }

    fn atan2(&mut self, y: Word, x: Word) -> Word {
        let ax = self.abs(x);
        let ay = self.abs(y);
        let swapped = self.gt(ay, ax);
        let large = self.select(swapped, ay, ax);
        let small = self.select(swapped, ax, ay);
        // The divide multiplies by 1/large, which is flushed for a huge one.
        let huge = self.c(2.0f32.powi(96));
        let shrink = self.c(2.0f32.powi(-32));
        let one = self.c(1.0);
        let is_huge = self.gt(large, huge);
        let scale = self.select(is_huge, shrink, one);
        let top = self.mul(small, scale);
        let bottom = self.mul(large, scale);
        let ratio = self.div(top, bottom);
        let zero = self.c(0.0);
        let both_zero = self.eq(large, zero);
        let ratio = self.select(both_zero, zero, ratio);
        let inf = self.c(f32::INFINITY);
        let both_infinite = self.eq(small, inf);
        let ratio = self.select(both_infinite, one, ratio);
        let angle = self.atan_positive(ratio);
        let (pio2, pio2_low) = (self.c(HALF_PI_PARTS[0]), self.c(HALF_PI_PARTS[1]));
        let rest = self.sub(angle, pio2_low);
        let complement = self.sub(pio2, rest);
        let angle = self.select(swapped, complement, angle);
        let x_bits = self.op(Op::Bitcast, self.int, &[x]);
        let izero = self.i(0);
        let left = self.op(Op::SLessThan, self.boolean, &[x_bits, izero]);
        let (pi, pi_low) = (self.add(pio2, pio2), self.add(pio2_low, pio2_low));
        let rest = self.sub(angle, pi_low);
        let mirrored = self.sub(pi, rest);
        let angle = self.select(left, mirrored, angle);
        let angle = self.copysign(angle, y);
        let x_nan = self.op(Op::IsNan, self.boolean, &[x]);
        let y_nan = self.op(Op::IsNan, self.boolean, &[y]);
        let unordered = self.or(x_nan, y_nan);
        let nan = self.c(f32::NAN);
        self.select(unordered, nan, angle)
    }

    fn hyperbolic(&mut self, x: Word, cosine: bool) -> Word {
        let a = self.abs(x);
        // e^a / 2 directly: e^a itself overflows before cosh and sinh do.
        let half = self.exp(a, std::f64::consts::LOG2_E, 1.0);
        let quarter = self.c(0.25);
        let inverse = self.div(quarter, half);
        if cosine {
            return self.add(half, inverse);
        }
        let large = self.sub(half, inverse);
        let large = self.copysign(large, x);
        let z = self.mul(x, x);
        let small = self.odd_series(x, z, &[2.037_219e-4, 8.330_283e-3, 1.666_671_6e-1]);
        let one = self.c(1.0);
        let is_small = self.lt(a, one);
        self.select(is_small, small, large)
    }

    fn tanh(&mut self, x: Word) -> Word {
        let a = self.abs(x);
        let z = self.mul(x, x);
        let small = self.odd_series(
            x,
            z,
            &[
                -5.704_988_7e-3,
                2.063_908_9e-2,
                -5.373_971_6e-2,
                1.333_144_2e-1,
                -3.333_328_2e-1,
            ],
        );
        let (one, two) = (self.c(1.0), self.c(2.0));
        let doubled = self.mul(two, a);
        let power = self.exp(doubled, std::f64::consts::LOG2_E, 0.0);
        let bottom = self.add(power, one);
        let part = self.div(two, bottom);
        let large = self.sub(one, part);
        // Past here the answer is 1, and e^2a may be infinite.
        let limit = self.c(10.0);
        let saturated = self.gt(a, limit);
        let large = self.select(saturated, one, large);
        let large = self.copysign(large, x);
        let edge = self.c(0.55);
        let is_small = self.lt(a, edge);
        self.select(is_small, small, large)
    }

    /// ln(1 + u), or ln(2a) where a is large and a*a would overflow.
    fn log1p_or_twice(&mut self, u: Word, is_large: Word, a: Word) -> Word {
        let (w, correction) = self.log1p_parts(u);
        let w = self.select(is_large, a, w);
        let ln2 = self.c(std::f32::consts::LN_2);
        let correction = self.select(is_large, ln2, correction);
        let value = self.log(w, "log");
        self.add(value, correction)
    }

    fn asinh(&mut self, x: Word) -> Word {
        let a = self.abs(x);
        let one = self.c(1.0);
        let square = self.mul(a, a);
        let sum = self.add(one, square);
        let root = self.glsl(Sqrt, &[sum]);
        let denominator = self.add(one, root);
        let part = self.div(square, denominator);
        let u = self.add(a, part);
        let limit = self.c(4096.0);
        let is_large = self.gt(a, limit);
        let value = self.log1p_or_twice(u, is_large, a);
        let tiny = self.c(2.441_406_2e-4);
        let is_tiny = self.lt(a, tiny);
        let value = self.select(is_tiny, a, value);
        let value = self.copysign(value, x);
        let unordered = self.op(Op::IsNan, self.boolean, &[x]);
        self.select(unordered, x, value)
    }

    fn acosh(&mut self, x: Word) -> Word {
        let (one, two) = (self.c(1.0), self.c(2.0));
        let t = self.sub(x, one);
        let sum = self.add(t, two);
        let product = self.mul(t, sum);
        let root = self.glsl(Sqrt, &[product]);
        let u = self.add(t, root);
        let limit = self.c(4096.0);
        let is_large = self.gt(x, limit);
        let value = self.log1p_or_twice(u, is_large, x);
        let inside = self.ge(x, one);
        let nan = self.c(f32::NAN);
        self.select(inside, value, nan)
    }

    fn atanh(&mut self, x: Word) -> Word {
        let a = self.abs(x);
        let (half, one, two) = (self.c(0.5), self.c(1.0), self.c(2.0));
        let top = self.mul(two, a);
        let bottom = self.sub(one, a);
        let u = self.div(top, bottom);
        let log = self.log1p(u);
        let value = self.mul(half, log);
        let inf = self.c(f32::INFINITY);
        let at_edge = self.eq(a, one);
        let value = self.select(at_edge, inf, value);
        let tiny = self.c(2.441_406_2e-4);
        let is_tiny = self.lt(a, tiny);
        let value = self.select(is_tiny, a, value);
        let value = self.copysign(value, x);
        let outside = self.gt(a, one);
        let unordered = self.op(Op::IsNan, self.boolean, &[x]);
        let outside = self.or(outside, unordered);
        let nan = self.c(f32::NAN);
        self.select(outside, nan, value)
    }

    /// One Newton step with an exact residual rounds the GPU's root correctly.
    fn sqrt(&mut self, x: Word) -> Word {
        let (scaled, is_small) = self.scale_up(x);
        let root = self.glsl(Sqrt, &[scaled]);
        let minus = self.neg(root);
        let residual = self.fma(minus, root, scaled);
        let half = self.c(0.5);
        let slope = self.div(half, root);
        let value = self.fma(residual, slope, root);
        let (down, one) = (self.c(2.0f32.powi(-32)), self.c(1.0));
        let scale = self.select(is_small, down, one);
        let value = self.mul(value, scale);
        let hardware = self.glsl(Sqrt, &[x]);
        let inside = self.normal_positive(x);
        self.select(inside, value, hardware)
    }

    fn rsqrt(&mut self, x: Word) -> Word {
        let (scaled, is_small) = self.scale_up(x);
        let y = self.glsl(InverseSqrt, &[scaled]);
        // 1 - scaled*y*y, with the rounding error of scaled*y.
        let product = self.mul(scaled, y);
        let minus = self.neg(product);
        let low = self.fma(scaled, y, minus);
        let one = self.c(1.0);
        let residual = self.fma(minus, y, one);
        let minus_low = self.neg(low);
        let residual = self.fma(minus_low, y, residual);
        let half = self.c(0.5);
        let step = self.mul(half, y);
        let value = self.fma(step, residual, y);
        let up = self.c(2.0f32.powi(32));
        let scale = self.select(is_small, up, one);
        let value = self.mul(value, scale);
        let hardware = self.glsl(InverseSqrt, &[x]);
        let inside = self.normal_positive(x);
        self.select(inside, value, hardware)
    }

    /// Small arguments times 2^64, so that the residual is not flushed.
    fn scale_up(&mut self, x: Word) -> (Word, Word) {
        let small = self.c(2.0f32.powi(-64));
        let is_small = self.lt(x, small);
        let (up, one) = (self.c(2.0f32.powi(64)), self.c(1.0));
        let scale = self.select(is_small, up, one);
        (self.mul(x, scale), is_small)
    }

    /// x - y*trunc(x/y) without rounding: exact while |x/y| is below 2^21 (every half argument).
    /// Mesa's own answer keeps the rounding errors of the quotient and of the product.
    fn fmod(&mut self, x: Word, y: Word, half: bool) -> Word {
        let (mut a, b) = (self.abs(x), self.abs(y));
        if half {
            // A multiple of b comes off first: the half quotient can reach 2^40.
            let up = self.c(1_048_576.0);
            let multiple = self.mul(b, up);
            a = self.remainder(a, multiple);
        }
        let value = self.remainder(a, b);
        self.copysign(value, x)
    }

    /// a mod b for a >= 0, b >= 0.
    fn remainder(&mut self, a: Word, b: Word) -> Word {
        let quotient = self.div(a, b);
        let q = self.glsl(Trunc, &[quotient]);
        let minus_q = self.neg(q);
        let r = self.fma(minus_q, b, a);
        // The rounded quotient can be one off either way.
        let (zero, one, minus_one) = (self.c(0.0), self.c(1.0), self.c(-1.0));
        let low = self.lt(r, zero);
        let high = self.ge(r, b);
        let step = self.select(high, one, zero);
        let step = self.select(low, minus_one, step);
        let q = self.add(q, step);
        let minus_q = self.neg(q);
        let value = self.fma(minus_q, b, a);
        // 0 * inf is NaN, but a mod inf is a.
        let inf = self.c(f32::INFINITY);
        let unbounded = self.eq(b, inf);
        let finite = self.finite(a);
        let unbounded = self.and(unbounded, finite);
        self.select(unbounded, a, value)
    }

    /// x^y for a positive normal x and finite y: log2(x) as two floats, so that y * log2(x) keeps
    /// enough digits.
    fn pow_magnitude(&mut self, x: Word, y: Word) -> Word {
        let (e, f) = self.split(x);
        // s = f/(2+f) as two floats; ln(1+f) = 2s + 2s^3/3 + 2s^5/5 + ...
        let two = self.c(2.0);
        let d = self.add(two, f);
        let head = self.sub(d, two);
        let d_low = self.sub(f, head);
        let s = self.div(f, d);
        let minus_s = self.neg(s);
        let residual = self.fma(minus_s, d, f);
        let residual = self.fma(minus_s, d_low, residual);
        let s_low = self.div(residual, d);
        let z = self.mul(s, s);
        let series = self.poly(z, &[2.0 / 9.0, 2.0 / 7.0, 0.4, 2.0 / 3.0]);
        let cube = self.mul(z, s);
        let tail = self.mul(cube, series);
        let twice_low = self.mul(two, s_low);
        let tail = self.add(tail, twice_low);
        let twice = self.mul(two, s);
        let high = self.add(twice, tail);
        let part = self.sub(high, twice);
        let low = self.sub(tail, part);
        // times log2(e)
        let exact = std::f64::consts::LOG2_E;
        let (le, le_low) = (exact as f32, (exact - f64::from(exact as f32)) as f32);
        let (le, le_low) = (self.c(le), self.c(le_low));
        let product = self.mul(high, le);
        let minus = self.neg(product);
        let error = self.fma(high, le, minus);
        let error = self.fma(high, le_low, error);
        let error = self.fma(low, le, error);
        // plus the exponent
        let sum = self.add(e, product);
        let part = self.sub(sum, e);
        let sum_low = self.sub(product, part);
        let sum_low = self.add(sum_low, error);
        let log = self.add(sum, sum_low);
        let part = self.sub(log, sum);
        let log_low = self.sub(sum_low, part);
        // times y, then 2^ of both parts
        let z = self.mul(y, log);
        let minus = self.neg(z);
        let error = self.fma(y, log, minus);
        let error = self.fma(y, log_low, error);
        let power = self.glsl(Exp2, &[z]);
        let ln2 = self.c(std::f32::consts::LN_2);
        let error = self.mul(error, ln2);
        let corrected = self.fma(power, error, power);
        let zero = self.c(0.0);
        let inf = self.c(f32::INFINITY);
        let above = self.gt(power, zero);
        let below = self.lt(power, inf);
        let inside = self.and(above, below);
        self.select(inside, corrected, power)
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn reduction_parts_sum_to_half_pi() {
        let sum: f64 = super::HALF_PI_PARTS.iter().map(|&p| f64::from(p)).sum();
        assert!((sum - std::f64::consts::FRAC_PI_2).abs() < 1e-14);
    }
}

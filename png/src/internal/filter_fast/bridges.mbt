// The SIMD operations of the Up filter, which a proved function's body
// cannot hold: each is trusted, as PROOFS.md lists, and backed by
// bridges_wbtest.mbt. Their contracts state only where they read and write.

///|
/// Sixteen bytes of `a` from `off`, which must lie within it.
#cfg(any(target="native", target="wasm"))
fn load16(
  a : FixedArray[Byte],
  off : Int32,
) -> V128 where {
  proof_axiomatized: true,
  proof_require: 0 <= off && off + 16 <= a.length(),
  proof_ensure: _result => true,
} {
  @simd.v128_load(a, off)
}

///|
/// Writes `v` over sixteen bytes of `a` from `off`, which must lie within it.
#cfg(any(target="native", target="wasm"))
fn store16(
  a : FixedArray[Byte],
  off : Int32,
  v : V128,
) -> Unit where {
  proof_axiomatized: true,
  proof_require: 0 <= off && off + 16 <= a.length(),
  proof_ensure: true,
} {
  @simd.v128_store(a, off, v)
}

///|
/// The sixteen bytes of `x` plus those of `y`, each wrapped to a byte.
#cfg(any(target="native", target="wasm"))
fn add16(
  x : V128,
  y : V128,
) -> V128 where {
  proof_axiomatized: true,
  proof_require: true,
  proof_ensure: _result => true,
} {
  @simd.i8x16_add(x, y)
}

///|
/// Writes the first four bytes of `v` over `a[off:off + 4]`, which must lie
/// within it.
#cfg(any(target="native", target="wasm"))
fn store4(
  a : FixedArray[Byte],
  off : Int32,
  v : V128,
) -> Unit where {
  proof_axiomatized: true,
  proof_require: 0 <= off && off + 4 <= a.length(),
  proof_ensure: true,
} {
  @simd.v128_store32_lane(a, off, v, 0)
}

///|
/// Average's prediction for each byte: `(a + b) / 2`, rounded down.
/// `i8x16_avgr_u` rounds up, so the low bit of `a ^ b` comes off.
#cfg(any(target="native", target="wasm"))
fn avg16(
  a : V128,
  b : V128,
) -> V128 where {
  proof_axiomatized: true,
  proof_require: true,
  proof_ensure: _result => true,
} {
  @simd.i8x16_sub(
    @simd.i8x16_avgr_u(a, b),
    @simd.v128_and_(@simd.v128_xor(a, b), @simd.i8x16_splat(b'\x01')),
  )
}

///|
/// Paeth's prediction (`@filter.paeth`) for each of the first eight bytes,
/// from the byte on the left `a`, the one above `b` and the one above left
/// `c`, as libpng's SSE2 filter computes it: the distances in 16-bit lanes,
/// the nearest picked with ties going to `a`, then `b`. The upper eight
/// bytes of the result are those of the lower eight again.
#cfg(any(target="native", target="wasm"))
fn paeth16(
  a : V128,
  b : V128,
  c : V128,
) -> V128 where {
  proof_axiomatized: true,
  proof_require: true,
  proof_ensure: _result => true,
} {
  let a = @simd.i16x8_extend_low_i8x16_u(a)
  let b = @simd.i16x8_extend_low_i8x16_u(b)
  let c = @simd.i16x8_extend_low_i8x16_u(c)
  // |p - a| = |b - c|, |p - b| = |a - c| and |p - c| = |a + b - 2c|.
  let pa = @simd.i16x8_abs(@simd.i16x8_sub(b, c))
  let pb = @simd.i16x8_abs(@simd.i16x8_sub(a, c))
  let pc = @simd.i16x8_abs(
    @simd.i16x8_sub(@simd.i16x8_add(a, b), @simd.i16x8_add(c, c)),
  )
  let least = @simd.i16x8_min_s(pc, @simd.i16x8_min_s(pa, pb))
  let nearest = @simd.v128_bitselect(
    a,
    @simd.v128_bitselect(b, c, @simd.i16x8_eq(least, pb)),
    @simd.i16x8_eq(least, pa),
  )
  @simd.i8x16_narrow_i16x8_u(nearest, nearest)
}

///|
/// FLG bits (RFC 1952 section 2.3.1): the data is probably text.
pub const FTEXT : Int32 = 1

///|
/// A CRC-16 of the header follows its other fields.
pub const FHCRC : Int32 = 2

///|
/// An extra field follows the fixed part: a 2-byte length, then the bytes.
pub const FEXTRA : Int32 = 4

///|
/// A zero-terminated file name follows.
pub const FNAME : Int32 = 8

///|
/// A zero-terminated comment follows.
pub const FCOMMENT : Int32 = 16

///|
/// The size of the fixed part of a header: ID1, ID2, CM, FLG, MTIME, XFL, OS.
pub const FIXED_SIZE : Int32 = 10

///|
/// The fixed part of a member's header.
#derive(Eq, @debug.Debug)
pub(all) struct Fixed {
  flags : Int32
  mtime : UInt32
  xfl : Byte
  os : Byte
}

///|
/// Whether `start`, the first one or two bytes after a member, can begin
/// another member: ID1 and ID2 are 0x1f and 0x8b.
pub fn begins_member(start : BytesView) -> Bool {
  start.length() >= 1 &&
  start[0] == b'\x1f' &&
  (start.length() == 1 || start[1] == b'\x8b')
}

///|
/// The bytes of a header that `check_start` judges: ID1, ID2, CM and FLG.
pub const START_SIZE : Int32 = 4

///|
/// Checks the first `START_SIZE` bytes of a header, as zlib does before it
/// reads more: the magic number, the compression method (8, DEFLATE, is the
/// only one) and the flags, none of the reserved ones set.
pub fn check_start(b : BytesView) -> Result[Unit, String] {
  match
    start_refusal(b[0].to_int(), b[1].to_int(), b[2].to_int(), b[3].to_int()) {
    0 => Ok(())
    1 => Err("not a gzip stream (the magic number is not 1f 8b)")
    2 => Err("compression method \{b[2].to_int()} is not DEFLATE (8)")
    _ => Err("reserved header flags are set (FLG \{b[3].to_int()})")
  }
}

///|
/// Why `check_start` refuses a header that starts with ID1, ID2, CM and FLG:
/// 0 for not at all, 1 for the magic number, 2 for the compression method,
/// 3 for a reserved flag.
fn start_refusal(
  id1 : Int32,
  id2 : Int32,
  cm : Int32,
  flg : Int32,
) -> Int32 where {
  proof_require: start_pre(id1, id2, cm, flg),
  proof_ensure: result => result == spec_start_refusal(id1, id2, cm, flg),
} {
  if id1 != 0x1f || id2 != 0x8b {
    1
  } else if cm != 8 {
    2
  } else if @proof_bits.shr(flg, 5) != 0 {
    3
  } else {
    0
  }
}

///|
/// Reads the fixed part of a header, `FIXED_SIZE` bytes, checking its start
/// as `check_start` does.
pub fn parse_fixed(b : BytesView) -> Result[Fixed, String] {
  if check_start(b[0:START_SIZE]) is Err(message) {
    return Err(message)
  }
  Ok({ flags: b[3].to_int(), mtime: le32(b[4:8]), xfl: b[8], os: b[9], })
}

///|
/// The little-endian value of two bytes: XLEN, or a header's CRC-16.
pub fn le16(b : BytesView) -> Int32 {
  le16_of(b[0].to_int(), b[1].to_int())
}

///|
/// The value of the bytes `lo` and `hi`, `lo` first.
fn le16_of(
  lo : Int32,
  hi : Int32,
) -> Int32 where {
  proof_require: @proof_bits.is_byte(lo) && @proof_bits.is_byte(hi),
  proof_ensure: result => result == lo + 256 * hi && result <= 65535,
} {
  lo + @proof_bits.shl(hi, 8)
}

///|
/// The header field that comes first from `from` on, of the extra field
/// (0), the name (1), the comment (2) and the header's CRC-16 (3), as FLG
/// `flags` announces them: 4, the data, when none is left. RFC 1952 orders
/// them so, and gives them the flag bits 2, 3, 4 and 1.
pub fn next_field(
  flags : Int32,
  from : Int32,
) -> Int32 where {
  proof_require: next_field_pre(flags, from),
  proof_ensure: result => result == spec_next_field(flags, from),
} {
  if from <= 0 && flag_set(flags, 2) {
    0
  } else if from <= 1 && flag_set(flags, 3) {
    1
  } else if from <= 2 && flag_set(flags, 4) {
    2
  } else if from <= 3 && flag_set(flags, 1) {
    3
  } else {
    4
  }
}

///|
/// Whether bit `bit` of the byte `flags` is set.
fn flag_set(
  flags : Int32,
  bit : Int32,
) -> Bool where {
  proof_require: @proof_bits.is_byte(flags) && 0 <= bit && bit < 8,
  proof_ensure: result => result == (flag_bit(flags, bit) == 1),
} {
  @proof_bits.low_bits(@proof_bits.shr(flags, bit), 1) == 1
}

///|
/// The little-endian value of four bytes.
pub fn le32(b : BytesView) -> UInt32 {
  b[0].to_uint() |
  (b[1].to_uint() << 8) |
  (b[2].to_uint() << 16) |
  (b[3].to_uint() << 24)
}

///|
/// Checks a header's CRC-16, two bytes, against `crc`: the CRC-32 of the
/// header bytes before it, whose low 16 bits it holds.
pub fn check_header_crc(crc : UInt32, b : BytesView) -> Result[Unit, String] {
  if le16(b).reinterpret_as_uint() != (crc & 0xFFFF) {
    return Err("the header's CRC-16 (FHCRC) does not match the header")
  }
  Ok(())
}

///|
/// Checks the first half of a member's trailer, CRC32, 4 bytes, against
/// `crc`, the CRC-32 of the data. zlib checks it before it reads ISIZE.
pub fn check_crc(crc : UInt32, b : BytesView) -> Result[Unit, String] {
  if le32(b) != crc {
    return Err("the CRC-32 of the data does not match the member's")
  }
  Ok(())
}

///|
/// Checks the second half of a member's trailer, ISIZE, 4 bytes, against
/// `size`, the length of the data modulo 2^32.
pub fn check_size(size : UInt32, b : BytesView) -> Result[Unit, String] {
  if le32(b) != size {
    return Err("the length of the data does not match the member's (ISIZE)")
  }
  Ok(())
}

///|
pub extend Fixed with Eq::{equal, not_equal}

///|
pub extend Fixed with @debug.Debug::{to_repr}

///|
/// The longest extra field a header can hold: its length, XLEN, is 2 bytes.
pub const MAX_EXTRA : Int32 = 65535

///|
/// Whether a header with these variable fields can be written: the extra
/// field fits XLEN, and the name and the comment, which a zero byte ends,
/// hold none. Whether the extra field is a well-formed sequence of
/// subfields is not checked: RFC 1952 asks it, but no decoder relies on it.
pub fn writable(extra : Bytes?, name : Bytes?, comment : Bytes?) -> Bool {
  !(extra is Some(e) && e.length() > MAX_EXTRA) &&
  !(name is Some(n) && n.find(b"\x00") is Some(_)) &&
  !(comment is Some(c) && c.find(b"\x00") is Some(_))
}

///|
/// The bytes of a member's header with these fields, as `parse_fixed` and a
/// decoder read them back: the fixed part (FLG with FTEXT, FEXTRA, FNAME
/// and FCOMMENT for the fields given, never FHCRC), then XLEN and the extra
/// field, the name and its zero, the comment and its zero. The fields must
/// be `writable`.
pub fn build(
  text~ : Bool,
  mtime~ : UInt32,
  xfl~ : Byte,
  os~ : Byte,
  extra~ : Bytes?,
  name~ : Bytes?,
  comment~ : Bytes?,
) -> Bytes {
  let flags = (if text { FTEXT } else { 0 }) |
    (if extra is Some(_) { FEXTRA } else { 0 }) |
    (if name is Some(_) { FNAME } else { 0 }) |
    (if comment is Some(_) { FCOMMENT } else { 0 })
  let out = Buffer()
  out.write_bytesview(b"\x1f\x8b\x08")
  out.write_byte(flags.to_byte())
  out.write_bytesview(put_le32(mtime))
  out.write_byte(xfl)
  out.write_byte(os)
  if extra is Some(e) {
    out.write_byte(e.length().to_byte())
    out.write_byte((e.length() >> 8).to_byte())
    out.write_bytesview(e)
  }
  if name is Some(n) {
    out.write_bytesview(n)
    out.write_byte(b'\x00')
  }
  if comment is Some(c) {
    out.write_bytesview(c)
    out.write_byte(b'\x00')
  }
  out.to_bytes()
}

///|
/// The four little-endian bytes of `value`.
pub fn put_le32(value : UInt32) -> Bytes {
  [
    value.to_byte(),
    (value >> 8).to_byte(),
    (value >> 16).to_byte(),
    (value >> 24).to_byte(),
  ]
}

///|
/// A member's trailer: the CRC-32 of the data, then its length modulo 2^32,
/// ISIZE, both little-endian, as `check_crc` and `check_size` read them.
pub fn trailer(crc : UInt32, size : UInt32) -> Bytes {
  put_le32(crc) + put_le32(size)
}

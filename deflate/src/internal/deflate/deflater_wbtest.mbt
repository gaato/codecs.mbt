///|
test "memory: the buffers, the match finder, the sequences and the codes" {
  let sizes = (level : Int32) => {
    let d = Deflater::new(level~)
    let mf = match (d.hc, d.ht) {
      (Some(hc), _) => hc.memory_usage()
      (_, Some(ht)) => ht.memory_usage()
      _ => 0
    }
    // The counts, codes and statistics of a block, and the code maker.
    let small = d.memory_usage() -
      d.buf.length() -
      d.out.length() -
      mf -
      6 * d.seq_offset.length()
    (
      d.buf.length(),
      d.out.length(),
      mf,
      d.seq_offset.length(),
      small,
      d.memory_usage(),
    )
  }
  debug_inspect(sizes(0), content="(65536, 65541, 0, 0, 0, 131077)")
  debug_inspect(
    sizes(1),
    content="(104447, 65803, 131072, 8193, 11468, 361948)",
  )
  debug_inspect(
    sizes(4),
    content="(104447, 65803, 262144, 16385, 11468, 542172)",
  )
  debug_inspect(
    sizes(6),
    content="(104447, 66147, 262144, 16385, 11468, 542516)",
  )
}

///|
/// The symbols 0 to `k - 1` in an order where every pair of them follows
/// once (a de Bruijn sequence of order 2, cyclic), by the classic recursion.
fn pairs_once(k : Int32) -> Array[Int32] {
  let a = FixedArray::make(3, 0)
  let out = []
  fn db(t : Int32, p : Int32) -> Unit {
    if t > 2 {
      if 2 % p == 0 {
        for i in 1..<=p {
          out.push(a[i])
        }
      }
    } else {
      a[t] = a[t - p]
      db(t + 1, p)
      for j in (a[t - p] + 1)..<k {
        a[t] = j
        db(t + 1, t)
      }
    }
  }
  db(1, 1)
  out
}

///|
/// Tokens of `width` bytes, each with a first byte of its own: with three,
/// 150 of them, every pair of tokens once in 67,500 bytes, so that each
/// token matches the last time it came, a few hundred bytes back, for its
/// own bytes and no further, and a block's sequences run out before its
/// bytes do. With four, 256 tokens drawn at random, for level 1, which takes
/// no match shorter than 4.
fn short_matches(n : Int32, width : Int32) -> Bytes {
  let count = if width == 3 { 150 } else { 256 }
  let tokens = FixedArray::makei(count, i => {
    Array::makei(width, k => ((i * (6 * k + 1) + 37 * k) % 256).to_byte())
  })
  let order = if width == 3 {
    pairs_once(count)
  } else {
    let mut state : UInt32 = 1950
    Array::makei(n / width + 1, _ => {
      state = state * 1664525 + 1013904223
      (state >> 24).reinterpret_as_int()
    })
  }
  let out = Buffer()
  while out.length() < n {
    for t in order {
      for b in tokens[t] {
        out.write_byte(b)
      }
    }
  }
  out.to_bytes()[:n].to_owned()
}

///|
test "a block ends when its sequences fill the store" {
  for level in [1, 2, 6, 9] {
    // Level 1 finds matches of 4 bytes or more, and stops at 8,192.
    let input = short_matches(300000, if level == 1 { 4 } else { 3 })
    let d = Deflater::new(level~)
    let none = FixedArray::make(0, b'\x00')
    let room = FixedArray::make(4096, b'\x00')
    let mut pos = 0
    let mut most = 0
    let mut blocks = 0
    let out = Buffer()
    while !d.is_finished() {
      // With no room, a step stops right after writing a block, and the
      // store still holds that block's sequences.
      let status = d.step_into(input[pos:], none, action=Finish)
      pos += d.last_consumed()
      if status is NeedMoreOutput {
        assert_true(d.nseq <= d.seq_cap)
        most = most.max(d.nseq)
        blocks += 1
      }
      ignore(d.step_into(input[pos:], room, action=Finish))
      pos += d.last_consumed()
      out.write_bytesview(Bytes::from_array(room[:d.last_produced()]))
    }
    assert_eq(most, d.seq_cap, msg="level \{level}")
    assert_true(blocks > 1)
    // The stream decodes, through this module's decoder.
    let inflater = @inflate.Inflater::new()
    let back = FixedArray::make(400000, b'\x00')
    let status = inflater.step_into(out.to_bytes(), back, end=true) catch {
      _ => fail("the stream does not decode")
    }
    assert_eq(status, Done)
    assert_eq(Bytes::from_array(back[:inflater.last_produced()]), input)
  }
}

///|
test "put writes the low bits of each value, least significant first, and align pads" {
  let mut state = 1951UL
  let next = bound => {
    state = state * 6364136223846793005UL + 1442695040888963407UL
    (state >> 33).to_int() % bound
  }
  for round in 0..<200 {
    let d = Deflater::new(level=6)
    // The bits a model writes: one per entry, least significant first.
    let model : Array[Int32] = []
    for _ in 0..<(1 + next(300)) {
      let n = next(17)
      // High bits above `n` must not reach the stream.
      let value = next(1 << 30)
      d.put(value, n)
      for i in 0..<n {
        model.push((value >> i) & 1)
      }
      if next(10) == 0 {
        d.align()
        while model.length() % 8 != 0 {
          model.push(0)
        }
      }
    }
    d.align()
    while model.length() % 8 != 0 {
      model.push(0)
    }
    assert_eq(d.bitcount, 0)
    assert_eq(d.out_pos, model.length() / 8, msg="round \{round}")
    for i in 0..<d.out_pos {
      let mut byte = 0
      for b in 0..<8 {
        byte = byte | (model[8 * i + b] << b)
      }
      assert_eq(d.out[i].to_int(), byte, msg="round \{round} byte \{i}")
    }
  }
}

///|
test "a Deflater holds what memory_bound says" {
  for level in -2..<=13 {
    assert_eq(
      Deflater::new(level~).memory_usage(),
      memory_bound(level).to_int(),
      msg="level \{level}",
    )
    let reduction = if effective_level(level) >= 10 {
      8 * (32768 - 512)
    } else {
      0
    }
    assert_eq(
      Deflater::new(level~, dictionary=b"abc", window_bits=9).memory_usage(),
      memory_bound(level).to_int() - reduction,
    )
  }
}

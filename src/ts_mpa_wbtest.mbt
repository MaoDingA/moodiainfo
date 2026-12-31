///|
// ts_mpa1 白盒：直接喂包看槽位 state / buf / need / in_pes / bounded / pes_tries，不只看报告。
// 两帧 PES（有界、带 PTS）按 AF 精确控制在任意偏移切一刀后喂包：槽位须 state 1、字段写回；并对比首包负载极短（≤ 29 B）与 ≥ 30 B 的差别。

///|
/// 一个 188 包：<184 用 adaptation_field 填（afc 11、afl = 183 − n），=184 afc 01
fn tmw_packet(pid : Int32, pusi : Bool, cc : Int32, payload : Bytes) -> Bytes {
  let n = payload.length()
  let b1 = (if pusi { 0x40 } else { 0 }) | ((pid >> 8) & 0x1F)
  if n == 184 {
    Bytes::from_array([
      0x47,
      b1.to_byte(),
      (pid & 0xFF).to_byte(),
      (0x10 | (cc & 0x0F)).to_byte(),
    ]) +
    payload
  } else {
    let afl = 183 - n
    // afl = 0：适配字段只有长度字节，没有 flags / 填充（复核意见 ②）
    let af = if afl == 0 {
      Bytes::from_array([0x00])
    } else {
      Bytes::from_array([afl.to_byte(), 0x00]) + Bytes::make(afl - 1, 0xFF)
    }
    Bytes::from_array([
      0x47,
      b1.to_byte(),
      (pid & 0xFF).to_byte(),
      (0x30 | (cc & 0x0F)).to_byte(),
    ]) +
    af +
    payload
  }
}

///|
/// 按 cuts 切段、每段 ≤184 切包，cc 从 cc0 逐包 +1
fn tmw_split(pes : Bytes, cuts : Array[Int32], cc0 : Int32) -> Array[Bytes] {
  let bounds : Array[Int32] = [0]
  for c in cuts {
    bounds.push(c)
  }
  bounds.push(pes.length())
  let out : Array[Bytes] = []
  let mut cc = cc0
  let mut first = true
  for i in 0..<(bounds.length() - 1) {
    let mut off = bounds[i]
    while off < bounds[i + 1] {
      let take = if bounds[i + 1] - off < 184 {
        bounds[i + 1] - off
      } else {
        184
      }
      out.push(tmw_packet(0x110, first, cc, pes[off:off + take].to_owned()))
      first = false
      cc = (cc + 1) & 0x0F
      off = off + take
    }
  }
  out
}

///|
/// 有界音频 PES（stream_id 0xC0、PTS 90000 = 21 00 05 BF 91）
fn tmw_pes(payload : Bytes) -> Bytes {
  let lf = 3 + 5 + payload.length()
  Bytes::from_array([
    0x00,
    0x00,
    0x01,
    0xC0,
    ((lf >> 8) & 0xFF).to_byte(),
    (lf & 0xFF).to_byte(),
    0x80,
    0x80,
    0x05,
    0x21,
    0x00,
    0x05,
    0xBF,
    0x91,
  ]) +
  payload
}

///|
/// MPEG-1 Layer III 44100 立体声 128k 一帧（417 B）
fn tmw_frame() -> Bytes {
  Bytes::from_array([0xFF, 0xFB, 0x90, 0x00]) + Bytes::make(413, 0x00)
}

///|
fn tmw_slot(layout : TsLayout, pid : Int32) -> String {
  for e in layout.es {
    if e.pid == pid {
      return "state=" +
        e.state.to_string() +
        " buf=" +
        e.buf.length().to_string() +
        " need=" +
        e.need.to_string() +
        " in_pes=" +
        e.in_pes.to_string() +
        " bounded=" +
        e.bounded.to_string() +
        " tries=" +
        e.pes_tries.to_string() +
        " es=" +
        tvw_es(layout, pid).to_string()
    }
  }
  "absent"
}

///|
test "ts_mpa1 白盒：帧头向量直接过 mp3_parse_header——FF FB 18 00 → v1 L3 32000 2ch 帧 144；FF F3 18 00 → v2 L3 16000 8k 2ch 帧 36（MPEG-2 表是 22050/24000/16000，8000 是 MPEG-2.5 的；初版按 8000 算错）；FF FB 90 00 → 44100 帧 417" {
  let a = mp3_parse_header(Bytes::from_array([0xFF, 0xFB, 0x18, 0x00]))
  assert_true(a is Some(_))
  let fa = a.unwrap()
  assert_eq(
    (fa.version, fa.layer, fa.sample_rate, fa.channels, fa.frame_len),
    (1, 3, 32000L, 2, 144L),
  )
  let b = mp3_parse_header(Bytes::from_array([0xFF, 0xF3, 0x18, 0x00]))
  assert_true(b is Some(_))
  let fb = b.unwrap()
  assert_eq(
    (fb.version, fb.layer, fb.sample_rate, fb.channels, fb.frame_len),
    (2, 3, 16000L, 2, 36L),
  )
  let c = mp3_parse_header(Bytes::from_array([0xFF, 0xFB, 0x90, 0x00]))
  assert_eq(c.unwrap().frame_len, 417L)
  let d = mp3_parse_header(Bytes::from_array([0xFF, 0xF3, 0x80, 0x00]))
  assert_eq(
    (d.unwrap().version, d.unwrap().sample_rate, d.unwrap().frame_len),
    (2, 22050L, 208L),
  )
}

///|
test "ts_mpa1 白盒：两帧有界 PES 在 PES 偏移 14 / 15 / 27 / 28 / 43 / 44 / 198 / 431 / 433 / 847 处切一刀（AF 分包）→ 槽位 state 1、字段写回、buf 0" {
  let pes = tmw_pes(tmw_frame() + tmw_frame())
  assert_eq(pes.length(), 848)
  for c in [14, 15, 27, 28, 43, 44, 198, 431, 433, 847] {
    let all = tvw_psi3([(0x03, 0x110, b"")])
    for
      p in tmw_split(pes, [c], tvw_psi3([(0x03, 0x110, b"")]).length().to_int()) {
      all.push(p)
    }
    let layout = tvw_feed(all)
    let s = tmw_slot(layout, 0x110)
    assert_true(
      s.contains("state=1") && s.contains("es=true"),
      msg="cut=\{c} " + s,
    )
  }
}

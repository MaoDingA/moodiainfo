///|
// MPEG-2 PS 读取边界补测（只测试与证据，不动产品）：黑盒经公开 probe。
// 夹具用「按需合成」的记录型 Reader：真实前缀（pack + 系统头 + PSM + 两个 PES，89 字节）+ 虚拟重复单元（填充 PES 包
// `00 00 01 BE len` + 0xFF，或 pack 头 + 填充包）+ 可选末单元 + 终止码；read(at,len) 按位置逐字节合成，不分配整文件、不拼接大数组。
// 记录每次请求（次数 / 长度 / 实回 / 空读 / 重复区间 / 最大末端），分开 probe 的 16 / 512 头窗与 ps_walk 之后的读窗。
// 口径：窗读连带读到的载荷字节是「物理请求」，产品按声明长度跳过不解析——不得写成「载荷零读取」。
// 上限（ps.mbt 常量）：读窗 4096 次、实回 4 MiB、PES 65536、pack 16384、单窗 4096 字节；全局预算 64 MiB 公开路径触不到（白盒另核）。

///|
fn lim_hex(hex : String) -> Bytes {
  let out : Array[Byte] = []
  let mut i = 0
  while i + 1 < hex.length() {
    let hi = hex[i].to_int()
    let lo = hex[i + 1].to_int()
    let hv = if hi >= 'a'.to_int() {
      hi - 'a'.to_int() + 10
    } else if hi >= 'A'.to_int() {
      hi - 'A'.to_int() + 10
    } else {
      hi - '0'.to_int()
    }
    let lv = if lo >= 'a'.to_int() {
      lo - 'a'.to_int() + 10
    } else if lo >= 'A'.to_int() {
      lo - 'A'.to_int() + 10
    } else {
      lo - '0'.to_int()
    }
    out.push((hv * 16 + lv).to_byte())
    i = i + 2
  }
  Bytes::from_array(out)
}

///|
/// pack 头：SCR 0、速率 64、reserved 11111、无填充
fn lim_pack() -> Bytes {
  lim_hex("000001BA440004000401000103F8")
}

///|
/// 系统头：rate_bound 64、audio_bound 1 / video_bound 1、条目音频 0xC0 + 视频 0xE0
fn lim_sys() -> Bytes {
  lim_hex("000001BB000C80008104217FC0C020E0E028")
}

///|
/// PSM v0：0x02 → 0xE0、0x03 → 0xC0（CRC 由 ps_crc.mbtx 独立算，与 ps_test 同一字面量）
fn lim_psm() -> Bytes {
  lim_hex("000001BC0012A0FF0000000802E0000003C00000588CC3BF")
}

///|
/// 视频 PES（PTS）18 字节、音频 PES 15 字节
fn lim_pes_e0() -> Bytes {
  lim_hex("000001E0000C8080052100010001000001B3")
}

///|
fn lim_pes_c0() -> Bytes {
  lim_hex("000001C00009800000FFFFFFFFFFFF")
}

///|
/// 真实前缀：pack + 系统头 + PSM + PES E0 + PES C00 = 89 字节（两条已证轨在这里）
fn lim_prefix() -> Bytes {
  lim_pack() + lim_sys() + lim_psm() + lim_pes_e0() + lim_pes_c0()
}

///|
/// 填充 PES 包（Table 2-21 例外流，长度后直接数据）：6 + len 字节
fn lim_padding(len : Int32) -> Bytes {
  Bytes::from_array([
    0x00,
    0x00,
    0x01,
    0xBE,
    ((len >> 8) & 0xFF).to_byte(),
    (len & 0xFF).to_byte(),
  ]) +
  Bytes::make(len, 0xFF)
}

///|
/// pack 单元：pack 头 + 1 字节填充包（7 字节）= 21 字节
fn lim_pack_unit() -> Bytes {
  lim_pack() + lim_padding(1)
}

///|
/// 记录型按需合成 Reader：虚拟文件 = prefix + unit × units + last + tail
struct LimReader {
  prefix : Bytes
  units : Int64
  unit : Bytes
  last : Bytes
  tail : Bytes
  /// 短读上限（0 = 不限），只对 at ≥ give_from 的请求生效
  mut max_give : Int32
  mut give_from : Int64
  /// 命中该起点时回空（-1 = 无）
  mut empty_at : Int64
  /// 从该起点起抛 I/O 错（-1 = 无）
  mut fail_from : Int64
  mut calls : Int32
  mut req : Int64
  mut got : Int64
  mut empties : Int32
  mut max_end : Int64
  mut overlaps : Int32
  mut last_end : Int64
  ats : Array[Int64]
}

///|
fn lim_len(r : LimReader) -> Int64 {
  r.prefix.length().to_int64() +
  r.units * r.unit.length().to_int64() +
  r.last.length().to_int64() +
  r.tail.length().to_int64()
}

///|
/// 位置 → 字节（不整文件分配）
fn lim_byte(r : LimReader, pos : Int64) -> Byte {
  let p = r.prefix.length().to_int64()
  if pos < p {
    return r.prefix[pos.to_int()]
  }
  let u = r.unit.length().to_int64()
  let ub = p + r.units * u
  if pos < ub {
    let o = (pos - p) % u
    return r.unit[o.to_int()]
  }
  let lb = ub + r.last.length().to_int64()
  if pos < lb {
    return r.last[(pos - ub).to_int()]
  }
  r.tail[(pos - lb).to_int()]
}

///|
impl @moodiainfo.Reader for LimReader with fn length(self : LimReader) -> Int64 raise @moodiainfo.ReaderError {
  lim_len(self)
}

///|
impl @moodiainfo.Reader for LimReader with fn read(
  self : LimReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  if self.fail_from >= 0L && at >= self.fail_from {
    raise @moodiainfo.ReaderError::Io(source="lim fixture: io error")
  }
  self.calls = self.calls + 1
  self.req = self.req + len.to_int64()
  let n = @moodiainfo.readable_count(length=lim_len(self), at~, len~)
  let mut give = n
  if self.max_give > 0 && at >= self.give_from && give > self.max_give {
    give = self.max_give
  }
  if self.empty_at >= 0L && at == self.empty_at {
    give = 0
  }
  self.ats.push(at)
  if give == 0 {
    self.empties = self.empties + 1
    return b""
  }
  let out : Array[Byte] = []
  for k in 0..<give {
    out.push(lim_byte(self, at + k.to_int64()))
  }
  self.got = self.got + give.to_int64()
  if at + give.to_int64() > self.max_end {
    self.max_end = at + give.to_int64()
  }
  // 重复区间：新请求起点落在上一次请求范围内（probe 自己的头窗 16 → 512 同在 0 起，不计）
  if at < self.last_end && at > 0L {
    self.overlaps = self.overlaps + 1
  }
  self.last_end = at + give.to_int64()
  Bytes::from_array(out)
}

///|
fn lim_reader(
  prefix : Bytes,
  units~ : Int64,
  unit~ : Bytes,
  last~ : Bytes,
  tail~ : Bytes,
) -> LimReader {
  {
    prefix,
    units,
    unit,
    last,
    tail,
    max_give: 0,
    give_from: 0L,
    empty_at: -1L,
    fail_from: -1L,
    calls: 0,
    req: 0L,
    got: 0L,
    empties: 0,
    max_end: 0L,
    overlaps: 0,
    last_end: 0L,
    ats: [],
  }
}

///|
/// 整份真实字节当文件（单元 0）
fn lim_mem(file : Bytes) -> LimReader {
  lim_reader(file, units=0L, unit=lim_padding(1), last=b"", tail=b"")
}

///|
/// 填充单元（4206 字节：每单元都要一次新读窗）
fn lim_unit_4206() -> Bytes {
  lim_padding(4200)
}

///|
fn lim_tag(r : @moodiainfo.Report, key : String) -> String? {
  let mut out : String? = None
  for t in r.tags {
    if t.key == key {
      out = Some(t.value)
    }
  }
  out
}

///|
fn lim_ids(r : @moodiainfo.Report) -> Array[Int32] raise {
  let out : Array[Int32] = []
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Video(v) => out.push(v.id)
      @moodiainfo.Track::Audio(a) => out.push(a.id)
      _ => fail("unexpected track kind")
    }
  }
  out
}

///|
async test "lim 账本：基本例（93 字节）只有 probe 头窗两次（16 / 93），ps_walk 全靠缓存命中零请求；实回 109、最大末端 = 文件长、无重复区间" {
  let rd = lim_mem(lim_prefix() + lim_hex("000001B9"))
  let r = @moodiainfo.probe(rd)
  assert_eq(lim_ids(r), [0xE0, 0xC0])
  assert_eq(rd.calls, 2)
  assert_eq(rd.ats.length(), 2)
  assert_eq((rd.ats[0], rd.ats[1]), (0L, 0L))
  assert_eq(rd.req, 109L)
  assert_eq(rd.got, 16L + 93L)
  assert_eq(rd.max_end, 93L)
  assert_eq(rd.overlaps, 0)
  assert_eq(rd.empties, 0)
}

///|
async test "lim 字节上限 4 MiB（公开路径，窗 4096 实回）：K=1024 完成；K=1025 恰满后 B9 读被拦（capped、B9 不读、已证两轨保留、无额外请求）；K=1026 同；末包 4092 使 B9 落在最后一次满窗内 → 实回恰等上限且完成" {
  let b9 = lim_hex("000001B9")
  let rd1 = lim_reader(
    lim_prefix(),
    units=1024L,
    unit=lim_unit_4206(),
    last=b"",
    tail=b9,
  )
  let r1 = @moodiainfo.probe(rd1)
  assert_eq(lim_ids(r1), [0xE0, 0xC0])
  assert_eq(lim_tag(r1, "ps_scan"), None)
  // 头 2 次 + 单元读 1023 次 + B9 读 1 次；B9 读只要 4 字节
  assert_eq(rd1.calls, 1026)
  assert_eq(rd1.got, 528L + 1023L * 4096L + 4L)
  assert_eq(rd1.req, rd1.got)
  assert_eq(rd1.overlaps, 0)
  let rd2 = lim_reader(
    lim_prefix(),
    units=1025L,
    unit=lim_unit_4206(),
    last=b"",
    tail=b9,
  )
  let r2 = @moodiainfo.probe(rd2)
  assert_eq(lim_ids(r2), [0xE0, 0xC0])
  assert_eq(lim_tag(r2, "ps_scan"), Some("capped"))
  // 1024 次满窗后 layout.bytes = 4194304 = 上限，B9 位置的读被拦：请求仍是 2 + 1024
  assert_eq(rd2.calls, 1026)
  assert_eq(rd2.got, 528L + 4194304L)
  assert_true(rd2.max_end < lim_len(rd2) - 4L)
  let rd3 = lim_reader(
    lim_prefix(),
    units=1026L,
    unit=lim_unit_4206(),
    last=b"",
    tail=b9,
  )
  let r3 = @moodiainfo.probe(rd3)
  assert_eq(lim_tag(r3, "ps_scan"), Some("capped"))
  assert_eq((rd3.calls, rd3.got), (rd2.calls, rd2.got))
  // 恰满接 B9：1024 单元 + 末包 4086（4092 字节）+ B9 = 最后一次窗恰好 4096 且含 B9
  let rd4 = lim_reader(
    lim_prefix(),
    units=1024L,
    unit=lim_unit_4206(),
    last=lim_padding(4086),
    tail=b9,
  )
  let r4 = @moodiainfo.probe(rd4)
  assert_eq(lim_ids(r4), [0xE0, 0xC0])
  assert_eq(lim_tag(r4, "ps_scan"), None)
  assert_eq(rd4.calls, 1026)
  assert_eq(rd4.got, 528L + 4194304L)
  assert_eq(rd4.max_end, lim_len(rd4))
}

///|
async test "lim 读次上限 4096（公开路径，短读 Reader 每次 ≤ 500）：K=4095 / 4096 完成（4096 次恰满接 B9）、K=4097 超一后 B9 读被拦（capped）；累计请求 ≫ 实回" {
  let b9 = lim_hex("000001B9")
  let rd1 = lim_reader(
    lim_prefix(),
    units=4095L,
    unit=lim_unit_4206(),
    last=b"",
    tail=b9,
  )
  rd1.max_give = 500
  rd1.give_from = 89L
  let r1 = @moodiainfo.probe(rd1)
  assert_eq(lim_ids(r1), [0xE0, 0xC0])
  assert_eq(lim_tag(r1, "ps_scan"), None)
  assert_eq(rd1.calls, 4097)
  assert_eq(rd1.got, 528L + 4094L * 500L + 4L)
  assert_eq(rd1.req, 528L + 4094L * 4096L + 4L)
  let rd2 = lim_reader(
    lim_prefix(),
    units=4096L,
    unit=lim_unit_4206(),
    last=b"",
    tail=b9,
  )
  rd2.max_give = 500
  rd2.give_from = 89L
  let r2 = @moodiainfo.probe(rd2)
  assert_eq(lim_tag(r2, "ps_scan"), None)
  assert_eq(rd2.calls, 4098)
  assert_eq(rd2.got, 528L + 4095L * 500L + 4L)
  let rd3 = lim_reader(
    lim_prefix(),
    units=4097L,
    unit=lim_unit_4206(),
    last=b"",
    tail=b9,
  )
  rd3.max_give = 500
  rd3.give_from = 89L
  let r3 = @moodiainfo.probe(rd3)
  assert_eq(lim_ids(r3), [0xE0, 0xC0])
  assert_eq(lim_tag(r3, "ps_scan"), Some("capped"))
  assert_eq(rd3.calls, 4098)
  assert_eq(rd3.got, 528L + 4096L * 500L)
  assert_true(rd3.max_end < lim_len(rd3) - 4L)
  // 物理请求 vs 实回：请求 16.8 MB、实回 2.0 MB；窗读含载荷字节，产品按长度跳过不解析
  assert_true(rd3.req > 16000000L && rd3.got < 2100000L)
}

///|
async test "lim pack 上限 16384（公开路径，pack 单元 21 字节；前缀的 1 个 pack 计入）：K=16382 完成（16383）、K=16383 恰满后循环顶即判 capped（B9 不读）、K=16384 超一同；已证两轨保留、不越界" {
  let b9 = lim_hex("000001B9")
  let rd1 = lim_reader(
    lim_prefix(),
    units=16382L,
    unit=lim_pack_unit(),
    last=b"",
    tail=b9,
  )
  let r1 = @moodiainfo.probe(rd1)
  assert_eq(lim_ids(r1), [0xE0, 0xC0])
  assert_eq(lim_tag(r1, "ps_scan"), None)
  assert_eq(rd1.max_end, lim_len(rd1))
  assert_true(rd1.calls < 100)
  let rd2 = lim_reader(
    lim_prefix(),
    units=16383L,
    unit=lim_pack_unit(),
    last=b"",
    tail=b9,
  )
  let r2 = @moodiainfo.probe(rd2)
  assert_eq(lim_ids(r2), [0xE0, 0xC0])
  assert_eq(lim_tag(r2, "ps_scan"), Some("capped"))
  // 最后一次窗读物理上可能连带读到 B9 字节（按长度跳过不解析 ≠ 零读取），只保证不越界
  assert_true(rd2.max_end <= lim_len(rd2))
  let rd3 = lim_reader(
    lim_prefix(),
    units=16384L,
    unit=lim_pack_unit(),
    last=b"",
    tail=b9,
  )
  let r3 = @moodiainfo.probe(rd3)
  assert_eq(lim_tag(r3, "ps_scan"), Some("capped"))
  // 超一：请求次数相同；文件多一个单元 → 最后一窗多实回 21 字节
  assert_eq(rd3.calls, rd2.calls)
  assert_eq(rd3.got, rd2.got + 21L)
}

///|
async test "lim PES 上限 65536（公开路径，填充包 7 字节；前缀的 PSM + E0 + C00 共 3 个 PES 计入）：K=65532 完成（65535）、K=65533 恰满后 B9 前判 capped、K=65534 超一同；JSON 带 ps_scan=capped" {
  let b9 = lim_hex("000001B9")
  let rd1 = lim_reader(
    lim_prefix(),
    units=65532L,
    unit=lim_padding(1),
    last=b"",
    tail=b9,
  )
  let r1 = @moodiainfo.probe(rd1)
  assert_eq(lim_ids(r1), [0xE0, 0xC0])
  assert_eq(lim_tag(r1, "ps_scan"), None)
  assert_true(rd1.calls < 130)
  let rd2 = lim_reader(
    lim_prefix(),
    units=65533L,
    unit=lim_padding(1),
    last=b"",
    tail=b9,
  )
  let r2 = @moodiainfo.probe(rd2)
  assert_eq(lim_ids(r2), [0xE0, 0xC0])
  assert_eq(lim_tag(r2, "ps_scan"), Some("capped"))
  let j = r2.to_json_string(indent=0)
  assert_true(j.contains("\"key\":\"ps_scan\",\"value\":\"capped\""))
  assert_true(j.contains("\"kind\":\"video\",\"id\":224"))
  assert_true(j.contains("\"kind\":\"audio\",\"id\":192"))
  let rd3 = lim_reader(
    lim_prefix(),
    units=65534L,
    unit=lim_padding(1),
    last=b"",
    tail=b9,
  )
  let r3 = @moodiainfo.probe(rd3)
  assert_eq(lim_tag(r3, "ps_scan"), Some("capped"))
  // 超一：请求次数相同；文件多一个填充包 → 最后一窗多实回 7 字节
  assert_eq(rd3.calls, rd2.calls)
  assert_eq(rd3.got, rd2.got + 7L)
}

///|
async test "lim 短读 / 空读 / I/O：读窗回 3 字节（< 6）即 truncated 停走；读窗回空即 truncated（预算未尽）；I/O 错原样抛；三者都已证两轨保留或抛出" {
  let b9 = lim_hex("000001B9")
  let rd1 = lim_reader(
    lim_prefix(),
    units=3L,
    unit=lim_unit_4206(),
    last=b"",
    tail=b9,
  )
  rd1.max_give = 3
  rd1.give_from = 89L + 4206L
  let r1 = @moodiainfo.probe(rd1)
  assert_eq(lim_ids(r1), [0xE0, 0xC0])
  assert_eq(lim_tag(r1, "ps_scan"), Some("truncated"))
  assert_eq(rd1.calls, 3)
  let rd2 = lim_reader(
    lim_prefix(),
    units=3L,
    unit=lim_unit_4206(),
    last=b"",
    tail=b9,
  )
  rd2.empty_at = 89L + 4206L
  let r2 = @moodiainfo.probe(rd2)
  assert_eq(lim_ids(r2), [0xE0, 0xC0])
  assert_eq(lim_tag(r2, "ps_scan"), Some("truncated"))
  assert_eq(rd2.empties, 1)
  let rd3 = lim_reader(
    lim_prefix(),
    units=3L,
    unit=lim_unit_4206(),
    last=b"",
    tail=b9,
  )
  rd3.fail_from = 89L + 4206L
  let mut hit = 0
  try {
    ignore(@moodiainfo.probe(rd3))
    fail("expected Io")
  } catch {
    @moodiainfo.ReaderError::Io(source~) => {
      assert_eq(source, "lim fixture: io error")
      hit = hit + 1
    }
    _ => fail("wrong error")
  }
  assert_eq(hit, 1)
}

///|
async test "lim 头跨窗：PES 起始码 6 字节跨 512 头窗末尾（起点 510）→ 从 510 新读一窗、切片逐字节 = 文件原字节，不拼接；B9 仍在同一窗内，零 ps_scan" {
  // pack 14 + sys 18 + PSM 24 = 56；填充包 6 + 448 = 454 → 下一 PES 正好落在 510
  let file = lim_pack() +
    lim_sys() +
    lim_psm() +
    lim_padding(448) +
    lim_pes_e0() +
    lim_pes_c0() +
    lim_hex("000001B9")
  assert_eq(file.length(), 510 + 18 + 15 + 4)
  let rd = lim_mem(file)
  let r = @moodiainfo.probe(rd)
  assert_eq(lim_ids(r), [0xE0, 0xC0])
  assert_eq(lim_tag(r, "ps_scan"), None)
  assert_eq(rd.calls, 3)
  assert_eq(rd.ats[2], 510L)
  // 新窗从 510 起到文件末（37 字节），实回 = 528 + 37；与头窗 [0,512) 重叠 2 字节（窗按 pos 对齐、不拼接）
  assert_eq(rd.got, 528L + 37L)
  assert_eq(rd.overlaps, 1)
  assert_eq(rd.max_end, file.length().to_int64())
}

///|
async test "【产品缺陷·正式红例·不改产品】lim 系统头声明超文件（hl 60000 > ps_sys_cap，按声明跳过后 pos 越文件）：公开报告应同时记 capped 与 truncated，实际 ps_scan 只有 capped；零轨、无越界请求、只有头窗两次（pack 头与 6 字节系统头都在头窗内）" {
  let file = lim_pack() + lim_hex("000001BBEA6080008104217F") + lim_psm()
  let rd = lim_mem(file)
  let r = @moodiainfo.probe(rd)
  assert_eq(r.tracks.length(), 0)
  assert_eq(rd.calls, 2)
  assert_true(rd.max_end <= file.length().to_int64())
  assert_eq(lim_tag(r, "ps_scan"), Some("capped, truncated"))
}

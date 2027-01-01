///|
// container_recognition2 补充：TrueHD 有依据的完整字段固定头（显式字节）、读量、邻格式，与 container_recognition_test.mbt 同包。
// major sync 位序依据（验证记录/15 mlp_parse.c ff_mlp_read_major_sync 0xBA 分支 + L154 `skip_bits_long(gb, 48)`；
// 验证记录/14d mlpenc.c L211 签名常量 + L704–711 编码端写入序）：
//   bit 0–23 sync F8 72 6F；24–31 stream_type BA；32–35 rate_bits；36–39 skip；
//   40–41 ch_mod_s0；42–43 ch_mod_s1；44–48 ch_arr5；49–50 ch_mod_s2；51–63 ch_arr13；        → major[0..8)
//   64–79 MAJOR_SYNC_INFO_SIGNATURE B7 52；80–95 flags；96–111 保留 0；                       → major[8..14)
//   112 is_vbr；113–127 peak_bitrate 15；                                                    → major[14..16)
//   128–131 num_substreams 4；132–133 skip；134–135 ext_substream_info；136–143 substream_info 8 → major[16..18)
//   之后到 N−4 填充；major[25] bit0 has_extension、major[26] 高 4 位扩展数；N = 28 + 2 + 扩展数×2（无扩展 28）；
//   major[N−4..N−2) 折入；major[N−2..N) 存储（线上 = 长除值 ^ BE16(fold) 的大端编码，见 sniff.mbt）。
// 校验字节由 tools/vec2.mbtx 按上述位序独立算出（验证记录/56），手抄到各 set 调用；本文件不用生成器算校验。
// 可证范围：字段位置与含义来自 ffmpeg 公开代码；rate_bits 码表（mlp_samplerate）未取到、标未核；peak_bitrate = 0 的合法性未核。

///|
/// 固定头 C（有依据的完整字段，无扩展 N=28，外层 length_words 16 → 32 字节）：
/// rate_bits 0；ch_mod 0/0；ch_arr5 = 11111；ch_arr13 = 0；签名 B7 52（外层偏移 12–13）；flags 0；保留 0；
/// CBR；peak 0；**num_substreams = 2**（major[16] 高 4 位 = 外层偏移 20）；零折入；存储 B2 46（长除 0xB246）。
fn cr2_thd_c() -> Bytes {
  let b = CrBuf::new(32)
  b.set(1, b'\x10')
  b.set(4, b'\xF8')
  b.set(5, b'\x72')
  b.set(6, b'\x6F')
  b.set(7, b'\xBA')
  b.set(9, b'\x0F')
  b.set(10, b'\x80')
  b.set(12, b'\xB7')
  b.set(13, b'\x52')
  b.set(20, b'\x20')
  b.set(30, b'\xB2')
  b.set(31, b'\x46')
  b.bytes()
}

///|
/// 固定头 D（完整字段 + 有扩展 N=32，length_words 18 → 36 字节）：major[0..24) 同 C；major[25] = 01、major[26] = 10（扩展数 1）；
/// 折入 A5 5A；存储 2D 11（长除 0x884B ^ 0xA55A）。
fn cr2_thd_d() -> Bytes {
  let c = cr2_thd_c()
  let b = CrBuf::new(36)
  b.set(1, b'\x12')
  b.copy_at(4, c[4:28].to_owned())
  b.set(4 + 25, b'\x01')
  b.set(4 + 26, b'\x10')
  b.set(4 + 28, b'\xA5')
  b.set(4 + 29, b'\x5A')
  b.set(4 + 30, b'\x2D')
  b.set(4 + 31, b'\x11')
  b.bytes()
}

///|
/// 固定头 E（完整字段，无扩展 N=28，32 字节）：**VBR、peak_bitrate = 0x1234、num_substreams = 3**、非零折入 0C A0；存储 B1 21（长除 0xBD81）。
fn cr2_thd_e() -> Bytes {
  let c = cr2_thd_c()
  let b = CrBuf::new(32)
  b.set(1, b'\x10')
  b.copy_at(4, c[4:28].to_owned())
  b.set(4 + 14, b'\x92') // is_vbr 1 | peak 高 7 位 0x12
  b.set(4 + 15, b'\x34') // peak 低 8
  b.set(4 + 16, b'\x30') // num_substreams 3
  b.set(4 + 24, b'\x0C') // 折入
  b.set(4 + 25, b'\xA0')
  b.set(4 + 26, b'\xB1') // 存储 BE
  b.set(4 + 27, b'\x21')
  b.bytes()
}

///|
/// 固定头 F（完整字段 + 有扩展 N=34 扩展数 2，length_words 19 → 38 字节）：**num_substreams = 1**；零折入；存储 44 6B（长除 0x446B）。
fn cr2_thd_f() -> Bytes {
  let c = cr2_thd_c()
  let b = CrBuf::new(38)
  b.set(1, b'\x13')
  b.copy_at(4, c[4:24].to_owned()) // major[0..20)，含 major[16]
  b.set(4 + 16, b'\x10') // num_substreams 1
  b.set(4 + 25, b'\x01')
  b.set(4 + 26, b'\x20') // 扩展数 2
  b.set(4 + 32, b'\x44') // 存储 BE（N=34 → major[32..34)）
  b.set(4 + 33, b'\x6B')
  b.bytes()
}

///|
test "TrueHD 完整字段固定头 C/D/E/F：签名 B7 52 在外层偏移 12–13、子流数 2/2/3/1 在偏移 20 高 4 位、长度 = 4 + N、N = 28 或 28+2+扩展数×2 → Truehd；长除互证" {
  let c = cr2_thd_c()
  let d = cr2_thd_d()
  let e = cr2_thd_e()
  let f = cr2_thd_f()
  // 长度与扩展计数的关系（显式断言）
  assert_eq((c.length(), d.length(), e.length(), f.length()), (32, 36, 32, 38))
  assert_eq(c.length(), 4 + 28)
  assert_eq(d.length(), 4 + 28 + 2 + 1 * 2)
  assert_eq(f.length(), 4 + 28 + 2 + 2 * 2)
  // 外层 length_words × 2 = 文件长
  let lw = fn(x : Bytes) { ((x[0].to_int() & 0x0F) << 8) | x[1].to_int() }
  assert_eq((lw(c), lw(d), lw(e), lw(f)), (16, 18, 16, 19))
  // 签名、子流数、扩展声明位置（显式字节）
  for x in [c, d, e, f] {
    assert_eq((x[12], x[13]), (b'\xB7', b'\x52'))
    assert_eq(x[29] & 1, if x.length() > 32 { 1 } else { 0 })
  }
  assert_eq(c[20] >> 4, 2)
  assert_eq(d[20] >> 4, 2)
  assert_eq(e[20] >> 4, 3)
  assert_eq(f[20] >> 4, 1)
  assert_eq(d[30] >> 4, 1)
  assert_eq(f[30] >> 4, 2)
  assert_eq(e[18] >> 7, 1) // VBR
  assert_eq(e[19], b'\x34')
  // 识别
  assert_eq(@moodiainfo.sniff(c), @moodiainfo.Container::Truehd)
  assert_eq(@moodiainfo.sniff(d), @moodiainfo.Container::Truehd)
  assert_eq(@moodiainfo.sniff(e), @moodiainfo.Container::Truehd)
  assert_eq(@moodiainfo.sniff(f), @moodiainfo.Container::Truehd)
  // 长除互证（期望值手抄自 tools/vec2.mbtx，验证记录/56）
  assert_eq(cr_crc16(c, start=4, len=24), 0xB246)
  assert_eq(cr_crc16(d, start=4, len=28), 0x884B)
  assert_eq(cr_crc16(e, start=4, len=24), 0xBD81)
  assert_eq(cr_crc16(f, start=4, len=30), 0x446B)
  assert_eq(0x884B ^ 0xA55A, 0x2D11)
  assert_eq(0xBD81 ^ 0x0CA0, 0xB121)
  // 存储 BE 读
  let be = fn(x : Bytes, i : Int32) { (x[i].to_int() << 8) | x[i + 1].to_int() }
  assert_eq(
    (be(c, 30), be(d, 34), be(e, 30), be(f, 36)),
    (0xB246, 0x2D11, 0xB121, 0x446B),
  )
}

///|
test "TrueHD 完整字段头反例：签名错 / 子流数改而校验未改 / 存储交换 / 折入交换 / VBR 位翻 → Unknown" {
  let c = cr2_thd_c()
  let sig = Bytes::makei(32, fn(i) { if i == 12 { b'\xB8' } else { c[i] } })
  assert_eq(@moodiainfo.sniff(sig), @moodiainfo.Container::Unknown)
  let m0 = Bytes::makei(32, fn(i) { if i == 20 { b'\x00' } else { c[i] } })
  assert_eq(@moodiainfo.sniff(m0), @moodiainfo.Container::Unknown)
  let m3 = Bytes::makei(32, fn(i) { if i == 20 { b'\x30' } else { c[i] } })
  assert_eq(@moodiainfo.sniff(m3), @moodiainfo.Container::Unknown)
  let sw = Bytes::makei(32, fn(i) {
    if i == 30 {
      c[31]
    } else if i == 31 {
      c[30]
    } else {
      c[i]
    }
  })
  assert_eq(@moodiainfo.sniff(sw), @moodiainfo.Container::Unknown)
  let d = cr2_thd_d()
  let fw = Bytes::makei(36, fn(i) {
    if i == 32 {
      d[33]
    } else if i == 33 {
      d[32]
    } else {
      d[i]
    }
  })
  assert_eq(@moodiainfo.sniff(fw), @moodiainfo.Container::Unknown)
  let e = cr2_thd_e()
  let vb = Bytes::makei(32, fn(i) { if i == 18 { b'\x12' } else { e[i] } })
  assert_eq(@moodiainfo.sniff(vb), @moodiainfo.Container::Unknown)
  // 扩展声明与 length 不符：F 的扩展数 2 但 length_words 改 16（32 字节装不下 38）→ 拒
  let f = cr2_thd_f()
  let fl = Bytes::makei(38, fn(i) { if i == 1 { b'\x10' } else { f[i] } })
  assert_eq(@moodiainfo.sniff(fl), @moodiainfo.Container::Unknown)
}

///|
async test "probe·TrueHD 完整字段头 C/D/E/F：识别、各 1 轨（rate_bits = head[8] 高 4 位 = 0 → 48000；主呈现 5 位声道图 11111 → 8 声道；此前误读 head[12] 签名字节 B7 → 352800 / 2）、无时长 / 码率；JSON kind \"truehd\"" {
  for
    (name, data) in [
      ("c", cr2_thd_c()),
      ("d", cr2_thd_d()),
      ("e", cr2_thd_e()),
      ("f", cr2_thd_f()),
    ] {
    let r = cr_probe(data)
    assert_eq(r.container, @moodiainfo.Container::Truehd, msg=name)
    assert_eq(
      (r.tracks.length(), r.duration, r.bitrate),
      (1, None, None),
      msg=name,
    )
    assert_true(
      r
      .to_json_string(indent=0)
      .contains("\"kind\":\"truehd\",\"label\":\"TrueHD\""),
      msg=name,
    )
    let j = r.to_json_string(indent=0)
    assert_true(
      j.contains(
        "\"codec\":\"truehd\",\"codec_id\":null,\"title\":null,\"language\":null,\"duration\":null,\"playback_duration\":null,\"bitrate\":null,\"created\":null,\"modified\":null,\"channels\":8,\"sample_rate\":48000",
      ),
      msg=name,
    )
  }
}

///|
/// 读量：四种格式的 probe 对 reader 的读取次数 / 字节数——与 cr1 同口径，不新增读取（probe_head_len = 512）。
/// WTV / LXF 零轨；DTS 头 13 字节在首窗内、帧长 1024 > 文件 → 不闭合只出参数（1 轨）；TrueHD 1 轨。
async test "读量·WTV / LXF / DTS / TrueHD 的 probe：读取次数 ≤ 2、总字节 ≤ 512 + 短读修正、单次最大 ≤ 512；识别不触发第二次读" {
  let cases : Array[(String, Bytes, Int32)] = [
    ("wtv", cr_wtv() + Bytes::make(100, b'\x00'), 0),
    ("lxf", cr_lxf(version=1, header_size=72), 0),
    ("dts", cr_dts_head(), 1),
    ("truehd", cr2_thd_c(), 1),
  ]
  for (name, data, want_tracks) in cases {
    let vr = vr_procedural(length=data.length().to_int64(), byte_at=fn(p) {
      data[p.to_int()]
    })
    let r = @moodiainfo.probe(vr)
    assert_eq(r.tracks.length(), want_tracks.to_int(), msg=name)
    assert_true(vr.reads <= 2, msg="\{name}: reads=\{vr.reads}")
    assert_true(vr.bytes <= 512L + 16L, msg="\{name}: bytes=\{vr.bytes}")
    assert_true(vr.max_len <= 512, msg="\{name}: max_len=\{vr.max_len}")
  }
}

///|
test "邻格式·四格式样本前 4 字节与既有嗅探不串；TrueHD 短窗 31 字节拒" {
  assert_eq(@moodiainfo.sniff(cr2_thd_c()), @moodiainfo.Container::Truehd)
  assert_eq(
    @moodiainfo.sniff(cr2_thd_c()[0:31].to_owned()),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(cr_dts_head()[0:15].to_owned()),
    @moodiainfo.Container::Dts,
  )
  assert_eq(
    @moodiainfo.sniff(cr_lxf()[0:60].to_owned()),
    @moodiainfo.Container::Lxf,
  )
  assert_eq(
    @moodiainfo.sniff(cr_wtv()[0:52].to_owned()),
    @moodiainfo.Container::Wtv,
  )
}

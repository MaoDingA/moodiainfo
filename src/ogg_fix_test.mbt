///|
// ogg_fix_test.mbt — Ogg 两处修正的回归：(1) Ogg FLAC 的第二包是裸元数据块（type 4 VORBIS_COMMENT，不带 \x7fFLAC 前缀）→ 注释入标签；
// (2) 轨 id 不再拿 serial_number 的有符号窄化值（≥ 2^31 会输出负数），改为 1 起的逻辑流序号（BOS 顺序）。
// 夹具字节取自真实文件 ogg_flac_tags.ogg 的 BOS 包（51 字节）与注释包（73 字节）。黑盒经公开 probe。

///|
/// 真实 Ogg FLAC 的 BOS 包：\x7fFLAC 01 00 00 01 + fLaC + STREAMINFO 块（type 0、34 字节体）
fn ofx_flac_bos() -> Bytes {
  tst_hex(
    "7F464C414301000001664C614300000022040004000000000008150BB800F00000000000000000000000000000000000000000",
  )
}

///|
/// 真实注释包：元数据块头 84（type 4 | last）+ 长度 69 + Vorbis 注释体（vendor Lavf63.1.102、encoder、title）
fn ofx_flac_comment() -> Bytes {
  tst_hex(
    "840000450C0000004C61766636332E312E3130320200000019000000656E636F6465723D4C61766336332E312E31303220666C6163100000007469746C653D5232204F6767464C4143",
  )
}

///|
async test "Ogg FLAC：BOS（\\x7fFLAC + STREAMINFO）+ 第二包裸元数据块（type 4）→ 注释入标签（encoder / title）；采样率 / 声道 / 位深来自 STREAMINFO；轨 id = 1 起的逻辑流序号（serial ≥ 2^31 不再输出负数）；两条逻辑流 → id 1、2 按 BOS 顺序" {
  // 真实 STREAMINFO：48 kHz / 1 声道 / 16 位
  let serial = 0xE5000000
  let bos = cp_ogg_page(ptype=0x02, granule=0L, serial~, seq=0, packets=[
    ofx_flac_bos(),
  ])
  let second = cp_ogg_page(ptype=0, granule=0L, serial~, seq=1, packets=[
    ofx_flac_comment(),
  ])
  let mid = cp_ogg_page(ptype=0, granule=48000L, serial~, seq=2, packets=[
    Bytes::makei(64, fn(_) { 0xFF }),
  ])
  let last = cp_ogg_page(ptype=0x04, granule=96000L, serial~, seq=3, packets=[
    Bytes::makei(64, fn(_) { 0xFF }),
  ])
  let r = cp_probe(bos + second + mid + last)
  assert_eq(r.container, @moodiainfo.Ogg)
  assert_eq(r.tracks.length(), 1)
  let mut a : @moodiainfo.AudioTrack? = None
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Audio(x) => a = Some(x)
      _ => ()
    }
  }
  let a = match a {
    None => fail("没有音频轨")
    Some(x) => x
  }
  assert_eq(a.id, 1)
  assert_eq(a.codec, Some("flac"))
  assert_eq(a.sample_rate, Some(48000))
  // 真实文件是单声道（48 kHz / 16 位）
  assert_eq(a.channels, Some(1))
  assert_eq(a.bit_depth, Some(16))
  assert_eq(a.samples, Some(96000L))
  assert_eq(r.tags.length(), 3)
  assert_eq(r.tags[0].key, "vendor")
  assert_eq(r.tags[0].value, "Lavf63.1.102")
  assert_eq(r.tags[1].key, "encoder")
  assert_eq(r.tags[1].value, "Lavc63.1.102 flac")
  assert_eq(r.tags[2].key, "title")
  assert_eq(r.tags[2].value, "R2 OggFLAC")
  // 两条逻辑流：第二个 BOS（Vorbis，serial 7）在第一条之后 → id 1、2 按 BOS 顺序；serial 不出现在轨上
  let serial2 = 0x00000007
  let bos2 = cp_ogg_page(ptype=0x02, granule=0L, serial=serial2, seq=0, packets=[
    cp_vorbis_id(),
  ])
  let last2 = cp_ogg_page(ptype=0x04, granule=96000L, serial=serial2, seq=1, packets=[
    Bytes::makei(32, fn(_) { 0x00 }),
  ])
  let r2 = cp_probe(bos + bos2 + second + mid + last + last2)
  assert_eq(r2.tracks.length(), 2)
  let ids : Array[Int32] = []
  for t in r2.tracks {
    match t {
      @moodiainfo.Track::Audio(x) => ids.push(x.id)
      _ => fail("应全是音频轨")
    }
  }
  assert_eq(ids, [1, 2])
  let j = r2.to_json_string(indent=0)
  assert_false(j.contains("\"id\":-"), msg=j)
}

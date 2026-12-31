///|
// ts_adts1 读量对照：同一 Reader（TseReader，ts_es_test.mbt，记每次读请求的 at / len / 实回）、同一内存输入，在 N 原产品（beforeN/）与改后（本实现）各跑一次，
// 逐请求行须逐序逐字同（不加读）；TAG 行（音频 0x102 的采样率 / 声道）允许不同（N 全空；改后正例给数）。场景：A 188 正例；B M2TS 192；
// C 跨包（两帧各 300 B → 4 包）；D 加扰反例；E AVC + AC-3 + ADTS 三轨；F 0x11 LATM。

///|
fn tadr_input(kind : Int32) -> Bytes {
  match kind {
    0 => tse_cat(tad_stream(tad_pmt(), tse_pes(0xC0, payload=tad_payload())))
    1 =>
      tst_m2ts(
        tse_cat(tad_stream(tad_pmt(), tse_pes(0xC0, payload=tad_payload()))),
      )
    2 =>
      tse_cat(
        tad_stream(tad_pmt(), tse_pes(0xC0, payload=tad_payload(frame_len=300))),
      )
    3 =>
      tad_prefix(tad_pmt()) +
      tse_cat(
        tse_split(
          0x102,
          tse_pes(0xC0, payload=tad_payload(frame_len=300)),
          scramble_at=1,
        ),
      )
    4 =>
      tse_cat(
        tad_stream(
          tad_pmt(with_ac3=true),
          tse_pes(0xC0, payload=tad_payload()),
          ac3_pes=Some(tse_pes(0xBD, payload=tse_ac3_frame() + tse_ac3_frame())),
        ),
      )
    _ =>
      tse_cat(
        tad_stream(tad_pmt(aac_type=0x11), tse_pes(0xC0, payload=tad_payload())),
      )
  }
}

///|
/// 槽位场景输入：G = 16 条 AAC 先到再到 AVC + AC-3；H = AVC + AC-3 先到、16 条 AAC 后到
fn tadr_slot_input(aac_first : Bool) -> Bytes {
  if aac_first {
    tad_many(n_aac=16, aac_first=16)
  } else {
    tad_many(n_aac=16, aac_first=0)
  }
}

///|
/// Int32? 的文本（不走已弃用的 Show 插值）
fn tadr_opt(o : Int32?) -> String {
  match o {
    None => "none"
    Some(v) => v.to_string()
  }
}

///|
/// 每条轨一行：TRK v/音频 id + 关键字段（视频：宽 高 位深；音频：codec sr ch）
fn tadr_tracks(r : @moodiainfo.Report) -> Unit {
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Video(v) =>
        println("TRK v \{v.id} \{v.width} \{v.height} \{tadr_opt(v.bit_depth)}")
      @moodiainfo.Track::Audio(a) => {
        let cod = match a.codec {
          Some(x) => x
          None => "none"
        }
        println(
          "TRK a \{a.id} \{cod} \{tadr_opt(a.sample_rate)} \{tadr_opt(a.channels)}",
        )
      }
      _ => println("TRK other")
    }
  }
}

///|
fn tadr_dump(name : String, r : @moodiainfo.Report, rd : TseReader) -> Unit {
  println("SCN \{name}")
  for e in rd.log {
    println("READS at=\{e.0} len=\{e.1} got=\{e.2}")
  }
  let mut n = 0L
  for e in rd.log {
    n = n + e.2.to_int64()
  }
  println("TOTAL calls=\{rd.log.length()} bytes=\{n}")
  tadr_tracks(r)
}

///|
async test "ts_adts1 读量对照 A–H：同一 Reader 同一输入，逐请求 at / len / got 与总量；标签 / 字段差异只在 AAC（N 全空）；旧类型行两边须同" {
  let names : Array[String] = [
    "A_188_positive", "B_m2ts_192", "C_cross_packet", "D_scrambled", "E_three_tracks",
    "F_latm_0x11", "G_slot_aac_first_then_old", "H_slot_old_first_then_aac",
  ]
  for k in 0..<6 {
    let rd = tse_reader(tadr_input(k.to_int()))
    let r = @moodiainfo.probe(rd)
    tadr_dump(names[k], r, rd)
  }
  let rdg = tse_reader(tadr_slot_input(true))
  let rg = @moodiainfo.probe(rdg)
  tadr_dump(names[6], rg, rdg)
  let rdh = tse_reader(tadr_slot_input(false))
  let rh = @moodiainfo.probe(rdh)
  tadr_dump(names[7], rh, rdh)
}

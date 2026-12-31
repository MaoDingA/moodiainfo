///|
// ps_audio2（第 3 轮 PS/VOB 音轨修订，规范校核两处）：
// ① 取证读量要核「走包 + 取证」合计的 ps_max_reads（4096 次）/ ps_max_bytes（4 MiB）全局上限——A 的 ps_audio_read 只核本地上限与 ProbeBudget；
// ② 跨包半截帧头补齐后报错（坏同步 / 参数变）要报帧头**实际起始**的包，不是续包；前缀错误仍报本包。
// 另：坏系统头 / 终止码后有尾数据是否误算整文件走完——独立留证据（登记待定，不改 P 的视频门）。
// 夹具沿用 ps_audio_test.mbt 的 psa_* 助手（同包黑盒）。

///|
/// 48 kHz / 32 kbit/s 最小帧（frmsizecod 0 → 64 word = 128 字节）：fscod 00、frmsizecod 000000、bsid 01000、bsmod 000、acmod 010、lfeon 0
fn ps2_frame128() -> Bytes {
  pst_hex("0B77FB7900404000") + Bytes::make(120, 0x00)
}

///|
/// 把 n 帧 × 128 字节按每包 k 帧切开（整除），每包前缀 fc = k、offset = 1（每包都有新帧起点、续包 carry 0）
fn ps2_small_packets(frames : Int32, per : Int32) -> Array[Bytes] raise {
  let frame = ps2_frame128()
  assert_eq(frame.length(), 128)
  let pk = psa_packets_sized(
    frame,
    Array::makei(frames / per, fn(_i) { per * 128 }),
    frames,
  )
  let out : Array[Bytes] = []
  for t in pk {
    let (prefix, chunk) = t
    out.push(psa_pes_bd(0x80, prefix, chunk))
  }
  out
}

///|
async test "ps_audio2 ①红例·公开 probe 喂足量小帧：68 包 × 64 帧 = 4352 个帧头（557056 字节 < 1 MiB 本地上限）→ 走包 + 取证合计读请求不得超过 ps_max_reads 4096；超出的只能放弃音轨（reason 区分全局 PS 上限），视频照出、不加全局 capped / truncated；原始头窗 + 走包窗 + 取证读分列" {
  let audio = ps2_small_packets(4352, 64)
  assert_eq(audio.length(), 68)
  let f = psa_file(audio)
  let rd = pst_reader(f)
  let r = @moodiainfo.probe(rd)
  // 视频仍在
  assert_eq(psa_video(r).width, 320)
  let scan = pst_tag(r, "ps_scan").unwrap()
  assert_false(scan.contains("capped"), msg=scan)
  let tag = pst_tag(r, "ps_audio")
  // 夹具有效性：2048 帧（32 包）在限内 → 取证通过、合计 2114 次（probe 头窗 + 走包 34 + 取证 2080）
  let ok_small = @moodiainfo.probe(
    pst_reader(psa_file(ps2_small_packets(2048, 64))),
  )
  assert_eq(ok_small.tracks.length(), 2)
  assert_eq(
    pst_tag(ok_small, "ps_audio"),
    Some(
      "ac3 frames 2048, bytes 262144, substream 0x80, pes 32, reads 2080, read_bytes 16512",
    ),
  )
  // 4352 帧需要 68 前缀 + 4352 帧头 = 4420 次取证读，加走包 68 窗会超 ps_max_reads 4096 → 取证在第 62 包停：
  // 走包 68 + 取证 4028 = 恰 4096（全局口径），probe 自己的头窗 2 次在外（合计 4098 = 头窗 2 + 走包 68 + 取证 4028）
  assert_eq(rd.calls, 4098)
  assert_eq(
    tag,
    Some("rejected ps_reads at pes 62, pes 68, reads 4028, read_bytes 31976"),
  )
}

///|
/// 系统头体坏（marker 位清零：第 6 字节 0x80 → 0x00）：长度与声明一致、只是体不合规
fn ps2_sys_bad_body() -> Bytes {
  pst_hex("000001BB000C00008104217FC0C020E0E028")
}

///|
/// 登记·证据（不改 P 的视频门）：系统头体坏（bad_sys 1）但长度自洽、其后视频 / 音频帧链都完整 → 走包照常走完，
/// 视频与音频回退都出轨；ps_scan 记 bad_sys 1。是否该把 bad_sys 也算进「走包完整」待定——本测试只钉现状
async test "ps_audio2 登记·坏系统头体（bad_sys 1，长度自洽）→ 走包仍完整：视频 + 音频回退照出；ps_scan 记 bad_sys 1（现状证据）" {
  let two : Array[Bytes] = [
    psa_pes_bd(
      0x80,
      Bytes::from_array([(0x80).to_byte(), 1, 0x00, 0x01]),
      psa_frame(),
    ),
    psa_pes_bd(
      0x80,
      Bytes::from_array([(0x80).to_byte(), 1, 0x00, 0x01]),
      psa_frame(),
    ),
  ]
  let f = pst_pack("000103", 0) +
    ps2_sys_bad_body() +
    psv_pes_e0(psv_seq_hdr(320, 240) + psv_seq_ext())
  let fa = f + two[0] + two[1] + psv_pes_be(10)
  let r = @moodiainfo.probe(pst_reader(fa))
  let scan = pst_tag(r, "ps_scan").unwrap()
  assert_eq(scan, "truncated, bad_sys 1, unmapped_pes 3")
  assert_eq(r.tracks.length(), 2)
  assert_eq(psa_video(r).width, 320)
  assert_eq(psa_audio_track(r).sample_rate, Some(48000))
}

///|
/// 登记·证据（不改 P 的视频门）：终止码 000001B9 之后再拖 100 字节垃圾 → 走包在终止码停（ended_clean），尾数据不读、不计 truncated；
/// 视频与音频回退照出。终止码之后的字节不属于程序流——本测试只钉现状
async test "ps_audio2 登记·终止码后有 100 字节尾数据 → 走包在终止码完整结束：尾数据不读、ps_scan 不记 truncated；视频 + 音频照出（现状证据）" {
  let two : Array[Bytes] = [
    psa_pes_bd(
      0x80,
      Bytes::from_array([(0x80).to_byte(), 1, 0x00, 0x01]),
      psa_frame(),
    ),
    psa_pes_bd(
      0x80,
      Bytes::from_array([(0x80).to_byte(), 1, 0x00, 0x01]),
      psa_frame(),
    ),
  ]
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0(psv_seq_hdr(320, 240) + psv_seq_ext()) +
    two[0] +
    two[1] +
    pst_hex("000001B9") +
    Bytes::make(100, 0xA5)
  let rd = pst_reader(f)
  let r = @moodiainfo.probe(rd)
  assert_eq(pst_tag(r, "ps_scan"), Some("unmapped_pes 3"))
  assert_eq(r.tracks.length(), 2)
  assert_eq(
    (psa_video(r).width, psa_audio_track(r).sample_rate),
    (320, Some(48000)),
  )
  // 尾数据没引发额外读：与去掉尾数据的同形文件读请求数相同（窗按 4096 取，尾数据只是落在同一窗里、没被解析）
  let ctl = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0(psv_seq_hdr(320, 240) + psv_seq_ext()) +
    two[0] +
    two[1] +
    pst_hex("000001B9")
  let rdc = pst_reader(ctl)
  let rc = @moodiainfo.probe(rdc)
  assert_eq(rc.tracks.length(), 2)
  assert_eq(pst_tag(rc, "ps_scan"), Some("unmapped_pes 3"))
  assert_eq(rd.reqs.length(), rdc.reqs.length())
}

///|
/// 3 包跨法：帧 1 的头 3 字节在包 0、1 字节在包 1、4 字节在包 2（起始包 = 1）
fn ps2_span3() -> Array[Bytes] raise {
  let sizes : Array[Int32] = [771, 1, 764, 768]
  let pk = psa_packets_sized(psa_frame(), sizes, 3)
  let out : Array[Bytes] = []
  for t in pk {
    let (prefix, chunk) = t
    out.push(psa_pes_bd(0x80, prefix, chunk))
  }
  out
}

///|
async test "ps_audio2 ②红例·帧头跨 3 包（3+1+4）与跨 2 包（3+5）：坏同步 / 参数冲突都要报实际起始包 pes 1（不是续包 pes 2 / pes 3）；好帧仍通过；续包的前缀错误仍报本包" {
  // 读量：包 0 = 前缀 + 帧 0 头 + 半截头 3 字节（3 读 15 B）；包 1 = 前缀 + 1 字节（2 读 5 B）；包 2 = 前缀 + 补齐 4 字节（2 读 8 B）；
  // 包 3 = 前缀 + 帧 2 头（2 读 12 B）→ 全过 9 读 40 B；坏头 / 参数变在包 2 补齐时判 → 7 读 28 B；包 1 前缀错 → 5 读 20 B
  let ok3 = @moodiainfo.probe(pst_reader(psa_file(ps2_span3())))
  assert_eq(ok3.tracks.length(), 2)
  assert_eq(
    pst_tag(ok3, "ps_audio"),
    Some(
      "ac3 frames 3, bytes 2304, substream 0x80, pes 4, reads 9, read_bytes 40",
    ),
  )
  let pk3 = psa_packets_sized(psa_frame(), [771, 1, 764, 768], 3)
  // 坏同步：帧 1 头首字节（流偏移 768）改 0x0C —— 它在包 0 的最后 3 字节里
  let bad_sync : Array[Bytes] = []
  for i, t in pk3 {
    let (prefix, chunk) = t
    if i == 0 {
      let c = chunk[0:768].to_owned() + b"\x0C" + chunk[769:].to_owned()
      bad_sync.push(psa_pes_bd(0x80, prefix, c))
    } else {
      bad_sync.push(psa_pes_bd(0x80, prefix, chunk))
    }
  }
  let rb = @moodiainfo.probe(pst_reader(psa_file(bad_sync)))
  assert_eq(rb.tracks.length(), 1)
  assert_eq(
    pst_tag(rb, "ps_audio"),
    Some("rejected bad_frame at pes 1, pes 4, reads 7, read_bytes 28"),
  )
  // 参数变：帧 1 头的字节 4（fscod / frmsizecod，流偏移 772）在包 2 的第 0 字节 → fscod 01（44.1 kHz）
  let chg2 : Array[Bytes] = []
  for i, t in pk3 {
    let (prefix, chunk) = t
    if i == 2 {
      let c = pst_hex("54") + chunk[1:].to_owned()
      chg2.push(psa_pes_bd(0x80, prefix, c))
    } else {
      chg2.push(psa_pes_bd(0x80, prefix, chunk))
    }
  }
  let rc = @moodiainfo.probe(pst_reader(psa_file(chg2)))
  assert_eq(rc.tracks.length(), 1)
  assert_eq(
    pst_tag(rc, "ps_audio"),
    Some("rejected params_changed at pes 1, pes 4, reads 7, read_bytes 28"),
  )
  // 续包（包 1，pes 2）的前缀 offset 错 → 仍报本包 pes 2
  let pfx : Array[Bytes] = []
  for i, t in pk3 {
    let (prefix, chunk) = t
    if i == 1 {
      let p = Bytes::from_array([
        prefix[0],
        prefix[1],
        prefix[2],
        (prefix[3].to_int() + 1).to_byte(),
      ])
      pfx.push(psa_pes_bd(0x80, p, chunk))
    } else {
      pfx.push(psa_pes_bd(0x80, prefix, chunk))
    }
  }
  let rp = @moodiainfo.probe(pst_reader(psa_file(pfx)))
  assert_eq(rp.tracks.length(), 1)
  assert_eq(
    pst_tag(rp, "ps_audio"),
    Some("rejected prefix_offset at pes 2, pes 4, reads 5, read_bytes 20"),
  )
  assert_eq(
    (psa_video(rb).width, psa_video(rc).width, psa_video(rp).width),
    (320, 320, 320),
  )
}

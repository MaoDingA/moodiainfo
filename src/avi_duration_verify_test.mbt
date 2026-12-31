///|
// avi_duration_verify_test.mbt — 坏 AVI（pipe 捕获）视频源时长独立核验：内存回归。
// 证据（独立工装对实件按 RIFF 结构遍历的记录）：
//   坏 mono / 坏 2pcm：RIFF 声明 0xFFFFFFFF、movi 声明 0xFFFFFFFF、avih.dwTotalFrames=0、无 idx1，
//   每轨 strh.dwLength=0x40000000（含音轨），dwSampleSize 真实（2 / 2 / 4）；
//   好 _seek：RIFF = 文件−8、avih.dwTotalFrames=50、idx1 有、dwLength 50 / 96000 / 88200。
//   产品实报：坏件逐轨 duration = 1073741824/25、/48000、/44100；samples 已留空；全片 duration 0。
// 期望（由头部 + 物理容量定，不由实报反推）：
//   E1 占位 dwLength（0x40000000 / 0xFFFFFFFF）不是可证声明 → 源时长 / 播放时长应留空；
//   E2 非占位大 dwLength（2e9 > 0x40000000，非两个占位魔数）→ 时长按声明照给（占位识别只认占位值，不按阈值抹正常值）；
//   E3 截断件（RIFF 精确、头部 dwLength 真实、文件被截）→ 源时长仍按头部声明给（截断只记录）；
//   E4 占位轨旁的可证轨（视频 50/25）与其 PCM 码率不受影响；
//   E5 全片 duration：avih.dwTotalFrames=0 → 0（现状），不是由轨时长推导。
// 构造器复用 avi_test.mbt（av_riff size~ 可写 0xFFFFFFFF）/ avi_pcm_samples_test.mbt（aps_*）。

///|
/// S8 类流式占位件：RIFF / movi 声明 0xFFFFFFFF、avih total_frames=0、无 idx1、每轨 dwLength=0x40000000；
/// movi 物理载荷按 chunks 给足真实字节（证明物理容量与声明矛盾）
fn adv_placeholder_file(
  streams~ : Array[Bytes],
  payload~ : Int32 = 4096,
) -> Bytes {
  let hdrl = av_hdrl(
    avih=av_avih(
      usec_per_frame=40000L,
      total_frames=0L,
      streams=streams.length().to_int64(),
      width=320L,
      height=240L,
    ),
    streams~,
  )
  let body = Bytes::makei(payload, fn(_) { b'\x00' })
  let movi = b"LIST" + av_le32(0xFFFFFFFFL) + b"movi" + av_chunk(b"00dc", body)
  av_riff(hdrl + movi, size=0xFFFFFFFFL)
}

///|
/// 截断件：RIFF 声明精确（按完整布局写）、头部 dwLength 真实、无 idx1；文件在 movi 中途被截
fn adv_truncated_file(streams~ : Array[Bytes], declared~ : Int64) -> Bytes {
  let hdrl = av_hdrl(
    avih=av_avih(
      usec_per_frame=40000L,
      total_frames=50L,
      streams=streams.length().to_int64(),
      width=320L,
      height=240L,
    ),
    streams~,
  )
  let full_body = Bytes::makei(declared.to_int(), fn(_) { b'\x00' })
  let movi = av_movi(payload=av_chunk(b"00dc", full_body))
  let whole = av_riff(hdrl + movi)
  // 截掉后半：RIFF 声明超出文件（root_truncated），头部完整可读
  let keep = hdrl.length() + 16
  Bytes::makei(keep, fn(i) { whole[i] })
}

///|
fn adv_videos(report : @moodiainfo.Report) -> Array[@moodiainfo.VideoTrack] {
  let out : Array[@moodiainfo.VideoTrack] = []
  for t in report.tracks {
    match t {
      @moodiainfo.Track::Video(v) => out.push(v)
      _ => ()
    }
  }
  out
}

///|
fn adv_audios(report : @moodiainfo.Report) -> Array[@moodiainfo.AudioTrack] {
  aps_audios(report)
}

///|
fn adv_dur_opt(d : @moodiainfo.Duration?) -> String {
  match d {
    None => "null"
    Some(x) => x.to_string()
  }
}

///|
/// (kind, id, duration 字串|"-", playback 字串|"-", bitrate|"-", samples|"-")
fn adv_rows(report : @moodiainfo.Report) -> String {
  let j = report.to_json_string(indent=0)
  let out : Array[String] = []
  let mut p = 0
  let key = "\"kind\":\""
  while p < j.length() {
    let rest : String = j[p:].to_owned()
    let at = match rest.find(key) {
      None => -1
      Some(e) => e
    }
    if at < 0 {
      break
    }
    let start = p + at + key.length()
    let kind : String = j[start:start + 5].to_owned()
    // 从 start 起截到本轨对象结束（粗取 400 字符）
    let seg_end = if start + 400 > j.length() {
      j.length()
    } else {
      start + 400
    }
    let seg : String = j[start:seg_end].to_owned()
    let dur = adv_field(seg, "\"duration\":")
    let pb = adv_field(seg, "\"playback_duration\":")
    let br = adv_field(seg, "\"bitrate\":")
    let sp = adv_field(seg, "\"samples\":")
    out.push(
      kind + " dur=" + dur + " pb=" + pb + " br=" + br + " samples=" + sp,
    )
    p = start
  }
  out.join(" | ")
}

///|
/// 从 seg 抓 key 后的值：null / 整数 / {units,timescale}（压成 units/timescale）
fn adv_field(seg : String, key : String) -> String {
  let at = match seg.find(key) {
    None => return "-"
    Some(e) => e
  }
  let tail : String = seg[at + key.length():].to_owned()
  let t = tail.trim().to_owned()
  if t.has_prefix("null") {
    return "null"
  }
  if t.has_prefix("{") {
    let u = match t.find("\"units\":") {
      None => return "{?}"
      Some(e) => e
    }
    let us : String = t[u + 8:].to_owned()
    let ue = match us.find(",") {
      None => return "{?}"
      Some(e) => e
    }
    let units = us[0:ue].to_owned()
    let ts_at = match t.find("\"timescale\":") {
      None => return "{?}"
      Some(e) => e
    }
    let tss : String = t[ts_at + 12:].to_owned()
    let te = match tss.find("}") {
      None => return "{?}"
      Some(e) => e
    }
    return units + "/" + tss[0:te].to_owned()
  }
  let e = match t.find(",") {
    None => t.length()
    Some(x) => x
  }
  t[0:e].to_owned()
}

///|
/// E1 占位 dwLength（0x40000000）+ RIFF/movi 0xFFFFFFFF + total_frames=0：源时长 / 播放时长应留空（null），
/// 全片：主头帧数 0 + 流式 RIFF（长度未知）+ 占位长与物理矛盾 → 未知时长也是 null（不是 0 秒）；总码率 null；
/// samples 留空。坏 mono 形态（1 视频 + 1 音轨 48k mono）。
/// 变更（fix1 裁定「只报可证事实」）：全片期望由 A 的「0/1000000 s」改为 null——首败见 验证记录/10–12（未修产品报 0 秒）。
async test "adv·E1 占位 dwLength=0x40000000 流式件：逐轨 null、全片 null（非 0）、总码率 null、samples null" {
  let vid = aps_video_len(length=0x40000000L)
  let aud = aps_strl(
    scale=1L,
    rate=48000L,
    length=0x40000000L,
    sample_size=2L,
    fmt=aps_fmt(tag=1, channels=1, rate=48000L, bits=16),
  )
  let file = adv_placeholder_file(streams=[vid, aud])
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  let rows = adv_rows(report)
  println("E1 rows: " + rows)
  println("E1 report.duration: " + adv_dur_opt(report.duration))
  // 全片：流式 + 主头帧数 0 + 占位与物理矛盾 → 未知 → null（A 曾报 0 秒，fix1 纠正）
  assert_true(report.duration is None)
  assert_true(report.bitrate is None)
  // 轨数防空循环：恰 1 视频 + 1 音频，轨序视频先
  let vs = adv_videos(report)
  let auds = adv_audios(report)
  assert_eq(vs.length(), 1)
  assert_eq(auds.length(), 1)
  assert_eq(report.tracks.length(), 2)
  // 逐轨：占位声明不是可证时长 → 两类时长 null；samples null
  assert_true(vs[0].duration is None)
  assert_true(vs[0].playback_duration is None)
  assert_true(auds[0].duration is None)
  assert_true(auds[0].playback_duration is None)
  assert_true(auds[0].samples is None)
  // 标称 PCM 码率按头部仍可证（768000 = 48000 × 16 × 1）
  assert_eq(auds[0].bitrate, Some(768000L))
}

///|
/// E1' 坏 2pcm 形态（1 视频 + 48k mono + 44.1k stereo，三轨全占位）：同样逐轨 null
async test "adv·E1b 三轨全占位（坏 2pcm 形态）：逐轨时长应 null，码率不受推导" {
  let vid = aps_video_len(length=0x40000000L)
  let a1 = aps_strl(
    scale=1L,
    rate=48000L,
    length=0x40000000L,
    sample_size=2L,
    fmt=aps_fmt(tag=1, channels=1, rate=48000L, bits=16),
  )
  let a2 = aps_strl(
    scale=1L,
    rate=44100L,
    length=0x40000000L,
    sample_size=4L,
    fmt=aps_fmt(tag=1, channels=2, rate=44100L, bits=16),
  )
  let file = adv_placeholder_file(streams=[vid, a1, a2])
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  println("E1b rows: " + adv_rows(report))
  // 轨数防空循环：恰 1 视频 + 2 音频，共 3；全片 null
  let vs = adv_videos(report)
  let auds = adv_audios(report)
  assert_eq(vs.length(), 1)
  assert_eq(auds.length(), 2)
  assert_eq(report.tracks.length(), 3)
  assert_true(report.duration is None)
  assert_true(vs[0].duration is None)
  assert_true(auds[0].duration is None)
  assert_true(auds[0].playback_duration is None)
  assert_true(auds[1].duration is None)
  assert_true(auds[1].playback_duration is None)
  // 标称 PCM 码率按头部仍可证：48k mono 16bit = 768000；44.1k stereo 16bit = 1411200
  assert_eq(auds[0].bitrate, Some(768000L))
  assert_eq(auds[1].bitrate, Some(1411200L))
}

///|
/// E1'' 0xFFFFFFFF 占位变体：确有 1 视频轨（防空循环），时长 null，全片 null
async test "adv·E1c 占位 dwLength=0xFFFFFFFF：确有 1 视频轨、逐轨时长 null、全片 null" {
  let vid = aps_video_len(length=0xFFFFFFFFL)
  let file = adv_placeholder_file(streams=[vid])
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  println("E1c rows: " + adv_rows(report))
  let vs = adv_videos(report)
  assert_eq(vs.length(), 1)
  assert_eq(report.tracks.length(), 1)
  assert_true(vs[0].duration is None)
  assert_true(vs[0].playback_duration is None)
  assert_true(report.duration is None)
}

///|
/// E2 非占位声明保留例（勘误 A：2_000_000_000 = 0x77359400 **大于** 0x40000000，A 注释「< 0x40000000」错；
/// 4096 B 载荷不能证明真实容量，本例不证容量，只证「非占位的 dwLength 不被占位识别抹掉」——时长按声明照给，
/// 这是产品既有「声明照报、截断只记录」口径，与 S2 合法稀疏同值 PCM 必保留一致）。
async test "adv·E2 非占位 dwLength 2e9（0x77359400 > 0x40000000）：时长按声明照给，不被占位识别抹掉" {
  let vid = aps_video_len(length=2_000_000_000L)
  let file = adv_placeholder_file(streams=[vid], payload=4096)
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  println("E2 rows: " + adv_rows(report))
  let vs = adv_videos(report)
  assert_eq(vs.length(), 1)
  assert_eq(vs[0].duration.unwrap().to_string(), "2000000000/25 s")
}

///|
/// E3 截断但头部真实：RIFF 精确、dwLength=50 真实、文件在 movi 中途截断 → 源时长仍按头部 50/25 给
async test "adv·E3 截断件（头部 dwLength=50 真实）：源时长照给 50/25" {
  let vid = aps_video_len(length=50L)
  let file = adv_truncated_file(streams=[vid], declared=4096L)
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  println("E3 rows: " + adv_rows(report))
  let vs = adv_videos(report)
  assert_eq(vs.length(), 1)
  assert_eq(vs[0].duration.unwrap().to_string(), "50/25 s")
}

///|
/// E4 占位轨旁的可证轨不受影响：视频 50/25 真实 + 音轨占位 → 视频 50/25 照给、音轨 null、PCM 码率只按头部（768000）
async test "adv·E4 占位音轨旁的视频轨照给 50/25；占位音轨码率不推导" {
  let vid = aps_video()
  let aud = aps_strl(
    scale=1L,
    rate=48000L,
    length=0x40000000L,
    sample_size=2L,
    fmt=aps_fmt(tag=1, channels=1, rate=48000L, bits=16),
  )
  let file = adv_placeholder_file(streams=[vid, aud])
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  println("E4 rows: " + adv_rows(report))
  // 轨数防空循环 + 轨序（视频先）
  let vs = adv_videos(report)
  let auds = adv_audios(report)
  assert_eq(vs.length(), 1)
  assert_eq(auds.length(), 1)
  assert_eq(report.tracks.length(), 2)
  assert_eq(vs[0].duration.unwrap().to_string(), "50/25 s")
  assert_eq(vs[0].playback_duration.unwrap().to_string(), "50/25 s")
  assert_true(auds[0].duration is None)
  assert_true(auds[0].playback_duration is None)
  assert_true(auds[0].samples is None)
  // 标称 PCM 码率仍可证
  assert_eq(auds[0].bitrate, Some(768000L))
  // 全片：avih total_frames=0 + 流式 → null（不拿邻轨时长顶）
  assert_true(report.duration is None)
}

///|
/// E5 真空文件：RIFF 声明精确、avih total_frames=0、无占位、movi 空 → 全片 0 秒是可证事实（不是 null）
async test "adv·E5 真空 AVI（精确 RIFF + total_frames=0 + 无占位）：全片 0 秒可证、无轨、总码率 null" {
  let hdrl = av_hdrl(
    avih=av_avih(
      usec_per_frame=40000L,
      total_frames=0L,
      streams=0L,
      width=320L,
      height=240L,
    ),
    streams=[],
  )
  let movi = av_movi(payload=b"")
  let file = av_riff(hdrl + movi)
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  println("E5 rows: " + adv_rows(report))
  assert_eq(report.tracks.length(), 0)
  assert_eq(adv_dur_opt(report.duration), "0/1000000 s")
  assert_true(report.bitrate is None)
}

///|
/// E6 流式 RIFF 0xFFFFFFFF 但 strh dwLength 真实（ffprobe 可产出的混合形态）：头部声明可证、movi 物理装得下
/// → 逐轨时长照给；全片因 total_frames=0 + 流式 → null（全片与逐轨口径分开）
async test "adv·E6 流式 RIFF + 真实 dwLength：逐轨时长照给 50/25 与 96000/48000；全片 null" {
  let vid = aps_video()
  let aud = aps_strl(
    scale=1L,
    rate=48000L,
    length=96000L,
    sample_size=2L,
    fmt=aps_fmt(tag=1, channels=1, rate=48000L, bits=16),
  )
  // movi 物理载荷给足：视频 50 帧占位 + 音轨 96000×2 = 192000 B（装得下声明）
  let file = adv_placeholder_file(streams=[vid, aud], payload=200000)
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  println("E6 rows: " + adv_rows(report))
  let vs = adv_videos(report)
  let auds = adv_audios(report)
  assert_eq(vs.length(), 1)
  assert_eq(auds.length(), 1)
  assert_eq(vs[0].duration.unwrap().to_string(), "50/25 s")
  assert_eq(auds[0].duration.unwrap().to_string(), "96000/48000 s")
  assert_eq(auds[0].bitrate, Some(768000L))
  assert_true(report.duration is None)
}

///|
/// 视频 strl 变体：dwLength 可指定（aps_video 固定 50）
fn aps_video_len(length~ : Int64) -> Bytes {
  av_chunk(
    b"strh",
    av_strh(fcc_type=b"vids", handler=b"MJPG", scale=1L, rate=25L, length~),
  ) +
  av_chunk(
    b"strf",
    av_strf_v(width=320L, height=240L, bitcount=24, compression=b"MJPG"),
  )
}

///|
/// S2 同值合法稀疏 PCM（审查裁定：占位判定不能只看数字）：音轨 dwLength = 0x40000000、RIFF / movi 声明精确
///（aps_sparse_decl 按完整布局写）、物理稀疏装得下 0x40000000 × 2 B → samples = 1073741824 **且** 源 / 播放时长
/// 均为 1073741824/48000——同一音轨两样都保留，不被占位识别抹掉。
async test "adv·E7 S2 同值合法稀疏 PCM：samples 1073741824、时长 1073741824/48000（非流式同值不抹）" {
  let aud = aps_strl(
    scale=1L,
    rate=48000L,
    length=0x40000000L,
    sample_size=2L,
    fmt=aps_fmt(tag=1, channels=1, rate=48000L, bits=16),
  )
  let (head, total) = aps_sparse_decl(
    streams=[aud],
    fcc=b"00wb",
    declared=0x40000000L * 2L,
    extra=8L,
  )
  assert_true(total > 0x80000000L)
  let vr = vr_sparse(length=total, chunks=[(0L, head)])
  let report = @moodiainfo.probe(vr)
  println("E7 rows: " + adv_rows(report))
  println("E7 reads " + vr.reads.to_string() + " bytes " + vr.bytes.to_string())
  let audios = adv_audios(report)
  assert_eq(audios.length(), 1)
  assert_eq(audios[0].samples, Some(1073741824L))
  assert_eq(audios[0].duration.unwrap().to_string(), "1073741824/48000 s")
  assert_eq(
    audios[0].playback_duration.unwrap().to_string(),
    "1073741824/48000 s",
  )
  assert_eq(audios[0].bitrate, Some(768000L))
  // 读量不增：稀疏件只在头窗内读
  assert_true(vr.bytes < 4096L)
}

///|
/// E8 正规非流式同值（RIFF 声明精确、movi 精确、小载荷）：dwLength=0x40000000 不是流式未回填——按声明照报
///（产品既有「声明照报、截断只记录」口径；samples 侧由容量核留空，时长侧不受影响）
async test "adv·E8 非流式同值 dwLength=0x40000000（声明精确）：时长按声明照报 1073741824/25，不被抹" {
  let vid = aps_video_len(length=0x40000000L)
  let hdrl = av_hdrl(
    avih=av_avih(
      usec_per_frame=40000L,
      total_frames=50L,
      streams=1L,
      width=320L,
      height=240L,
    ),
    streams=[vid],
  )
  let movi = av_movi(
    payload=av_chunk(b"00dc", Bytes::makei(64, fn(_) { b'\x00' })),
  )
  let file = av_riff(hdrl + movi)
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  println("E8 rows: " + adv_rows(report))
  let vs = adv_videos(report)
  assert_eq(vs.length(), 1)
  assert_eq(vs[0].duration.unwrap().to_string(), "1073741824/25 s")
  // 非流式 + total_frames=50 → 全片按 50 × 40000 µs = 2000000/1000000（Duration 不约分）
  assert_eq(adv_dur_opt(report.duration), "2000000/1000000 s")
}

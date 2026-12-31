///|
// AVI 黑盒测试（三，#23）：视频 strf 头长可信（biSize 与实读长度、biPlanes = 1、合法扩展不误拒）、avih 高位非法尺寸不取绝对值、
// 帧率 0 / scale 0 留空、同一 strl 冲突、两种顺序；预期按原始字段手算。助手 av_* 在 avi_test.mbt。

///|
/// BITMAPINFOHEADER 变体：biSize、biWidth、biHeight、biPlanes、biBitCount、biCompression + 20 字节保留（共 40），extra 接在后面
fn av3_bmp(size~ : Int64, planes~ : Int64, extra~ : Bytes = b"") -> Bytes {
  av_le32(size) +
  av_le32(320L) +
  av_le32(240L) +
  av_le16(planes) +
  av_le16(24L) +
  b"H264" +
  wv_zeros(20) +
  extra
}

///|
/// 视频 strh：H264、scale 1 / rate 25 / 50 帧
fn av3_strh() -> Bytes {
  av_chunk(
    b"strh",
    av_strh(fcc_type=b"vids", handler=b"H264", scale=1L, rate=25L, length=50L),
  )
}

///|
/// avih：每帧 40000 μs、50 帧、1 条流；全片尺寸写 0 × 0，这样 strf 不可信时不会从 avih 兜底出尺寸
fn av3_avih() -> Bytes {
  av_chunk(
    b"avih",
    av_avih(
      usec_per_frame=40000L,
      total_frames=50L,
      streams=1L,
      width=0L,
      height=0L,
    ),
  )
}

///|
/// 一条视频流 + 给定 strf 体（按声明长度拼成块），strf 在 strh 之后或之前；走公开 probe 取视频轨
async fn av3_video_with_strf(
  strh~ : Bytes,
  avih~ : Bytes,
  strf_body~ : Bytes,
  strf_first~ : Bool,
) -> @moodiainfo.VideoTrack {
  let strf = b"strf" + av_le32(strf_body.length().to_int64()) + strf_body
  let strl = if strf_first { strf + strh } else { strh + strf }
  let file = av_riff(
    av_list(b"hdrl", avih + av_list(b"strl", strl)) + av_movi(),
  )
  av_vtrack(@moodiainfo.probe(@moodiainfo.memory_reader(file)))
}

///|
async test "AVI 视频 strf 头长可信：biSize 40 但 strf 只给 20 字节 → 不猜尺寸；biSize 52 而实读 40 → 不认；biSize 52 且实读 52（合法扩展）→ 认；biPlanes 0 → 不认；两种顺序（strf 先 / 后）都一样" {
  // biSize 40 但只有 20 字节：不够基本头
  let v = av3_video_with_strf(
    strh=av3_strh(),
    avih=av3_avih(),
    strf_body=av3_bmp(size=40L, planes=1L)[:20].to_owned(),
    strf_first=false,
  )
  assert_eq(v.width, 0)
  assert_eq(v.height, 0)
  assert_eq(v.codec, Some("h264"))
  // biSize 52（扩展头）但实读 40：头长不可信
  assert_eq(
    av3_video_with_strf(
      strh=av3_strh(),
      avih=av3_avih(),
      strf_body=av3_bmp(size=52L, planes=1L),
      strf_first=false,
    ).width,
    0,
  )
  // biSize 52 且实读 52：合法扩展 → 认
  let v = av3_video_with_strf(
    strh=av3_strh(),
    avih=av3_avih(),
    strf_body=av3_bmp(size=52L, planes=1L, extra=wv_zeros(12)),
    strf_first=false,
  )
  assert_eq(v.width, 320)
  assert_eq(v.height, 240)
  // biPlanes 0：不认
  assert_eq(
    av3_video_with_strf(
      strh=av3_strh(),
      avih=av3_avih(),
      strf_body=av3_bmp(size=40L, planes=0L),
      strf_first=false,
    ).width,
    0,
  )
  // 顺序交换：strf 先于 strh，结论相同
  assert_eq(
    av3_video_with_strf(
      strh=av3_strh(),
      avih=av3_avih(),
      strf_body=av3_bmp(size=40L, planes=1L)[:20].to_owned(),
      strf_first=true,
    ).width,
    0,
  )
  assert_eq(
    av3_video_with_strf(
      strh=av3_strh(),
      avih=av3_avih(),
      strf_body=av3_bmp(size=52L, planes=1L),
      strf_first=true,
    ).width,
    0,
  )
  assert_eq(
    av3_video_with_strf(
      strh=av3_strh(),
      avih=av3_avih(),
      strf_body=av3_bmp(size=52L, planes=1L, extra=wv_zeros(12)),
      strf_first=true,
    ).width,
    320,
  )
  assert_eq(
    av3_video_with_strf(
      strh=av3_strh(),
      avih=av3_avih(),
      strf_body=av3_bmp(size=40L, planes=0L),
      strf_first=true,
    ).width,
    0,
  )
}

///|
async test "AVI avih 高位非法尺寸：0x80000000 / 0xFFFFFFFF 不能取绝对值当正常（没有 strf 的唯一视频流兜底时）→ 0；帧率 0 / scale 0 → 帧率与时长留空；同一 strl 两个 strh 冲突（两种顺序）" {
  let strh = av3_strh()
  // avih 宽高高位：dwWidth 0x80000000、dwHeight 0xFFFFFFFF
  let avih_bad = av_chunk(
    b"avih",
    av_le32(40000L) +
    av_le32(0L) +
    av_le32(0L) +
    av_le32(0L) +
    av_le32(50L) +
    av_le32(0L) +
    av_le32(1L) +
    av_le32(0L) +
    b"\x00\x00\x00\x80" +
    b"\xFF\xFF\xFF\xFF" +
    wv_zeros(16),
  )
  let v = av_vtrack(
    @moodiainfo.probe(
      @moodiainfo.memory_reader(
        av_riff(av_list(b"hdrl", avih_bad + av_list(b"strl", strh)) + av_movi()),
      ),
    ),
  )
  assert_eq(v.width, 0)
  assert_eq(v.height, 0)
  assert_eq(v.frame_rate, Some({ num: 25, den: 1, }))
  // 帧率 0（rate 0、scale 25）：不能被 Rational::make 接成 0/1 → 帧率与时长留空；轨仍报
  let strh0 = av_chunk(
    b"strh",
    av_strh(fcc_type=b"vids", handler=b"H264", scale=25L, rate=0L, length=50L),
  )
  let v0 = av_vtrack(
    @moodiainfo.probe(
      @moodiainfo.memory_reader(
        av_riff(
          av_list(b"hdrl", av3_avih() + av_list(b"strl", strh0)) + av_movi(),
        ),
      ),
    ),
  )
  assert_eq(v0.frame_rate, None)
  assert_eq(v0.duration, None)
  assert_eq(v0.codec_id, Some("H264"))
  // scale 0：同样留空
  let strhs0 = av_chunk(
    b"strh",
    av_strh(fcc_type=b"vids", handler=b"H264", scale=0L, rate=25L, length=50L),
  )
  let vs0 = av_vtrack(
    @moodiainfo.probe(
      @moodiainfo.memory_reader(
        av_riff(
          av_list(b"hdrl", av3_avih() + av_list(b"strl", strhs0)) + av_movi(),
        ),
      ),
    ),
  )
  assert_eq(vs0.frame_rate, None)
  assert_eq(vs0.duration, None)
  // 同一 strl 两个 strh：第二个 rate 不同 → 冲突（帧率 / 时长留空）；两种顺序都一样
  let strh_b = av_chunk(
    b"strh",
    av_strh(
      fcc_type=b"vids",
      handler=b"H264",
      scale=1001L,
      rate=24000L,
      length=50L,
    ),
  )
  let a = av_vtrack(
    @moodiainfo.probe(
      @moodiainfo.memory_reader(
        av_riff(
          av_list(b"hdrl", av3_avih() + av_list(b"strl", strh + strh_b)) +
          av_movi(),
        ),
      ),
    ),
  )
  assert_eq(a.frame_rate, None)
  assert_eq(a.duration, None)
  let b = av_vtrack(
    @moodiainfo.probe(
      @moodiainfo.memory_reader(
        av_riff(
          av_list(b"hdrl", av3_avih() + av_list(b"strl", strh_b + strh)) +
          av_movi(),
        ),
      ),
    ),
  )
  assert_eq(b.frame_rate, None)
  assert_eq(b.duration, None)
}

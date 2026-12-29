///|
/// mp4.mbt 的字节原语与盒/语言助手白盒测试。这些函数是包内私有（非 pub），
/// 这里同包直测：大端读取、越界与非法宽度退化为 0/缺值、盒范围截断、
/// 语言码 3×5 位映射。对应已提交修复里的边界与语言逻辑，不暴露公共 API。

///|
test "iso_uint：大端读取，越界或非法宽度返回 0" {
  assert_eq(iso_uint(b"AB", 0, 2), 16706L) // 'A'*256 + 'B' = 65*256+66
  assert_eq(iso_uint(b"A", 0, 1), 65L)
  assert_eq(iso_uint(b"\x00\x00\x00\x00\x00\x00\x01\x00", 0, 8), 256L)
  assert_eq(iso_uint(b"ABC", 0, 4), 0L) // 只剩 3 字节，读 4 越界
  assert_eq(iso_uint(b"ABCD", 2, 4), 0L) // 起点靠后越界
  assert_eq(iso_uint(b"ABCD", 0, 0), 0L) // 宽度 0
  assert_eq(iso_uint(b"ABCD", 0, 9), 0L) // 宽度超 8
  assert_eq(iso_uint(b"ABCD", -1, 2), 0L) // 负偏移
}

///|
test "iso_byte：正常读取，越界返回 0" {
  assert_eq(iso_byte(b"A", 0), 65)
  assert_eq(iso_byte(b"", 0), 0)
  assert_eq(iso_byte(b"A", 5), 0)
}

///|
test "iso_fourcc：可打印 ASCII 保留，越界补 ?" {
  assert_eq(iso_fourcc(b"avc1", 0), "avc1")
  assert_eq(iso_fourcc(b"ab", 0), "ab??") // 后两字节越界
  assert_eq(iso_fourcc(b"", 0), "????")
}

///|
test "iso_bit：用除法判某一位" {
  assert_eq(iso_bit(8, 3), true) // 1000 的第 3 位
  assert_eq(iso_bit(8, 0), false)
  assert_eq(iso_bit(9, 0), true)
  assert_eq(iso_bit(0, 5), false)
}

///|
test "iso_language：3×5 位映射字母，越界或含 0 返回 und" {
  // "eng" = 5*1024 + 14*32 + 7 = 5575
  assert_eq(iso_language(5575), "eng")
  // mdhd 里的 0x55C4 = 21956 → u(21) n(14) d(4)，本身就是合法 "und"
  assert_eq(iso_language(21956), "und")
  assert_eq(iso_language(0), "und") // 全 0
  assert_eq(iso_language(27 * 1024), "und") // 首位 27 超 26
}

///|
test "iso_box_range：正常、size 0 到尾、截断、坏盒" {
  // 12 字节盒：[size=12][abcd][4 字节 body]，body 在 8..12
  let normal = b"\x00\x00\x00\x0cabcd\x00\x00\x00\x01"
  match iso_box_range(normal, 0) {
    Some((bs, be)) => {
      assert_eq(bs, 8)
      assert_eq(be, 12)
    }
    None => fail("正常盒应为 Some")
  }
  // size==0：延伸到数据末尾（这里末尾即 body 起点，空 body）
  let to_end = b"\x00\x00\x00\x00abcd"
  match iso_box_range(to_end, 0) {
    Some((bs, be)) => {
      assert_eq(bs, 8)
      assert_eq(be, 8)
    }
    None => fail("size 0 应为 Some")
  }
  // 声明长度超出数据：截到末尾
  let trunc = b"\x00\x00\x00\x64abcd" // size=100 > n=8
  match iso_box_range(trunc, 0) {
    Some((_, be)) => assert_eq(be, 8)
    None => fail("截断应为 Some")
  }
  // size==1：读 64 位 largesize（此处 largesize=16，header=16）
  let largesize = b"\x00\x00\x00\x01abcd\x00\x00\x00\x00\x00\x00\x00\x10"
  match iso_box_range(largesize, 0) {
    Some((bs, be)) => {
      assert_eq(bs, 16)
      assert_eq(be, 16)
    }
    None => fail("largesize 盒应为 Some")
  }
  // 剩余不足 8 字节：None
  match iso_box_range(b"abcd", 0) {
    None => ()
    Some(_) => fail("不足 8 字节应为 None")
  }
  // 声明 size 小于盒头：None
  match iso_box_range(b"\x00\x00\x00\x04abcd", 0) {
    None => ()
    Some(_) => fail("size<8 应为 None")
  }
}

///|
test "iso_mode_of：众数，并列取较小，空数组 0" {
  assert_eq(iso_mode_of([]), 0)
  assert_eq(iso_mode_of([512]), 512)
  // fmp4 实况：首采样 810 只出现一次，512 是众数
  assert_eq(iso_mode_of([810, 512, 512, 512]), 512)
  // 全部不同：各出现一次，取较小者
  assert_eq(iso_mode_of([300, 100, 200]), 100)
  // 并列：100 与 200 各两次，取较小
  assert_eq(iso_mode_of([200, 100, 200, 100]), 100)
}

///|
/// 测试用分片：显式逐样本时长之和已给定（其它载荷字段按未知记）
fn wb_frag(
  id : Int32,
  count : Int32,
  deltas : Array[Int32],
  total : Int64,
) -> Frag {
  {
    id,
    count,
    parsed: count,
    deltas,
    has_explicit: total > 0L,
    explicit_total: total,
    tfhd_default: -1,
    size_total: 0L,
    sizes_complete: false,
    data_start: -1L,
  }
}

///|
/// 测试用轨事实：无编辑表、影片时间基未定、按给定 mdia 事实
fn wb_trak(id : Int32, identity : Bool, m : MdiaInfo) -> TrakInfo {
  {
    id,
    identity,
    info: m,
    elst_present: false,
    elst_ok: false,
    elst: [],
    movie_timescale: 0,
  }
}

///|
test "iso_frag_delta：跨分片取众数，忽略他轨与零值" {
  let frags = [
    wb_frag(1, 3, [810, 512, 512], 1834L),
    wb_frag(1, 1, [512], 512L),
    wb_frag(2, 3, [136, 1024, 1024], 2184L),
    wb_frag(3, 1, [0], 0L),
  ]
  assert_eq(iso_frag_delta(frags, 1), 512)
  assert_eq(iso_frag_delta(frags, 2), 1024) // 136 只一次，1024 是众数
  assert_eq(iso_frag_delta(frags, 3), 0) // 只有零值时长
  assert_eq(iso_frag_delta(frags, 9), 0) // 无此轨
  assert_eq(iso_frag_delta([], 1), 0)
}

///|
test "iso_frag_total／iso_frag_durations_complete：齐全才补时长" {
  let frags = [
    wb_frag(1, 3, [512, 512, 512], 1536L),
    wb_frag(1, 2, [], 0L), // 这个 trun 没记时长
    wb_frag(2, 1, [1024], 1024L),
  ]
  assert_eq(iso_frag_total(frags, 1, 0), 1536L)
  assert_eq(iso_frag_total(frags, 2, 0), 1024L)
  assert_eq(iso_frag_total(frags, 9, 0), 0L)
  // 轨 1 有分片缺时长 → 不齐；轨 2 齐全；无分片的轨不算齐
  assert_eq(iso_frag_durations_complete(frags, 1, 0), false)
  assert_eq(iso_frag_durations_complete(frags, 2, 0), true)
  assert_eq(iso_frag_durations_complete(frags, 9, 0), false)
}

///|
test "iso_track_duration：mdhd 优先，分片齐全才补，否则留空" {
  // mdhd 有时长：直接用，无视分片
  let m = iso_default_mdia()
  m.timescale = 12800
  m.duration = 25600L
  assert_eq(
    iso_track_duration(m, 999L, true),
    Some(Duration::{ units: 25600L, timescale: 12800L, }),
  )
  // mdhd 为 0 且分片齐全：用分片和
  m.duration = 0L
  assert_eq(
    iso_track_duration(m, 13098L, true),
    Some(Duration::{ units: 13098L, timescale: 12800L, }),
  )
  // mdhd 为 0 且分片不齐／无分片：留空，不报假 0
  assert_eq(iso_track_duration(m, 13098L, false), None)
  assert_eq(iso_track_duration(m, 0L, false), None)
  // timescale 非法：一律留空
  m.timescale = 0
  m.duration = 25600L
  assert_eq(iso_track_duration(m, 999L, true), None)
}

///|
/// tmcd 采样条目盒（33 字节 = 盒头 8 + 盒体 25）：
/// reserved(4)=0、data_ref_index(4)=1、flags(4)=0、tcflags(4)=1（bit0 丢帧）、
/// TimeScale(4)=12800、FrameDuration(4)=512、NumberOfFrames(1)=25。
let wb_tmcd_entry : Bytes = b"\x00\x00\x00\x21tmcd" +
  b"\x00\x00\x00\x00" + // reserved
  b"\x00\x00\x00\x01" + // data_ref_index
  b"\x00\x00\x00\x00" + // flags
  b"\x00\x00\x00\x01" + // tcflags：bit0 = 丢帧
  b"\x00\x00\x32\x00" + // TimeScale = 12800
  b"\x00\x00\x02\x00" + // FrameDuration = 512
  b"\x19" // NumberOfFrames = 25

///|
test "iso_parse_stbl：tmcd 条目解析，截断或越界的不猜" {
  // stsd(49) + stsz(20) + stco(20) = 89，stbl 共 97 字节
  let stsd = b"\x00\x00\x00\x31stsd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    wb_tmcd_entry
  let stsz = b"\x00\x00\x00\x14stsz" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x04" +
    b"\x00\x00\x00\x01"
  let stco = b"\x00\x00\x00\x14stco" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x64"
  let stbl = b"\x00\x00\x00\x61stbl" + stsd + stsz + stco
  let info = iso_parse_stbl(stbl, 8, 97, iso_default_mdia())
  assert_eq(info.tmcd_seen, true)
  assert_eq(info.tmcd_flags, 1L)
  assert_eq(info.tmcd_ts, 12800)
  assert_eq(info.tmcd_frame_dur, 512)
  assert_eq(info.first_sample_size, 4)
  assert_eq(info.chunk0, 100L)
  // 条目声明尺寸不足 33（盒体装不下完整时间码字段）：整条不收
  let short = b"\x00\x00\x00\x29stsd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x19tmcd\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"
  let stbl_short = b"\x00\x00\x00\x31stbl" + short
  let i2 = iso_parse_stbl(stbl_short, 8, 49, iso_default_mdia())
  assert_eq(i2.tmcd_seen, false)
  assert_eq(i2.tmcd_ts, 0)
  // 条目声明尺寸超出父盒：越界的不猜
  let big = b"\x00\x00\x00\x29stsd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x03\xE8tmcd\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"
  let stbl_big = b"\x00\x00\x00\x31stbl" + big
  let i3 = iso_parse_stbl(stbl_big, 8, 49, iso_default_mdia())
  assert_eq(i3.tmcd_seen, false)
}

///|
test "iso_parse_stbl：stsz 首样本尺寸与 stco 首块偏移" {
  // stsz 逐样本尺寸表：sample_size=0，count=2，首样本 4（盒共 28 字节）
  let stsz_tbl = b"\x00\x00\x00\x1Cstsz" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x02" +
    b"\x00\x00\x00\x04" +
    b"\x00\x00\x00\x09"
  let i1 = iso_parse_stbl(stsz_tbl, 0, 28, iso_default_mdia())
  assert_eq(i1.first_sample_size, 4)
  assert_eq(i1.frame_count, 2)
  // stco 版本 1（8 字节条目）：偏移 100 收，偏移 30 亿按需读也收（盒共 24 字节）
  let stco_v1 = b"\x00\x00\x00\x18stco" +
    b"\x01\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x00\x00\x00\x00\x64"
  let i2 = iso_parse_stbl(stco_v1, 0, 24, iso_default_mdia())
  assert_eq(i2.chunk0, 100L)
  let stco_big = b"\x00\x00\x00\x18stco" +
    b"\x01\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x00\xB2\xD0\x5E\x00" // 3000000000（超 Int32，样本按需读也收）
  let i3 = iso_parse_stbl(stco_big, 0, 24, iso_default_mdia())
  assert_eq(i3.chunk0, 3000000000L)
  // 8 字节条目符号位置位（Int64 读成负数）：不收
  let stco_neg = b"\x00\x00\x00\x18stco" +
    b"\x01\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x80\x00\x00\x00\x00\x00\x00\x00"
  let i4 = iso_parse_stbl(stco_neg, 0, 24, iso_default_mdia())
  assert_eq(i4.chunk0, 0L)
}

///|
test "iso_parse_stbl：stco 空表不读，co64 回退与 stco 优先" {
  // stco count=0：bs+8 已是下一盒开头，不能读（防把邻居尺寸字节当偏移）
  let stco_empty = b"\x00\x00\x00\x10stco" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00"
  let i1 = iso_parse_stbl(stco_empty, 0, 16, iso_default_mdia())
  assert_eq(i1.chunk0, 0L)
  // co64 版本 0、8 字节条目：首块偏移 90000；stco 缺失时回退 co64
  let co64 = b"\x00\x00\x00\x18co64" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x00\x00\x01\x5F\x90" // 90000
  let i2 = iso_parse_stbl(co64, 0, 24, iso_default_mdia())
  assert_eq(i2.chunk0, 90000L)
  // co64 版本 1 无效：不收
  let co64_v1 = b"\x00\x00\x00\x18co64" +
    b"\x01\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x00\x00\x01\x5F\x90"
  let i3 = iso_parse_stbl(co64_v1, 0, 24, iso_default_mdia())
  assert_eq(i3.chunk0, 0L)
  // stco 与 co64 同在：stco 优先（200 胜 90000）
  let stco = b"\x00\x00\x00\x14stco" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\xC8" // 200
  let both = stco + co64
  let i4 = iso_parse_stbl(both, 0, 44, iso_default_mdia())
  assert_eq(i4.chunk0, 200L)
}

///|
test "iso_make_track：tmcd 字段取条目原值，缺条目退回采样数" {
  let m = iso_default_mdia()
  m.handler = "tmcd"
  m.timescale = 12800
  m.duration = 25600L
  m.frame_count = 1
  m.tmcd_seen = true
  m.tmcd_ts = 12800
  m.tmcd_frame_dur = 512
  m.tmcd_flags = 0L
  m.tmcd_start = 90000L
  match iso_make_track(wb_trak(3, true, m), [], [], []) {
    Track::Timecode(t) => {
      assert_eq(t.id, 3)
      assert_eq(t.start_frame, Some(90000))
      assert_eq(t.timescale, Some(12800L))
      assert_eq(t.frame_duration, Some(512))
      // 覆盖帧数 = 25600 × 12800 / (512 × 12800) = 50（MI FrameCount 口径）
      assert_eq(t.frame_count, Some(50))
      assert_eq(t.flags, Some(0))
    }
    _ => fail("handler=tmcd 应组装 Timecode")
  }
  // 丢帧标志位原样保留（bit0）
  m.tmcd_flags = 1L
  match iso_make_track(wb_trak(3, true, m), [], [], []) {
    Track::Timecode(t) => assert_eq(t.flags, Some(1))
    _ => fail("handler=tmcd 应组装 Timecode")
  }
  // 条目缺 TimeScale/FrameDuration：时间字段留空，帧数退回采样数
  m.tmcd_ts = 0
  m.tmcd_frame_dur = 0
  match iso_make_track(wb_trak(3, true, m), [], [], []) {
    Track::Timecode(t) => {
      assert_eq(t.timescale, None)
      assert_eq(t.frame_duration, None)
      assert_eq(t.frame_count, Some(1))
    }
    _ => fail("handler=tmcd 应组装 Timecode")
  }
  // 首样本未知（-1）→ start_frame 留空
  m.tmcd_ts = 12800
  m.tmcd_frame_dur = 512
  m.tmcd_start = -1L
  match iso_make_track(wb_trak(3, true, m), [], [], []) {
    Track::Timecode(t) => assert_eq(t.start_frame, None)
    _ => fail("handler=tmcd 应组装 Timecode")
  }
}

///|
test "iso_make_track：29.97（30000/1001）帧数 floor 口径" {
  let m = iso_default_mdia()
  m.handler = "tmcd"
  m.timescale = 30000
  m.tmcd_seen = true
  m.tmcd_ts = 30000
  m.tmcd_frame_dur = 1001
  m.tmcd_flags = 1L // 丢帧位原样
  m.tmcd_start = 0L
  // 整一小时：107999892 × 30000 / (1001 × 30000) = 107892 帧，整除
  m.duration = 107999892L
  match iso_make_track(wb_trak(4, true, m), [], [], []) {
    Track::Timecode(t) => {
      assert_eq(t.frame_count, Some(107892))
      assert_eq(t.flags, Some(1))
      assert_eq(t.timescale, Some(30000L))
      assert_eq(t.frame_duration, Some(1001))
    }
    _ => fail("handler=tmcd 应组装 Timecode")
  }
  // 不整除：floor 不进制（107999893 / 1001 ≈ 107892.001）
  m.duration = 107999893L
  match iso_make_track(wb_trak(4, true, m), [], [], []) {
    Track::Timecode(t) => assert_eq(t.frame_count, Some(107892))
    _ => fail("handler=tmcd 应组装 Timecode")
  }
  // 时长缺失：退回采样数（stsz=1、无分片）
  m.duration = 0L
  m.frame_count = 1
  match iso_make_track(wb_trak(4, true, m), [], [], []) {
    Track::Timecode(t) => assert_eq(t.frame_count, Some(1))
    _ => fail("handler=tmcd 应组装 Timecode")
  }
}

///|
test "iso_parse_moov：mvhd 假零门控，缺值或零留空" {
  // mvhd v0 最小盒（28 字节）：timescale=30000、duration=150000 → 5 秒
  let mvhd_v0 = b"\x00\x00\x00\x1Cmvhd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x75\x30" +
    b"\x00\x02\x49\xF0"
  let (d1, _, _) = iso_parse_moov_infos(mvhd_v0, 0, 28)
  assert_eq(d1, Some(Duration::make(units=150000, timescale=30000).unwrap()))
  // duration=0（分片文件常见）：留空，不报假 0
  let mvhd_zero = b"\x00\x00\x00\x1Cmvhd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x75\x30" +
    b"\x00\x00\x00\x00"
  let (d2, _, _) = iso_parse_moov_infos(mvhd_zero, 0, 28)
  assert_eq(d2, None)
  // timescale=0：同样留空
  let mvhd_nots = b"\x00\x00\x00\x1Cmvhd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x02\x49\xF0"
  let (d3, _, _) = iso_parse_moov_infos(mvhd_nots, 0, 28)
  assert_eq(d3, None)
  // mvhd v1（40 字节）：timescale 在 bs+20，duration 8 字节在 bs+24
  let mvhd_v1 = b"\x00\x00\x00\x28mvhd" +
    b"\x01\x00\x00\x00" +
    b"\x00\x00\x00\x00\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00\x00\x00\x00\x00" +
    b"\x00\x00\x75\x30" +
    b"\x00\x00\x00\x00\x00\x02\x49\xF0"
  let (d4, _, _) = iso_parse_moov_infos(mvhd_v1, 0, 40)
  assert_eq(d4, Some(Duration::make(units=150000, timescale=30000).unwrap()))
}

///|
/// tmcd 轨 mdia 夹具：mdia(161) = hdlr(20) + minf(133 = stbl 125)；
/// stbl = stsd(49，首条目 wb_tmcd_entry) + stsz(20，首样本 4 字节) +
/// stco(20，首块偏移 stco_off) + stsc(28，first_chunk=1、描述索引 stsc_desc)。
/// mdia 盒共 161 字节，首样本紧跟在 mdia 之后（偏移 161）。
fn wb_tmcd_mdia(stco_off : Bytes, stsc_desc : Bytes) -> Bytes {
  let stsd = b"\x00\x00\x00\x31stsd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    wb_tmcd_entry
  let stsz = b"\x00\x00\x00\x14stsz" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x04" +
    b"\x00\x00\x00\x01"
  let stco = b"\x00\x00\x00\x14stco" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    stco_off
  let stsc = b"\x00\x00\x00\x1Cstsc" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x01" + // first_chunk = 1
    b"\x00\x00\x00\x01" + // samples_per_chunk = 1
    stsc_desc // sample_description_index
  let stbl = b"\x00\x00\x00\x7Dstbl" + stsd + stsz + stco + stsc
  let minf = b"\x00\x00\x00\x85minf" + stbl
  let hdlr = b"\x00\x00\x00\x14hdlr" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"tmcd"
  b"\x00\x00\x00\xA1mdia" + hdlr + minf
}

///|
/// 同 wb_tmcd_mdia，但块偏移盒换成 co64（24 字节，8 字节条目）：
/// mdia(165) = hdlr(20) + minf(137 = stbl 129)；stbl = stsd(49) + stsz(20) +
/// co64(24) + stsc(28)。首样本紧跟在 mdia 之后（偏移 165）。
fn wb_tmcd_mdia_co64(co64_off : Bytes, stsc_desc : Bytes) -> Bytes {
  let stsd = b"\x00\x00\x00\x31stsd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    wb_tmcd_entry
  let stsz = b"\x00\x00\x00\x14stsz" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x04" +
    b"\x00\x00\x00\x01"
  let co64 = b"\x00\x00\x00\x18co64" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    co64_off
  let stsc = b"\x00\x00\x00\x1Cstsc" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x01" + // first_chunk = 1
    b"\x00\x00\x00\x01" + // samples_per_chunk = 1
    stsc_desc // sample_description_index
  let stbl = b"\x00\x00\x00\x81stbl" + stsd + stsz + co64 + stsc
  let minf = b"\x00\x00\x00\x89minf" + stbl
  let hdlr = b"\x00\x00\x00\x14hdlr" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"tmcd"
  b"\x00\x00\x00\xA5mdia" + hdlr + minf
}

///|
test "iso_parse_mdia：tmcd 首样本门控条件（合法 stco/stsc），解析器自己不读样本" {
  // stco 指向 161 处的 4 字节样本；解析器只核门控条件，4 字节由外层按 mdat 区间读。
  let buf = wb_tmcd_mdia(b"\x00\x00\x00\xA1", b"\x00\x00\x00\x01")
  let info = iso_parse_mdia(buf, 8, 161)
  assert_eq(info.handler, "tmcd")
  assert_eq(info.tmcd_seen, true)
  assert_eq(info.tmcd_desc, 1)
  assert_eq(info.stsc_desc, 1)
  assert_eq(info.chunk0, 161L)
  assert_eq(info.first_sample_size, 4)
  assert_eq(info.tmcd_gates_ok, true)
  assert_eq(info.tmcd_start, -1L)
}

///|
test "iso_parse_mdia：描述索引不指向 tmcd 条目 → 门控不过；mdat 载荷核验由外层做" {
  // stsc 描述索引 desc=2：索引不一致，门控不过
  let i = iso_parse_mdia(
    wb_tmcd_mdia(b"\x00\x00\x00\xA1", b"\x00\x00\x00\x02"),
    8,
    161,
  )
  assert_eq(i.stsc_desc, 2)
  assert_eq(i.tmcd_gates_ok, false)
  assert_eq(i.tmcd_start, -1L)
  // 外层的载荷核验：指向盒头（157）、跨出载荷、没有 mdat 都不认；载荷内才认
  assert_eq(iso_in_mdat_payload(157L, 4L, [(161L, 4L)]), false)
  assert_eq(iso_in_mdat_payload(161L, 4L, [(161L, 2L)]), false)
  assert_eq(iso_in_mdat_payload(161L, 4L, []), false)
  assert_eq(iso_in_mdat_payload(161L, 4L, [(161L, 4L)]), true)
}

///|
test "iso_parse_mdia：co64 首块偏移超 Int32 的高位也收，符号位置位不收，载荷核验在外层" {
  // co64 偏移 165：stco 缺失回退 co64，门控条件满足
  let ok = wb_tmcd_mdia_co64(
    b"\x00\x00\x00\x00\x00\x00\x00\xA5", b"\x00\x00\x00\x01",
  )
  let i1 = iso_parse_mdia(ok, 8, 165)
  assert_eq(i1.chunk0, 165L)
  assert_eq(i1.tmcd_gates_ok, true)
  // co64 偏移 2147483648（刚超 Int32）：样本按需读、不再受 2GiB 限制，收
  let big = wb_tmcd_mdia_co64(
    b"\x00\x00\x00\x00\x80\x00\x00\x00", b"\x00\x00\x00\x01",
  )
  let i2 = iso_parse_mdia(big, 8, 165)
  assert_eq(i2.chunk0, 2147483648L)
  assert_eq(i2.tmcd_gates_ok, true)
  // co64 偏移符号位置位（Int64 读成负数）：不收
  let neg = wb_tmcd_mdia_co64(
    b"\x80\x00\x00\x00\x00\x00\x00\x00", b"\x00\x00\x00\x01",
  )
  let i3 = iso_parse_mdia(neg, 8, 165)
  assert_eq(i3.chunk0, 0L)
  assert_eq(i3.tmcd_gates_ok, false)
  // co64 偏移落在 mdat 盒头（157）：解析器门控通过，外层按载荷区间核验会拒
  let hdr = wb_tmcd_mdia_co64(
    b"\x00\x00\x00\x00\x00\x00\x00\x9D", b"\x00\x00\x00\x01",
  )
  let i4 = iso_parse_mdia(hdr, 8, 165)
  assert_eq(i4.chunk0, 157L)
  assert_eq(i4.tmcd_gates_ok, true)
  assert_eq(iso_in_mdat_payload(i4.chunk0, 4L, [(165L, 4L)]), false)
}

///|
/// 顶层 tmcd 文件夹具：`head` 为 moov 前的顶层盒（通常是 mdat），`tail` 为
/// moov 后的顶层盒（尾段 mdat）。moov(245) = mvhd(28) + trak(209 = tkhd 40 +
/// wb_tmcd_mdia)，stco 首块偏移由 `stco_off` 给出。head 为空时 moov 占
/// [0,245)，尾段 12 字节 mdat 的载荷在 [253,257)。走 iso_parse 的完整顶层遍历。
fn wb_tmcd_file(head : Bytes, tail : Bytes, stco_off : Bytes) -> Bytes {
  let mvhd = b"\x00\x00\x00\x1Cmvhd" +
    b"\x00\x00\x00\x00" + // ver/flags
    b"\x00\x00\x00\x00" + // creation
    b"\x00\x00\x00\x00" + // modification
    b"\x00\x00\xAC\x44" + // timescale 44100
    b"\x00\x01\x58\x88" // duration 88200
  let tkhd = b"\x00\x00\x00\x28tkhd" +
    b"\x00\x00\x00\x00" + // ver/flags
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x03" + // track_id 3
    b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"
  let trak = b"\x00\x00\x00\xD1trak" +
    tkhd +
    wb_tmcd_mdia(stco_off, b"\x00\x00\x00\x01")
  let moov = b"\x00\x00\x00\xF5moov" + mvhd + trak
  head + moov + tail
}

///|
/// 取 iso_parse 结果里时间码轨的 start_frame；没有时间码轨则测试直接失败。
fn wb_tc_start(tracks : Array[Track]) -> Int32? {
  for t in tracks {
    match t {
      Track::Timecode(tc) => return tc.start_frame
      _ => ()
    }
  }
  abort("应组装出时间码轨")
}

///|
test "iso_parse：首样本限任一 mdat 载荷，多 mdat、mdat 间盒头与跨界都不认" {
  // mdat1(12) 载荷 [8,12) 放 7；mdat2(12) 载荷 [20,24) 放 90000；moov 在其后。
  let mdat1 = b"\x00\x00\x00\x0Cmdat" + b"\x00\x00\x00\x07"
  let mdat2 = b"\x00\x00\x00\x0Cmdat" + b"\x00\x01\x5F\x90"
  let head = mdat1 + mdat2
  // 指向 mdat2 载荷：任一 mdat 都认，读出 90000
  let (_, t1) = iso_parse(wb_tmcd_file(head, b"", b"\x00\x00\x00\x14"))
  assert_eq(wb_tc_start(t1), Some(90000))
  // 指向 mdat1 载荷：读出 7
  let (_, t2) = iso_parse(wb_tmcd_file(head, b"", b"\x00\x00\x00\x08"))
  assert_eq(wb_tc_start(t2), Some(7))
  // 跨 mdat1 尾与 mdat2 盒头（[10,14)）：不在任一载荷内，留空
  let (_, t3) = iso_parse(wb_tmcd_file(head, b"", b"\x00\x00\x00\x0A"))
  assert_eq(wb_tc_start(t3), None)
  // 指向 mdat2 盒头（12）：留空
  let (_, t4) = iso_parse(wb_tmcd_file(head, b"", b"\x00\x00\x00\x0C"))
  assert_eq(wb_tc_start(t4), None)
  // 跨 mdat2 尾与 moov 盒头（[22,26)）：留空
  let (_, t5) = iso_parse(wb_tmcd_file(head, b"", b"\x00\x00\x00\x16"))
  assert_eq(wb_tc_start(t5), None)
}

///|
test "iso_parse：尾段 mdat 贴文件尾读得到，声明截断装不下或越界留空" {
  // moov 在前（占 [0,245)），mdat(12) 在尾：载荷 [253,257) 贴文件末尾，首样本 90000
  let tail = b"\x00\x00\x00\x0Cmdat" + b"\x00\x01\x5F\x90"
  let (_, t1) = iso_parse(wb_tmcd_file(b"", tail, b"\x00\x00\x00\xFD"))
  assert_eq(wb_tc_start(t1), Some(90000))
  // mdat 声明 12 字节但文件只剩 2 字节载荷：盒尾钳到文件尾，4 字节装不下，留空
  let tail_cut = b"\x00\x00\x00\x0Cmdat" + b"\x00\x01"
  let (_, t2) = iso_parse(wb_tmcd_file(b"", tail_cut, b"\x00\x00\x00\xFD"))
  assert_eq(wb_tc_start(t2), None)
  // 偏移落在声明长度内、文件尾之外（257）：留空
  let (_, t3) = iso_parse(wb_tmcd_file(b"", tail, b"\x00\x00\x01\x01"))
  assert_eq(wb_tc_start(t3), None)
}

///|
test "iso_parse_stbl：stsc 首块号不为 1 → 坏表" {
  // first_chunk=2：块 1 之前没有条目，索引指向不明，表不可信
  let stsc2 = b"\x00\x00\x00\x1Cstsc" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x02" + // first_chunk = 2
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x01"
  let i = iso_parse_stbl(stsc2, 0, 28, iso_default_mdia())
  assert_eq(i.stsc_broken, true)
  assert_eq(i.stsc_desc, 0)
}

///|
test "iso_parse_stbl：stsc 体截断装不下首条目 → 坏表留空" {
  // stsc 声明 28 字节、实际只有 20 字节可见（ver/flags、count、first_chunk 为止）：
  // 盒体装不下 per_chunk/desc（bs+20 > be），表不可信，记坏。
  let stsc_trunc = b"\x00\x00\x00\x1Cstsc" + // 声明 28 字节
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x01" // first_chunk = 1，到此截断
  // 内容区间 [0, 20)：iso_box_range 对截断体已把盒尾钳到可见末尾
  let i = iso_parse_stbl(stsc_trunc, 0, 20, iso_default_mdia())
  assert_eq(i.stsc_broken, true)
  assert_eq(i.stsc_desc, 0)
}

///|
test "tmcd 标志位读 +20 不读 +16：+16=0/+20=1 与 +16=1/+20=0 双向回归" {
  // 29.97 丢帧真实样本实测：时间码标志位在条目 +20；+16 是条目自身 flags（恒 0）。
  // wb_tmcd_entry 为 +16=0、+20=1：读 +20 得 1（若误读 +16 会得 0，测试变红）。
  let stsd1 = b"\x00\x00\x00\x31stsd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    wb_tmcd_entry
  let stbl1 = b"\x00\x00\x00\x39stbl" + stsd1
  let i1 = iso_parse_stbl(stbl1, 8, 57, iso_default_mdia())
  assert_eq(i1.tmcd_flags, 1L)
  // 反向条目：+16=1、+20=0 —— 只有读 +20 才得 0（若误读 +16 会得 1）
  let entry_rev = b"\x00\x00\x00\x21tmcd" +
    b"\x00\x00\x00\x00" + // reserved
    b"\x00\x00\x00\x01" + // data_ref_index
    b"\x00\x00\x00\x01" + // +16 flags = 1（不应读到）
    b"\x00\x00\x00\x00" + // +20 tcflags = 0（应读到）
    b"\x00\x00\x32\x00" + // TimeScale = 12800
    b"\x00\x00\x02\x00" + // FrameDuration = 512
    b"\x19" // NumberOfFrames = 25
  let stsd2 = b"\x00\x00\x00\x31stsd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    entry_rev
  let stbl2 = b"\x00\x00\x00\x39stbl" + stsd2
  let i2 = iso_parse_stbl(stbl2, 8, 57, iso_default_mdia())
  assert_eq(i2.tmcd_flags, 0L)
}

///|
test "iso_video_codec：DNxHD 与 ProRes 422 命名，未知 fourcc 留空" {
  // 语料 dnxhd_mov_qt.mov / prores_mov_qt.mov 实读 fourcc
  assert_eq(iso_video_codec("AVdn"), Some("dnxhd"))
  assert_eq(iso_video_codec("apcn"), Some("prores"))
  // 既有条目不回归
  assert_eq(iso_video_codec("avc1"), Some("h264"))
  assert_eq(iso_video_codec("hvc1"), Some("hevc"))
  assert_eq(iso_video_codec("apch"), Some("prores"))
  // 未收录的留空；tx3g 是字幕、tmcd 是时间码，不走视频命名
  assert_eq(iso_video_codec("tx3g"), None)
  assert_eq(iso_video_codec(""), None)
}

///|
/// 测试用入口（整段缓冲已在内存时）：解析 ISO 系文件的全部顶层盒。
/// moov 给时长与轨道；moof 给分片文件的采样数与常见帧间隔。媒体载荷不读。
/// tmcd 首样本的 4 字节在 mdat 区间收齐后按门控从同一缓冲读。
/// 返回（容器时长，轨道列表）。
fn iso_parse(data : Bytes) -> (Duration?, Array[Track]) {
  let layout = iso_layout_default()
  let n = data.length().to_int64()
  let mut pos : Int64 = 0
  while pos + 8 <= n {
    match iso_box_span(data, pos.to_int(), length=n) {
      None => break
      Some((bs, be)) => {
        let typ = iso_fourcc(data, pos.to_int() + 4)
        let body : Bytes? = if typ == "moov" || typ == "moof" {
          Some(data[bs.to_int():be.to_int()].to_owned())
        } else {
          None
        }
        iso_top_box(layout, typ, bs, be, body, box_start=pos)
        pos = be
      }
    }
  }
  for t in layout.traks {
    if iso_tmcd_readable(t, layout.mdats) && t.info.chunk0 + 4 <= n {
      t.info.tmcd_start = iso_uint(data, t.info.chunk0.to_int(), 4)
    }
  }
  (
    layout.duration,
    iso_make_tracks(layout.traks, layout.frags, layout.trex, layout.mdats),
  )
}

///|
test "iso_bitrate_of：向零截断；时长未知、零时长、乘法溢出都不报" {
  let two = Duration::make(units=2000L, timescale=1000L).unwrap()
  assert_eq(iso_bitrate_of(50000L, Some(two)), Some(200000L))
  // 截断：50453 B × 8 × 1000 / 2000 = 201812 整；换非整除的时长看截断
  let odd = Duration::make(units=3L, timescale=1L).unwrap()
  // 1 B × 8 × 1 / 3 = 2（2.67 向零截断）
  assert_eq(iso_bitrate_of(1L, Some(odd)), Some(2L))
  assert_eq(iso_bitrate_of(50000L, None), None)
  assert_eq(
    iso_bitrate_of(
      50000L,
      Some(Duration::make(units=0L, timescale=1000L).unwrap()),
    ),
    None,
  )
  // 字节超过 2^50 或乘法溢出：不报
  let big = Duration::make(units=1L, timescale=2147483647L).unwrap()
  assert_eq(iso_bitrate_of(1L << 51, Some(big)), None)
  assert_eq(iso_bitrate_of(1L << 40, Some(big)), None)
}

///|
test "iso_playback_duration：无编辑表照抄源时长；有效表按影片时间基求和；坏表 None" {
  let src = Duration::make(units=89224L, timescale=44100L)
  assert_eq(iso_playback_duration(false, false, [], 44100, src), src)
  assert_eq(iso_playback_duration(false, false, [], 0, None), None)
  assert_eq(
    iso_playback_duration(true, true, [(4410L, -1L), (83790L, 0L)], 44100, src),
    Duration::make(units=88200L, timescale=44100L),
  )
  // 影片时间基不同：segment_duration 按 mvhd
  assert_eq(
    iso_playback_duration(true, true, [(2000L, 1024L)], 1000, src),
    Duration::make(units=2000L, timescale=1000L),
  )
  // 坏表 / 无影片时间基 / 空表 / 负段长
  assert_eq(iso_playback_duration(true, false, [], 44100, src), None)
  assert_eq(iso_playback_duration(true, true, [(88200L, 0L)], 0, src), None)
  assert_eq(iso_playback_duration(true, true, [], 44100, src), None)
  assert_eq(iso_playback_duration(true, true, [(-1L, 0L)], 44100, src), None)
}

///|
test "iso_frag_total_of：trun 显式 > tfhd（显式零也是显式）> trex；回退只乘已解析条目" {
  let explicit = wb_frag(1, 10, [50, 50], 100L)
  assert_eq(iso_frag_total_of(explicit, 999), 100L)
  let no_dur = {
    id: 1,
    count: 10,
    parsed: 7,
    deltas: [],
    has_explicit: false,
    explicit_total: 0L,
    tfhd_default: -1,
    size_total: 0L,
    sizes_complete: false,
    data_start: -1L,
  }
  assert_eq(iso_frag_total_of(no_dur, 100), 700L)
  let tfhd_zero = { ..no_dur, tfhd_default: 0, }
  assert_eq(iso_frag_total_of(tfhd_zero, 100), 0L)
  let tfhd_eight = { ..no_dur, tfhd_default: 8, }
  assert_eq(iso_frag_total_of(tfhd_eight, 100), 56L)
  assert_eq(iso_frag_total_of(no_dur, 0), 0L)
}

///|
fn wb4_be32(v : Int32) -> Bytes {
  Bytes::makei(4, fn(i) { ((v >> ((3 - i) * 8)) & 0xFF).to_byte() })
}

///|
fn wb4_box(typ : Bytes, body : Bytes) -> Bytes {
  wb4_be32(8 + body.length()) + typ + body
}

///|
/// moof 盒：mfhd(1) + traf(tfhd(id, default-base-is-moof) + trun(声明 count，无条目字段))
fn wb4_moof(id : Int32, count : Int32) -> Bytes {
  let mfhd = wb4_box(b"mfhd", wb4_be32(0) + wb4_be32(1))
  let tfhd = wb4_box(b"tfhd", wb4_be32(0x020000) + wb4_be32(id))
  let trun = wb4_box(b"trun", wb4_be32(0) + wb4_be32(count))
  wb4_box(b"moof", mfhd + wb4_box(b"traf", tfhd + trun))
}

///|
/// 把一个放在文件偏移 0 的 moof 盒喂给 iso_top_box（盒体 = 盒头之后的字节）
fn wb4_feed_moof(layout : IsoLayout, m : Bytes) -> Unit {
  iso_top_box(
    layout,
    "moof",
    8L,
    m.length().to_int64(),
    Some(m[8:].to_owned()),
    box_start=0L,
  )
}

///|
test "iso_attach_frag_count：首个 moov 之后出现的未知轨分片事实不留存（moov 只认第一个，之后永远匹配不上）；已知轨照常挂上" {
  let layout = iso_layout_default()
  layout.traks.push(wb_trak(1, true, iso_default_mdia()))
  layout.moov_seen = true
  wb4_feed_moof(layout, wb4_moof(9, 5))
  assert_eq(layout.frag_counts_pending.length(), 0)
  wb4_feed_moof(layout, wb4_moof(1, 7))
  assert_eq(layout.frag_counts_pending.length(), 0)
  assert_eq(layout.traks[0].info.frag_sum, 7L)
}

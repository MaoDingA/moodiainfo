///|
/// 语料冒烟测试（合成夹具版）：用内存字节夹具走完整 probe → Report 路径，
/// 不依赖 `tests/corpus/samples/` 的本地图书馆文件，干净检出也能跑。
/// 断言值与真实语料手工核过的输出一致（tmcd 闭合、分片默认时长补齐、
/// 空/截断文件不崩）；真实样本的核对另见 tests/corpus/run_regression.mbtx（显式运行）。
/// 夹具字节全部手工计算：盒尺寸 = 8 + 盒体，stco 偏移 = 其后数据的绝对位置。

///|
/// tmcd 采样条目盒（33 字节）：reserved(4)、data_ref_index(4)、flags(4)、
/// tcflags(4)=0（不丢帧）、TimeScale(4)=12800、FrameDuration(4)=512、
/// NumberOfFrames(1)=25。与根包 wbtest 的同名夹具一致，但 tcflags 取 0
/// 以对齐真实语料 timecode_mov_qt.mov 的 flags=0 断言。
let cf_tmcd_entry : Bytes = b"\x00\x00\x00\x21tmcd" +
  b"\x00\x00\x00\x00" + // reserved
  b"\x00\x00\x00\x01" + // data_ref_index
  b"\x00\x00\x00\x00" + // flags
  b"\x00\x00\x00\x00" + // tcflags：不丢帧
  b"\x00\x00\x32\x00" + // TimeScale = 12800
  b"\x00\x00\x02\x00" + // FrameDuration = 512
  b"\x19" // NumberOfFrames = 25

///|
/// 老式 MOV 时间码夹具工厂（无 ftyp，mdat 打头）：sniff 走
/// bare_isobmff_types → 空 brands → QuickTime。
/// mdat(12) 载荷在 [8,12)，首样本 90000 就在载荷首（偏移 8）。
/// moov(273) = mvhd(28) + trak(237 = tkhd 40 + mdia 189)；
/// mdia(189) = mdhd(28) + hdlr(20) + minf(133)；minf(133) = stbl(125)；
/// stbl(125) = stsd(49) + stsz(20) + stco(20) + stsc(28，合法表：
/// first_chunk=1、每块 1 采样、描述索引指向 tmcd 条目）。
/// stco 首块偏移 stco_off 与 stsc 首块号 stsc_first_chunk 由参数给出，
/// 正反测试共用：偏移落 mdat 载荷内才报帧号，落 moov／表坏都留空。
fn cf_tmcd_mov_with(stco_off : Bytes, stsc_first_chunk : Bytes) -> Bytes {
  b"\x00\x00\x00\x0Cmdat" + // mdat(12)
  b"\x00\x01\x5F\x90" + // 首样本 = 90000 @ 8（mdat 载荷首）
  b"\x00\x00\x01\x11moov" + // moov(273)
  b"\x00\x00\x00\x1Cmvhd" + // mvhd(28)：v0，timescale=44100，duration=88200
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\xAC\x44" + // timescale 44100
  b"\x00\x01\x58\x88" + // duration 88200
  b"\x00\x00\x00\xEDtrak" + // trak(237)
  b"\x00\x00\x00\x28tkhd" + // tkhd(40)：v0 最小体，track_id=3
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x03" + // track_id 3
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\xBDmdia" + // mdia(189)
  b"\x00\x00\x00\x1Cmdhd" + // mdhd(28)：timescale=12800，duration=25600
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x32\x00" + // timescale 12800
  b"\x00\x00\x64\x00" + // duration 25600 → 帧数 25600×12800/(512×12800)=50
  b"\x00\x00\x00\x14hdlr" + // hdlr(20)：handler=tmcd
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"tmcd" +
  b"\x00\x00\x00\x85minf" + // minf(133)
  b"\x00\x00\x00\x7Dstbl" + // stbl(125)
  b"\x00\x00\x00\x31stsd" + // stsd(49)：1 个 tmcd 条目
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x01" +
  cf_tmcd_entry +
  b"\x00\x00\x00\x14stsz" + // stsz(20)：sample_size=0，count=1，首样本 4 字节
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x04" +
  b"\x00\x00\x00\x01" +
  b"\x00\x00\x00\x14stco" + // stco(20)：首块偏移由参数给出
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x01" +
  stco_off +
  b"\x00\x00\x00\x1Cstsc" + // stsc(28)：合法表，首块号由参数给出
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x01" +
  stsc_first_chunk +
  b"\x00\x00\x00\x01" + // samples_per_chunk = 1
  b"\x00\x00\x00\x01" // sample_description_index = 1（指向 tmcd 条目）
}

///|
let cf_tmcd_mov : Bytes = cf_tmcd_mov_with(
  b"\x00\x00\x00\x08", b"\x00\x00\x00\x01",
)

///|
async test "corpus 合成：时间码轨闭合（tmcd 条目 + 首样本帧号 + MI 口径帧数）" {
  let report = @moodiainfo.probe(
    @moodiainfo.MemoryReader::from_bytes(cf_tmcd_mov),
  )
  assert_eq(report.file_size, 285L)
  // 无 ftyp、mdat 打头 → 老式 QuickTime
  assert_eq(report.container.label(), "QuickTime")
  assert_eq(
    report.duration,
    Some(@moodiainfo.Duration::make(units=88200, timescale=44100).unwrap()),
  )
  assert_eq(report.tracks.length(), 1)
  match report.tracks[0] {
    @moodiainfo.Track::Timecode(t) => {
      assert_eq(t.id, 3)
      assert_eq(t.codec, None)
      assert_eq(t.codec_id, Some("tmcd"))
      assert_eq(
        t.duration,
        Some(@moodiainfo.Duration::make(units=25600, timescale=12800).unwrap()),
      )
      assert_eq(t.start_frame, Some(90000))
      assert_eq(t.timescale, Some(12800L))
      assert_eq(t.frame_duration, Some(512))
      assert_eq(t.frame_count, Some(50))
      assert_eq(t.flags, Some(0))
    }
    _ => fail("合成 MOV 应组装出时间码轨")
  }
}

///|
async test "corpus 合成：偏移指向 moov 或 stsc 首块号不为 1 → 帧号留空" {
  // 反例一：stco 偏移 200 落在 moov 盒内（不在 mdat 载荷）→ 不输出伪帧号
  let rep_moov = @moodiainfo.probe(
    @moodiainfo.MemoryReader::from_bytes(
      cf_tmcd_mov_with(b"\x00\x00\x00\xC8", b"\x00\x00\x00\x01"),
    ),
  )
  assert_eq(rep_moov.file_size, 285L)
  match rep_moov.tracks[0] {
    @moodiainfo.Track::Timecode(t) => {
      assert_eq(t.start_frame, None)
      // 其余字段照常：轨道仍组装，只缺帧号
      assert_eq(t.frame_count, Some(50))
      assert_eq(t.timescale, Some(12800L))
    }
    _ => fail("反例一仍应组装出时间码轨")
  }
  // 反例二：stsc 首块号 2（块 1 前无条目，索引指向不明）→ 表不可信，留空
  let rep_stsc = @moodiainfo.probe(
    @moodiainfo.MemoryReader::from_bytes(
      cf_tmcd_mov_with(b"\x00\x00\x00\x08", b"\x00\x00\x00\x02"),
    ),
  )
  match rep_stsc.tracks[0] {
    @moodiainfo.Track::Timecode(t) => {
      assert_eq(t.start_frame, None)
      assert_eq(t.frame_count, Some(50))
    }
    _ => fail("反例二仍应组装出时间码轨")
  }
}

///|
/// 分片 MP4（ftyp isom 打头）：mvhd duration=0 → 容器时长留空；
/// 视频轨 mdhd duration=0，两个 moof 补时长——moof1 的 trun 只记尺寸
/// （tfhd default_duration=512 × 25 = 12800），moof2 的 trun 显式记
/// 13098 → 合计 25898/12800，与真实语料 fmp4_frag.mp4 的真值一致。
/// 盒尺寸：ftyp(16) + moov(224 = mvhd 28 + trak 188) + moof1(168) +
/// moof2(72) = 480。trak(188) = tkhd(40) + mdia(140)；mdia(140) =
/// mdhd(28) + hdlr(20) + minf(84)；minf(84) = stbl(76)；stbl(76) =
/// stsd(32) + stsz(20) + stco(16，空表 count=0)。
let cf_fmp4 : Bytes = b"\x00\x00\x00\x10ftypisom" + // ftyp(16)：major=isom
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\xE0moov" + // moov(224)
  b"\x00\x00\x00\x1Cmvhd" + // mvhd(28)：duration=0（分片文件常见）
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\xAC\x44" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\xBCtrak" + // trak(188)
  b"\x00\x00\x00\x28tkhd" + // tkhd(40)：track_id=1
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x01" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x8Cmdia" + // mdia(140)
  b"\x00\x00\x00\x1Cmdhd" + // mdhd(28)：timescale=12800，duration=0
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x32\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x14hdlr" + // hdlr(20)：handler=vide
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"vide" +
  b"\x00\x00\x00\x54minf" + // minf(84)
  b"\x00\x00\x00\x4Cstbl" + // stbl(76)
  b"\x00\x00\x00\x20stsd" + // stsd(32)：1 个 avc1 条目（16 字节最小体）
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x01" +
  b"\x00\x00\x00\x10avc1" +
  b"\x00\x00\x00\x00\x00\x00\x00\x00" +
  b"\x00\x00\x00\x14stsz" + // stsz(20)：count=0（分片轨无 stsz 采样表）
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x10stco" + // stco(16)：空表 count=0
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\xA8moof" + // moof1(168)：tfhd 默认时长 + 只记尺寸的 trun
  b"\x00\x00\x00\x10mfhd" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x01" +
  b"\x00\x00\x00\x90traf" + // traf(144)
  b"\x00\x00\x00\x14tfhd" + // tfhd(20)：flags=0x8（bit3 默认时长），default_duration=512
  b"\x00\x00\x00\x08" +
  b"\x00\x00\x00\x01" +
  b"\x00\x00\x02\x00" +
  b"\x00\x00\x00\x74trun" + // trun(116)：flags=0x200（只记尺寸），25 条
  b"\x00\x00\x02\x00" +
  b"\x00\x00\x00\x19" +
  b"\x00\x00\x00\x64\x00\x00\x00\x64\x00\x00\x00\x64\x00\x00\x00\x64\x00\x00\x00\x64" +
  b"\x00\x00\x00\x64\x00\x00\x00\x64\x00\x00\x00\x64\x00\x00\x00\x64\x00\x00\x00\x64" +
  b"\x00\x00\x00\x64\x00\x00\x00\x64\x00\x00\x00\x64\x00\x00\x00\x64\x00\x00\x00\x64" +
  b"\x00\x00\x00\x64\x00\x00\x00\x64\x00\x00\x00\x64\x00\x00\x00\x64\x00\x00\x00\x64" +
  b"\x00\x00\x00\x64\x00\x00\x00\x64\x00\x00\x00\x64\x00\x00\x00\x64\x00\x00\x00\x64" + // 25 条 × 4 字节 = 100
  b"\x00\x00\x00\x48moof" + // moof2(72)：tfhd 无默认时长 + 显式时长 trun
  b"\x00\x00\x00\x10mfhd" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x02" +
  b"\x00\x00\x00\x30traf" + // traf(48)
  b"\x00\x00\x00\x10tfhd" + // tfhd(16)：flags=0
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x01" +
  b"\x00\x00\x00\x18trun" + // trun(24)：flags=0x300（时长+尺寸），1 条 13098
  b"\x00\x00\x03\x00" +
  b"\x00\x00\x00\x01" +
  b"\x00\x00\x33\x2A" + // duration 13098
  b"\x00\x00\x00\x64" // size 100

///|
async test "corpus 合成：分片轨默认时长补齐，mvhd 假零留空" {
  let report = @moodiainfo.probe(@moodiainfo.MemoryReader::from_bytes(cf_fmp4))
  assert_eq(report.file_size, 480L)
  assert_eq(report.container.label(), "MP4")
  // mvhd 时长 0 → 容器时长留空，不报假 0
  assert_eq(report.duration, None)
  assert_eq(report.tracks.length(), 1)
  match report.tracks[0] {
    @moodiainfo.Track::Video(v) => {
      assert_eq(v.codec_id, Some("avc1"))
      // 512×25（tfhd 默认）+ 13098（显式）= 25898，timescale 12800
      assert_eq(
        v.duration,
        Some(@moodiainfo.Duration::make(units=25898, timescale=12800).unwrap()),
      )
    }
    _ => fail("合成 fmp4 应组装出视频轨")
  }
}

///|
async test "corpus 合成：空文件与截断文件不崩，能读多少读多少" {
  // 空文件：0 字节 → 识别不出容器，其余字段留空
  let rep0 = @moodiainfo.probe(@moodiainfo.MemoryReader::from_bytes(b""))
  assert_eq(rep0.file_size, 0L)
  assert_eq(rep0.container.label(), "Unknown")
  assert_eq(rep0.duration, None)
  assert_eq(rep0.tracks.length(), 0)
  // 12 字节截断 ftyp：有 ftyp 标记但读不出 brands → 不兜底成 QuickTime
  let rep1 = @moodiainfo.probe(
    @moodiainfo.MemoryReader::from_bytes(b"\x00\x00\x00\x18ftypisom"),
  )
  assert_eq(rep1.file_size, 12L)
  assert_eq(rep1.container.label(), "Unknown")
  assert_eq(rep1.duration, None)
  assert_eq(rep1.tracks.length(), 0)
  // mdat 声明 1000 实际 20：元数据不受影响（mvhd 88200/44100 照常读出）
  let mdat_trunc = b"\x00\x00\x00\x10ftypisom" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x24moov" +
    b"\x00\x00\x00\x1Cmvhd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\xAC\x44" +
    b"\x00\x01\x58\x88" +
    b"\x00\x00\x03\xE8mdat" + // 声明 1000，实际只剩 20 字节
    b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"
  let rep2 = @moodiainfo.probe(@moodiainfo.MemoryReader::from_bytes(mdat_trunc))
  assert_eq(rep2.file_size, 80L)
  assert_eq(rep2.container.label(), "MP4")
  assert_eq(
    rep2.duration,
    Some(@moodiainfo.Duration::make(units=88200, timescale=44100).unwrap()),
  )
  assert_eq(rep2.tracks.length(), 0)
  // moov 声明 100 实际只有 mvhd：解析照常收尾，不崩
  let moov_trunc = b"\x00\x00\x00\x10ftypisom" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x64moov" + // 声明 100，实际 36
    b"\x00\x00\x00\x1Cmvhd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\xAC\x44" +
    b"\x00\x01\x58\x88"
  let rep3 = @moodiainfo.probe(@moodiainfo.MemoryReader::from_bytes(moov_trunc))
  assert_eq(rep3.file_size, 52L)
  assert_eq(rep3.container.label(), "MP4")
  assert_eq(
    rep3.duration,
    Some(@moodiainfo.Duration::make(units=88200, timescale=44100).unwrap()),
  )
  assert_eq(rep3.tracks.length(), 0)
}

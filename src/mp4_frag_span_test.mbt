///|
// mp4_frag_span_test.mbt — 分片呈现跨度黑盒（定稿口径：有效 mvhd 优先；没声明才从分片推；只在完整无歧义时给最晚呈现终点的
// 精确有理数，保留胜出轨时间基，不向影片刻度取整）。全部走公开 probe_bytes / JSON，合成文件按 ISO 14496-12 盒布局手排：
// moov(mvhd ts 1000 dur 0 + 两轨 mdhd 12800 / 44100 + 空 stbl + mvex trex) + moof(mfhd, traf(tfhd default-base-is-moof [+默认时长], tfdt, trun)) + mdat。
// 时长来源优先级与既有一致：trun 显式逐样本 > tfhd 默认 > trex 默认；trex 默认 0 不当默认。
// 复用 trex_bitrate_test（box / be32 / be16 / zeros / mvhd / tkhd / mdhd / hdlr / trak_stbl / trun / trun_ds / moof / ftyp / probe_bytes）、
// mp4_stts_bounds_test（st2_stsc / st2_stco）、mp4_stts_test（stts_box）、mp4_colr_test（c1_entry / c1_head）、mp4_aac_test（a4_entry）、mp4_vc_test（vc2_trex）。

///|
fn fs_stbl(entry : Bytes) -> Bytes {
  box(
    "stbl",
    box("stsd", zeros(4) + be32(1) + entry) +
    st2_stsc() +
    stts_box(0, 0, []) +
    box("stsz", zeros(12)) +
    st2_stco(),
  )
}

///|
fn fs_trak(
  id : Int32,
  handler : String,
  timescale : Int32,
  entry : Bytes,
  elst~ : Bytes = b"",
) -> Bytes {
  box(
    "trak",
    tkhd(id) +
    elst +
    box(
      "mdia",
      mdhd(timescale, 0) + hdlr(handler) + box("minf", fs_stbl(entry)),
    ),
  )
}

///|
fn fs_moov(traks : Bytes, trexs : Bytes, mvhd_dur~ : Int32 = 0) -> Bytes {
  box("moov", mvhd(1000, mvhd_dur) + traks + box("mvex", trexs))
}

///|
/// tfhd：default-base-is-moof（0x20000）；给了 default_dur 再置 bit3（0x8）并写字段
fn fs_tfhd(tid : Int32, default_dur~ : Int32 = -1) -> Bytes {
  if default_dur >= 0 {
    box("tfhd", be32(0x20008) + be32(tid) + be32(default_dur))
  } else {
    box("tfhd", be32(0x20000) + be32(tid))
  }
}

///|
/// tfdt v0（u32）；负数或超 u32 用 v1（u64）
fn fs_tfdt(v : Int64) -> Bytes {
  if v >= 0 && v <= 0xFFFFFFFFL {
    box("tfdt", zeros(4) + be32(v.to_int()))
  } else {
    box(
      "tfdt",
      Bytes::from_array([1, 0, 0, 0]) +
      be32(((v >> 32) & 0xFFFFFFFFL).to_int()) +
      be32((v & 0xFFFFFFFFL).to_int()),
    )
  }
}

///|
/// tfdt 坏：version 2（不认）
fn fs_tfdt_bad() -> Bytes {
  box("tfdt", Bytes::from_array([2, 0, 0, 0]) + be32(0))
}

///|
/// trun 不带时长、只带 data_offset + 尺寸（bit0 + bit9）：n 条
fn fs_trun_nodur(
  n : Int32,
  off : Int32,
  size~ : Int32 = 1000,
  ct~ : Bool = false,
) -> Bytes {
  let flags = if ct { 0xA01 } else { 0x201 }
  let mut rows = b""
  let mut i = 0
  while i < n {
    rows = rows + be32(size)
    if ct {
      rows = rows + be32(0)
    }
    i = i + 1
  }
  box("trun", be32(flags) + be32(n) + be32(off) + rows)
}

///|
/// trun 带逐样本时长 + data_offset + 尺寸（0x301）
fn fs_trun_ds(off : Int32, durs : Array[Int32], size~ : Int32 = 1000) -> Bytes {
  let mut rows = b""
  for d in durs {
    rows = rows + be32(d) + be32(size)
  }
  box("trun", be32(0x301) + be32(durs.length()) + be32(off) + rows)
}

///|
/// traf：tfhd + tfdt（可省：传 b""）+ trun 们
fn fs_traf(tfhd : Bytes, tfdt : Bytes, truns : Bytes) -> Bytes {
  box("traf", tfhd + tfdt + truns)
}

///|
/// 文件：ftyp + moov + moof 们（两遍：先量 moof 长度，再把 data_offset 指到对应 mdat 体内）+ 每段 moof 后一个 mdat
/// moof_specs：每项 (mfhd 序号, trafs 构造器（参数 = data_offset）)
fn fs_file(
  moov : Bytes,
  moof_specs : Array[(Int32, (Int32) -> Bytes)],
  tail~ : Bytes = b"",
  mdat_size~ : Int32 = 200000,
  last_mdat_extra~ : Bytes = b"",
) -> Bytes {
  let mut out = ftyp() + moov
  for (seq, build) in moof_specs {
    let draft = moof(seq, build(0))
    let off = draft.length() + 8 + 16
    out = out + moof(seq, build(off))
    out = out + box("mdat", zeros(mdat_size)) + last_mdat_extra
  }
  out + tail
}

///|
fn fs_dur(r : @moodiainfo.Report) -> String {
  match r.duration {
    Some(d) => "\{d.units}/\{d.timescale}"
    None => "none"
  }
}

///|
/// 目标形：视频 12800（traf#1 tfdt 0 显式 13098；traf#2 tfdt 13098 不带时长 ×25，tfhd 默认 512）+ 音频 44100（traf#1 tfdt 0 ×45 默认 1024；
/// traf#2 tfdt 46080 显式 43144）→ 视频终点 25898/12800、音频 89224/44100，最晚 = 视频
fn fs_target_moov() -> Bytes {
  fs_moov(
    fs_trak(1, "vide", 12800, c1_entry("avc1", c1_head(320, 240), b"")) +
    fs_trak(2, "soun", 44100, a4_entry(2, 48000, b"")),
    vc2_trex(1, 1, 0) + vc2_trex(2, 1, 0),
  )
}

///|
async test "mp4_frag_span 正例 · 两种布局：同一 moof 两轨（frag）/ 分 moof 各一轨（sep_moof）→ 最晚呈现终点 25898/12800（视频时间基，不取整到影片刻度 1000）；JSON units/timescale 原样（文本行未核）" {
  // frag：moof#1 两轨首段、moof#2 两轨次段
  let frag = fs_file(fs_target_moov(), [
    (
      1,
      fn(off) {
        fs_traf(
          fs_tfhd(1, default_dur=810),
          fs_tfdt(0),
          fs_trun_ds(off, [13098]),
        ) +
        fs_traf(
          fs_tfhd(2, default_dur=1024),
          fs_tfdt(0),
          fs_trun_nodur(45, off + 100000),
        )
      },
    ),
    (
      2,
      fn(off) {
        fs_traf(
          fs_tfhd(1, default_dur=512),
          fs_tfdt(13098),
          fs_trun_nodur(25, off),
        ) +
        fs_traf(
          fs_tfhd(2, default_dur=1024),
          fs_tfdt(46080),
          fs_trun_ds(off + 100000, [43144]),
        )
      },
    ),
  ])
  let r1 = probe_bytes(frag)
  assert_eq(fs_dur(r1), "25898/12800")
  assert_eq(r1.tracks.length(), 2)
  let j = r1.to_json_string(indent=0)
  assert_true(
    j.contains("\"duration\":{\"units\":25898,\"timescale\":12800}"),
    msg=j,
  )
  // sep_moof：四个 moof 各一轨
  let sep = fs_file(fs_target_moov(), [
    (
      1,
      fn(off) {
        fs_traf(
          fs_tfhd(1, default_dur=810),
          fs_tfdt(0),
          fs_trun_ds(off, [13098]),
        )
      },
    ),
    (
      2,
      fn(off) {
        fs_traf(
          fs_tfhd(2, default_dur=1024),
          fs_tfdt(0),
          fs_trun_nodur(45, off + 100000),
        )
      },
    ),
    (
      3,
      fn(off) {
        fs_traf(
          fs_tfhd(1, default_dur=512),
          fs_tfdt(13098),
          fs_trun_nodur(25, off),
        )
      },
    ),
    (
      4,
      fn(off) {
        fs_traf(
          fs_tfhd(2, default_dur=1024),
          fs_tfdt(46080),
          fs_trun_ds(off + 100000, [43144]),
        )
      },
    ),
  ])
  let r2 = probe_bytes(sep)
  assert_eq(fs_dur(r2), "25898/12800")
  // 影片刻度 1000 下不是整数 tick：25898×1000/12800 = 2026.4 → 不取整、不报 2026/1000 或 2027/1000
  assert_false(fs_dur(r2) == "2026/1000" || fs_dur(r2) == "2027/1000")
}

///|
async test "mp4_frag_span 胜出轨：音视频长短互换 → 胜者换轨、时间基跟着换；单轨 → 该轨终点；两轨同终点 → 任一时间基但秒数相等" {
  let short_v = fs_file(fs_target_moov(), [
    (1, fn(off) { fs_traf(fs_tfhd(1), fs_tfdt(0), fs_trun_ds(off, [1000])) }),
    (2, fn(off) { fs_traf(fs_tfhd(2), fs_tfdt(0), fs_trun_ds(off, [88200])) }),
  ])
  assert_eq(fs_dur(probe_bytes(short_v)), "88200/44100")
  let single = fs_file(
    fs_moov(
      fs_trak(
        1,
        "vide",
        12800,
        c1_entry("avc1", c1_head(320, 240), b""),
        elst=b"",
      ),
      vc2_trex(1, 1, 0),
    ),
    [(1, fn(off) { fs_traf(fs_tfhd(1), fs_tfdt(0), fs_trun_ds(off, [13098])) })],
  )
  assert_eq(fs_dur(probe_bytes(single)), "13098/12800")
  let same = fs_file(fs_target_moov(), [
    (1, fn(off) { fs_traf(fs_tfhd(1), fs_tfdt(0), fs_trun_ds(off, [1024])) }),
    (2, fn(off) { fs_traf(fs_tfhd(2), fs_tfdt(0), fs_trun_ds(off, [3528])) }),
  ])
  let d = fs_dur(probe_bytes(same))
  assert_true(d == "1024/12800" || d == "3528/44100", msg=d)
}

///|
async test "mp4_frag_span 有效 mvhd 优先：mvhd duration 500/1000 → 照报 500/1000，不被分片推导覆盖（分片照放）" {
  let r = probe_bytes(
    fs_file(
      fs_moov(
        fs_trak(1, "vide", 12800, c1_entry("avc1", c1_head(320, 240), b"")),
        vc2_trex(1, 1, 0),
        mvhd_dur=500,
      ),
      [
        (
          1,
          fn(off) { fs_traf(fs_tfhd(1), fs_tfdt(0), fs_trun_ds(off, [13098])) },
        ),
      ],
    ),
  )
  assert_eq(fs_dur(r), "500/1000")
}

///|
async test "mp4_frag_span 确切 EOF：尾余 1 字节 / 尾余 7 字节 → 留空（轨照报）；末盒扩展头（size=1 + largesize 2^40）声明越过文件尾 → 留空" {
  let moov = fs_moov(
    fs_trak(1, "vide", 12800, c1_entry("avc1", c1_head(320, 240), b"")),
    vc2_trex(1, 1, 0),
  )
  let specs : Array[(Int32, (Int32) -> Bytes)] = [
    (1, fn(off) { fs_traf(fs_tfhd(1), fs_tfdt(0), fs_trun_ds(off, [13098])) }),
  ]
  let t1 = fs_file(moov, specs, tail=b"\x00")
  let r1 = probe_bytes(t1)
  assert_eq(fs_dur(r1), "none")
  assert_eq(r1.tracks.length(), 1)
  let t7 = fs_file(moov, specs, tail=zeros(7))
  assert_eq(fs_dur(probe_bytes(t7)), "none")
  // 末盒扩展头：mdat 声明 size=1、largesize=2^40（高 32 位 = 2^8），越过文件尾
  let big = be32(1) + b"mdat" + be32(0x100) + be32(0)
  let t8 = fs_file(moov, specs, mdat_size=0, last_mdat_extra=big)
  assert_eq(fs_dur(probe_bytes(t8)), "none")
}

///|
async test "mp4_frag_span 保守留空：首 tfdt 非 0 / 段间缺口（tfdt 14000 ≠ 13098）/ 重叠（tfdt 12000）/ 无 tfdt / tfdt 版本坏 / mfhd 跳号 1,3 / mfhd 缺 / 同 moof 重复轨 / trun 带 ct 位" {
  let one = fs_moov(
    fs_trak(1, "vide", 12800, c1_entry("avc1", c1_head(320, 240), b"")),
    vc2_trex(1, 1, 0),
  )
  let cases : Array[(String, Bytes)] = [
    (
      "first-tfdt-nonzero",
      fs_file(one, [
        (
          1,
          fn(off) { fs_traf(fs_tfhd(1), fs_tfdt(5), fs_trun_ds(off, [13098])) },
        ),
      ]),
    ),
    (
      "gap",
      fs_file(one, [
        (
          1,
          fn(off) { fs_traf(fs_tfhd(1), fs_tfdt(0), fs_trun_ds(off, [13098])) },
        ),
        (
          2,
          fn(off) {
            fs_traf(fs_tfhd(1), fs_tfdt(14000), fs_trun_ds(off, [512]))
          },
        ),
      ]),
    ),
    (
      "overlap",
      fs_file(one, [
        (
          1,
          fn(off) { fs_traf(fs_tfhd(1), fs_tfdt(0), fs_trun_ds(off, [13098])) },
        ),
        (
          2,
          fn(off) {
            fs_traf(fs_tfhd(1), fs_tfdt(12000), fs_trun_ds(off, [512]))
          },
        ),
      ]),
    ),
    (
      "no-tfdt",
      fs_file(one, [
        (1, fn(off) { fs_traf(fs_tfhd(1), b"", fs_trun_ds(off, [13098])) }),
      ]),
    ),
    (
      "tfdt-bad-version",
      fs_file(one, [
        (
          1,
          fn(off) {
            fs_traf(fs_tfhd(1), fs_tfdt_bad(), fs_trun_ds(off, [13098]))
          },
        ),
      ]),
    ),
    (
      "mfhd-skip",
      fs_file(one, [
        (
          1,
          fn(off) { fs_traf(fs_tfhd(1), fs_tfdt(0), fs_trun_ds(off, [13098])) },
        ),
        (
          3,
          fn(off) {
            fs_traf(fs_tfhd(1), fs_tfdt(13098), fs_trun_ds(off, [512]))
          },
        ),
      ]),
    ),
    (
      "ct-present",
      fs_file(one, [
        (
          1,
          fn(off) {
            fs_traf(fs_tfhd(1), fs_tfdt(0), fs_trun_nodur(25, off, ct=true))
          },
        ),
      ]),
    ),
    (
      "trex-default-zero-for-nodur",
      fs_file(one, [
        (1, fn(off) { fs_traf(fs_tfhd(1), fs_tfdt(0), fs_trun_nodur(25, off)) }),
      ]),
    ),
  ]
  // 呈现跨度链对这些形态都留空；mvhd 为 0 时容器时长退回最长轨源时长（纯分片、时长齐全时）——
  // 单段 13098 → 13098/12800；两段（第二段 tfhd 默认 512 不带时长）→ 13610/12800；
  // 没时长依据（无 tfdt 段无默认时长 / ct 位段无时长 / trex 默认 0 且无时长）或 tfdt 版本坏 → 源时长也证不出 / 时间线不明 → 留空
  let expected : Array[(String, String)] = [
    ("first-tfdt-nonzero", "13098/12800"),
    ("gap", "13610/12800"),
    ("overlap", "13610/12800"),
    ("no-tfdt", "none"),
    ("tfdt-bad-version", "none"),
    ("mfhd-skip", "13610/12800"),
    ("ct-present", "none"),
    ("trex-default-zero-for-nodur", "none"),
  ]
  for (name, f) in cases {
    let d = fs_dur(probe_bytes(f))
    let mut want = "?"
    for (n, w) in expected {
      if n == name {
        want = w
      }
    }
    assert_eq(d, want, msg=name)
  }
  // mfhd 缺：手工 moof 不带 mfhd
  let draft = box(
    "moof",
    fs_traf(fs_tfhd(1), fs_tfdt(0), fs_trun_ds(0, [13098])),
  )
  let off = draft.length() + 8 + 16
  let nomfhd = ftyp() +
    one +
    box("moof", fs_traf(fs_tfhd(1), fs_tfdt(0), fs_trun_ds(off, [13098]))) +
    box("mdat", zeros(4000))
  assert_eq(fs_dur(probe_bytes(nomfhd)), "none", msg="mfhd-missing")
  // 同 moof 重复轨：同一 moof 里两段 track 1
  let dup = fs_file(one, [
    (
      1,
      fn(off) {
        fs_traf(fs_tfhd(1), fs_tfdt(0), fs_trun_ds(off, [13098])) +
        fs_traf(fs_tfhd(1), fs_tfdt(13098), fs_trun_ds(off, [512]))
      },
    ),
  ])
  assert_eq(fs_dur(probe_bytes(dup)), "13610/12800", msg="dup-track-in-moof")
}

///|
async test "mp4_frag_span 其它留空：非分片轨混在分片文件（无 trex）/ 轨有 edts·elst / 截断 moof（声明越过文件尾）→ 容器时长留空；tfdt 高位 2^33 → 跨度留空但源时长可证 13098/12800（预算耗尽与短读未在本测核，列未核）" {
  let v_entry = c1_entry("avc1", c1_head(320, 240), b"")
  // 无 trex 的轨
  let notrex = fs_file(fs_moov(fs_trak(1, "vide", 12800, v_entry), b""), [
    (1, fn(off) { fs_traf(fs_tfhd(1), fs_tfdt(0), fs_trun_ds(off, [13098])) }),
  ])
  assert_eq(fs_dur(probe_bytes(notrex)), "none", msg="no-trex")
  // 有 elst（0 条也算有编辑表）
  let withelst = fs_file(
    fs_moov(
      fs_trak(
        1,
        "vide",
        12800,
        v_entry,
        elst=box("edts", box("elst", zeros(8))),
      ),
      vc2_trex(1, 1, 0),
    ),
    [(1, fn(off) { fs_traf(fs_tfhd(1), fs_tfdt(0), fs_trun_ds(off, [13098])) })],
  )
  assert_eq(fs_dur(probe_bytes(withelst)), "none", msg="elst")
  // 截断 moof：moof 声明比文件多 100 字节（mdat 被吞掉一截、尾不足）
  let good = fs_file(
    fs_moov(fs_trak(1, "vide", 12800, v_entry), vc2_trex(1, 1, 0)),
    [(1, fn(off) { fs_traf(fs_tfhd(1), fs_tfdt(0), fs_trun_ds(off, [13098])) })],
  )
  let cut = good[0:good.length() - 120].to_owned()
  assert_eq(fs_dur(probe_bytes(cut)), "none", msg="truncated")
  // tfdt v1 高位：2^33（> 2^31）→ 溢出边界，留空
  let high = fs_file(
    fs_moov(fs_trak(1, "vide", 12800, v_entry), vc2_trex(1, 1, 0)),
    [
      (
        1,
        fn(off) {
          fs_traf(fs_tfhd(1), fs_tfdt(8589934592L), fs_trun_ds(off, [13098]))
        },
      ),
    ],
  )
  // 呈现位置溢出 → 跨度留空；源时长 13098 可证 → 容器时长回退
  assert_eq(fs_dur(probe_bytes(high)), "13098/12800", msg="tfdt-high")
}

///|
async test "mp4_frag_span 旧字段不变：轨数照旧 / 码率口径不变（mvhd 空时按最长轨，有值）/ 两轨时长照旧 25898/12800 与 89224/44100（每请求读量、短读、文本行未在本测核，列未核）" {
  let f = fs_file(fs_target_moov(), [
    (
      1,
      fn(off) {
        fs_traf(
          fs_tfhd(1, default_dur=810),
          fs_tfdt(0),
          fs_trun_ds(off, [13098]),
        ) +
        fs_traf(
          fs_tfhd(2, default_dur=1024),
          fs_tfdt(0),
          fs_trun_nodur(45, off + 100000),
        )
      },
    ),
    (
      2,
      fn(off) {
        fs_traf(
          fs_tfhd(1, default_dur=512),
          fs_tfdt(13098),
          fs_trun_nodur(25, off),
        ) +
        fs_traf(
          fs_tfhd(2, default_dur=1024),
          fs_tfdt(46080),
          fs_trun_ds(off + 100000, [43144]),
        )
      },
    ),
  ])
  let r = probe_bytes(f)
  assert_eq(r.tracks.length(), 2)
  // 码率：仍按旧口径算（mvhd 为空时取最长轨，iso_total_bitrate 不变；呈现跨度不参与码率）→ 有值且与轨时长一致（25898/12800 s）
  assert_true(r.bitrate is Some(_))
  let br = r.bitrate.unwrap()
  // file_size×8 ÷ (25898/12800) 向下取整的旧算法：只核量级与符号，不改码率口径
  assert_true(br > 0L)
  // 两轨的时长照旧（视频 25898/12800、音频 89224/44100），按轨种找、不依赖顺序
  let mut v = "none"
  let mut a = "none"
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Video(x) =>
        v = match x.duration {
          Some(d) => "\{d.units}/\{d.timescale}"
          None => "none"
        }
      @moodiainfo.Track::Audio(x) =>
        a = match x.duration {
          Some(d) => "\{d.units}/\{d.timescale}"
          None => "none"
        }
      _ => ()
    }
  }
  assert_eq(v, "25898/12800")
  assert_eq(a, "89224/44100")
}

///|
/// 复核核出漏判①②③的反例（先在修前候选上跑红、再修产品）：
/// ① 载荷区间须确在 mdat 内且互不重叠（含跨轨）：无 mdat / 越界 / 同 moof 两轨同一 off（旧错位）→ 留空；错位改对（各轨 off 分开）→ 照给
/// ② mfhd 值变化不代表 moof 边界：两个不同 moof 同号各放一轨 → 留空；moof 里两个 mfhd → 留空；traf 里两个 tfdt → 留空；moof 里坏盒 → 留空
/// ③ 有效轨表外的未知分片轨 / trex 重复 / 已有非空初始采样（stts）/ 有效轨没有任何片段 → 留空
async test "mp4_frag_span 漏判反例①②③：载荷不在 mdat·越界·跨轨重叠 / 同号双 moof·重复 mfhd·双 tfdt·坏盒 / 未知轨·重复 trex·初始采样·无片段轨 → 呈现跨度全部留空；其中纯分片且时长齐全、分片字段完好的（越界 / 跨轨重叠 / 同号双 moof / 未知分片轨 / 同 moof 重复轨）容器时长回退最长轨源时长，坏盒 / 双 tfdt / 空 traf / mfhd 重复 / mfhd 缺 / 重复 trex / 初始采样 / 无片段轨 仍留空；各轨 off 分开的正例照给" {
  let v_entry = c1_entry("avc1", c1_head(320, 240), b"")
  let one = fs_moov(fs_trak(1, "vide", 12800, v_entry), vc2_trex(1, 1, 0))
  let two = fs_target_moov()
  let single_off = fn(off : Int32) -> Bytes {
    fs_traf(fs_tfhd(1), fs_tfdt(0), fs_trun_ds(off, [13098]))
  }
  // ①-a 无 mdat：ftyp + moov + moof（off 指向 moof 后面、根本没有 mdat）
  let draft = moof(1, single_off(0))
  let off = draft.length() + 8 + 16
  let nomdat = ftyp() + one + moof(1, single_off(off))
  // 载荷不在 mdat → 跨度链留空；分片时长仍齐全 → 容器时长回退最长轨源时长（轨时长同口径）
  assert_eq(fs_dur(probe_bytes(nomdat)), "13098/12800", msg="no-mdat")
  // ①-b 越界：off 指到 mdat 外（mdat 200000，off + 10_000_000）
  let oob = fs_file(one, [(1, fn(o) { single_off(o + 10000000) })])
  assert_eq(fs_dur(probe_bytes(oob)), "13098/12800", msg="out-of-mdat")
  // ①-c 跨轨重叠：同一 moof 两轨用同一 off（旧错位，修前当成正例）
  let overlap = fs_file(two, [
    (
      1,
      fn(o) {
        fs_traf(fs_tfhd(1, default_dur=810), fs_tfdt(0), fs_trun_ds(o, [13098])) +
        fs_traf(fs_tfhd(2, default_dur=1024), fs_tfdt(0), fs_trun_nodur(45, o))
      },
    ),
    (
      2,
      fn(o) {
        fs_traf(
          fs_tfhd(1, default_dur=512),
          fs_tfdt(13098),
          fs_trun_nodur(25, o + 100000),
        ) +
        fs_traf(
          fs_tfhd(2, default_dur=1024),
          fs_tfdt(46080),
          fs_trun_ds(o + 100000, [43144]),
        )
      },
    ),
  ])
  assert_eq(
    fs_dur(probe_bytes(overlap)),
    "25898/12800",
    msg="cross-track-overlap",
  )
  // ① 正例对照：两轨 off 分开（音轨 +100000）→ 照给 25898/12800（文件其余同上）
  let apart = fs_file(two, [
    (
      1,
      fn(o) {
        fs_traf(fs_tfhd(1, default_dur=810), fs_tfdt(0), fs_trun_ds(o, [13098])) +
        fs_traf(
          fs_tfhd(2, default_dur=1024),
          fs_tfdt(0),
          fs_trun_nodur(45, o + 100000),
        )
      },
    ),
    (
      2,
      fn(o) {
        fs_traf(
          fs_tfhd(1, default_dur=512),
          fs_tfdt(13098),
          fs_trun_nodur(25, o),
        ) +
        fs_traf(
          fs_tfhd(2, default_dur=1024),
          fs_tfdt(46080),
          fs_trun_ds(o + 100000, [43144]),
        )
      },
    ),
  ])
  assert_eq(fs_dur(probe_bytes(apart)), "25898/12800", msg="apart-positive")
  // ②-a 两个不同 moof 同号（都写 1）各放一轨：按值变化切 moof 会漏 → 须留空
  let sameseq = fs_file(two, [
    (
      1,
      fn(o) {
        fs_traf(fs_tfhd(1, default_dur=810), fs_tfdt(0), fs_trun_ds(o, [13098]))
      },
    ),
    (
      1,
      fn(o) {
        fs_traf(fs_tfhd(2, default_dur=1024), fs_tfdt(0), fs_trun_nodur(45, o))
      },
    ),
    (
      2,
      fn(o) {
        fs_traf(
          fs_tfhd(1, default_dur=512),
          fs_tfdt(13098),
          fs_trun_nodur(25, o),
        )
      },
    ),
    (
      3,
      fn(o) {
        fs_traf(
          fs_tfhd(2, default_dur=1024),
          fs_tfdt(46080),
          fs_trun_ds(o, [43144]),
        )
      },
    ),
  ])
  assert_eq(
    fs_dur(probe_bytes(sameseq)),
    "25898/12800",
    msg="two-moofs-same-seq",
  )
  // ②-b 一个 moof 两个 mfhd
  let twomfhd_draft = box(
    "moof",
    box("mfhd", zeros(8)) + box("mfhd", zeros(8)) + single_off(0),
  )
  let o2 = twomfhd_draft.length() + 8 + 16
  let twomfhd = ftyp() +
    one +
    box("moof", box("mfhd", zeros(8)) + box("mfhd", zeros(8)) + single_off(o2)) +
    box("mdat", zeros(200000))
  assert_eq(fs_dur(probe_bytes(twomfhd)), "none", msg="two-mfhd-in-moof")
  // ②-c 一个 traf 两个 tfdt
  let twotfdt_draft = moof(
    1,
    fs_traf(fs_tfhd(1), fs_tfdt(0) + fs_tfdt(0), fs_trun_ds(0, [13098])),
  )
  let o3 = twotfdt_draft.length() + 8 + 16
  let twotfdt = ftyp() +
    one +
    moof(
      1,
      fs_traf(fs_tfhd(1), fs_tfdt(0) + fs_tfdt(0), fs_trun_ds(o3, [13098])),
    ) +
    box("mdat", zeros(200000))
  assert_eq(fs_dur(probe_bytes(twotfdt)), "none", msg="two-tfdt-in-traf")
  // ②-d moof 里坏盒：traf 只装一个体不足的 tfhd（track_id 都装不下）
  let badbox_draft = moof(1, box("traf", box("tfhd", be32(0))) + single_off(0))
  let o4 = badbox_draft.length() + 8 + 16
  let badbox = ftyp() +
    one +
    moof(1, box("traf", box("tfhd", be32(0))) + single_off(o4)) +
    box("mdat", zeros(200000))
  assert_eq(fs_dur(probe_bytes(badbox)), "none", msg="bad-box-in-moof")
  // ②-e 有合法 tfhd+tfdt 却没有任何 trun 的空段（不许悄悄跳过）
  let emptytraf_draft = moof(
    1,
    fs_traf(fs_tfhd(1), fs_tfdt(0), b"") + single_off(0),
  )
  let o5 = emptytraf_draft.length() + 8 + 16
  let emptytraf = ftyp() +
    one +
    moof(1, fs_traf(fs_tfhd(1), fs_tfdt(0), b"") + single_off(o5)) +
    box("mdat", zeros(200000))
  assert_eq(fs_dur(probe_bytes(emptytraf)), "none", msg="empty-traf-no-trun")
  // ③-a 未知分片轨（轨表里没有 7）
  let unknown = fs_file(one, [
    (
      1,
      fn(o) {
        fs_traf(fs_tfhd(1), fs_tfdt(0), fs_trun_ds(o, [13098])) +
        fs_traf(fs_tfhd(7), fs_tfdt(0), fs_trun_ds(o + 100000, [512]))
      },
    ),
  ])
  assert_eq(
    fs_dur(probe_bytes(unknown)),
    "13098/12800",
    msg="unknown-frag-track",
  )
  // ③-b trex 重复（轨 1 两条 trex）
  let duptrex = fs_file(
    fs_moov(
      fs_trak(1, "vide", 12800, v_entry),
      vc2_trex(1, 1, 0) + vc2_trex(1, 1, 0),
    ),
    [(1, fn(o) { single_off(o) })],
  )
  assert_eq(fs_dur(probe_bytes(duptrex)), "none", msg="duplicate-trex")
  // ③-c 已有非空初始采样（stts 一条 (1024×1)）
  let init_stbl = box(
    "stbl",
    box("stsd", zeros(4) + be32(1) + v_entry) +
    st2_stsc() +
    stts_box(0, 1, [(1024, 1)]) +
    box("stsz", zeros(12)) +
    st2_stco(),
  )
  let init_trak = box(
    "trak",
    tkhd(1) +
    box("mdia", mdhd(12800, 0) + hdlr("vide") + box("minf", init_stbl)),
  )
  let withinit = fs_file(fs_moov(init_trak, vc2_trex(1, 1, 0)), [
    (1, fn(o) { single_off(o) }),
  ])
  assert_eq(fs_dur(probe_bytes(withinit)), "none", msg="initial-samples")
  // ③-d 有效轨没有任何片段（两轨 moov，只给轨 1 分片）
  let nofrag = fs_file(two, [(1, fn(o) { single_off(o) })])
  assert_eq(fs_dur(probe_bytes(nofrag)), "none", msg="track-without-frags")
}

///|
async test "mp4_frag_span 源时长回退（mvhd 为 0）：呈现跨度证不出（tfdt 高位 2^33 / mfhd 跳号）但全部轨都是纯分片且分片时长齐全 → 容器时长 = 最长轨源时长（与码率同口径）；无 trex / 编辑表 / 初始采样 / 截断 → 仍留空" {
  let v_entry = c1_entry("avc1", c1_head(320, 240), b"")
  // tfdt 高位：呈现位置溢出 → 跨度留空，但一条轨的源时长 = 13098 / 12800 可证
  let high = fs_file(
    fs_moov(fs_trak(1, "vide", 12800, v_entry), vc2_trex(1, 1, 0)),
    [
      (
        1,
        fn(off) {
          fs_traf(fs_tfhd(1), fs_tfdt(8589934592L), fs_trun_ds(off, [13098]))
        },
      ),
    ],
  )
  assert_eq(fs_dur(probe_bytes(high)), "13098/12800", msg="tfdt-high")
  // mfhd 跳号 1,3：跨度链断（mfhd 必须连续）→ 回退：两段各 1000 → 2000 / 12800
  let skip = fs_file(
    fs_moov(fs_trak(1, "vide", 12800, v_entry), vc2_trex(1, 1, 0)),
    [
      (1, fn(off) { fs_traf(fs_tfhd(1), fs_tfdt(0), fs_trun_ds(off, [1000])) }),
      (
        3,
        fn(off) { fs_traf(fs_tfhd(1), fs_tfdt(1000), fs_trun_ds(off, [1000])) },
      ),
    ],
  )
  assert_eq(fs_dur(probe_bytes(skip)), "2000/12800", msg="mfhd-skip")
  // 两轨：视频 2 × 512 / 12800 = 0.08 s，音频 3 × 1024 / 44100 ≈ 0.0697 s → 最长 = 视频 1024/12800
  let two = fs_file(
    fs_moov(
      fs_trak(1, "vide", 12800, v_entry) +
      fs_trak(2, "soun", 44100, a4_entry(2, 48000, b"")),
      vc2_trex(1, 1, 0) + vc2_trex(2, 1, 0),
    ),
    [
      (
        1,
        fn(off) {
          fs_traf(
            fs_tfhd(1, default_dur=512),
            fs_tfdt(0),
            fs_trun_ds(off, [512, 512]),
          ) +
          fs_traf(fs_tfhd(2), fs_tfdt(0), fs_trun_ds(off, [1024, 1024, 1024]))
        },
      ),
      (
        2,
        fn(off) {
          fs_traf(fs_tfhd(1), fs_tfdt(8589934592L), fs_trun_ds(off, [1000]))
        },
      ),
    ],
  )
  // 第二段 tfdt 溢出让跨度留空；回退 = 最长轨源时长 = 视频 (512 + 512 + 1000) / 12800
  assert_eq(fs_dur(probe_bytes(two)), "2024/12800", msg="two-tracks")
  // 保守不变：无 trex / 编辑表 / 截断 moof → 留空
  let notrex = fs_file(fs_moov(fs_trak(1, "vide", 12800, v_entry), b""), [
    (1, fn(off) { fs_traf(fs_tfhd(1), fs_tfdt(0), fs_trun_ds(off, [13098])) }),
  ])
  assert_eq(fs_dur(probe_bytes(notrex)), "none", msg="no-trex")
  let withelst = fs_file(
    fs_moov(
      fs_trak(
        1,
        "vide",
        12800,
        v_entry,
        elst=box("edts", box("elst", zeros(8))),
      ),
      vc2_trex(1, 1, 0),
    ),
    [(1, fn(off) { fs_traf(fs_tfhd(1), fs_tfdt(0), fs_trun_ds(off, [13098])) })],
  )
  assert_eq(fs_dur(probe_bytes(withelst)), "none", msg="elst")
  // 一条轨有初始采样（stts 非空）→ 不是纯分片 → 留空
  let mixed = fs_file(
    fs_moov(
      fs_trak(1, "vide", 12800, v_entry) +
      fs_trak(2, "soun", 44100, a4_entry(2, 48000, b"")),
      vc2_trex(1, 1, 0),
    ),
    [
      (
        1,
        fn(off) {
          fs_traf(fs_tfhd(1), fs_tfdt(8589934592L), fs_trun_ds(off, [1000]))
        },
      ),
    ],
  )
  assert_eq(fs_dur(probe_bytes(mixed)), "none", msg="stts-track")
}

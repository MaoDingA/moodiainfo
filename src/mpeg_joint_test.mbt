///|
// mpeg_mdta_ps_joint1 · 两线集成后的 MPEG 识别风险反例（内存、黑盒）。
// 风险①（E L418）：只取首个 VOL——VOL1 + 截断 VOL2 + VOP1 借旧时基；VOL1 + 新对象 / 新序列 + VOL2 + VOP2 串。
// 风险②（E L159）：直接扫图像起始码——序列扩展 / B2 / B8 后插 PS pack / PES / B7 序列结束再借到图像。
// 夹具字面字节独立手排；序列扩展按 ps_video.mbt:10–11 正文 48 位 = 起始码 4 + 6 = **10 字节**（bit63 marker 已含、无第二 marker），
// E 的 11 字节版（末尾多 80）作历史对照保留。PS pack 正例复用同包 ps_limits_test.mbt:38 `lim_pack()`（14 字节、mux_rate 非零）。
// 规范校核（2026-12-28 20:2x）：600 夹具字节 40 96 28（非 40 2C 28 = 176）；手拼 pack 两版均过不了 ps_pack_header，留作坏例。

///|
/// MPEG-1 序列头（720×576、aspect 1、frc 3、码率全 1、marker bit5、vbv 0x1BE、无矩阵）
let mj_m1_seq : Bytes = b"\x00\x00\x01\xB3\x2D\x02\x40\x13\xFF\xFF\xEE\xF0"

///|
/// 序列扩展 **恰 10 字节**（起始码 4 + 正文 48 位 6 字节：identifier 0001 | profile 0x48 | progressive 1 | chroma 01 | h_ext 00 | v_ext 00 |
/// bitrate_ext 000000000000 | marker 1 | vbv_ext 00000000 | low_delay 0 | fr_n 00 | fr_d 00000）：
/// b[4]=`0001 0100`=14；b[5]=`1000 1010`=8A；b[6]=`0 00 00000`=00；b[7]=bitrate_ext 低 7 + marker = `0000 0001`=01；
/// b[8]=vbv_ext=00；b[9]=low_delay 0 + fr_n 00 + fr_d 00000 = 00。ffmpeg 核 b[4]>>4 == 1 ✓、b[7]&1 == 1 ✓。
let mj_m2_ext10 : Bytes = b"\x00\x00\x01\xB5\x14\x8A\x00\x01\x00\x00"

///|
/// 历史对照：E 的 11 字节版（末尾多 80）——产品按 10 字节步长跳过后从第 11 字节起扫，80 不是起始码、步进 1 即到图像，仍认。
let mj_m2_ext11_hist : Bytes = b"\x00\x00\x01\xB5\x14\x8A\x00\x01\x00\x00\x80"

///|
let mj_picture : Bytes = b"\x00\x00\x01\x00\x00\x07\xFF\xF8"

///|
let mj_m4_vos : Bytes = b"\x00\x00\x01\xB0\x01"

///|
let mj_m4_vo : Bytes = b"\x00\x00\x01\x00"

///|
/// VOL 时基 30、320×240 → tib 5
let mj_m4_vol : Bytes = b"\x00\x00\x01\x20\x00\x84\x40\x07\xA8\x50\x20\xF0\x80"

///|
/// VOP 对应时基 30（tib 5）
let mj_m4_vop : Bytes = b"\x00\x00\x01\xB6\x10\xC0"

///|
/// **夹具错例保留**：原手算 tres 写 `40 2C 28`——实际编码 176（b6 低 6 `000000` | b7 `00101100` | b8 高 2 `00`）。
/// 02 日志里「异时基 VOP2」项用它，**不是产品失败**——留档不删，不作已证。
let mj_m4_vol_176_wrong : Bytes = b"\x00\x00\x01\x20\x00\x84\x40\x2C\x28\x50\x20\xF0\x80"

///|
/// VOL 时基 600（600 = 0x0258 = `0000 0010 0101 1000`；规范校核：600 >> 2 = 0x96）、320×240 → tib 10。
/// tres：b6 低 6 = `000000`；b7 = 位 8–1 = `1001 0110` = 96；b8 高 2 = 位 1–0 = `00`；b8 = `00`+mk1+fixed0+mk1+w高3`000` = 28。
let mj_m4_vol_600 : Bytes = b"\x00\x00\x01\x20\x00\x84\x40\x96\x28\x50\x20\xF0\x80"

///|
/// VOP 对应时基 600（tib 10）：ct 00 + mtb 0 + mk 1 + ti 10 位 0 + mk 1 + coded 1 → b[4]=`00 0 1 000`=10；b[5]=`0000 00 1 1`=03。
let mj_m4_vop_600 : Bytes = b"\x00\x00\x01\xB6\x10\x03"

///|
let mj_m4_vos_end : Bytes = b"\x00\x00\x01\xB1"

///|
/// **坏例保留（手拼两版）**：`…00 00 03 F8` 令 mux_rate = 0；`…00 10 03 F8` 15 字节且 b[12]=10 低两位为 0——都过不了 ps_pack_header。
/// 只证「BA 起始码不是 MPEG-1/2 合法相邻结构」，不证真混流。
let mj_ps_pack_badrate : Bytes = b"\x00\x00\x01\xBA\x44\x00\x04\x00\x04\x01\x00\x00\x03\xF8"

///|
let mj_ps_pack_bad15 : Bytes = b"\x00\x00\x01\xBA\x44\x00\x04\x00\x04\x01\x01\x00\x10\x03\xF8"

///|
test "风险①·MPEG-4：VOL1 + 截断 VOL2 + VOP1 → 拒（VOL2 声明后损坏，缺证不认，不借 VOL1 时基）" {
  let bad_vol2 = mj_m4_vol_600[0:8].to_owned() // 截断：到 width 之前
  let data = mj_m4_vo + mj_m4_vol + bad_vol2 + mj_m4_vop
  assert_eq(@moodiainfo.sniff(data), @moodiainfo.Container::Unknown)
  // 另一种截断：VOL2 只剩起始码 + 2 字节
  let bad_vol2b = mj_m4_vo + mj_m4_vol + b"\x00\x00\x01\x21\x00\x84" + mj_m4_vop
  assert_eq(@moodiainfo.sniff(bad_vol2b), @moodiainfo.Container::Unknown)
}

///|
test "风险①·MPEG-4：VOL1 + 新 video_object + VOL2（时基 600，tib 10）+ VOP2（时基 600）→ 认；VOP2 与 VOL2 时基不配 → 拒（双向）" {
  let vo2 : Bytes = b"\x00\x00\x01\x01" // video_object 1
  // 正：VOP2 按当前 VOL2 的 tib=10 核 → 认
  let ok = mj_m4_vo + mj_m4_vol + vo2 + mj_m4_vol_600 + mj_m4_vop_600
  assert_eq(@moodiainfo.sniff(ok), @moodiainfo.Container::Mpeg4Visual)
  // 反：VOP2 用时基 30 的 5 位（与 VOL2 的 10 位不符）→ 拒
  let wrong_vop2 = mj_m4_vo + mj_m4_vol + vo2 + mj_m4_vol_600 + mj_m4_vop
  assert_eq(@moodiainfo.sniff(wrong_vop2), @moodiainfo.Container::Unknown)
  // 反向：VOL2 时基 30（tib 5）、VOP2 用时基 600 的 10 位 → 拒
  let rev = mj_m4_vo + mj_m4_vol_600 + vo2 + mj_m4_vol + mj_m4_vop_600
  assert_eq(@moodiainfo.sniff(rev), @moodiainfo.Container::Unknown)
  // 错误夹具 176（tib 8）配 VOP_600（10 位）→ 拒（只证夹具 176 ≠ 600，不证产品）
  let wrong176 = mj_m4_vo +
    mj_m4_vol +
    vo2 +
    mj_m4_vol_176_wrong +
    mj_m4_vop_600
  assert_eq(@moodiainfo.sniff(wrong176), @moodiainfo.Container::Unknown)
}

///|
test "风险①·MPEG-4：新 video_object / 新 VOS 后没有新 VOL 而直接 VOP → 拒（VOP 不得借前一对象 / 前一序列的 VOL）" {
  let vo2 : Bytes = b"\x00\x00\x01\x01"
  // 基线：VOL1 + VOP1 → 认
  assert_eq(
    @moodiainfo.sniff(mj_m4_vo + mj_m4_vol + mj_m4_vop),
    @moodiainfo.Container::Mpeg4Visual,
  )
  // VOL1 + 新 VO + VOP（无新 VOL）→ 拒
  assert_eq(
    @moodiainfo.sniff(mj_m4_vo + mj_m4_vol + vo2 + mj_m4_vop),
    @moodiainfo.Container::Unknown,
  )
  // VOL1 + VOP1 + 新 VO + VOP（无新 VOL）→ 拒（第二段借第一段 VOL）
  assert_eq(
    @moodiainfo.sniff(mj_m4_vo + mj_m4_vol + mj_m4_vop + vo2 + mj_m4_vop),
    @moodiainfo.Container::Unknown,
  )
  // VOS1 … VOP1 + VOS2（新序列）+ VOP，无 VOL → 拒
  let two_seq = mj_m4_vos +
    mj_m4_vo +
    mj_m4_vol +
    mj_m4_vop +
    mj_m4_vos +
    vo2 +
    mj_m4_vop
  assert_eq(@moodiainfo.sniff(two_seq), @moodiainfo.Container::Unknown)
}

///|
test "风险①·MPEG-4：VOL1 + VOS End（B1）+ VOL2 + VOP2 → 序列已结束不认；合法单段 VOS…VOL…VOP…B1 → 认" {
  let data = mj_m4_vo +
    mj_m4_vol +
    mj_m4_vos_end +
    mj_m4_vol_600 +
    mj_m4_vop_600
  assert_eq(@moodiainfo.sniff(data), @moodiainfo.Container::Unknown)
  let single = mj_m4_vos + mj_m4_vo + mj_m4_vol + mj_m4_vop + mj_m4_vos_end
  assert_eq(@moodiainfo.sniff(single), @moodiainfo.Container::Mpeg4Visual)
}

///|
test "风险①·MPEG-4：跨 512 窗——VOL2 跨窗截断 + VOP1 → 拒；VOL1 + VOP1 在窗内、VOL2 在窗外 → 认" {
  // VOL2 起于 508、只到 512（4 字节起始码，头全缺）→ 拒
  let edge = mj_m4_vo +
    mj_m4_vol +
    Bytes::make(508 - 4 - 13, b'\x00') +
    b"\x00\x00\x01\x20" +
    mj_m4_vop +
    Bytes::make(16, b'\x00')
  assert_eq(@moodiainfo.sniff(edge), @moodiainfo.Container::Unknown)
  // VOL1 + VOP1 在窗内，VOL2 整体在 512 外 → 窗外不扫 → 认
  let ok = mj_m4_vo +
    mj_m4_vol +
    mj_m4_vop +
    Bytes::make(512, b'\x00') +
    mj_m4_vol_600 +
    mj_m4_vop_600
  assert_eq(@moodiainfo.sniff(ok), @moodiainfo.Container::Mpeg4Visual)
}

///|
test "风险②·MPEG-2：序列头 + 扩展（10 字节）+ PS pack（lim_pack，14 字节、mux_rate 非零，真混流）+ 图像 → 拒" {
  let pack = lim_pack()
  assert_eq(pack.length(), 14)
  let data = mj_m1_seq + mj_m2_ext10 + pack + mj_picture
  assert_eq(@moodiainfo.sniff(data), @moodiainfo.Container::Unknown)
  // 手拼坏例两版同样拒——只证「BA 不是合法相邻结构」，不证真混流
  assert_eq(
    @moodiainfo.sniff(mj_m1_seq + mj_m2_ext10 + mj_ps_pack_badrate + mj_picture),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(mj_m1_seq + mj_m2_ext10 + mj_ps_pack_bad15 + mj_picture),
    @moodiainfo.Container::Unknown,
  )
}

///|
test "风险②·MPEG-2：序列头 + 扩展 + PES（E0 视频流 / C00 音频流）+ 图像 → 拒" {
  let pes_v : Bytes = b"\x00\x00\x01\xE0\x00\x00\x80\x00\x00"
  assert_eq(
    @moodiainfo.sniff(mj_m1_seq + mj_m2_ext10 + pes_v + mj_picture),
    @moodiainfo.Container::Unknown,
  )
  let pes_a : Bytes = b"\x00\x00\x01\xC0\x00\x00\x80\x00\x00"
  assert_eq(
    @moodiainfo.sniff(mj_m1_seq + mj_m2_ext10 + pes_a + mj_picture),
    @moodiainfo.Container::Unknown,
  )
}

///|
test "风险②·MPEG-1：序列头 + user_data（B2）+ B7 序列结束 + 图像 → 拒；序列头 + user_data + 图像 → 认" {
  let ud : Bytes = b"\x00\x00\x01\xB2" + Bytes::make(8, b'\x00')
  let seq_end : Bytes = b"\x00\x00\x01\xB7"
  assert_eq(
    @moodiainfo.sniff(mj_m1_seq + ud + seq_end + mj_picture),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(mj_m1_seq + ud + mj_picture),
    @moodiainfo.Container::Mpeg12Video,
  )
}

///|
test "风险②·正常相邻结构不受影响：扩展（10 / 11 字节）+ GOV（B8）+ 图像 → 认；扩展 + user_data + 图像 → 认；扩展不在首位 → 拒" {
  assert_eq(
    @moodiainfo.sniff(
      mj_m1_seq + mj_m2_ext10 + b"\x00\x00\x01\xB8\x00\x00\x00\x00" + mj_picture,
    ),
    @moodiainfo.Container::Mpeg12Video,
  )
  // 11 字节历史对照：产品按 10 字节跳过后从第 11 字节（80）起扫，步进到图像 → 仍认
  assert_eq(
    @moodiainfo.sniff(mj_m1_seq + mj_m2_ext11_hist + mj_picture),
    @moodiainfo.Container::Mpeg12Video,
  )
  let ud : Bytes = b"\x00\x00\x01\xB2" + Bytes::make(8, b'\x00')
  assert_eq(
    @moodiainfo.sniff(mj_m1_seq + mj_m2_ext10 + ud + mj_picture),
    @moodiainfo.Container::Mpeg12Video,
  )
  // 扩展只许在序列头后首个位置：序列头 + user_data + 扩展 + 图像 → 拒
  assert_eq(
    @moodiainfo.sniff(mj_m1_seq + ud + mj_m2_ext10 + mj_picture),
    @moodiainfo.Container::Unknown,
  )
}

///|
test "风险②·MPEG-2 四种矩阵布局 + E6/CE 对照在结构化扫描下不变" {
  let m = Bytes::makei(64, fn(i) { (16 + i).to_byte() })
  assert_eq(
    @moodiainfo.sniff(mj_m1_seq + mj_m2_ext10 + mj_picture),
    @moodiainfo.Container::Mpeg12Video,
  )
  let ni = Bytes::makei(12, fn(i) {
    if i == 11 {
      b'\xF1'
    } else {
      mj_m1_seq[i]
    }
  })
  assert_eq(
    @moodiainfo.sniff(ni + m + mj_m2_ext10 + mj_picture),
    @moodiainfo.Container::Mpeg12Video,
  )
  let ia = Bytes::makei(12, fn(i) {
    if i == 11 {
      b'\xF2'
    } else {
      mj_m1_seq[i]
    }
  })
  let m_even = Bytes::makei(64, fn(i) {
    (if i == 63 { 78 } else { 16 + i }).to_byte()
  })
  assert_eq(
    @moodiainfo.sniff(ia + m_even + mj_m2_ext10 + mj_picture),
    @moodiainfo.Container::Mpeg12Video,
  )
  assert_eq(
    @moodiainfo.sniff(ia + m + m + mj_m2_ext10 + mj_picture),
    @moodiainfo.Container::Mpeg12Video,
  )
  assert_eq(
    @moodiainfo.sniff(
      b"\x00\x00\x01\xB3\x2D\x02\x40\x13\xFF\xFF\xE6\xF0" + mj_picture,
    ),
    @moodiainfo.Container::Mpeg12Video,
  )
  assert_eq(
    @moodiainfo.sniff(
      b"\x00\x00\x01\xB3\x2D\x02\x40\x13\xFF\xFF\xCE\xF0" + mj_picture,
    ),
    @moodiainfo.Container::Unknown,
  )
}

///|
/// 读量：两裸流 probe 只读首窗（vr_procedural 在 probe_bounds_test.mbt，黑盒互见）
async test "读量·MPEG-1/2 与 MPEG-4 probe（合流后）：读取次数 ≤ 2、总字节 ≤ 512 + 短读修正、单次最大 ≤ 512" {
  let m1 = mj_m1_seq + mj_picture + Bytes::make(600, b'\x00')
  let m4 = mj_m4_vos +
    mj_m4_vo +
    mj_m4_vol +
    mj_m4_vop +
    Bytes::make(600, b'\x00')
  let cases : Array[(String, Bytes)] = [("mpeg12", m1), ("mpeg4", m4)]
  for (name, data) in cases {
    let vr = vr_procedural(length=data.length().to_int64(), byte_at=fn(p) {
      data[p.to_int()]
    })
    let r = @moodiainfo.probe(vr)
    // 两裸流各出一条视频轨（序列头 / VOL 都在首窗内，不为此多读）
    assert_eq(r.tracks.length(), 1, msg=name)
    assert_true(vr.reads <= 2, msg="\{name}: reads=\{vr.reads}")
    assert_true(vr.bytes <= 512L + 16L, msg="\{name}: bytes=\{vr.bytes}")
    assert_true(vr.max_len <= 512, msg="\{name}: max_len=\{vr.max_len}")
  }
}

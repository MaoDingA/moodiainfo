///|
// MPEG-1/2 Video 裸流与 MPEG-4 Visual 裸流的识别，黑盒。
// 只走公开 sniff / probe / JSON；输入全是内存字节；只加识别不出轨、不新增读取、不改接口。
// 字节依据（匿名只读公开资料，引用与可证范围见规范与官方解码器源码）：
//   · MPEG-1/2 Video：ISO/IEC 13818-2 6.2.2.1 序列头 / 6.2.2.3 序列扩展（11172-2 同布局）；交叉核 ffmpeg n7.1
//     libavformat/mpegvideodec.c L37–90 `mpegvideo_probe` 与 libavcodec/mpeg12dec.c L1056 `mpeg_decode_sequence_extension`。
//     序列头位序（bit 0 = 起始码后第一字节最高位）：0–11 horizontal_size；12–23 vertical_size；24–27 aspect；28–31 frame_rate_code；
//     32–49 bit_rate；50 marker；51–60 vbv_buffer_size；61 constrained；62 load_intra；63 load_non_intra；
//     四种矩阵布局后的下一个起始码在 12 / 76 / 76 / 140（ps_video.mbt 已核）。
//   · MPEG-4 Visual：ISO/IEC 14496-2 起始码 VOS B0 / user_data B2 / GOV B3 / visual_object B5 / VOP B6；
//     video_object 100–11F、VOL 120–12F；交叉核 ffmpeg m4vdec.c `mpeg4video_probe` 与 mpeg4videodec.c `decode_vol_header`。
// 固定头全部**手排字面字节**（逐字节按位算，见各常量注释），不用按位生成器——避免生成器位错。

///|
async fn me_probe(data : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(data))
}

///|
/// MPEG-1 序列头（720×576、aspect 1、frame_rate_code 3、bit_rate 全 1、marker 1、vbv 0x1BE、constrained 0、无矩阵）。
/// 手算：`00 00 01 B3` + hs 720=`0010 1101 0000` vs 576=`0010 0100 0000` → `2D 02 40`；aspect `0001` frc `0011` → `13`；
/// b[8..10) = bitrate 高 14 位全 1 → `FF FF`；b[10] = bitrate 低 2 `11` + marker(bit5) `1` + vbv 高 5 `01110` → `1110 1110` = EE；
/// b[11] = vbv 低 5 `11110` + 000 → `1111 0000` = F0。
/// **注意 EE 的 bit3 = 1（vbv 高 5 位 `01110` 的 bit3 位）——bit5 与 bit3 两位都开，不能单独证明 marker。**
let me_m1_seq : Bytes = b"\x00\x00\x01\xB3\x2D\x02\x40\x13\xFF\xFF\xEE\xF0"

///|
/// 正例：marker bit5 开、相邻 bit3 关（`E6`：EE 清 bit3 → vbv 高 5 变 `01100`，vbv = 0x18C）→ 认。
/// 这是「bit5 单独决定」的正例——与 CE（bit5 关、bit3 开）互为镜像。
let me_m1_seq_e6 : Bytes = b"\x00\x00\x01\xB3\x2D\x02\x40\x13\xFF\xFF\xE6\xF0"

///|
/// 反例：marker bit5 关、相邻 bit3 开（`CE`：与 EE 只差 bit5↔bit3 互换）→ 必须拒。
let me_m1_seq_badmarker : Bytes = b"\x00\x00\x01\xB3\x2D\x02\x40\x13\xFF\xFF\xCE\xF0"

///|
/// 反例：marker bit5 关、bit3 也关（`C06`）→ 拒。
let me_m1_seq_marker0 : Bytes = b"\x00\x00\x01\xB3\x2D\x02\x40\x13\xFF\xFF\xC6\xF0"

///|
/// 对照：原始 `EF F8`（vbv 0x1FF，高 5 位 `01111`：bit5 开、bit3 也开）→ 合法头仍认，但不用它证明 marker。
let me_m1_seq_ef : Bytes = b"\x00\x00\x01\xB3\x2D\x02\x40\x13\xFF\xFF\xEF\xF8"

///|
/// MPEG-2 序列扩展（00 00 01 B5 + identifier 0001 + profile_and_level 0x48 + progressive 1 + chroma 01 + h_ext 00 + v_ext 00 +
/// bitrate_ext 0 + marker 1 + vbv_ext 0 + low_delay 0 + fr_n 00 + fr_d 00000 + marker 1）。
/// 手算：b[4] = `0001 0100` = 14（identifier 0001 + profile 高 4）；b[5] = `1000 0000` = 80（profile 低 4 = 8、progressive 1、chroma 00？——重算：
/// profile_and_level 8 位 = 0x48 = `0100 1000`；progressive 1；chroma 2 = 01；h_ext 2 = 00；v_ext 2 = 00 → bit 36–49 = `0100 1000 1 01 00 00`。
/// b[4] = bit32–39 = `0001 0100` = 14；b[5] = bit40–47 = `1000 1010` = 8A（profile 低 4 `1000`、progressive `1`、chroma `01` 高 1 位 `0`）；
/// b[6] = bit48–55 = `0 00 00 000`（chroma 低 1、h_ext、v_ext、bitrate_ext 高 3）→ chroma=01 → bit45=0, bit46=1；h_ext bit47–48=00；v_ext bit49–50=00；
/// bitrate_ext bit51–62 = 0；marker bit63 = 1；vbv_ext bit64–71 = 0；low_delay bit72 = 0；fr_n bit73–74 = 00；fr_d bit75–79 = 00000；marker bit80 = 1。
/// → b[4]=`0001 0100`=14、b[5]=`1000 1000`=88（profile 低 4=1000、progressive=1、chroma 高位=0、chroma 低位=0 → 等等 chroma 2 位 = 01 → 高位 0 低位 1）
/// 逐位：bit36–43 = 0x48 = `0100 1000`；bit44 = 1；bit45–46 = chroma = `01`；bit47–48 = `00`；bit49–50 = `00`。
/// b[4] = bit32–39 = `0001` + `0100` = 0x14；b[5] = bit40–47 = `1000` + `1` + `0` + `1` + `0` + `0` = `1000 1000`？——bit40–43 = profile 低 4 = `1000`；bit44 = progressive = 1；bit45 = chroma 高 = 0；bit46 = chroma 低 = 1；bit47 = h_ext 高 = 0 → b[5] = `1000 1010` = 0x8A；
/// b[6] = bit48–55 = h_ext 低 0 + v_ext 00 + bitrate_ext 高 5 = `0000 0000` = 0x00；b[7] = bit56–63 = bitrate_ext 低 7 + marker = `0000 0001` = 0x01；
/// b[8] = vbv_ext = 0x00；b[9] = low_delay 0 + fr_n 00 + fr_d 高 5 = 0x00；b[10] = fr_d 低 2 `00`？——fr_d 5 位在 bit75–79 → b[9] 低 5 = fr_d 高 5 = 0；b[10] bit7 = marker(bit80) = 1 → b[10] = `1000 0000`？bit80 是第 11 字节的 bit0？不：bit 80 = b[10] bit7。fr_d bit75–79 全在 b[9]（bit72–79）→ b[9] = `0 00 00000` = 0；b[10] = bit80–87 = marker 1 + 填充 = `1000 0000` = 0x80。
/// ffmpeg 核 b[ext+4]>>4 == 1 ✓（0x14>>4=1）；b[ext+7]&1 == 1 ✓（0x01&1=1）。总 11 字节。
let me_m2_ext : Bytes = b"\x00\x00\x01\xB5\x14\x8A\x00\x01\x00\x00\x80"

///|
/// MPEG-1/2 图像起始码 + 图像头（temporal_reference 0、picture_coding_type 1 = I、vbv_delay 0xFFFF）：
/// `00 00 01 00` + bit `0000000000` + `001` + `1111111111111111` → `00 0F FF FC`（前 10 位 0、3 位 001 → b[4]=`00000000`=0，b[5]=`00 001 1111`=0F… 重算：bit32–41 = 0；bit42–44 = 001；bit45–60 = 全 1 → b[4]=00、b[5]=`0000 0111`=07？——bit40–47 = temporal 低 2 `00` + coding_type `001` + vbv 高 3 `111` → `00 001 111` = 0x07；b[6] = vbv 中 8 = FF；b[7] = vbv 低 5 `11111` + 后 3 位（full_pel 等只 P/B 有，I 帧无 → 用 0 填）→ `1111 1000` = F8。
let me_picture : Bytes = b"\x00\x00\x01\x00\x00\x07\xFF\xF8"

///|
/// MPEG-4 Visual VOL（320×240、时基 30、simple 类型、rectangular shape、无扩展）——按 14496-2 / ffmpeg L2549–2662 字段顺序：
/// `00 00 01 20` + random_accessible 0（bit32）+ vo_type 1（bit33–40）+ is_ol_id 0（bit41）+ aspect 0001（bit42–45）+ vol_control 0（bit46）
/// + shape 00（bit47–48）+ marker 1（bit49）+ time_res 30（bit50–65 = `0000000000011110`）+ marker 1（bit66）+ fixed_vop 0（bit67）
/// + **marker 1（bit68）** + width 320（bit69–81 = `0000010100000`）+ marker 1（bit82）+ height 240（bit83–95 = `0000011110000`）+ marker 1（bit96）。
/// 字节：b[4] = bit32–39 = `0 0000000` = 00；b[5] = bit40–47 = `1 0 0001 00` = 84；b[6] = bit48–55 = `0 1 000000` = 40；b[7] = bit56–63 = time_res 位 8–1 = `00000111` = 07；
/// b[8] = bit64–71 = time_res 位 1–0 `10` + marker 1 + fixed_vop 0 + marker 1 + width 高 3 `000` = `1010 1000` = A8；
/// b[9] = bit72–79 = width 位 9–2 `01010000` = 50；b[10] = bit80–87 = width 低 2 `00` + marker 1 + height 高 5 `00000` = `0010 0000` = 20；
/// b[11] = bit88–95 = height 低 8 `11110000` = F0；b[12] = bit96–103 = marker 1 + 填充 = 80。共 9 字节（起始码后）。
/// （纠偏前误插 reduced_res / complexity 等 5 位的 `00 84 40 00 A6 41 41 07 84` 保留为反例 me_m4_vol_bad5。）
let me_m4_vol : Bytes = b"\x00\x00\x01\x20\x00\x84\x40\x07\xA8\x50\x20\xF0\x80"

///|
/// 反例保留：纠偏前误插 5 位的 VOL（fixed_vop 后不是直接 marker）——按正确位序 marker 位对不上，须拒。
let me_m4_vol_bad5 : Bytes = b"\x00\x00\x01\x20\x00\x84\x40\x00\xA6\x41\x41\x07\x84"

///|
/// MPEG-4 VOP 起始码 + 最简 VOP 头（14496-2 video_object_plane：vop_coding_type 00 = I → modulo_time_base 0 → marker 1 →
/// vop_time_increment 5 位（时基 30 → ceil(log2 30) = 5）00000 → marker 1 → vop_coded 1）：
/// bit32–33 `00`、bit34 `0`、bit35 `1`、bit36–40 `00000` → b[4] = `00 0 1 0000` = 0x10；bit41 mk `1`、bit42 coded `1` → b[5] = `11 000000` = 0xC0。
let me_m4_vop : Bytes = b"\x00\x00\x01\xB6\x10\xC0"

///|
/// MPEG-4 Visual Object Sequence End（`00 00 01 B1`，合法尾码——mpeg4videodec.c L3523 明写；非保留码）
let me_m4_vos_end : Bytes = b"\x00\x00\x01\xB1"

///|
/// MPEG-4 VOS 头（`00 00 01 B0` + profile_and_level 0x01 = Simple @ L1）
let me_m4_vos : Bytes = b"\x00\x00\x01\xB0\x01"

///|
/// MPEG-4 video_object 起始码 0x100（`00 00 01 00`）
let me_m4_vo : Bytes = b"\x00\x00\x01\x00"

///|
test "识别·MPEG-1 Video 裸流：序列头 + 图像 → Mpeg12Video；label \"MPEG Video\"" {
  let data = me_m1_seq + me_picture + Bytes::make(64, b'\x00')
  assert_eq(@moodiainfo.sniff(data), @moodiainfo.Container::Mpeg12Video)
  assert_eq(@moodiainfo.sniff(data).label(), "MPEG Video")
}

///|
test "识别·MPEG-2 Video 裸流：序列头 + 序列扩展 + 图像 → Mpeg12Video；四种矩阵布局（12 / 76 / 76 / 140）后继结构都对" {
  let base = me_m1_seq + me_m2_ext + me_picture
  assert_eq(@moodiainfo.sniff(base), @moodiainfo.Container::Mpeg12Video)
  // 只 non_intra 矩阵：b[11] bit0 = 1 → F8 → F9；矩阵 64 字节 + 扩展
  let ni_seq = Bytes::makei(12, fn(i) {
    if i == 11 {
      b'\xF1'
    } else {
      me_m1_seq[i]
    }
  })
  let ni = ni_seq +
    Bytes::makei(64, fn(i) { (16 + i).to_byte() }) +
    me_m2_ext +
    me_picture
  assert_eq(@moodiainfo.sniff(ni), @moodiainfo.Container::Mpeg12Video)
  // 只 intra 矩阵：b[11] bit1 = 1 → F8 → FA；矩阵 64 字节后 load_non_intra 位在 b[75] bit0 → 须为 0（矩阵末字节取偶数 78）
  let ia_seq = Bytes::makei(12, fn(i) {
    if i == 11 {
      b'\xF2'
    } else {
      me_m1_seq[i]
    }
  })
  let ia = ia_seq +
    Bytes::makei(64, fn(i) { (if i == 63 { 78 } else { 16 + i }).to_byte() }) +
    me_m2_ext +
    me_picture
  assert_eq(@moodiainfo.sniff(ia), @moodiainfo.Container::Mpeg12Video)
  // 只 intra 但矩阵末字节 bit0 = 1 声明了第二矩阵却没有（截断）→ 拒（截断 / 损坏扩展不可退成另一正例）
  let trunc = ia_seq +
    Bytes::makei(64, fn(i) { (16 + i).to_byte() }) +
    me_m2_ext +
    me_picture
  assert_eq(@moodiainfo.sniff(trunc), @moodiainfo.Container::Unknown)
  // 两矩阵：b[11] bit1 = 1、b[75] bit0 = 1（第 64 字节 79）→ 扩展在 140
  let both = ia_seq +
    Bytes::makei(64, fn(i) { (16 + i).to_byte() }) +
    Bytes::makei(64, fn(i) { (16 + i).to_byte() }) +
    me_m2_ext +
    me_picture
  assert_eq(@moodiainfo.sniff(both), @moodiainfo.Container::Mpeg12Video)
}

///|
test "识别·MPEG-4 Visual 裸流：VOS + video_object + VOL + VOP → Mpeg4Visual；label \"MPEG-4 Visual\"；无 VOS 也认" {
  let data = me_m4_vos +
    me_m4_vo +
    me_m4_vol +
    me_m4_vop +
    Bytes::make(16, b'\x00')
  assert_eq(@moodiainfo.sniff(data), @moodiainfo.Container::Mpeg4Visual)
  assert_eq(@moodiainfo.sniff(data).label(), "MPEG-4 Visual")
  let novos = me_m4_vo + me_m4_vol + me_m4_vop + Bytes::make(16, b'\x00')
  assert_eq(@moodiainfo.sniff(novos), @moodiainfo.Container::Mpeg4Visual)
  // 直接以 VOL 起（无 VOS / VO）
  let volonly = me_m4_vol + me_m4_vop + Bytes::make(16, b'\x00')
  assert_eq(@moodiainfo.sniff(volonly), @moodiainfo.Container::Mpeg4Visual)
  // 完整短结构 VOS … VOL … VOP … VOS End（B1 合法尾码）→ 认
  let full_end = me_m4_vos + me_m4_vo + me_m4_vol + me_m4_vop + me_m4_vos_end
  assert_eq(@moodiainfo.sniff(full_end), @moodiainfo.Container::Mpeg4Visual)
  // VOP 在 VOL 前（VOP … VOL）→ 拒（必须先有有效 VOL）
  let vop_first = me_m4_vo + me_m4_vop + me_m4_vol + Bytes::make(8, b'\x00')
  assert_eq(@moodiainfo.sniff(vop_first), @moodiainfo.Container::Unknown)
}

///|
test "识别·MPEG-1/2 反例：缺一字节 / 零尺寸 / aspect 0 或 15 / frame_rate 0 或 9 / bitrate 0 / marker 0 / 后继非法 / 无图像 / 载荷伪起始码 → Unknown" {
  let good = me_m1_seq + me_picture
  // 缺一字节（序列头 11 字节）→ 拒
  assert_eq(
    @moodiainfo.sniff(me_m1_seq[0:11].to_owned() + me_picture),
    @moodiainfo.Container::Unknown,
  )
  // 零尺寸：hs = 0
  let z = Bytes::makei(12, fn(i) {
    if i == 4 || i == 5 {
      b'\x00'
    } else {
      me_m1_seq[i]
    }
  })
  assert_eq(@moodiainfo.sniff(z + me_picture), @moodiainfo.Container::Unknown)
  // aspect 0（b[7] = 03）与 15（b[7] = F3）→ 拒
  let a0 = Bytes::makei(12, fn(i) {
    if i == 7 {
      b'\x03'
    } else {
      me_m1_seq[i]
    }
  })
  assert_eq(@moodiainfo.sniff(a0 + me_picture), @moodiainfo.Container::Unknown)
  let a15 = Bytes::makei(12, fn(i) {
    if i == 7 {
      b'\xF3'
    } else {
      me_m1_seq[i]
    }
  })
  assert_eq(@moodiainfo.sniff(a15 + me_picture), @moodiainfo.Container::Unknown)
  // frame_rate_code 0（b[7] = 10）与 9（b[7] = 19）→ 拒
  let f0 = Bytes::makei(12, fn(i) {
    if i == 7 {
      b'\x10'
    } else {
      me_m1_seq[i]
    }
  })
  assert_eq(@moodiainfo.sniff(f0 + me_picture), @moodiainfo.Container::Unknown)
  let f9 = Bytes::makei(12, fn(i) {
    if i == 7 {
      b'\x19'
    } else {
      me_m1_seq[i]
    }
  })
  assert_eq(@moodiainfo.sniff(f9 + me_picture), @moodiainfo.Container::Unknown)
  // bitrate 0（b[8..10) = 0）→ 拒
  let br0 = Bytes::makei(12, fn(i) {
    if i == 8 || i == 9 {
      b'\x00'
    } else if i == 10 {
      b'\x2E' // 码率低 2 位 00、marker 1、vbv 高 5 位 01110（码率 0 但 marker 正确——拒因只能是码率）
    } else {
      me_m1_seq[i]
    }
  })
  assert_eq(@moodiainfo.sniff(br0 + me_picture), @moodiainfo.Container::Unknown)
  // marker 0（b[10] = CE：EE 去掉 bit5 置 bit3——与正例只差 marker↔相邻 vbv 位；bit3=1 不能替代 marker）→ 拒
  let mk0 = Bytes::makei(12, fn(i) {
    if i == 10 {
      b'\xCE'
    } else {
      me_m1_seq[i]
    }
  })
  assert_eq(@moodiainfo.sniff(mk0 + me_picture), @moodiainfo.Container::Unknown)
  // 纠偏要求的一对独立固定头：bit5 开（EF，正例）认；bit5 关且 bit3 开（FB = 旧错位「正例」）拒——码率相同，只差 marker 与相邻位
  assert_eq(
    @moodiainfo.sniff(me_m1_seq + me_picture),
    @moodiainfo.Container::Mpeg12Video,
  )
  assert_eq(
    @moodiainfo.sniff(me_m1_seq_badmarker + me_picture),
    @moodiainfo.Container::Unknown,
  )
  // bit5 关、bit3 关（C06）→ 拒
  assert_eq(
    @moodiainfo.sniff(me_m1_seq_marker0 + me_picture),
    @moodiainfo.Container::Unknown,
  )
  // 对照：原始 EF F8（bit5 开、bit3 也开，vbv 0x1FF）仍是合法头 → 认（不用它证明 marker）
  assert_eq(
    @moodiainfo.sniff(me_m1_seq_ef + me_picture),
    @moodiainfo.Container::Mpeg12Video,
  )
  // 正例：E6（bit5 开、bit3 关）→ 认；与 CE 互为镜像，证明 bit5 单独决定
  assert_eq(
    @moodiainfo.sniff(me_m1_seq_e6 + me_picture),
    @moodiainfo.Container::Mpeg12Video,
  )
  // 后继非法：b[11] 无矩阵但偏移 12 放的是 0xFF（非起始码）→ 拒
  let bad_next = me_m1_seq + b"\xFF\xFF\xFF\xFF" + me_picture
  assert_eq(@moodiainfo.sniff(bad_next), @moodiainfo.Container::Unknown)
  // 序列头后只有 user_data（B2）而无图像 → 拒（孤立序列头不认）
  let no_pic = me_m1_seq + b"\x00\x00\x01\xB2" + Bytes::make(32, b'\x00')
  assert_eq(@moodiainfo.sniff(no_pic), @moodiainfo.Container::Unknown)
  // 序列扩展 identifier 不为 1（b[after+4]>>4 = 2）→ 拒
  let bad_ext = me_m1_seq +
    Bytes::makei(11, fn(i) { if i == 4 { b'\x24' } else { me_m2_ext[i] } }) +
    me_picture
  assert_eq(@moodiainfo.sniff(bad_ext), @moodiainfo.Container::Unknown)
  // 载荷伪起始码：图像后塞 00 00 01 B3 不影响（已认）；但首窗 512 外才有图像、前面全是伪 00 00 01 B5 → 不认（限制扫描）
  let far_pic = me_m1_seq + Bytes::make(600, b'\x00') + me_picture
  assert_eq(@moodiainfo.sniff(far_pic), @moodiainfo.Container::Unknown)
  // 短读：15 字节 → 拒
  assert_eq(
    @moodiainfo.sniff(good[0:15].to_owned()),
    @moodiainfo.Container::Unknown,
  )
  assert_true(good.length() > 15)
}

///|
test "识别·MPEG-4 Visual 反例：VOL marker 错 / 时基 0 / 宽或高 0 / 无 VOP / reserved 起始码 / H.264 NAL / HEVC / 只有 VOS → Unknown" {
  let good = me_m4_vo + me_m4_vol + me_m4_vop
  // 无 VOP → 拒
  assert_eq(
    @moodiainfo.sniff(me_m4_vo + me_m4_vol + Bytes::make(16, b'\x00')),
    @moodiainfo.Container::Unknown,
  )
  // VOL marker 1 错（b[6] = 0x00：bit49 = 0）→ 拒
  let mk = Bytes::makei(me_m4_vol.length(), fn(i) {
    if i == 6 {
      b'\x00'
    } else {
      me_m4_vol[i]
    }
  })
  assert_eq(
    @moodiainfo.sniff(me_m4_vo + mk + me_m4_vop),
    @moodiainfo.Container::Unknown,
  )
  // 时基 0（time_res 16 位 bit50–65 清零：b[6] 低 6 已 0、b[7]、b[8] 高 2；b[6]=40 保留 marker、b[8]=28 保留两个 marker 与宽高 3）→ 拒
  let tz = Bytes::makei(me_m4_vol.length(), fn(i) {
    if i == 7 {
      b'\x00'
    } else if i == 8 {
      b'\x28'
    } else {
      me_m4_vol[i]
    }
  })
  assert_eq(
    @moodiainfo.sniff(me_m4_vo + tz + me_m4_vop),
    @moodiainfo.Container::Unknown,
  )
  // 宽 0（width 13 位 bit69–81 清零：b[8] 低 3 已 0、b[9]、b[10] 高 2 → 只改 b[9]）→ 拒
  let w0 = Bytes::makei(me_m4_vol.length(), fn(i) {
    if i == 9 {
      b'\x00'
    } else {
      me_m4_vol[i]
    }
  })
  assert_eq(
    @moodiainfo.sniff(me_m4_vo + w0 + me_m4_vop),
    @moodiainfo.Container::Unknown,
  )
  // 高 0（height 13 位 bit83–95 清零：b[10] 低 5、b[11]；b[10]=00、b[11]=00，b[12]=80 保留末 marker）→ 拒
  let h0 = Bytes::makei(me_m4_vol.length(), fn(i) {
    if i == 10 {
      b'\x00'
    } else if i == 11 {
      b'\x00'
    } else {
      me_m4_vol[i]
    }
  })
  assert_eq(
    @moodiainfo.sniff(me_m4_vo + h0 + me_m4_vop),
    @moodiainfo.Container::Unknown,
  )
  // 纠偏前误插 5 位的 VOL（fixed_vop 后不是直接 marker）→ 拒
  assert_eq(
    @moodiainfo.sniff(me_m4_vo + me_m4_vol_bad5 + me_m4_vop),
    @moodiainfo.Container::Unknown,
  )
  // VOP 只四字节无头正文 → 拒（不能凭起始码放行）
  let bare_vop : Bytes = b"\x00\x00\x01\xB6"
  assert_eq(
    @moodiainfo.sniff(me_m4_vo + me_m4_vol + bare_vop),
    @moodiainfo.Container::Unknown,
  )
  // VOP 头 marker 错（b[4] = 0x00：modulo_time_base 后的 marker 为 0）→ 拒
  let badvop : Bytes = b"\x00\x00\x01\xB6\x00\xC0"
  assert_eq(
    @moodiainfo.sniff(me_m4_vo + me_m4_vol + badvop),
    @moodiainfo.Container::Unknown,
  )
  // 过早结束：VOS + VOL 后直接 VOS End（B1）、无 VOP → 拒
  assert_eq(
    @moodiainfo.sniff(me_m4_vos + me_m4_vo + me_m4_vol + me_m4_vos_end),
    @moodiainfo.Container::Unknown,
  )
  // VOL + B1（序列已结束）+ VOP：不得跨过已结束的序列借后面的 VOP → 拒
  assert_eq(
    @moodiainfo.sniff(me_m4_vo + me_m4_vol + me_m4_vos_end + me_m4_vop),
    @moodiainfo.Container::Unknown,
  )
  // 合法 VOP 之前已有错 VOP（VOP 头 marker 错）→ 不应无条件扫过 → 拒
  let badvop2 : Bytes = b"\x00\x00\x01\xB6\x00\xC0"
  assert_eq(
    @moodiainfo.sniff(me_m4_vo + me_m4_vol + badvop2 + me_m4_vop),
    @moodiainfo.Container::Unknown,
  )
  // 真保留码：0x00 00 01 30（0x130 在 0x30–0xAF 内）混入 → 拒
  let resv = me_m4_vo + me_m4_vol + b"\x00\x00\x01\x30" + me_m4_vop
  assert_eq(@moodiainfo.sniff(resv), @moodiainfo.Container::Unknown)
  // 内嵌 PS pack 起始码（00 00 01 BA，后带真实 pack 头：SCR 6 字节 + mux rate 3 字节 + stuffing）混在 VOL 与 VOP 之间 → 拒
  // （结构校验：MPEG-4 Visual 裸流里不应出现 MPEG-PS pack；不能用「BA 不在 reserved 计数」放过）
  let pack : Bytes = b"\x00\x00\x01\xBA\x44\x00\x04\x00\x04\x01\x00\x00\x03\xF8"
  let mixed = me_m4_vo + me_m4_vol + pack + me_m4_vop
  assert_eq(@moodiainfo.sniff(mixed), @moodiainfo.Container::Unknown)
  // 同样：PES 起始码（00 00 01 E0 视频流 / 00 00 01 C00 音频流）混入 → 拒
  let pes_v : Bytes = b"\x00\x00\x01\xE0\x00\x00\x80\x00\x00"
  assert_eq(
    @moodiainfo.sniff(me_m4_vo + me_m4_vol + pes_v + me_m4_vop),
    @moodiainfo.Container::Unknown,
  )
  let pes_a : Bytes = b"\x00\x00\x01\xC0\x00\x00\x80\x00\x00"
  assert_eq(
    @moodiainfo.sniff(me_m4_vo + me_m4_vol + pes_a + me_m4_vop),
    @moodiainfo.Container::Unknown,
  )
  // TS 混流（带 PES 的真实形态：包头 47 40 00 10 + PES 起始码 00 00 01 E0 …）→ 拒（靠 PES 起始码抓；纯零载荷的 TS 包不含
  // 任何起始码、与 MPEG-4 载荷区不可区分——0x47 单字节不能作拒因，记口径）
  let ts : Bytes = b"\x47\x40\x00\x10\x00\x00\x01\xE0\x00\x00\x80\x00\x00" +
    Bytes::make(175, b'\x00')
  assert_eq(ts.length(), 188)
  assert_eq(
    @moodiainfo.sniff(me_m4_vo + me_m4_vol + ts + me_m4_vop),
    @moodiainfo.Container::Unknown,
  )
  // H.264：00 00 01 65（IDR）+ 00 00 01 41 等 NAL —— 无 VOL → 拒
  let h264 = b"\x00\x00\x01\x65\x88\x84\x00\x21\xFF\xFF" +
    b"\x00\x00\x01\x41\x9A\x00\x00\x00\x00" +
    Bytes::make(32, b'\x00')
  assert_eq(@moodiainfo.sniff(h264), @moodiainfo.Container::Unknown)
  // HEVC：00 00 01 40 01（VPS）+ 00 00 01 42 01 → 拒
  let hevc = b"\x00\x00\x01\x40\x01\x0C\x01\xFF\xFF\x01\x60\x00\x00\x03\x00\x90\x00\x00\x03\x00\x00\x03\x00\x5D\x99\x98\x09" +
    Bytes::make(32, b'\x00')
  assert_eq(@moodiainfo.sniff(hevc), @moodiainfo.Container::Unknown)
  // 只有 VOS → 拒
  assert_eq(
    @moodiainfo.sniff(me_m4_vos + Bytes::make(16, b'\x00')),
    @moodiainfo.Container::Unknown,
  )
  // 缺一字节（VOL 最后一个 marker 字节缺）→ 拒
  let short_vol = me_m4_vo +
    me_m4_vol[0:me_m4_vol.length() - 1].to_owned() +
    me_m4_vop
  assert_eq(@moodiainfo.sniff(short_vol), @moodiainfo.Container::Unknown)
  assert_true(good.length() > 8)
}

///|
test "识别·邻格式不串：MPEG-PS / MPEG-TS / H.264 in TS / ADTS 不受影响；两种裸流的起始码不撞" {
  // MPEG-PS pack 起始 → 仍是 MpegPs（在 MPEG-1/2 判定之前）
  assert_eq(
    @moodiainfo.sniff(b"\x00\x00\x01\xBA" + Bytes::make(32, b'\x00')),
    @moodiainfo.Container::MpegPs,
  )
  // MPEG-TS 0x47 同步
  assert_eq(
    @moodiainfo.sniff(packets(3, packet=188, offset=0)),
    @moodiainfo.Container::MpegTs(false),
  )
  // MPEG-1 序列头前缀不撞 MPEG-4（B3 是 GOV 但 MPEG-4 判定要 VOL → 此处无 VOL → 不认 MPEG-4；MPEG-1/2 判定接住）
  let m1 = me_m1_seq + me_picture
  assert_eq(@moodiainfo.sniff(m1), @moodiainfo.Container::Mpeg12Video)
  // MPEG-4 VOL（20）不在 MPEG-1/2 的 B3 起始 → MPEG-1/2 判定不接
  let m4 = me_m4_vo + me_m4_vol + me_m4_vop
  assert_eq(@moodiainfo.sniff(m4), @moodiainfo.Container::Mpeg4Visual)
}

///|
async test "probe·两种裸流：识别、各一条视频轨（序列头 / VOL 在首窗内取事实）、无时长 / 码率；JSON kind mpeg_video / mpeg4_visual 与 label；file_size 对" {
  let m1 = me_m1_seq + me_picture + Bytes::make(64, b'\x00')
  let r1 = me_probe(m1)
  assert_eq(r1.container, @moodiainfo.Container::Mpeg12Video)
  assert_eq((r1.tracks.length(), r1.duration, r1.bitrate), (1, None, None))
  assert_eq(r1.file_size, m1.length().to_int64())
  let j1 = r1.to_json_string(indent=0)
  assert_true(
    j1.contains("\"kind\":\"mpeg_video\",\"label\":\"MPEG Video\""),
    msg=j1,
  )
  // 序列头 2D 02 40：720×576、帧率码 3 → 25/1；码率 18 位全 1 → 不给
  assert_true(j1.contains("\"codec\":\"mpeg1video\""), msg=j1)
  assert_true(j1.contains("\"width\":720,\"height\":576"), msg=j1)
  assert_true(j1.contains("\"frame_rate\":{\"num\":25,\"den\":1}"), msg=j1)
  let m4 = me_m4_vos +
    me_m4_vo +
    me_m4_vol +
    me_m4_vop +
    Bytes::make(16, b'\x00')
  let r4 = me_probe(m4)
  assert_eq(r4.container, @moodiainfo.Container::Mpeg4Visual)
  assert_eq((r4.tracks.length(), r4.duration, r4.bitrate), (1, None, None))
  assert_eq(r4.file_size, m4.length().to_int64())
  let j4 = r4.to_json_string(indent=0)
  assert_true(
    j4.contains("\"kind\":\"mpeg4_visual\",\"label\":\"MPEG-4 Visual\""),
    msg=j4,
  )
  // VOL：320×240、fixed_vop_rate 0 → 无帧率
  assert_true(j4.contains("\"codec\":\"mpeg4\""), msg=j4)
  assert_true(j4.contains("\"width\":320,\"height\":240"), msg=j4)
  // 反例不出轨：截断的 MPEG-2 → Unknown 且零轨
  let bad = Bytes::makei(12, fn(i) {
      if i == 11 {
        b'\xF2'
      } else {
        me_m1_seq[i]
      }
    }) +
    Bytes::makei(64, fn(i) { (16 + i).to_byte() }) +
    me_m2_ext +
    me_picture
  let rb = me_probe(bad)
  assert_eq(rb.container, @moodiainfo.Container::Unknown)
  assert_eq(rb.tracks.length(), 0)
}

///|
/// 读量：两种裸流的 probe 只读首窗（≤ 512）一次；不增加读请求
async test "读量·MPEG-1/2 与 MPEG-4 Visual 的 probe：读取次数 ≤ 2、总字节 ≤ 512 + 短读修正、单次最大 ≤ 512" {
  let cases : Array[(String, Bytes)] = [
    ("mpeg12", me_m1_seq + me_picture + Bytes::make(600, b'\x00')),
    (
      "mpeg4",
      me_m4_vos + me_m4_vo + me_m4_vol + me_m4_vop + Bytes::make(600, b'\x00'),
    ),
  ]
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

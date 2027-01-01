///|
/// MXF（SMPTE ST 377-1:2019；OP1a 见 ST 378；KLV / BER 见 ST 336）头部元数据读取。
/// 只读 Header Partition：Partition Pack → （可能的 KLV Fill）→ Primer Pack → Header Metadata（Preface →
/// ContentStorage → Package → Timeline Track → Sequence → SourceClip → Descriptor / EssenceContainerData）；
/// 不读 Index Table、不读本质数据、不读描述性元数据、不读 Footer / Body 分区里的重复元数据。
/// 规范核实与条文行号见 ST 377-1 原文（行号在函数注释里）。
/// 口径：语义冲突（重复 Instance UID、BER 非法、Partition Pack 不是头分区或字段不合规、引用成环 / 冲突）→ 对应部分不采信；
/// 确实不全（文件尾截断 / 预算用尽 / 触上限）→ 按已读到的报告并标 truncated / capped；此时不借素材包回退时长。
/// 接线（在 probe.mbt 的 `probe` 里加一臂）：
///   `Mxf => { let layout = mxf_layout_default(); mxf_walk(r, size, head, layout, budget); mxf_report(container~, file_size=size, layout~) }`

///|
/// 分区包固定字段 88 字节 + 本质容器批（8 + 16n）（Table 5，st377-1.txt 2317–2440）。
let mxf_pack_fixed : Int64 = 88L

///|
/// 分区包值读取上限：88 + 8 + 16×64。
let mxf_pack_value_cap : Int32 = 88 + 8 + 16 * 64

///|
/// 分区包与 Primer 之间允许跳过的 KLV Fill Item 个数上限。
let mxf_max_fills : Int32 = 8

///|
/// Header Metadata 一次读取上限（Partition Pack 的 HeaderByteCount 指明范围；超出按上限读并标 capped）。
let mxf_header_meta_cap : Int32 = 4194304

///|
/// 单个 Set 值上限。
let mxf_set_cap : Int32 = 1048576

///|
/// 头元数据里最多处理的 Set 数、单个 Set 里最多处理的项数、Primer 条目数。
/// Set 数上限同时是总工作量的闸：引用补全与查找是线性扫描，4096² 次比较封顶。
let mxf_max_sets : Int32 = 4096

///|
let mxf_max_items : Int32 = 65536

///|
let mxf_max_primer : Int32 = 4096

///|
/// 强引用批（Array / Batch）的项数上限：超过 → capped 且整批不采信。
let mxf_max_batch : Int32 = 4096

///|
/// 引用补全与出轨的总步数闸（哈希索引查一次算一步；Clip → 包 → 轨的解析每条算一步），超出 → capped 并停。
let mxf_max_steps : Int64 = 1048576L

///|
/// 已知元素的 UL（ST 377-1:2019 Annex H 静态标签 ↔ UL，st377-1.txt 10420+；名字来自正文表）。字节 1–4 恒为 06 0E 2B 34。
let mxf_ul_instance : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x01\x01\x01\x15\x02\x00\x00\x00\x00" // 3C.0A Instance UID（A.1 行 6550）

///|
let mxf_ul_content_storage : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x06\x01\x01\x04\x02\x01\x00\x00" // 3B.03 Preface → Content Storage（10700）

///|
let mxf_ul_cs_packages : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x06\x01\x01\x04\x05\x01\x00\x00" // 19.01 ContentStorage → Packages（10541）

///|
let mxf_ul_cs_ecds : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x06\x01\x01\x04\x05\x02\x00\x00" // 19.02 ContentStorage → EssenceContainerData（10542；行 6830）

///|
/// 非压缩声音的 Sound Essence Coding 缺省 UL（ST 377-1 行 9034–9036：Label Designator 06.0E.2B.34.04.01.01.0A +
/// Item Designator 04.02.02.01.01.00.00.00 = AES31-2 / BWF 逐位打包，小端）。
let mxf_ul_sound_default : Bytes = b"\x06\x0E\x2B\x34\x04\x01\x01\x0A\x04\x02\x02\x01\x01\x00\x00\x00"

///|
let mxf_ul_ecd_linked_pkg : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x06\x01\x01\x06\x01\x00\x00\x00" // 27.01

///|
/// 3F.07 BodySID（A.5 行 6868–6871，UInt32，Req）：0 = 本质容器在文件外（外部本质）。
let mxf_ul_ecd_body_sid : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x04\x01\x03\x04\x04\x00\x00\x00\x00"

///|
let mxf_ul_pkg_uid : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x01\x01\x01\x15\x10\x00\x00\x00\x00" // 44.01 UMID

///|
let mxf_ul_pkg_name : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x01\x01\x03\x03\x02\x01\x00\x00\x00" // 44.02

///|
let mxf_ul_pkg_tracks : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x06\x01\x01\x04\x06\x05\x00\x00" // 44.03

///|
let mxf_ul_pkg_descriptor : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x06\x01\x01\x04\x02\x03\x00\x00" // 47.01 Descriptor（E.2 行 8303，单条 StrongRef）

///|
let mxf_ul_sub_descriptors : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x04\x06\x01\x01\x04\x06\x0B\x00\x00" // 3F.01 SubDescriptor UIDs（F.3 行 8554）

///|
let mxf_ul_track_id : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x01\x07\x01\x01\x00\x00\x00\x00" // 48.01

///|
let mxf_ul_track_name : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x01\x07\x01\x02\x01\x00\x00\x00" // 48.02

///|
let mxf_ul_track_sequence : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x06\x01\x01\x04\x02\x04\x00\x00" // 48.03

///|
let mxf_ul_edit_rate : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x05\x30\x04\x05\x00\x00\x00\x00" // 4B.01

///|
let mxf_ul_duration : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x07\x02\x02\x01\x01\x03\x00\x00" // 02.02

///|
/// Preface 的 3B.02 Last Modified Date（ST 377-1:2019 表 8 Preface Set；Labels Register 07020110-0204-0000），值是 8 字节 MXF 时间戳。
let mxf_ul_last_modified : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x07\x02\x01\x10\x02\x04\x00\x00"

///|
let mxf_ul_components : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x06\x01\x01\x04\x06\x09\x00\x00" // 10.01

///|
let mxf_ul_src_package : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x06\x01\x01\x03\x01\x00\x00\x00" // 11.01

///|
let mxf_ul_src_track : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x06\x01\x01\x03\x02\x00\x00\x00" // 11.02

///|
/// 时间码组件与轨的项（mxf_tc_header1；UL 按 ST 377-1:2019 项表 + 样本 Primer 核）：
/// 4B.02 Origin（Position，Int64 有符号；行 7358，UL …01.01.01.02.07.02.01.03.01.03）；02.01 Data Definition（UL，行 7205）；
/// 15.01 Start Timecode Position（Int64 有符号，行 7479，UL …01.01.01.02.07.02.01.03.01.05）；
/// 15.02 Rounded Timecode Base（UInt16，行 7485，= int(Edit Rate + 0.5)，UL …01.01.01.02.04.04.01.01.02.06）；
/// 15.03 Drop Frame（Boolean 1 字节，行 7489，UL …01.01.01.01.04.04.01.01.05；00 = FALSE、其它都 TRUE，编码器只许 00/01，行 985–988）。
let mxf_ul_origin : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x07\x02\x01\x03\x01\x03\x00\x00"

///|
let mxf_ul_data_def : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x04\x07\x01\x00\x00\x00\x00\x00"

///|
let mxf_ul_tc_start : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x07\x02\x01\x03\x01\x05\x00\x00"

///|
let mxf_ul_tc_base : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x04\x04\x01\x01\x02\x06\x00\x00"

///|
let mxf_ul_tc_drop : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x01\x04\x04\x01\x01\x05\x00\x00\x00"

///|
/// Data Definition 的 Timecode 标签值（Labels Register SMPTE12MTimecodeTrackInactiveUserBits 行 255；
/// 带 user bits 的 …01.02 变体规范明说不适用，行 7502–7503）——mxf_tc_validate1 起用于整轨校验（序列与组件的 02.01 都要是它）。
let mxf_ul_data_def_tc : Bytes = b"\x06\x0E\x2B\x34\x04\x01\x01\x01\x01\x03\x02\x01\x01\x00\x00\x00"

///|
let mxf_ul_linked_track : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x05\x06\x01\x01\x03\x05\x00\x00\x00" // 30.06

///|
/// Track 集的 0x4804 TrackNumber（4 字节）：Generic Container 本质元素键的最后 4 字节；轨号把元素归属到轨。
let mxf_ul_track_number : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x01\x04\x01\x03\x00\x00\x00\x00"

///|
let mxf_ul_container_duration : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x01\x04\x06\x01\x02\x00\x00\x00\x00" // 30.02

///|
let mxf_ul_essence_container : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x06\x01\x01\x04\x01\x02\x00\x00" // 30.04

///|
let mxf_ul_codec : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x06\x01\x01\x04\x01\x03\x00\x00" // 30.05

///|
let mxf_ul_stored_height : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x01\x04\x01\x05\x02\x01\x00\x00\x00" // 32.02

///|
let mxf_ul_stored_width : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x01\x04\x01\x05\x02\x02\x00\x00\x00" // 32.03

///|
let mxf_ul_sampled_height : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x01\x04\x01\x05\x01\x07\x00\x00\x00" // 32.04

///|
let mxf_ul_sampled_width : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x01\x04\x01\x05\x01\x08\x00\x00\x00" // 32.05

///|
let mxf_ul_display_height : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x01\x04\x01\x05\x01\x0B\x00\x00\x00" // 32.08

///|
let mxf_ul_display_width : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x01\x04\x01\x05\x01\x0C\x00\x00\x00" // 32.09

///|
let mxf_ul_quantization : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x04\x04\x02\x03\x03\x04\x00\x00\x00" // 3D.01

///|
let mxf_ul_audio_rate : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x05\x04\x02\x03\x01\x01\x01\x00\x00" // 3D.03

///|
/// Channel Count（3D.07，UInt32）：ST 377-1 行 8994「ChannelCount ¦ UInt32 ¦ 4 ¦ 3D.07 ¦ Number of sound channels」已证；
/// Annex H 10734 = 06.0E.2B.34.01.01.01.05.04.02.01.01.04.00.00.00。ST 382 Table 2 把 <fmt> 的 nChannels 映射到它。
let mxf_ul_channel_count : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x05\x04\x02\x01\x01\x04\x00\x00\x00"

///|
let mxf_ul_sound_coding : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x04\x02\x04\x02\x00\x00\x00\x00" // 3D.06 Sound Essence Coding（10733；行 9024）

///|
let mxf_ul_frame_layout : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x01\x04\x01\x03\x01\x04\x00\x00\x00" // 32.0C Frame Layout（10629；G.2.1 行 9301–9367）

///|
let mxf_ul_sample_rate : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x01\x04\x06\x01\x01\x00\x00\x00\x00" // 30.01 Sample Rate（10603；行 8473、G.2.2 行 9379–9396）

///|

///|
/// 1.7：MXF 本质封装，按描述符的 Essence UL **精确匹配**本语料逐字节证实的两条（SMPTE 386M D-10 Picture 的帧封装
/// 06 0E 2B 34 04 01 01 02 0D 01 03 01 02 04 60 01 → "frame"；SMPTE 382M AES3 / BWF PCM 的帧封装
/// 06 0E 2B 34 04 01 01 01 0D 01 03 01 02 06 03 00 → "frame_aes"）。clip 封装与其它 UL 无样片可核 → 不给（不按字节位臆造通配）。
let mxf_ul_essence_d10_frame : Bytes = b"\x06\x0E\x2B\x34\x04\x01\x01\x02\x0D\x01\x03\x01\x02\x04\x60\x01"

///|
let mxf_ul_essence_aes3_frame : Bytes = b"\x06\x0E\x2B\x34\x04\x01\x01\x01\x0D\x01\x03\x01\x02\x06\x03\x00"

///|
fn mxf_wrapping_of(essence_ul : Bytes?) -> String? {
  let u = match essence_ul {
    None => return None
    Some(v) => v
  }
  if u == mxf_ul_essence_d10_frame {
    Some("frame")
  } else if u == mxf_ul_essence_aes3_frame {
    Some("frame_aes")
  } else {
    None
  }
}

///|
let mxf_ul_picture_coding : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x04\x01\x06\x01\x00\x00\x00\x00" // 32.01 Picture Essence Coding（10609；行 8747）

///|
/// CDCI 子类的三项（mxf_cdci1 首次实现；ST 377-1:2019 F.4 表 行 8795 / 8803 / 8808；Groups Register ST 2123:2025-03 CDCIDescriptor 的
/// Records 与这三条 UL 逐字节同；样本 Primer tag 3301 / 3302 / 3308 各映到这三条——tag 号不作依据，只认 UL）：
/// 33.01 Component Depth UInt32（…01.01.01.02.04.01.05.03.0A）；33.02 Horizontal Subsampling UInt32（…01.01.01.01.04.01.05.01.05）；
/// 33.08 Vertical Subsampling UInt32（…01.01.01.02.04.01.05.01.10）。注意 Vertical 是 33.08 不是 33.03：33.03 是 Color Siting UInt8。
let mxf_ul_component_depth : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x04\x01\x05\x03\x0A\x00\x00\x00"

///|
let mxf_ul_h_subsampling : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x01\x04\x01\x05\x01\x05\x00\x00\x00"

///|
let mxf_ul_v_subsampling : Bytes = b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x04\x01\x05\x01\x10\x00\x00\x00"

///|
/// Set 键字节 15（Table 17，st377-1.txt 4216–4246）。Preface 2F / ContentStorage 18 / Identification 30 等只登记
/// Instance UID（不进集合），故不设常量。
let mxf_kind_ecd : Int32 = 0x23

///|
let mxf_kind_mp : Int32 = 0x36

///|
let mxf_kind_sp : Int32 = 0x37

///|
let mxf_kind_track : Int32 = 0x3B

///|
let mxf_kind_seq : Int32 = 0x0F

///|
let mxf_kind_clip : Int32 = 0x11

///|
/// Timecode Component（14h，表17 行 4220：B.17，53h only）——mxf_tc_header1 首次私有解析：只进 layout.tcs，不接公开轨道、不改输出。
/// 41h 才是 DM Segment；14h 的项：02.01 Data Definition / 02.02 Duration / 15.01 Start / 15.02 Base / 15.03 Drop Frame。
let mxf_kind_tc : Int32 = 0x14

///|
let mxf_kind_file_desc : Int32 = 0x25

///|
let mxf_kind_multi_desc : Int32 = 0x44

///|
let mxf_kind_picture : Int32 = 0x27

///|
let mxf_kind_cdci : Int32 = 0x28

///|
let mxf_kind_rgba : Int32 = 0x29

///|
let mxf_kind_sound : Int32 = 0x42

///|
let mxf_kind_wave : Int32 = 0x48

///|
/// AES3 Audio Essence Descriptor（47h）：Wave Audio（48h）的子类——ST 382:2023 A.2 / Table A.3 / Table A.4（st382.txt 行 1234–1293），
/// Groups Register 登记名 AES3 PCM Descriptor（parent 0148，SMPTE 382M）。项 = Wave 的项 + AES3 专有项（3D.08 / 3D.0D / 3D.0F / 3D.10…，不解释）。
/// 3D.06 缺失时按 ST 382 §7.2.1（行 697–712）：解码器应按 04.02.02.01.01.00.00.00（AES31-2 位对齐的非压缩音频）处理——这是「非压缩」的依据，
/// 不是凭 AES3 推 PCM。mxf_avdesc1 首次实现。
let mxf_kind_aes3 : Int32 = 0x47

///|
/// MPEG Video Descriptor（51h）：CDCI Picture Essence（28h）的子类——Groups Register MPEGVideoDescriptor（parent 0128，KLV 06 53，
/// SMPTE 381M = ST 381-1:2005 前身；ST 381-2:2018 条目页 smpte.io/doc/st381-2）。项 = CDCI 的项 + 80.0x MPEG 专有项（不解释）。
/// 32.01 Picture Essence Coding 按标签登记表解释（样本：06.0E.2B.34.04.01.01.03.04.01.02.02.01.01.11.00 = MPEG-2 MP-ML Long GOP，
/// Labels Register MPEG2MPMLLongGOP，ISO 13818-2；mxf_avdesc1 的注释误写成 I-Frame 的 …10.00，此处改正）。
/// mxf_avdesc1 首次实现；mxf_mpeg_name1 起编码名只对登记表明确的 MPEG-2 视频叶项给 mpeg2video（见 mxf_is_mpeg2_video_label），其余仍留空。
let mxf_kind_mpeg_video : Int32 = 0x51

///|
let mxf_kind_data : Int32 = 0x43

///|
/// Table 17「Encoding Constraints」允许 13h（BER 项长）的四种：Filler 09、Package Marker 60、Application Plug-In 61、
/// Application Referenced Object 62；其余结构 Set 一律 53h only。
let mxf_kind_filler : Int32 = 0x09

///|
let mxf_kind_marker : Int32 = 0x60

///|
let mxf_kind_app_plugin : Int32 = 0x61

///|
let mxf_kind_app_ref : Int32 = 0x62

///|
/// 这个种类是否允许 13h 项长编码（Table 17）。
fn mxf_kind_allows_13h(kind : Int32) -> Bool {
  kind == mxf_kind_filler ||
  kind == mxf_kind_marker ||
  kind == mxf_kind_app_plugin ||
  kind == mxf_kind_app_ref
}

///|
priv struct MxfTrack {
  um : Bytes
  /// 所属 Package 的 Instance UID（引用键）
  mut pkg : Bytes
  /// 轨对象被两个可信包同时列入（归属冲突）：两个包都不出这条轨
  mut pkg_conflict : Bool
  id : Int32
  name : String?
  edit_num : Int64
  edit_den : Int64
  seq : Bytes?
  /// Origin（4B.02，Position，Int64 有符号；mxf_tc_header1）：没写 / 非 8 字节 → None。时间码轨零点 = 首组件起始 + N（B.17 注）。
  origin : Int64?
  /// TrackNumber（0x4804，4 字节）：没写 / 非 4 字节 → None（Material 包的轨通常写 0；源包的轨是本质元素键尾 4 字节）。
  /// 4 字节全 0 = 没有本质元素对应，按 None 处理（不扫本质）。
  track_number : Bytes?
}

///|
priv struct MxfSeq {
  um : Bytes
  mut duration : Int64?
  components : Array[Bytes]
  /// 02.01 Data Definition 原值（16 字节才算；mxf_tc_validate1）：时间码轨的序列应为 Timecode 标签（7246 行规则 2）
  data_def : Bytes?
}

///|
priv struct MxfClip {
  um : Bytes
  src_pkg : Bytes
  src_track : Int32
}

///|
/// Timecode Component（14h）的原始事实（mxf_tc_header1 首次私有解析，供后续接线；不进报告）：
/// · um = Instance UID；data_def = 02.01 原值（16 字节才算，否则 None）；duration = 02.02（Int64，8 字节才算）；
/// · start = 15.01 Start Timecode Position（Int64 有符号，8 字节才算）；base = 15.02 Rounded Timecode Base（UInt16，恰 2 字节且非 0 才算）；
/// · drop_raw = 15.03 原字节（恰 1 字节才算）；drop = 00 → false、其它 → true（行 985–988：解码器必须能解释 00–FF）；
/// · 归属（装配期按包 → 轨 → 序列 → 组件强引用回填）：pkg = 所属包 Instance UID；track = 所属轨下标（-1 = 未被任何可信包的轨引用 = 孤儿）；
///   seg_index / seg_count = 在所属序列组件表里的位置 / 总数（材料包恰 1 段；文件源包可多段，不把首段当整条）；
///   owner_conflict = 被第二条轨引用、或同一序列重复引用 → 不采信归属。
priv struct MxfTc {
  um : Bytes
  data_def : Bytes?
  duration : Int64?
  start : Int64?
  base : Int32?
  drop_raw : Int32?
  drop : Bool?
  mut pkg : Bytes
  mut track : Int32
  mut seg_index : Int32
  mut seg_count : Int32
  mut owner_conflict : Bool
}

///|
/// 时间码轨整轨校验的结果（mxf_tc_validate1；只进 layout，不进报告）：在所有引用冲突判完后，按包 → 轨 → 序列 → 组件
/// 判「这条轨的时间码是否完整可证」；只有 tc_good 里的轨才可供后续输出，坏段不拼出看似完整的轨。
/// 存法取最小：layout.tc_good = 完整可证的轨下标；layout.tc_bad = (轨下标, 首个失败码)；包 / 段数 / 原值都在 tracks / seqs / tcs 上。
/// · 材料包（36h）：3875 行——至多一条时间码轨、恰一段、Origin = 0（缺失或非零 → 不可证）；
/// · 文件源包（37h）：3932 行——可多段，按引用顺序；非零 Origin 与 Edit Rate 原样在轨上（不外推时间码、不拿首段替全轨）。
/// · 共同：序列与每个组件的 02.01 都是 Timecode 标签（7246 行规则 2）；每个组件都解析到 14h、归本轨（包 / 段号 / 段数一致）、
///   无冲突、无重复；start / base / drop / duration 齐全（drop 与原字节一致）；Edit Rate 合法；base = int_part(Edit Rate + 0.5)
///（B.17 Note 1；保守：不符即不可证）；组件时长非负、求和不溢出且 = 序列 Duration（缺失或不等 → 不可证）。
/// · 预算耗尽（未判完）→ 剩下的时间码轨一律记原因「预算」，不放行。

///|
/// 整轨校验原因码（首个失败即记；0 = 完整）
let mxf_tc_ok : Int32 = 0

///|
let mxf_tc_r_empty : Int32 = 1 // 组件表空

///|
let mxf_tc_r_ref : Int32 = 2 // 段引用未解析（缺失 / 非时间码 / 截断未登记）

///|
let mxf_tc_r_owner : Int32 = 3 // 归属冲突 / 被别轨先引 / 同段重复 / 包、段号、段数不一致

///|
let mxf_tc_r_seq_dd : Int32 = 4 // 序列 Data Definition 缺失或非 Timecode

///|
let mxf_tc_r_comp_dd : Int32 = 5 // 组件 Data Definition 缺失或非 Timecode

///|
let mxf_tc_r_field : Int32 = 6 // 组件必要字段缺失（start / base / drop 原字节 / 派生布尔 / duration）

///|
let mxf_tc_r_base : Int32 = 7 // Rounded Base 与 Edit Rate 不符（int_part(Edit Rate + 0.5)）

///|
let mxf_tc_r_edit : Int32 = 8 // Edit Rate 非法（含期望基数溢出）

///|
let mxf_tc_r_sum : Int32 = 9 // 组件时长为负 / 求和溢出 / 与序列 Duration 不符或缺失

///|
let mxf_tc_r_material : Int32 = 10 // 材料包规则：多条时间码轨 / 多段 / Origin 非 0 或缺失

///|
let mxf_tc_r_budget : Int32 = 11 // 预算耗尽，未判完

///|
priv struct MxfDesc {
  um : Bytes
  /// 归属的源包 Instance UID（按 SP 的 47.01 → 描述符 / Multiple Descriptor 的 3F.01 子描述）
  mut pkg : Bytes
  /// 已被两个不同源包引用过（归属冲突）：之后再被引用也不恢复
  mut owner_conflict : Bool
  kind : Int32
  /// Linked Track ID（30.06，UInt32）：None = 没写（可按规则归唯一轨）或写了但不合法（见 linked_bad）
  mut linked : Int32?
  /// 30.06 写了但不合法（短体 / 高位 / 两次不同值）：不等于缺失，不得触发唯一轨兜底
  linked_bad : Bool
  /// 本 Set 有项因 Primer 标签歧义失去映射：30.06 / 3D.06 等「可能写了但读不出」→ 按写了但不合法处理，不当缺失
  unmap : Bool
  container_duration : Int64?
  essence_ul : Bytes?
  codec_ul : Bytes?
  /// Picture Essence Coding（32.01，行 8747 / 10609）：图像压缩方案的 UL —— 视频的编码标识只认它
  picture_coding : Bytes?
  /// Sample Rate（30.01，行 8473 / G.2.2）：Stored Rectangles 的速率（场率或帧率），合法时两者都 > 0
  sample_num : Int64
  sample_den : Int64
  /// Sound Essence Coding（3D.06）原值：缺失按规范默认非压缩；非 16 字节按残缺处理（既不默认也不当合法 UL）
  sound_coding : Bytes?
  /// Frame Layout（32.0C，UInt8）：0 全帧 / 1 分离场 / 2 单场 / 3 混合场 / 4 分段帧
  frame_layout : Int32?
  stored_w : Int32?
  stored_h : Int32?
  sampled_w : Int32?
  sampled_h : Int32?
  display_w : Int32?
  display_h : Int32?
  channels : Int32?
  audio_num : Int64
  audio_den : Int64
  quant : Int32?
  /// Component Depth（33.01，G.2.26）：UInt32 有效位数 1..=64 → Some；0（Distinguished zero）/ 253 HALF / 254 fp32 / 255 fp64（浮点特殊值）/
  /// 超界 / 非 4 字节 / 重复冲突占位空串 → None（不把 253/254/255 报成位数）
  comp_depth : Int32?
  /// Horizontal Subsampling（33.02，G.2.27）：4 字节 UInt32 且非 0 → Some；缺失 / 非 4 字节 / 冲突 / 0 → None（水平无缺省，不臆测）
  h_sub : Int32?
  /// Vertical Subsampling（33.08，G.2.28）：真省略（无失映射）→ Some(1)（规范缺省 = 1）；4 字节 UInt32 且非 0 → Some；
  /// 有失映射（可能写了但读不出）→ None；非 4 字节 / 冲突 / 0 → None
  v_sub : Int32?
  /// Multiple Descriptor 的 3F.01 子描述引用
  subs : Array[Bytes]
}

///|

///|
priv struct MxfPackage {
  um : Bytes
  umid : Bytes?
  name : String?
  /// 0x36 素材包 / 0x37 源包
  kind : Int32
  tracks : Array[Bytes]
  /// 47.01 Descriptor（单条 StrongRef；可指向 Multiple Descriptor）
  desc_ref : Bytes?
}

///|
/// EssenceContainerData：Linked Package UID（27.01）指向承载本质的包（OP1a 里就是文件包）。
priv struct MxfEcd {
  /// Instance UID：ContentStorage 19.02 批里列的才是可信 ECD
  um : Bytes
  /// 27.01 Linked Package UID（PackageRef，32 字节，Req，行 6857–6863）：缺失 / 错长 / 冲突 → None
  linked_pkg : Bytes?
  /// 3F.07 BodySID（UInt32，Req，行 6868–6871）：0 = 本质容器在文件外（外部本质）；缺失 / 非 4 字节 / 冲突 → None
  body_sid : Int64?
  /// 必需项缺失 / 不合法 / 有项失映射 → 这个 ECD 的关联不可证
  bad : Bool
}

///|
/// 只保留会进报告或会被遍历求读取用的事实；诊断量只在影响报告时保留。
priv struct MxfLayout {
  /// Operational Pattern UL 符合 OP1a 掩码（Table 9 / 10 + ST 378 Table 2）
  mut op_is_1a : Bool
  /// 头分区包的 Operational Pattern UL 原值（16 字节；空 = 没读到），容器 profile 按它命名
  mut op_ul : Bytes
  /// Preface 的 Last Modified Date（8 字节 MXF 时间戳换 Unix 秒；-1 = 没读到 / 非法）
  mut modified_unix : Int64
  /// 本质容器的逐轨累计（mxf_essence.mbt）、走查是否完整走到文件尾、停因（空 = 完整）
  essence : Array[MxfEssence]
  mut essence_complete : Bool
  mut essence_stop : String
  /// 分区包总长（键 + 长度字段 + 值）
  mut pack_len : Int64
  /// 分区包声明的头元数据字节数（从 Primer 键首字节起）
  mut header_bytes : Int64
  primer : Map[Int32, Bytes]
  packages : Array[MxfPackage]
  tracks : Array[MxfTrack]
  seqs : Array[MxfSeq]
  clips : Array[MxfClip]
  /// 头内 Timecode Component（14h）原始事实（mxf_tc_header1）
  tcs : Array[MxfTc]
  /// 时间码轨整轨校验（mxf_tc_validate1）：完整可证的轨下标（可供后续输出）/ (轨下标, 首个失败码)
  tc_good : Array[Int32]
  tc_bad : Array[(Int32, Int32)]
  descs : Array[MxfDesc]
  ecds : Array[MxfEcd]
  /// 已登记 Instance UID 的哈希桶（16 字节 → Int64 哈希 → 桶里逐个比对）
  seen : Map[Int64, Array[Bytes]]
  /// Preface 的 Content Storage 引用（3B.03）与第一个 ContentStorage 的 Instance UID；两者对上才信 cs_pkgs
  mut cs_ref : Bytes?
  mut cs_um : Bytes?
  /// 第二个 Preface 的 3B.03 与第一个不同 / 第二个 ContentStorage 是另一个对象 → 包引用链不可证
  mut cs_conflict : Bool
  /// ContentStorage 的 Packages 批（19.01）：只有这里列出的包才是可证的包引用关系
  cs_pkgs : Array[Bytes]
  /// ContentStorage 的 EssenceContainerData 批（19.02，行 6830 / 10542）：只有这里列出的 ECD 才可信
  cs_ecds : Array[Bytes]
  /// 19.02 写了但批坏 / 项失映射 → 不能当「没有 ECD」放过筛选
  mut cs_ecds_bad : Bool
  /// Instance UID 重复（同一 UID 两个对象）→ 两个都不可引用：哈希桶
  ambiguous : Map[Int64, Array[Bytes]]
  /// Package UMID 被两个不同 Instance UID 的包共用 → 这个 UMID 不可引用（Clip / ECD 按它找不到唯一包）
  ambiguous_umid : Map[Int64, Array[Bytes]]
  /// Instance UID → 下标 的哈希索引（引用补全前建一次，避免同一大数组反复全扫描）
  idx_track : Map[Int64, Array[Int32]]
  idx_seq : Map[Int64, Array[Int32]]
  idx_clip : Map[Int64, Array[Int32]]
  idx_tc : Map[Int64, Array[Int32]]
  idx_desc : Map[Int64, Array[Int32]]
  idx_pkg_umid : Map[Int64, Array[Int32]]
  /// EssenceContainerData 按 Instance UID 的哈希索引（19.02 引用逐个查，不再对每个引用扫全部 ECD）
  idx_ecd : Map[Int64, Array[Int32]]
  mut indexed : Bool
  /// 引用补全与出轨累计步数（每次索引查找 / 每条 Clip 解析 +1），超 mxf_max_steps → capped 并停
  mut steps : Int64
  /// 分区包 / 头元数据被文件尾截断
  mut truncated : Bool
  /// 分区包不是头分区、键不完整、长度不足 88 或版本号 / 分区序号不符
  mut bad_pack : Bool
  /// BER 长度字段非法次数（不定长、字节数 0 / 超 8、8 字节超 Int64、截断）
  mut bad_ber : Int32
  /// 重复的 Instance UID / Primer 条目 / 重复元素 / 重复出轨数（保留第一个）
  mut dup_um : Int32
  /// 触上限（Set 数 / 项数 / Set 长度 / 头元数据窗口 / 分区包长度 / 引用步数）
  mut capped : Bool
  /// 项越界、批长度不合规、引用缺失 / 成环 / 冲突次数
  mut bad_order : Int32
}

///|
fn mxf_layout_default() -> MxfLayout {
  {
    op_is_1a: false,
    op_ul: b"",
    modified_unix: -1L,
    essence: [],
    essence_complete: false,
    essence_stop: "",
    pack_len: 0L,
    header_bytes: 0L,
    primer: Map([]),
    packages: [],
    tracks: [],
    seqs: [],
    clips: [],
    tcs: [],
    tc_good: [],
    tc_bad: [],
    descs: [],
    ecds: [],
    seen: Map([]),
    cs_ref: None,
    cs_um: None,
    cs_conflict: false,
    cs_pkgs: [],
    cs_ecds: [],
    cs_ecds_bad: false,
    ambiguous: Map([]),
    ambiguous_umid: Map([]),
    idx_track: Map([]),
    idx_seq: Map([]),
    idx_clip: Map([]),
    idx_tc: Map([]),
    idx_desc: Map([]),
    idx_pkg_umid: Map([]),
    idx_ecd: Map([]),
    indexed: false,
    steps: 0L,
    truncated: false,
    bad_pack: false,
    bad_ber: 0,
    dup_um: 0,
    capped: false,
    bad_order: 0,
  }
}

///|
/// 大端无符号整数（ST 377-1 6.4：KLV 里多字节值一律大端）。`at` 越界返回 -1。
fn mxf_be(b : Bytes, at~ : Int32, n~ : Int32) -> Int64 {
  if at < 0 || at.to_int64() + n.to_int64() > b.length().to_int64() {
    return -1L
  }
  let mut v = 0L
  for i in 0..<n {
    v = v * 256L + b[at + i].to_int64()
  }
  v
}

///|
/// BER 长度字段（ST 336 引 ISO/IEC 8825-1 §8.1.3.4 / §8.1.3.5；st336.txt 184–187）：
/// 短格式 1 字节 00–7F；长格式首字节 80|n，n ∈ 1..8，后 n 字节大端。
/// n = 0（不定长）、n > 8、字段截断、或值超过 Int64 → 不合法。返回 (长度, 字段字节数, 合法)。
fn mxf_ber(b : Bytes, at~ : Int32) -> (Int64, Int32, Bool) {
  if at < 0 || at >= b.length() {
    return (-1L, 0, false)
  }
  let first = b[at].to_int()
  if first < 0x80 {
    return (first.to_int64(), 1, true)
  }
  let n = first & 0x7F
  if n < 1 || n > 8 {
    return (-1L, 0, false)
  }
  if at.to_int64() + 1 + n.to_int64() > b.length().to_int64() {
    return (-1L, 0, false)
  }
  if n == 8 && b[at + 1].to_int() >= 0x80 {
    return (-1L, 0, false)
  }
  let mut v = 0L
  for i in 0..<n {
    let byte = b[at + 1 + i].to_int64()
    // 先比剩余量再加：v × 256 + byte 不能超过 Int64 最大值
    if v > (0x7FFFFFFFFFFFFFFFL - byte) / 256L {
      return (-1L, 0, false)
    }
    v = v * 256L + byte
  }
  (v, 1 + n, true)
}

///|
/// 16 字节 Instance UID 的哈希（两半异或），只用于分桶；桶内仍逐字节比对。
fn mxf_um_hash(um : Bytes) -> Int64 {
  let hi = mxf_be(um, at=0, n=8)
  let lo = mxf_be(um, at=8, n=8)
  hi ^ lo ^ um.length().to_int64()
}

///|
/// 登记 Instance UID；已存在返回 true（重复）。桶里逐字节比对，哈希只用来分桶；**桶内每次比较计步**，
/// 预算耗尽 → 返回 true（按重复丢掉这个 Set，解析循环见 capped 即停）。
/// 重复 = 同一个 Instance UID 两个对象（3C.0A 冲突 / 重复对象）→ 两个都不可引用：登记进 ambiguous，查找一律 -1。
fn mxf_seen(layout : MxfLayout, um : Bytes) -> Bool {
  let h = mxf_um_hash(um)
  match layout.seen.get(h) {
    None => {
      layout.seen[h] = [um]
      false
    }
    Some(bucket) => {
      let mut dup = false
      for u in bucket {
        if !mxf_step(layout~) {
          return true
        }
        if u == um {
          dup = true
        }
      }
      if dup {
        match layout.ambiguous.get(h) {
          None => layout.ambiguous[h] = [um]
          Some(ab) => ab.push(um)
        }
        true
      } else {
        bucket.push(um)
        false
      }
    }
  }
}

///|
/// 这个 Instance UID 是否重复过（两个对象）→ 不可引用。桶内每次比较计步，空桶一步。
fn mxf_is_ambiguous(layout : MxfLayout, um : Bytes) -> Bool {
  match layout.ambiguous.get(mxf_um_hash(um)) {
    None => {
      ignore(mxf_step(layout~))
      false
    }
    Some(bucket) => {
      let mut hit = false
      for u in bucket {
        if !mxf_step(layout~) {
          return u == um
        }
        if u == um {
          hit = true
        }
      }
      hit
    }
  }
}

///|
/// 已知元素的编号：按 UL 全 16 字节匹配；不认识返回 0。
fn mxf_prop_id(ul : Bytes?) -> Int32 {
  match ul {
    None => 0
    Some(u) =>
      if u == mxf_ul_instance {
        1
      } else if u == mxf_ul_content_storage {
        2
      } else if u == mxf_ul_cs_packages {
        3
      } else if u == mxf_ul_ecd_linked_pkg {
        5
      } else if u == mxf_ul_pkg_uid {
        7
      } else if u == mxf_ul_pkg_name {
        8
      } else if u == mxf_ul_pkg_tracks {
        9
      } else if u == mxf_ul_track_id {
        10
      } else if u == mxf_ul_track_name {
        11
      } else if u == mxf_ul_track_sequence {
        12
      } else if u == mxf_ul_edit_rate {
        14
      } else if u == mxf_ul_duration {
        17
      } else if u == mxf_ul_components {
        18
      } else if u == mxf_ul_src_package {
        19
      } else if u == mxf_ul_src_track {
        20
      } else if u == mxf_ul_linked_track {
        22
      } else if u == mxf_ul_container_duration {
        24
      } else if u == mxf_ul_essence_container {
        25
      } else if u == mxf_ul_codec {
        26
      } else if u == mxf_ul_stored_height {
        27
      } else if u == mxf_ul_stored_width {
        28
      } else if u == mxf_ul_sampled_height {
        29
      } else if u == mxf_ul_sampled_width {
        30
      } else if u == mxf_ul_display_height {
        31
      } else if u == mxf_ul_display_width {
        32
      } else if u == mxf_ul_quantization {
        33
      } else if u == mxf_ul_audio_rate {
        34
      } else if u == mxf_ul_channel_count {
        35
      } else if u == mxf_ul_pkg_descriptor {
        36
      } else if u == mxf_ul_sub_descriptors {
        37
      } else if u == mxf_ul_sound_coding {
        38
      } else if u == mxf_ul_frame_layout {
        39
      } else if u == mxf_ul_picture_coding {
        40
      } else if u == mxf_ul_sample_rate {
        23
      } else if u == mxf_ul_cs_ecds {
        41
      } else if u == mxf_ul_ecd_body_sid {
        70
      } else if u == mxf_ul_component_depth {
        42
      } else if u == mxf_ul_h_subsampling {
        43
      } else if u == mxf_ul_v_subsampling {
        44
      } else if u == mxf_ul_origin {
        45
      } else if u == mxf_ul_data_def {
        46
      } else if u == mxf_ul_tc_start {
        47
      } else if u == mxf_ul_tc_base {
        48
      } else if u == mxf_ul_tc_drop {
        49
      } else if u == mxf_ul_last_modified {
        50
      } else if u == mxf_ul_track_number {
        51
      } else {
        0
      }
  }
}

///|
/// 强引用数组 / 批（ST 377-1：Array 与 Batch 的头都是 8 字节 = 项数 UInt32 + 项长 UInt32，之后 n×项；
/// 例：E.1 Tracks 44.03 "Array of … 8+ 16n"（行 6974）、F.3 SubDescriptor UIDs 3F.01（行 8554））。
/// 严格按 8 + 16n 核：项长必须 16、值长必须恰好 8 + 16×项数（多出余字节 / 项数不足都不行）、项数不超上限；
/// 任何一条不符 → 整批不采信（不取前缀）：坏批 bad_order，超上限 capped。
fn mxf_ref_batch(v : Bytes, layout~ : MxfLayout) -> Array[Bytes] {
  let out : Array[Bytes] = []
  if v.length() < 8 {
    if v.length() > 0 {
      layout.bad_order = layout.bad_order + 1
    }
    return out
  }
  let count = mxf_be(v, at=0, n=4)
  let item_len = mxf_be(v, at=4, n=4)
  let want = 8L + 16L * count
  if item_len != 16L ||
    count < 0L ||
    count > 0x7FFFFFFFL ||
    want != v.length().to_int64() {
    layout.bad_order = layout.bad_order + 1
    return out
  }
  if count > mxf_max_batch.to_int64() {
    layout.capped = true
    return out
  }
  for i in 0..<count.to_int() {
    let base = 8 + i * 16
    out.push(v[base:base + 16].to_owned())
  }
  out
}

///|
/// UInt32（ST 377-1 Table 1）：必须恰好 4 字节、不超 Int32 正范围，否则 None（2 字节的 Channel Count 之类不算）。
fn mxf_opt_u32(v : Bytes?) -> Int32? {
  match v {
    None => None
    Some(b) =>
      if b.length() == 4 {
        let x = mxf_be(b, at=0, n=4)
        if x >= 0L && x <= 0x7FFFFFFFL {
          Some(x.to_int())
        } else {
          None
        }
      } else {
        None
      }
  }
}

///|
/// UInt8：必须恰好 1 字节。
fn mxf_opt_u8(v : Bytes?) -> Int32? {
  match v {
    None => None
    Some(b) => if b.length() == 1 { Some(b[0].to_int()) } else { None }
  }
}

///|
/// UInt32 全范围（0..2^32−1）→ Int64：必须恰好 4 字节（BodySID 这类用整段 UInt32 的项）。
fn mxf_opt_u32_wide(v : Bytes?) -> Int64? {
  match v {
    None => None
    Some(b) => if b.length() == 4 { Some(mxf_be(b, at=0, n=4)) } else { None }
  }
}

///|
/// Component Depth（33.01，UInt32，G.2.26）：1..=64 → 照报；0（Distinguished zero）、253（HALF）/ 254（IEEE 32 位浮点）/ 255（IEEE 64 位浮点）、
/// 其余超界、非 4 字节、冲突占位空串 → None。位深只报「有效位数」，浮点特殊值不是位数。
fn mxf_comp_depth(v : Bytes?) -> Int32? {
  match mxf_opt_u32(v) {
    None => None
    Some(x) => if x >= 1 && x <= 64 { Some(x) } else { None }
  }
}

///|
/// 子采样因子（UInt32）：非 0 才 Some；0 / 非 4 字节 / 冲突占位 → None。
fn mxf_sub_factor(v : Bytes?) -> Int32? {
  match mxf_opt_u32(v) {
    None => None
    Some(x) => if x >= 1 { Some(x) } else { None }
  }
}

///|
/// Vertical Subsampling（33.08，G.2.28「The default value shall be one (1)」）：只有在确系省略时才按缺省 1——
/// 本 Set 有任何项失映射（lost：Primer 无此标签 / 标签歧义）时，33.08 可能「写了但读不出」，缺省不可证 → None。
fn mxf_v_sub(v : Bytes?, lost~ : Bool) -> Int32? {
  match v {
    None => if lost { None } else { Some(1) }
    Some(_) => mxf_sub_factor(v)
  }
}

///|
/// 色度采样（G.2.27 表）：Horizontal × Vertical —— 1×1 → 4:4:4，2×1 → 4:2:2，2×2 → 4:2:0；4×1（4:1:1）当前枚举不可表达 → None；
/// 其它组合 / 任一未知 → None。不从编码名（32.01）或容器猜画面属性（G.2.25 的布局型编码 UL 另行登记，本函数不解释）。
fn mxf_chroma(h : Int32?, v : Int32?) -> ChromaFormat? {
  match (h, v) {
    (Some(1), Some(1)) => Some(ChromaFormat::Yuv444)
    (Some(2), Some(1)) => Some(ChromaFormat::Yuv422)
    (Some(2), Some(2)) => Some(ChromaFormat::Yuv420)
    _ => None
  }
}

///|
/// 8 字节 Position / Length 值。
fn mxf_opt_i64(v : Bytes?) -> Int64? {
  match v {
    None => None
    Some(b) => if b.length() == 8 { Some(mxf_be(b, at=0, n=8)) } else { None }
  }
}

///|
/// 8 字节有符号 Int64（Position 的负值，补码；mxf_be 只做无符号累加）：最高位为 1 → 减 2^63。
/// 0x8000000000000000 → Int64 最小值；0xFFFFFFFFFFFFFFFF → -1。
fn mxf_opt_i64_signed(v : Bytes?) -> Int64? {
  match v {
    None => None
    Some(b) =>
      if b.length() == 8 {
        let mut x = b[0].to_int64() & 0x7FL
        for i in 1..<8 {
          x = x * 256L + b[i].to_int64()
        }
        if b[0].to_int() >= 0x80 {
          Some(x - 0x8000000000000000L)
        } else {
          Some(x)
        }
      } else {
        None
      }
  }
}

///|
/// 2 字节 UInt16（恰 2 字节才算）。
fn mxf_opt_u16(v : Bytes?) -> Int32? {
  match v {
    None => None
    Some(b) =>
      if b.length() == 2 {
        Some(mxf_be(b, at=0, n=2).to_int())
      } else {
        None
      }
  }
}

///|
/// Rounded Timecode Base 的期望值 = int_part(Edit Rate + 0.5)（B.17 Note 1）= (2·num + den) / (2·den) 取整；
/// Edit Rate 非法 / 溢出 / 超 Int32 → None。
fn mxf_rounded_base(num : Int64, den : Int64) -> Int32? {
  if num <= 0L || den <= 0L || den > 0x3FFFFFFFFFFFFFFFL {
    return None
  }
  let two_den = 2L * den
  if num > (0x7FFFFFFFFFFFFFFFL - den) / 2L {
    return None
  }
  let two_num = 2L * num
  let want = (two_num + den) / two_den
  if want > 0x7FFFFFFFL {
    None
  } else {
    Some(want.to_int())
  }
}

///|
/// 有符号 Int32（大端 4 字节，补码）：0x80000000 → -2^31。
fn mxf_i32(b : Bytes, at~ : Int32) -> Int64 {
  let u = mxf_be(b, at~, n=4)
  if u >= 0x80000000L {
    u - 0x100000000L
  } else {
    u
  }
}

///|
/// 有理数（行 1135：**两个有符号 Int32**，分子 / 分母）：恰好 8 字节；按补码转回有符号后，分子分母都必须 > 0，
/// 否则 None（高位 = 负数、零、长度不是 8）。
fn mxf_opt_ratio(v : Bytes?) -> (Int64, Int64)? {
  match v {
    None => None
    Some(b) =>
      if b.length() == 8 {
        let num = mxf_i32(b, at=0)
        let den = mxf_i32(b, at=4)
        if num > 0L && den > 0L {
          Some((num, den))
        } else {
          None
        }
      } else {
        None
      }
  }
}

///|
/// 16 字节 UL / StrongRef 值。
fn mxf_opt_ul(v : Bytes?) -> Bytes? {
  match v {
    None => None
    Some(b) => if b.length() == 16 { Some(b) } else { None }
  }
}

///|
/// 4 字节 TrackNumber：长度恰 4 且非全 0 才有。
fn mxf_opt_track_number(v : Bytes?) -> Bytes? {
  match v {
    None => None
    Some(b) =>
      if b.length() != 4 {
        None
      } else if b[0] == 0 && b[1] == 0 && b[2] == 0 && b[3] == 0 {
        None
      } else {
        Some(b)
      }
  }
}

///|
/// 32 字节 UMID 值（Package UID / SourcePackageID / Linked Package UID）。
fn mxf_opt_umid(v : Bytes?) -> Bytes? {
  match v {
    None => None
    Some(b) => if b.length() == 32 { Some(b) } else { None }
  }
}

///|
/// UTF-16BE 串（ST 377-1 6.4：UTF-16 大端）；空值（含冲突占位）→ None。
fn mxf_opt_text(v : Bytes?) -> String? {
  match v {
    None => None
    Some(b) =>
      if b.length() == 0 {
        None
      } else {
        Some(id3_utf16(b, at=0, stop=b.length(), be=true))
      }
  }
}

///|
/// 把 Local Set 的项按 Primer 解析成（元素编号 → 值），Instance UID 单独返回。
/// 项长度：键字节 6 = 53h 时 2 字节、13h 时 BER（9.3，st377-1.txt 3215–3270）；同一元素重复出现保留第一个；
/// 每一步先比剩余量再切片。
/// 返回 (Instance UID, 是否有项因 Primer 标签歧义而失去映射)。不采信整个 Set 时返回 None：
/// · 同一 Set 里 3C.0A 写了两个不同值（AB / BA / ABA）→ 两个 UID 都登记为歧义（谁都不能被引用），不任选；
/// · 项流半截截断 / BER 坏 / 项数超上限 → 后半段可能藏着冲突，整个 Set 不采信（不留前半段）。
fn mxf_parse_items(
  key : Bytes,
  value : Bytes,
  layout : MxfLayout,
  props : Map[Int32, Bytes],
) -> (Bytes?, Bool) {
  let two_byte_len = key[5].to_int() == 0x53
  let ber_len = key[5].to_int() == 0x13
  if !(two_byte_len || ber_len) {
    return (None, false)
  }
  let mut um : Bytes? = None
  let mut um_conflict = false
  let mut lost = false
  let mut pos = 0
  let mut items = 0
  let n = value.length()
  while pos + 2 <= n {
    if items >= mxf_max_items {
      layout.capped = true
      return (None, lost)
    }
    items = items + 1
    let tag = mxf_be(value, at=pos, n=2)
    pos = pos + 2
    let mut len : Int64 = 0L
    if two_byte_len {
      if pos + 2 > n {
        layout.bad_order = layout.bad_order + 1
        return (None, lost)
      }
      len = mxf_be(value, at=pos, n=2)
      pos = pos + 2
    } else {
      let (l, hl, good) = mxf_ber(value, at=pos)
      if !good {
        layout.bad_ber = layout.bad_ber + 1
        return (None, lost)
      }
      len = l
      pos = pos + hl
    }
    if len < 0L || len > (n - pos).to_int64() {
      layout.bad_order = layout.bad_order + 1
      return (None, lost)
    }
    let item = value[pos:(pos.to_int64() + len).to_int()].to_owned()
    pos = (pos.to_int64() + len).to_int()
    let entry = layout.primer.get(tag.to_int())
    let pid = mxf_prop_id(entry)
    // 这一项失去映射的两种情况：Primer 里该标签歧义（占位空串）/ Primer 里根本没有这个标签。
    // ST 377-1 要求头元数据用到的本地标签都在 Primer 里定义：没映射 = 这一项可能就是 3D.06 / 30.06 之类，
    // 对描述符等于「写了但读不出」，不能当缺失；Primer 有映射、UL 不认识的（合法扩展）是 Some(16 字节)，不算。
    let lost_here = match entry {
      Some(e) => e.length() == 0
      None => true
    }
    if lost_here {
      // Primer 里这个标签歧义（同标签两个不同 UL）→ 这一项失去映射：对描述符等于「写了但读不出」，不能当缺失
      lost = true
    } else if pid == 1 {
      if item.length() == 16 {
        match um {
          None => um = Some(item)
          Some(first) =>
            if first != item {
              // 两个不同 Instance UID：都不可引用
              mxf_mark_ambiguous(layout, first)
              mxf_mark_ambiguous(layout, item)
              um_conflict = true
              layout.bad_order = layout.bad_order + 1
            } else {
              layout.dup_um = layout.dup_um + 1
            }
        }
      }
    } else if pid > 1 {
      match props.get(pid) {
        None => props[pid] = item
        Some(prev) =>
          // 同一元素重复出现：值相同 → 保留（记重复）；值不同 → 冲突，整项不采信（置空占位，之后再出现也不恢复）
          if prev.length() == 0 {
            layout.bad_order = layout.bad_order + 1
          } else if prev == item {
            layout.dup_um = layout.dup_um + 1
          } else {
            props[pid] = b""
            layout.bad_order = layout.bad_order + 1
          }
      }
    }
  }
  if um_conflict {
    (None, lost)
  } else {
    (um, lost)
  }
}

///|
/// 把 Instance UID 登记进歧义桶（重复过 / 同 Set 两个不同值）→ 查找一律 -1。
fn mxf_mark_ambiguous(layout : MxfLayout, um : Bytes) -> Unit {
  let h = mxf_um_hash(um)
  match layout.ambiguous.get(h) {
    None => layout.ambiguous[h] = [um]
    Some(bucket) => if !mxf_in_list(bucket, um, layout~) { bucket.push(um) }
  }
}

///|
/// 这个 Package UMID 是否被两个不同 Instance UID 的包共用 → 不可引用。
fn mxf_is_ambiguous_umid(layout : MxfLayout, umid : Bytes) -> Bool {
  match layout.ambiguous_umid.get(mxf_um_hash(umid)) {
    None => {
      ignore(mxf_step(layout~))
      false
    }
    Some(bucket) => {
      let mut hit = false
      for u in bucket {
        if !mxf_step(layout~) {
          return u == umid
        }
        if u == umid {
          hit = true
        }
      }
      hit
    }
  }
}

///|
/// Primer Pack（Table 13 / 14 / 15，st377-1.txt 3067–3160）：值 = 批（项数 4、项长 4 = 18、n×(本地标签 2 + UL 16)）。
/// 严格按 8 + 18n 核：项长 18、值长恰好 8 + 18×条目数（余字节 / 不足都不行）→ 否则整个 Primer 不采信（不取前缀）；
/// 条目数超上限 → capped 且整个不采信。
/// 同一标签重复：UL 相同 → 保留（记重复）；UL 不同 → 标签歧义，置空占位（查到它的项按暗元数据跳过）并记 bad_order。
fn mxf_parse_primer(value : Bytes, layout~ : MxfLayout) -> Unit {
  if value.length() < 8 {
    layout.bad_order = layout.bad_order + 1
    return
  }
  let count = mxf_be(value, at=0, n=4)
  let item_len = mxf_be(value, at=4, n=4)
  let want = 8L + 18L * count
  if item_len != 18L ||
    count < 0L ||
    count > 0x7FFFFFFFL ||
    want != value.length().to_int64() {
    layout.bad_order = layout.bad_order + 1
    return
  }
  if count > mxf_max_primer.to_int64() {
    layout.capped = true
    return
  }
  let n = count
  for i in 0..<n.to_int() {
    let base = 8 + i * 18
    let tag = mxf_be(value, at=base, n=2)
    let uid = value[base + 2:base + 18].to_owned()
    if tag < 0 || tag > 0xFFFFL {
      layout.bad_order = layout.bad_order + 1
    } else {
      match layout.primer.get(tag.to_int()) {
        None => layout.primer[tag.to_int()] = uid
        Some(prev) =>
          if prev.length() == 0 {
            layout.bad_order = layout.bad_order + 1
          } else if prev == uid {
            layout.dup_um = layout.dup_um + 1
          } else {
            layout.primer[tag.to_int()] = b""
            layout.bad_order = layout.bad_order + 1
          }
      }
    }
  }
}

///|
/// 一个结构 Set（Table 17 种类 = 键字节 15）。Instance UID 缺失 / 重复 / 同 Set 两个不同值 → 不采信（或不可引用）。
/// Preface 只取 Content Storage 引用（3B.03）；ContentStorage 只取 Instance UID 与 Packages 批（19.01）/ ECD 批（19.02）；
/// Identification / Locator / 不认识的种类只登记 Instance UID（暗元数据不解释）。
/// `lost` = 本 Set 有项因 Primer 标签歧义失去映射：描述符记 unmap（30.06 / 3D.06 不能当缺失）；ContentStorage 记 cs_ecds_bad（19.02 不能当「没有」）。
fn mxf_parse_set(key : Bytes, value : Bytes, layout : MxfLayout) -> Unit {
  let kind = key[14].to_int()
  let props : Map[Int32, Bytes] = Map([])
  let (um, lost) = mxf_parse_items(key, value, layout, props)
  let um = match um {
    Some(u) => u
    None => return
  }
  if mxf_seen(layout, um) {
    layout.dup_um = layout.dup_um + 1
    return
  }
  if kind == 0x2F {
    // Preface 的 3B.02 Last Modified Date：第一个 Preface 的 8 字节时间戳换 Unix 秒（全零 / 非法 / 不是 8 字节 → 留 -1）
    if layout.modified_unix < 0L {
      match props.get(50) {
        Some(v) => layout.modified_unix = mxf_timestamp_unix(v)
        None => ()
      }
    }
    // Preface：第二个 Preface 的 3B.03 与第一个相同 → 重复；不同 → 冲突（哪个都不可证）
    let this_ref = mxf_opt_ul(props.get(2))
    if layout.cs_ref is None {
      layout.cs_ref = this_ref
    } else if layout.cs_ref == this_ref {
      layout.dup_um = layout.dup_um + 1
    } else {
      layout.cs_conflict = true
      layout.bad_order = layout.bad_order + 1
    }
  } else if kind == 0x18 {
    // ContentStorage：第二个 ContentStorage（另一个 Instance UID）→ 冲突（两份 Packages 批都不可证）
    if layout.cs_um is None {
      layout.cs_um = Some(um)
      for p in mxf_ref_batch(props.get(3).unwrap_or(b""), layout~) {
        layout.cs_pkgs.push(p)
      }
      // 19.02（行 6830 / 10542）：写了但批坏 / 项失映射 → 不能当「没有 ECD」放过筛选，记 cs_ecds_bad
      match props.get(41) {
        None => if lost { layout.cs_ecds_bad = true }
        Some(v) => {
          let got = mxf_ref_batch(v, layout~)
          let empty_ok = v.length() == 8 &&
            mxf_be(v, at=0, n=4) == 0L &&
            mxf_be(v, at=4, n=4) == 16L
          if got.length() == 0 && !empty_ok {
            layout.cs_ecds_bad = true
          }
          for e in got {
            layout.cs_ecds.push(e)
          }
        }
      }
    } else {
      layout.cs_conflict = true
      layout.bad_order = layout.bad_order + 1
    }
  } else if kind == mxf_kind_ecd {
    // A.5（行 6857–6871）：27.01 Linked Package UID（32 字节）与 3F.07 BodySID（UInt32）都是 Req；
    // 缺失 / 错长 / 两次不同值（空占位）/ 本 Set 有项失映射 → bad = 关联不可证；BodySID 0 = 本质在文件外
    let linked = mxf_opt_umid(props.get(5))
    let body = mxf_opt_u32_wide(props.get(70))
    layout.ecds.push({
      um,
      linked_pkg: linked,
      body_sid: body,
      bad: linked is None || body is None || lost,
    })
  } else if kind == mxf_kind_mp || kind == mxf_kind_sp {
    let pkg : MxfPackage = {
      um,
      umid: mxf_opt_umid(props.get(7)),
      name: mxf_opt_text(props.get(8)),
      kind,
      tracks: [],
      desc_ref: mxf_opt_ul(props.get(36)),
    }
    for t in mxf_ref_batch(props.get(9).unwrap_or(b""), layout~) {
      pkg.tracks.push(t)
    }
    layout.packages.push(pkg)
  } else if kind == mxf_kind_track {
    let (edit_num, edit_den) = mxf_opt_ratio(props.get(14)).unwrap_or((0L, 0L))
    layout.tracks.push({
      um,
      pkg: b"",
      pkg_conflict: false,
      id: mxf_opt_u32(props.get(10)).unwrap_or(0),
      name: mxf_opt_text(props.get(11)),
      edit_num,
      edit_den,
      seq: mxf_opt_ul(props.get(12)),
      origin: mxf_opt_i64_signed(props.get(45)),
      track_number: mxf_opt_track_number(props.get(51)),
    })
  } else if kind == mxf_kind_seq {
    let s : MxfSeq = {
      um,
      duration: None,
      components: [],
      data_def: mxf_opt_ul(props.get(46)),
    }
    s.duration = mxf_opt_i64(props.get(17))
    for c in mxf_ref_batch(props.get(18).unwrap_or(b""), layout~) {
      s.components.push(c)
    }
    layout.seqs.push(s)
  } else if kind == mxf_kind_clip {
    layout.clips.push({
      um,
      src_pkg: mxf_opt_umid(props.get(19)).unwrap_or(b""),
      src_track: mxf_opt_u32(props.get(20)).unwrap_or(-1),
    })
  } else if kind == mxf_kind_tc {
    // Timecode Component（14h）：只记原始事实，归属在装配期按包 → 轨 → 序列 → 组件强引用回填
    // · 15.03 Drop Frame：恰 1 字节才算（00 = false、其它 = true，行 985–988；长度 ≠ 1 不猜）
    let drop_raw = match props.get(49) {
      Some(b) => if b.length() == 1 { Some(b[0].to_int()) } else { None }
      None => None
    }
    layout.tcs.push({
      um,
      data_def: mxf_opt_ul(props.get(46)),
      duration: mxf_opt_i64(props.get(17)),
      start: mxf_opt_i64_signed(props.get(47)),
      // 15.02 Rounded Timecode Base：UInt16 恰 2 字节且非 0（帧率不能是 0）
      base: match mxf_opt_u16(props.get(48)) {
        Some(x) => if x >= 1 { Some(x) } else { None }
        None => None
      },
      drop_raw,
      drop: match drop_raw {
        Some(r) => Some(r != 0)
        None => None
      },
      pkg: b"",
      track: -1,
      seg_index: -1,
      seg_count: 0,
      owner_conflict: false,
    })
  } else if kind == mxf_kind_file_desc ||
    kind == mxf_kind_picture ||
    kind == mxf_kind_cdci ||
    kind == mxf_kind_rgba ||
    kind == mxf_kind_sound ||
    kind == mxf_kind_wave ||
    kind == mxf_kind_aes3 ||
    kind == mxf_kind_mpeg_video ||
    kind == mxf_kind_data ||
    kind == mxf_kind_multi_desc {
    let (audio_num, audio_den) = mxf_opt_ratio(props.get(34)).unwrap_or(
      (0L, 0L),
    )
    // 30.06 Linked Track ID 三态：没写 → (None, false)；写了且是合法 UInt32（≤ Int32 最大）→ (Some, false)；
    // 写了但不合法（短体 / 高位 / 两次不同值 → 空占位）→ (None, true)
    let (linked, linked_bad) = match props.get(22) {
      None => (None, false)
      Some(b) =>
        match mxf_opt_u32(Some(b)) {
          Some(v) => (Some(v), false)
          None => (None, true)
        }
    }
    let (sample_num, sample_den) = mxf_opt_ratio(props.get(23)).unwrap_or(
      (0L, 0L),
    )
    let d : MxfDesc = {
      um,
      pkg: b"",
      owner_conflict: false,
      kind,
      linked,
      linked_bad,
      unmap: lost,
      container_duration: mxf_opt_i64(props.get(24)),
      essence_ul: mxf_opt_ul(props.get(25)),
      codec_ul: mxf_opt_ul(props.get(26)),
      picture_coding: mxf_opt_ul(props.get(40)),
      sample_num,
      sample_den,
      sound_coding: props.get(38),
      frame_layout: mxf_opt_u8(props.get(39)),
      stored_w: mxf_opt_u32(props.get(28)),
      stored_h: mxf_opt_u32(props.get(27)),
      sampled_w: mxf_opt_u32(props.get(30)),
      sampled_h: mxf_opt_u32(props.get(29)),
      display_w: mxf_opt_u32(props.get(32)),
      display_h: mxf_opt_u32(props.get(31)),
      channels: mxf_opt_u32(props.get(35)),
      audio_num,
      audio_den,
      quant: mxf_opt_u32(props.get(33)),
      comp_depth: mxf_comp_depth(props.get(42)),
      h_sub: mxf_sub_factor(props.get(43)),
      v_sub: mxf_v_sub(props.get(44), lost~),
      subs: [],
    }
    for s in mxf_ref_batch(props.get(37).unwrap_or(b""), layout~) {
      d.subs.push(s)
    }
    layout.descs.push(d)
  }
}

///|
/// Header Metadata 窗口（从 Primer 键首字节起，长度 = HeaderByteCount）：Primer Pack + 一串结构 Set（Table 16 / 17），
/// 按 KLV 逐条走；Fill Item 跳过。每个 KLV 先核字段再比剩余量；Set 数超上限 → capped 并停。
fn mxf_parse_meta(meta : Bytes, layout : MxfLayout) -> Unit {
  let n = meta.length()
  let mut pos = 0
  let mut sets = 0
  while pos < n {
    // 解析期计步（seen 桶比较）也可能耗尽预算 → 立即停，不继续解析
    if layout.capped {
      return
    }
    if n - pos < 17 {
      layout.truncated = true
      return
    }
    let key = meta[pos:pos + 16].to_owned()
    let (len, hl, ok) = mxf_ber(meta, at=pos + 16)
    if !ok {
      layout.bad_ber = layout.bad_ber + 1
      return
    }
    let val_at = (pos + 16 + hl).to_int64()
    if len > mxf_set_cap.to_int64() {
      layout.capped = true
      return
    }
    if val_at > n.to_int64() || len > n.to_int64() - val_at {
      layout.truncated = true
      return
    }
    if sets >= mxf_max_sets {
      layout.capped = true
      return
    }
    sets = sets + 1
    let value = meta[val_at.to_int():(val_at + len).to_int()].to_owned()
    if mxf_is_primer_key(key) {
      mxf_parse_primer(value, layout~)
    } else if mxf_is_set_key(key) {
      mxf_parse_set(key, value, layout)
    } else if mxf_is_forbidden_13h(key) {
      layout.bad_order = layout.bad_order + 1
    }
    pos = (val_at + len).to_int()
  }
}

///|
/// 结构 Set 键（Table 16，st377-1.txt 4181–4184；下标 = 字节号 − 1）：
/// `06 0E 2B 34 02 mm 01 vv 0D 01 01 01 01 01 <kind> 00`：
/// 字节 13（下标 12）= 01 Structure Kind、字节 14（下标 13）= 01 Set Kind (1)、字节 15（下标 14）= 种类、字节 16（下标 15）= 00；
/// 编码许可（Table 17）：字节 6 = 53h 任何种类都可；13h 只许 Filler 09 / Package Marker 60 / App Plug-In 61 / App Referenced 62。
fn mxf_is_set_key(key : Bytes) -> Bool {
  key.length() == 16 &&
  key[0].to_int() == 0x06 &&
  key[1].to_int() == 0x0E &&
  key[2].to_int() == 0x2B &&
  key[3].to_int() == 0x34 &&
  key[4].to_int() == 0x02 &&
  key[6].to_int() == 0x01 &&
  key[8].to_int() == 0x0D &&
  key[9].to_int() == 0x01 &&
  key[10].to_int() == 0x01 &&
  key[11].to_int() == 0x01 &&
  key[12].to_int() == 0x01 &&
  key[13].to_int() == 0x01 &&
  key[15].to_int() == 0x00 &&
  (
    key[5].to_int() == 0x53 ||
    (key[5].to_int() == 0x13 && mxf_kind_allows_13h(key[14].to_int()))
  )
}

///|
/// 其余固定字节都对、但 13h 用在不许可的种类上（例如 Source Package）：按不合规记，不解释。
fn mxf_is_forbidden_13h(key : Bytes) -> Bool {
  key.length() == 16 &&
  key[0].to_int() == 0x06 &&
  key[1].to_int() == 0x0E &&
  key[2].to_int() == 0x2B &&
  key[3].to_int() == 0x34 &&
  key[4].to_int() == 0x02 &&
  key[5].to_int() == 0x13 &&
  key[6].to_int() == 0x01 &&
  key[8].to_int() == 0x0D &&
  key[9].to_int() == 0x01 &&
  key[10].to_int() == 0x01 &&
  key[11].to_int() == 0x01 &&
  key[12].to_int() == 0x01 &&
  key[13].to_int() == 0x01 &&
  key[15].to_int() == 0x00 &&
  !mxf_kind_allows_13h(key[14].to_int())
}

///|
/// Partition Pack 完整固定键（Table 4 / 6）：`06 0E 2B 34 02 05 01 vv 0D 01 02 01 01 02 ss 00`，ss ∈ 01–04。
fn mxf_is_header_partition_key(key : Bytes) -> Bool {
  key.length() == 16 &&
  key[0].to_int() == 0x06 &&
  key[1].to_int() == 0x0E &&
  key[2].to_int() == 0x2B &&
  key[3].to_int() == 0x34 &&
  key[4].to_int() == 0x02 &&
  key[5].to_int() == 0x05 &&
  key[6].to_int() == 0x01 &&
  key[8].to_int() == 0x0D &&
  key[9].to_int() == 0x01 &&
  key[10].to_int() == 0x02 &&
  key[11].to_int() == 0x01 &&
  key[12].to_int() == 0x01 &&
  key[13].to_int() == 0x02 &&
  key[14].to_int() >= 0x01 &&
  key[14].to_int() <= 0x04 &&
  key[15].to_int() == 0x00
}

///|
/// KLV Fill Item 键（6.3.3，st377-1.txt 1887–1896）：`06 0E 2B 34 01 01 01 vv 03 01 02 10 01 00 00 00`，
/// 只有字节 8（版本：RP 210 写 02、早期编码器写 01）可不同，解码器须忽略。
fn mxf_is_fill_key(key : Bytes) -> Bool {
  key.length() == 16 &&
  key[0].to_int() == 0x06 &&
  key[1].to_int() == 0x0E &&
  key[2].to_int() == 0x2B &&
  key[3].to_int() == 0x34 &&
  key[4].to_int() == 0x01 &&
  key[5].to_int() == 0x01 &&
  key[6].to_int() == 0x01 &&
  key[8].to_int() == 0x03 &&
  key[9].to_int() == 0x01 &&
  key[10].to_int() == 0x02 &&
  key[11].to_int() == 0x10 &&
  key[12].to_int() == 0x01 &&
  key[13].to_int() == 0x00 &&
  key[14].to_int() == 0x00 &&
  key[15].to_int() == 0x00
}

///|
/// Primer Pack 键（Table 13）：`06 0E 2B 34 02 05 01 vv 0D 01 02 01 01 05 01 00`。
fn mxf_is_primer_key(key : Bytes) -> Bool {
  key.length() == 16 &&
  key[0].to_int() == 0x06 &&
  key[1].to_int() == 0x0E &&
  key[2].to_int() == 0x2B &&
  key[3].to_int() == 0x34 &&
  key[4].to_int() == 0x02 &&
  key[5].to_int() == 0x05 &&
  key[6].to_int() == 0x01 &&
  key[8].to_int() == 0x0D &&
  key[9].to_int() == 0x01 &&
  key[10].to_int() == 0x02 &&
  key[11].to_int() == 0x01 &&
  key[12].to_int() == 0x01 &&
  key[13].to_int() == 0x05 &&
  key[14].to_int() == 0x01 &&
  key[15].to_int() == 0x00
}

///|
/// OP1a 掩码（ST 377-1 Table 9 / 10 + ST 378 Table 2）：字节 1–7 = 06 0E 2B 34 04 01 01、8 任意、9–12 = 0D 01 02 01、
/// 13 = 01（单项）、14 = 01（单包）、15 高半字节 0 且 bit0 = 1、16 = 00。
fn mxf_is_op1a(ul : Bytes) -> Bool {
  ul.length() == 16 &&
  ul[0].to_int() == 0x06 &&
  ul[1].to_int() == 0x0E &&
  ul[2].to_int() == 0x2B &&
  ul[3].to_int() == 0x34 &&
  ul[4].to_int() == 0x04 &&
  ul[5].to_int() == 0x01 &&
  ul[6].to_int() == 0x01 &&
  ul[8].to_int() == 0x0D &&
  ul[9].to_int() == 0x01 &&
  ul[10].to_int() == 0x02 &&
  ul[11].to_int() == 0x01 &&
  ul[12].to_int() == 0x01 &&
  ul[13].to_int() == 0x01 &&
  (ul[14].to_int() & 0xF0) == 0x00 &&
  (ul[14].to_int() & 0x01) == 0x01 &&
  ul[15].to_int() == 0x00
}

///|
/// 容器 profile：头分区包的 Operational Pattern UL（ST 378 Table 1 的字节 13–15 = 项类型 / 包类型 / 轨类型）。
/// 01 01 01 与 01 01 09（后者的 bit3 置位 = 允许流式写入的同一模式）都是 OP-1a；其余模式（1b / 2a / 2b / 3a / 3b / OP-Atom）本地无样本核实 → None。
fn mxf_op_name(ul : Bytes) -> String? {
  if ul.length() != 16 ||
    ul[0].to_int() != 0x06 ||
    ul[1].to_int() != 0x0E ||
    ul[2].to_int() != 0x2B ||
    ul[3].to_int() != 0x34 ||
    ul[4].to_int() != 0x04 ||
    ul[12].to_int() != 0x01 ||
    ul[13].to_int() != 0x01 {
    return None
  }
  match ul[14].to_int() {
    0x01 => Some("OP-1a")
    0x09 => Some("OP-1a")
    _ => None
  }
}

///|
/// MXF 时间戳（ST 377-1:2019 8.3：year u16、month、day、hour、minute、second、qmsec 各 1 字节）→ Unix 秒；
/// 不是 8 字节、年月日时分秒任一非法、全零 → -1。按公历纯整数换算（days_from_civil），2000–2099 之外同样成立。
fn mxf_timestamp_unix(v : Bytes) -> Int64 {
  if v.length() != 8 {
    return -1L
  }
  let year = (v[0].to_int64() << 8) | v[1].to_int64()
  let month = v[2].to_int64()
  let day = v[3].to_int64()
  let hour = v[4].to_int64()
  let minute = v[5].to_int64()
  let second = v[6].to_int64()
  if year == 0L {
    return -1L
  }
  if month < 1L ||
    month > 12L ||
    day < 1L ||
    day > 31L ||
    hour > 23L ||
    minute > 59L ||
    second > 61L {
    return -1L
  }
  // days_from_civil（Howard Hinnant）
  let y = if month <= 2L { year - 1L } else { year }
  let era = (if y >= 0L { y } else { y - 399L }) / 400L
  let yoe = y - era * 400L
  let mp = if month > 2L { month - 3L } else { month + 9L }
  let doy = (153L * mp + 2L) / 5L + day - 1L
  let doe = yoe * 365L + yoe / 4L - yoe / 100L + doy
  let days = era * 146097L + doe - 719468L
  days * 86400L + hour * 3600L + minute * 60L + second
}

///|
/// Partition Pack 值（Table 5，st377-1.txt 2317–2440；偏移从值首字节 0 起算）：
/// Major(2)@0、Minor(2)@2、KAGSize(4)@4、ThisPartition(8)@8、PreviousPartition(8)@16、FooterPartition(8)@24、
/// HeaderByteCount(8)@32、IndexByteCount(8)@40、IndexSID(4)@48、BodyOffset(8)@52、BodySID(4)@60、OperationalPattern(16)@64、
/// EssenceContainers 批：项数(4)@80、项长(4)@84 = 16、首项@88，值总长 88 + 16n。
/// 头分区（7.2）：This / Previous 应为 0，HeaderByteCount 应正确且非零；Footer 可非 0、IndexByteCount 可为 0。
/// 返回 false = 分区包不合规（bad_pack）。
fn mxf_parse_partition(
  pack : Bytes,
  len~ : Int64,
  want~ : Int64,
  head_len~ : Int64,
  layout~ : MxfLayout,
) -> Bool {
  layout.pack_len = 16L + head_len + len
  let major = mxf_be(pack, at=0, n=2)
  let this_part = mxf_be(pack, at=8, n=8)
  let prev_part = mxf_be(pack, at=16, n=8)
  layout.header_bytes = mxf_be(pack, at=32, n=8)
  let op = pack[64:80].to_owned()
  layout.op_is_1a = mxf_is_op1a(op)
  if layout.op_ul.length() != 16 {
    layout.op_ul = op
  }
  if major != 1L ||
    this_part != 0L ||
    prev_part != 0L ||
    layout.header_bytes < 17L {
    // HeaderByteCount 连一个 KLV 头（16 键 + 至少 1 长度字节）都放不下 → 头元数据不可信
    layout.bad_pack = true
    return false
  }
  // 本质容器批：项数 @80、项长 @84 = 16、首项 @88，值总长 88 + 16n（Table 5；88 已含 8 字节批头）。
  // 批不合规 → 分区包其余地址不可信，停止。
  let count = mxf_be(pack, at=80, n=4)
  let item_len = mxf_be(pack, at=84, n=4)
  if item_len != 16L ||
    count < 0L ||
    len != mxf_pack_fixed + 16L * count ||
    want < mxf_pack_fixed + 8L ||
    want != pack.length().to_int64() {
    layout.bad_order = layout.bad_order + 1
    layout.bad_pack = true
    return false
  }
  true
}

///|
/// 只读一个 KLV 头：先 17 字节（键 + 长度首字节），长格式再按字节数 n 补读（最多到 25 字节），不碰值。
async fn mxf_read_head(
  r : &Reader,
  head : Bytes,
  at : Int64,
  budget : ProbeBudget,
) -> Bytes raise ReaderError {
  let first = mp3_read(r, head, at, 17, budget)
  if first.length() < 17 {
    return first
  }
  let b0 = first[16].to_int()
  if b0 < 0x80 {
    return first
  }
  let n = b0 & 0x7F
  if n < 1 || n > 8 {
    return first
  }
  let more = mp3_read(r, head, at + 17L, n, budget)
  first + more
}

///|
/// 分区包头决策（同步，供白盒测）：返回 (值长度, 长度字段字节数)；停 = (-1, 0)，原因已标在 layout 上：
/// 头短读 / BER 非法 / 键不是头分区或长度 < 88 / 声明长度超文件剩余（先核再加）/ 超上限（后续地址不可信）。
fn mxf_pack_step(
  raw : Bytes,
  size~ : Int64,
  layout~ : MxfLayout,
) -> (Int64, Int32) {
  if raw.length() < 17 {
    layout.truncated = true
    return (-1L, 0)
  }
  let key = raw[0:16].to_owned()
  let (len, hl, ok) = mxf_ber(raw, at=16)
  if !ok {
    layout.bad_ber = layout.bad_ber + 1
    return (-1L, 0)
  }
  if !mxf_is_header_partition_key(key) || len < mxf_pack_fixed {
    layout.bad_pack = true
    return (-1L, 0)
  }
  let rest = size - (16 + hl).to_int64()
  if len > rest {
    layout.truncated = true
    return (-1L, 0)
  }
  if len > mxf_pack_value_cap.to_int64() {
    // 本质容器批超上限：批之后的地址不可信
    layout.capped = true
    layout.bad_pack = true
    return (-1L, 0)
  }
  (len, hl)
}

///|
/// 分区包后 Fill 跳步（同步，供白盒测）：`kh` 是 `pos` 处的 KLV 头。返回 (新 pos, 是不是 Fill)；
/// 停 = (-1, false)：头短读 / BER 非法 / Fill 声明长度超出文件（Fill 的值一个字节都不读，只按声明跳）。
fn mxf_fill_step(
  kh : Bytes,
  pos~ : Int64,
  size~ : Int64,
  layout~ : MxfLayout,
) -> (Int64, Bool) {
  if kh.length() < 17 {
    layout.truncated = true
    return (-1L, false)
  }
  let (flen, fhl, fok) = mxf_ber(kh, at=16)
  if !fok {
    layout.bad_ber = layout.bad_ber + 1
    return (-1L, false)
  }
  if !mxf_is_fill_key(kh[0:16].to_owned()) {
    return (pos, false)
  }
  let fill_head = 16L + fhl.to_int64()
  if flen > size - (pos + fill_head) {
    layout.truncated = true
    return (-1L, false)
  }
  (pos + fill_head + flen, true)
}

///|
/// 头元数据窗口（同步，供白盒测）：从 Primer 键首字节起按 HeaderByteCount 圈定；超上限 → capped 并按上限读，
/// 超文件尾 → truncated 并只读到文件尾。返回要读的字节数。
fn mxf_meta_window(pos~ : Int64, size~ : Int64, layout~ : MxfLayout) -> Int32 {
  let mut want = if layout.header_bytes > mxf_header_meta_cap.to_int64() {
    layout.capped = true
    mxf_header_meta_cap.to_int64()
  } else {
    layout.header_bytes
  }
  let avail = size - pos
  if want > avail {
    layout.truncated = true
    want = avail
  }
  if want < 0L {
    want = 0L
  }
  want.to_int()
}

///|
/// MXF 遍历：文件头 = Header Partition Pack（7.2），其 HeaderByteCount 从 Primer 键首字节起算（行 2436）；
/// 分区包与 Primer 之间先有界地跳过 Fill Item（只读 KLV 头，不读 Fill 的值），再只读 HeaderByteCount 圈出的窗口。
/// 每一步都只读 KLV 头（17–25 字节）再按声明的长度取值，不预读后面的字节；决策在 mxf_pack_step / mxf_fill_step /
/// mxf_meta_window（同步可测），这里只负责发读取。I/O 错误原样抛出。解析交给同步函数。
async fn mxf_walk(
  r : &Reader,
  size : Int64,
  head : Bytes,
  layout : MxfLayout,
  budget : ProbeBudget,
) -> Unit raise ReaderError {
  let raw = mxf_read_head(r, head, 0L, budget)
  let (len, hl) = mxf_pack_step(raw, size~, layout~)
  if len < 0L {
    return
  }
  let pack = mp3_read(r, head, (16 + hl).to_int64(), len.to_int(), budget)
  if pack.length().to_int64() < mxf_pack_fixed {
    layout.truncated = true
    return
  }
  if !mxf_parse_partition(pack, len~, want=len, head_len=hl.to_int64(), layout~) {
    return
  }
  // 分区包与 Primer 之间：先只读 16 字节键判断是不是 Fill；是 Fill 才读它的长度字段跳过（值一个字节不读）；
  // 非 Fill 不再重读。Fill 个数有界。
  let mut pos = layout.pack_len
  let mut fills = 0
  let mut key16 : Bytes = b""
  let mut scanning = true
  while scanning {
    if size - pos < 16L {
      layout.truncated = true
      return
    }
    key16 = mp3_read(r, head, pos, 16, budget)
    if key16.length() < 16 {
      layout.truncated = true
      return
    }
    if mxf_is_fill_key(key16) {
      if fills >= mxf_max_fills {
        layout.capped = true
        return
      }
      let kh = mxf_read_head(r, head, pos, budget)
      let (next, _) = mxf_fill_step(kh, pos~, size~, layout~)
      if next < 0L {
        return
      }
      pos = next
      fills = fills + 1
    } else {
      scanning = false
    }
  }
  // 非 Fill（应是 Primer）：长度字段只按 HeaderByteCount 限量读，续字节越出窗口的一个字节都不读
  let limit = mxf_primer_head_limit(layout~)
  if limit <= 16 {
    return
  }
  let lenbytes = mp3_read(r, head, pos + 16L, limit - 16, budget)
  let (_, _, ok) = mxf_primer_head_step(key16 + lenbytes, layout~)
  if !ok {
    return
  }
  // 只读 HeaderByteCount 圈出的窗口（Primer 键首字节起），不借后面的字节
  let want_meta = mxf_meta_window(pos~, size~, layout~)
  let meta = probe_read_window(r, pos, want_meta, budget)
  if meta.length().to_int64() < want_meta.to_int64() {
    layout.truncated = true
  }
  mxf_parse_meta(meta, layout)
  // 本质容器（mxf_essence.mbt）：源包的轨写了 TrackNumber 才按 KLV 头走查累计载荷事实（头分区已读过的元数据按声明跳过）
  if !layout.capped &&
    !layout.truncated &&
    !layout.bad_pack &&
    mxf_wants_essence(layout) {
    mxf_essence_scan(r, size, head, layout, budget)
  }
}

///|
/// Primer 头允许读多少字节（同步，供白盒测）：HeaderByteCount 从 Primer 键首字节起算，键 16 字节 +
/// 长度字段最多再 min(9, HeaderByteCount − 16)；HeaderByteCount < 16 → 连键都放不下 → bad_pack，返回 0。
fn mxf_primer_head_limit(layout~ : MxfLayout) -> Int32 {
  if layout.header_bytes < 16L {
    layout.bad_pack = true
    return 0
  }
  let extra = layout.header_bytes - 16L
  if extra > 9L {
    25
  } else {
    (16L + extra).to_int()
  }
}

///|
/// Primer 头决策（同步，供白盒测）：`kh` = 在 Primer 位置按 mxf_primer_head_limit 限量读到的字节。
/// 返回 (值长度, 长度字段字节数, 合法)；停 = (-1, 0, false)：短读 / 长度字段被 HeaderByteCount 截掉 → truncated；
/// 键不是 Primer → bad_order；长度首字节本身非法（不定长、字节数超 8）→ bad_ber。
fn mxf_primer_head_step(
  kh : Bytes,
  layout~ : MxfLayout,
) -> (Int64, Int32, Bool) {
  if kh.length() < 16 {
    layout.truncated = true
    return (-1L, 0, false)
  }
  if !mxf_is_primer_key(kh[0:16].to_owned()) {
    // 头元数据不以 Primer 开头：无法解析本地标签，按不合规处理
    layout.bad_order = layout.bad_order + 1
    return (-1L, 0, false)
  }
  if kh.length() < 17 {
    layout.truncated = true
    return (-1L, 0, false)
  }
  let b0 = kh[16].to_int()
  if b0 == 0x80 || (b0 >= 0x81 && (b0 & 0x7F) > 8) {
    layout.bad_ber = layout.bad_ber + 1
    return (-1L, 0, false)
  }
  let (len, hl, ok) = mxf_ber(kh, at=16)
  if !ok {
    // 首字节合法但窗口里续字节不够：长度字段被 HeaderByteCount 截断
    layout.truncated = true
    return (-1L, 0, false)
  }
  (len, hl, true)
}

///|
/// 引用补全前建一次索引（Instance UID 哈希 → 下标桶；桶内逐字节比对），之后所有查找都走索引，不再对同一数组反复全扫描。
fn mxf_index(layout : MxfLayout) -> Unit {
  if layout.indexed {
    return
  }
  // 建索引也计总工作量：每个元素入桶 1 步、包 UMID 同桶比较每条 1 步；预算耗尽立即返回（indexed 保持 false，
  // 调用方见 capped → 空报告），不继续建
  for i in 0..<layout.tracks.length() {
    if !mxf_step(layout~) {
      return
    }
    let h = mxf_um_hash(layout.tracks[i].um)
    match layout.idx_track.get(h) {
      None => layout.idx_track[h] = [i.to_int()]
      Some(b) => b.push(i.to_int())
    }
  }
  for i in 0..<layout.seqs.length() {
    if !mxf_step(layout~) {
      return
    }
    let h = mxf_um_hash(layout.seqs[i].um)
    match layout.idx_seq.get(h) {
      None => layout.idx_seq[h] = [i.to_int()]
      Some(b) => b.push(i.to_int())
    }
  }
  for i in 0..<layout.clips.length() {
    if !mxf_step(layout~) {
      return
    }
    let h = mxf_um_hash(layout.clips[i].um)
    match layout.idx_clip.get(h) {
      None => layout.idx_clip[h] = [i.to_int()]
      Some(b) => b.push(i.to_int())
    }
  }
  for i in 0..<layout.tcs.length() {
    if !mxf_step(layout~) {
      return
    }
    let h = mxf_um_hash(layout.tcs[i].um)
    match layout.idx_tc.get(h) {
      None => layout.idx_tc[h] = [i.to_int()]
      Some(b) => b.push(i.to_int())
    }
  }
  for i in 0..<layout.descs.length() {
    if !mxf_step(layout~) {
      return
    }
    let h = mxf_um_hash(layout.descs[i].um)
    match layout.idx_desc.get(h) {
      None => layout.idx_desc[h] = [i.to_int()]
      Some(b) => b.push(i.to_int())
    }
  }
  for i in 0..<layout.packages.length() {
    if !mxf_step(layout~) {
      return
    }
    match layout.packages[i].umid {
      Some(u) => {
        let hu = mxf_um_hash(u)
        match layout.idx_pkg_umid.get(hu) {
          None => layout.idx_pkg_umid[hu] = [i.to_int()]
          Some(b) => {
            // 同一个 Package UMID（逐字节相同）出现在两个不同 Instance UID 的包上 → 这个 UMID 不可引用；
            // 只是同哈希桶、UMID 不同 → 不算（哈希只分桶，桶内逐字节比对）。同桶比较每条计步。
            let mut other = false
            for j in b {
              if !mxf_step(layout~) {
                return
              }
              let q = layout.packages[j.to_int()]
              if q.um != layout.packages[i].um {
                match q.umid {
                  Some(qu) => if qu == u { other = true }
                  None => ()
                }
              }
            }
            if other {
              match layout.ambiguous_umid.get(hu) {
                None => layout.ambiguous_umid[hu] = [u]
                Some(ab) => if !mxf_in_list(ab, u, layout~) { ab.push(u) }
              }
            }
            b.push(i.to_int())
          }
        }
      }
      None => ()
    }
  }
  for i in 0..<layout.ecds.length() {
    if !mxf_step(layout~) {
      return
    }
    let h = mxf_um_hash(layout.ecds[i].um)
    match layout.idx_ecd.get(h) {
      None => layout.idx_ecd[h] = [i.to_int()]
      Some(b) => b.push(i.to_int())
    }
  }
  layout.indexed = true
}

///|
/// 一步：超出总步数闸 → capped；返回 false 表示该停了。每次索引查找、桶内每次比较、每条 Clip 解析都算一步。
fn mxf_step(layout~ : MxfLayout) -> Bool {
  layout.steps = layout.steps + 1
  if layout.steps > mxf_max_steps {
    layout.capped = true
    false
  } else {
    true
  }
}

///|
/// 按 UMID（Package UID，32 字节）在索引桶里找包下标（第一个匹配）；找不到 / 被两个包共用（不可引用）/ Instance UID 重复过的包 /
/// 步数耗尽 → -1。空桶也算一步。
fn mxf_find_pkg_umid(layout : MxfLayout, umid : Bytes) -> Int32 {
  if umid.length() != 32 {
    return -1
  }
  if mxf_is_ambiguous_umid(layout, umid) {
    return -1
  }
  let mut found = -1
  match layout.idx_pkg_umid.get(mxf_um_hash(umid)) {
    None => ignore(mxf_step(layout~))
    Some(bucket) =>
      for i in bucket {
        if !mxf_step(layout~) {
          return -1
        }
        if found < 0 {
          let p = layout.packages[i.to_int()]
          match p.umid {
            Some(u) =>
              if u == umid && !mxf_is_ambiguous(layout, p.um) {
                found = i
              }
            None => ()
          }
        }
      }
  }
  found
}

///|
fn mxf_find_track(layout : MxfLayout, um : Bytes) -> Int32 {
  if mxf_is_ambiguous(layout, um) {
    return -1
  }
  let mut found = -1
  match layout.idx_track.get(mxf_um_hash(um)) {
    None => ignore(mxf_step(layout~))
    Some(bucket) =>
      for i in bucket {
        if !mxf_step(layout~) {
          return -1
        }
        if found < 0 && layout.tracks[i.to_int()].um == um {
          found = i
        }
      }
  }
  found
}

///|
fn mxf_find_seq(layout : MxfLayout, um : Bytes?) -> Int32 {
  match um {
    None => -1
    Some(u) => {
      if mxf_is_ambiguous(layout, u) {
        return -1
      }
      let mut found = -1
      match layout.idx_seq.get(mxf_um_hash(u)) {
        None => ignore(mxf_step(layout~))
        Some(bucket) =>
          for i in bucket {
            if !mxf_step(layout~) {
              return -1
            }
            if found < 0 && layout.seqs[i.to_int()].um == u {
              found = i
            }
          }
      }
      found
    }
  }
}

///|
fn mxf_find_clip(layout : MxfLayout, um : Bytes) -> Int32 {
  if mxf_is_ambiguous(layout, um) {
    return -1
  }
  let mut found = -1
  match layout.idx_clip.get(mxf_um_hash(um)) {
    None => ignore(mxf_step(layout~))
    Some(bucket) =>
      for i in bucket {
        if !mxf_step(layout~) {
          return -1
        }
        if found < 0 && layout.clips[i.to_int()].um == um {
          found = i
        }
      }
  }
  found
}

///|
/// 按 Instance UID 找 Timecode Component 下标（线性同桶比对，每比一个算一步；Instance UID 重复过的不可引用）。
fn mxf_find_tc(layout : MxfLayout, um : Bytes) -> Int32 {
  if mxf_is_ambiguous(layout, um) {
    return -1
  }
  let mut found = -1
  match layout.idx_tc.get(mxf_um_hash(um)) {
    None => ignore(mxf_step(layout~))
    Some(bucket) =>
      for i in bucket {
        if !mxf_step(layout~) {
          return -1
        }
        if found < 0 && layout.tcs[i.to_int()].um == um {
          found = i
        }
      }
  }
  found
}

///|
fn mxf_find_desc(layout : MxfLayout, um : Bytes) -> Int32 {
  if mxf_is_ambiguous(layout, um) {
    return -1
  }
  let mut found = -1
  match layout.idx_desc.get(mxf_um_hash(um)) {
    None => ignore(mxf_step(layout~))
    Some(bucket) =>
      for i in bucket {
        if !mxf_step(layout~) {
          return -1
        }
        if found < 0 && layout.descs[i.to_int()].um == um {
          found = i
        }
      }
  }
  found
}

///|
/// 轨的 Sequence 的第一个 SourceClip →（目标包下标 by UMID, 目标轨号）；引用缺失 / 成环 → (-1, -1)。
fn mxf_clip_target(layout : MxfLayout, t : Int32) -> (Int32, Int32) {
  let s = mxf_find_seq(layout, layout.tracks[t].seq)
  if s < 0 || layout.seqs[s].components.length() == 0 {
    return (-1, -1)
  }
  let c = mxf_find_clip(layout, layout.seqs[s].components[0])
  if c < 0 {
    return (-1, -1)
  }
  let clip = layout.clips[c]
  let p = mxf_find_pkg_umid(layout, clip.src_pkg)
  if p < 0 || clip.src_track < 0 {
    return (-1, -1)
  }
  // 引用回自己所在的包 = 环（OP1a：素材包 SourceClip 只能指向文件包）
  if layout.packages[p].um == layout.tracks[t].pkg {
    layout.bad_order = layout.bad_order + 1
    return (-1, -1)
  }
  (p, clip.src_track)
}

///|
/// Edit Rate 合法且 Duration 已知时换算成 Duration（units = Duration × 分母，timescale = 分子；防溢出）。
fn mxf_duration_of(duration : Int64?, num : Int64, den : Int64) -> Duration? {
  match duration {
    None => None
    Some(d) =>
      if d < 0L || num <= 0L || den <= 0L || d > 9_000_000_000_000_000L / den {
        None
      } else {
        Duration::make(units=d * den, timescale=num)
      }
  }
}

///|
/// 时长比较（只用于取最长轨）：按秒的浮点值比，避免 units × timescale 的 Int64 溢出。
fn mxf_dur_gt(a : Duration, b : Duration) -> Bool {
  a.units.to_double() / a.timescale.to_double() >
  b.units.to_double() / b.timescale.to_double()
}

///|
/// 十六进制数字 → 大写字符（codec_id 用）。
fn mxf_hex_digit(v : Int32) -> Char {
  if v < 10 {
    (v + 48).unsafe_to_char()
  } else {
    (v - 10 + 65).unsafe_to_char()
  }
}

///|
/// UL 的点分大写十六进制（codec_id 用）。
fn mxf_ul_hex(u : Bytes) -> String {
  let hex = StringBuilder()
  for i in 0..<16 {
    if i > 0 {
      hex.write_char('.')
    }
    let b = u[i].to_int()
    hex.write_char(mxf_hex_digit((b >> 4) & 0xF))
    hex.write_char(mxf_hex_digit(b & 0xF))
  }
  hex.to_string()
}

///|
/// MPEG-2 视频编码名（mxf_mpeg_name1；口径裁定「只增加 MXF MPEG-2 视频编码名称映射，限明确标签，不泛化至整个图片族」）：
/// 只认 Labels Register（ST 2123:2025-03）04.01.01.03.04.01.02.02 组里 Kind = LEAF、Definition「Identifies MPEG-2 … coding」、
/// DefiningDocument ISO(/IEC) 13818-2 的 12 个叶项——MP-ML / 422P-ML / MP-HL / 422P-HL × I-Frame / Long GOP / No I-Frames
///（Y/验证记录/registry/st2123c-2025-03-labels.xml 行 3624–3660；本实现 验证记录/10_mpeg2_labels.txt）。URN 尾两段 04010202.01011100 =
/// 字节 9–16，所以：前 13 字节逐字节相同；字节 14 = Profile（01 MP-ML / 02 422P-ML / 03 MP-HL / 04 422P-HL）、字节 15 = 变体
///（MP-ML：10 I-Frame / 11 Long GOP / 12 No I-Frames；其余：02 / 03 / 04）、字节 16 恒 00。
/// 不收：节点 MP-HL 03.00.00 / 422P-HL 04.00.00（登记表 Kind = NODE）、MPEG-1（…02.02.01.10.01.00）、MPEG-4 Part 2（…02.02.01.20.xx.xx）、
/// IEC-HDV Constrained（组 04.01.01.08）。不从描述符种类（51h / 28h）、容器 30.04、文件名、MediaInfo 或模糊前缀猜编码。
let mxf_mpeg2_video_prefix : Bytes = b"\x06\x0E\x2B\x34\x04\x01\x01\x03\x04\x01\x02\x02\x01"

///|
/// 12 个叶项的（字节 14 Profile, 字节 15 变体）：MP-ML 01.10 / 01.11 / 01.12；422P-ML 02.02 / 02.03 / 02.04；MP-HL 03.02 / 03.03 / 03.04；
/// 422P-HL 04.02 / 04.03 / 04.04（字节 16 都是 00）。
let mxf_mpeg2_video_leaves : Array[(Byte, Byte)] = [
  (b'\x01', b'\x10'),
  (b'\x01', b'\x11'),
  (b'\x01', b'\x12'),
  (b'\x02', b'\x02'),
  (b'\x02', b'\x03'),
  (b'\x02', b'\x04'),
  (b'\x03', b'\x02'),
  (b'\x03', b'\x03'),
  (b'\x03', b'\x04'),
  (b'\x04', b'\x02'),
  (b'\x04', b'\x03'),
  (b'\x04', b'\x04'),
]

///|
/// VC-3 本质编码标签（RP 224 标签组 `04.01.02.02.71`，字节 8–12；Application 字节 4–7 有 01 与 0A 两种通行写法：
/// ffmpeg 解复用表前缀 01、复用器写 DNxHD / DNxHR 用 0A）；后缀（变体 / 档位）不解释。长度 ≠ 16 → false
fn mxf_is_vc3_label(u : Bytes) -> Bool {
  if u.length() != 16 {
    return false
  }
  if u[8:13] != mxf_vc3_group {
    return false
  }
  let app = u[4:8]
  app == mxf_vc3_app_01 || app == mxf_vc3_app_0a
}

///|
let mxf_vc3_group : Bytes = b"\x04\x01\x02\x02\x71"

///|
let mxf_vc3_app_01 : Bytes = b"\x04\x01\x01\x01"

///|
let mxf_vc3_app_0a : Bytes = b"\x04\x01\x01\x0A"

///|
/// 32.01 Picture Essence Coding 是否恰为登记表里 12 个 MPEG-2 视频叶项之一（16 字节整、前 13 字节逐字节同、字节 14–15 在表内、字节 16 = 00）。
/// 线性查找：每比一个叶项算一步（总工作量闸；解析期调用方传 layout 一样计）。
fn mxf_is_mpeg2_video_label(u : Bytes) -> Bool {
  if u.length() != 16 {
    return false
  }
  if u[0:13] != mxf_mpeg2_video_prefix {
    return false
  }
  if u[15] != b'\x00' {
    return false
  }
  let mut found = false
  for p in mxf_mpeg2_video_leaves {
    let (profile, variant) = p
    if u[13] == profile && u[14] == variant {
      found = true
    }
  }
  found
}

///|
/// 编码名 / 编码标识（只报可证的事实）：
/// · 视频（Picture / CDCI / RGBA / MPEG Video）：编码标识只认 32.01 Picture Essence Coding（行 8747 / 10609，UL 16 字节）；没写 → None。
///   30.04 Essence Container 是封装、30.05 Codec UL 是工具（行 8528 Note 3），都不当编码标识。
///   编码名：32.01 恰为登记表 12 个 MPEG-2 视频叶项之一 → `mpeg2video`（mxf_mpeg_name1）；32.01 是 VC-3 本质编码标签
///   （RP 224 标签组 04.01.02.02.71，Application 字节 01 / 0A 两种写法；ffmpeg 的解复用表以 13 字节前缀
///   `06.0E.2B.34.04.01.01.01.04.01.02.02.71` 记为「SMPTE VC-3/DNxHD」，复用器写 DNxHD / DNxHR 时用 0A）→ `vc3`，
///   只到族名：DNxHD / DNxHR 的具体档位在标签后缀里没有可引的登记表原文、也不读帧头，不猜；其余（未知 / 节点 / MPEG-1 / MPEG-4 / 中段字节错）→ None。
/// · 声音（Generic Sound / Wave）：Sound Essence Coding 3D.06 **缺失** → 按规范缺省非压缩（行 9034–9036：RP 224 Label
///   06.0E.2B.34.04.01.01.0A + Item 04.02.02.01.01.00.00.00 = AES31-2 / BWF 逐位打包，小端，ST 382 行 321）；
///   等于缺省 UL → 同上。**损坏**（长度不是 16，含冲突占位空串）→ 既不取缺省也不任选：不给名、不给标识。
///   其它 UL（压缩 / 未知 / 中段字节错）→ 不给名，标识 = 该 UL。
/// · 可证的 PCM 事实只有「非压缩」（3D.06 缺失 / 等于缺省 UL）：编码名 `pcm` **不依赖位深**（mxf4 更正：mxf3 没位深就不给名，
///   与「只报可证事实」不符）；位深（3D.01 UInt32）另报，0 / 不在 1..=64 → 位深 None。符号（s/u）、8 位、非整字节在已取文本里没依据，不写。
fn mxf_codec(desc : MxfDesc) -> (String?, String?) {
  // AES3（47h）是 Wave 的子类：声音族；3D.06 缺失 → 缺省非压缩标签（ST 382 §7.2.1），与 Wave 同口径
  let is_sound = desc.kind == mxf_kind_sound ||
    desc.kind == mxf_kind_wave ||
    desc.kind == mxf_kind_aes3
  let pcm_name : String? = Some("pcm")
  let unmap = desc.unmap
  if !is_sound {
    let id = match desc.picture_coding {
      Some(u) if u.length() == 16 => Some(mxf_ul_hex(u))
      _ => None
    }
    // 编码名只给登记表明确的 MPEG-2 视频叶项与 VC-3 本质编码标签（按标签、不按描述符种类）；其余图片族仍留空、只给标签
    let name = match desc.picture_coding {
      Some(u) if mxf_is_mpeg2_video_label(u) => Some("mpeg2video")
      Some(u) if mxf_is_vc3_label(u) => Some("vc3")
      _ => None
    }
    return (name, id)
  }
  match desc.sound_coding {
    None =>
      // 缺失才是缺省；有项失映射（unmap）= 可能写了但读不出 → 不当缺失
      if unmap {
        (None, None)
      } else {
        (pcm_name, Some(mxf_ul_hex(mxf_ul_sound_default)))
      }
    Some(u) =>
      if u.length() != 16 {
        (None, None)
      } else if u == mxf_ul_sound_default {
        (pcm_name, Some(mxf_ul_hex(u)))
      } else {
        (None, Some(mxf_ul_hex(u)))
      }
  }
}

///|
/// 线性查找：每比一个元素算一步（总工作量闸；解析期调用方传 layout 一样计）。
fn mxf_in_list(list : Array[Bytes], um : Bytes, layout~ : MxfLayout) -> Bool {
  for u in list {
    if !mxf_step(layout~) {
      return u == um
    }
    if u == um {
      return true
    }
  }
  false
}

///|
/// 可证的包集合：Preface 的 3B.03 引用 == 第一个 ContentStorage 的 Instance UID，且它的 19.01 批非空 → 批里的包（哈希集合去重，
/// 不线性扫）；Preface / ContentStorage 冲突 / 任一端 Instance UID 重复过（不可引用）、链断、缺 Preface / ContentStorage、批空
/// → 空（任何包都不可证）；批里 Instance UID 重复过的包也不可证。只改 layout.steps（计步）。
fn mxf_trusted(layout : MxfLayout) -> Array[Bytes] {
  let out : Array[Bytes] = []
  let set : Map[Int64, Array[Bytes]] = Map([])
  match (layout.cs_ref, layout.cs_um) {
    (Some(r), Some(u)) =>
      if !layout.cs_conflict &&
        r == u &&
        layout.cs_pkgs.length() > 0 &&
        !mxf_is_ambiguous(layout, r) &&
        !mxf_is_ambiguous(layout, u) {
        for p in layout.cs_pkgs {
          if !mxf_step(layout~) {
            return out
          }
          if mxf_is_ambiguous(layout, p) {
            continue
          }
          let h = mxf_um_hash(p)
          match set.get(h) {
            None => {
              set[h] = [p]
              out.push(p)
            }
            Some(bucket) =>
              if !mxf_in_list(bucket, p, layout~) {
                bucket.push(p)
                out.push(p)
              }
          }
        }
      }
    _ => ()
  }
  out
}

///|
/// 哈希集合：`um` 是否在桶里（桶内逐字节比对，每次比较计步；空桶也算一步）。
fn mxf_set_has(
  set : Map[Int64, Array[Bytes]],
  um : Bytes,
  layout~ : MxfLayout,
) -> Bool {
  match set.get(mxf_um_hash(um)) {
    None => {
      ignore(mxf_step(layout~))
      false
    }
    Some(bucket) => mxf_in_list(bucket, um, layout~)
  }
}

///|
/// 哈希集合：加入 `um`（已在则返回 false）；比较计步。
fn mxf_set_add(
  set : Map[Int64, Array[Bytes]],
  um : Bytes,
  layout~ : MxfLayout,
) -> Bool {
  let h = mxf_um_hash(um)
  match set.get(h) {
    None => {
      set[h] = [um]
      true
    }
    Some(bucket) =>
      if mxf_in_list(bucket, um, layout~) {
        false
      } else {
        bucket.push(um)
        true
      }
  }
}

///|
/// 视频尺寸取自同一个矩形（Display 宽高都有 → 用 Display；否则 Sampled 都有 → Sampled；否则 Stored 都有 → Stored），
/// 返回 (宽, 矩形高)；没有一个矩形宽高齐全 → None。不拼接不同矩形的宽高。
/// 显示矩形优先：`height` 是给人看的画面高——VC-3 / AVC 等 16 对齐编码的 StoredHeight 会比画面多出存储行
///（1080 视频的 Stored 1088、Display 1080，ST 377-1 三张高度表同构）；Stored / Sampled 是没写 Display 时的退路。
/// 三个矩形都要求宽高 > 0：写了但为 0（0×0 / 0×1080 / 1920×0）不是合法矩形，不当「有」、退回下一级；都不合法 → None。
fn mxf_video_rect(desc : MxfDesc) -> (Int32, Int32)? {
  match (desc.display_w, desc.display_h) {
    (Some(w), Some(h)) if w > 0 && h > 0 => Some((w, h))
    _ =>
      match (desc.sampled_w, desc.sampled_h) {
        (Some(w), Some(h)) if w > 0 && h > 0 => Some((w, h))
        _ =>
          match (desc.stored_w, desc.stored_h) {
            (Some(w), Some(h)) if w > 0 && h > 0 => Some((w, h))
            _ => None
          }
      }
  }
}

///|
/// 帧高：三张表同构（Stored 行 9565 / Sampled 9592 / Display 9676）——FULL_FRAME(0) / MIXED_FIELDS(3) / SEGMENTED_FRAME(4)
/// → 矩形高就是帧高；SEPARATE_FIELDS(1) / SINGLE_FIELD(2) → 矩形高是场高，帧高 = 2 × 场高（场高 ≤ 32767，溢出 → None）；
/// 布局缺失 / 非 0–4 → 不猜（None）。
fn mxf_frame_height(layout : Int32?, h : Int32) -> Int32? {
  if h <= 0 {
    return None
  }
  match layout {
    None => None
    Some(l) =>
      if l == 1 || l == 2 {
        if h <= 32767 {
          Some(h * 2)
        } else {
          None
        }
      } else if l == 0 || l == 3 || l == 4 {
        Some(h)
      } else {
        None
      }
  }
}

///|
/// 帧率取自描述符的 30.01 Sample Rate（G.2.2 行 9379–9396：Sample Rate = Stored Rectangles 的速率）：
/// · 布局 0 / 2 / 3（G.2.1：采样矩形时长 = 帧）→ 帧率 = Sample Rate，与 Edit Rate 无关；
/// · 布局 1 / 4（采样矩形时长 = 场，G.2.1.2 / G.2.1.5）→ 不能一概减半：行 8520–8528 注明 DV / MPEG-2 帧编码时 Sample Rate = 帧率，
///   编码登记表我们读不到，只能拿 G.2.2 Note 1（场采样、帧编辑 → Edit Rate = Sample Rate / 2）核一致性：
///   Sample Rate / 2 == Edit Rate → 帧率 = Sample Rate / 2（50 场 / 25 编辑 → 25）；Sample Rate == Edit Rate（25/25、PsF 24/24）
///   → 歧义（帧编码的帧率，还是场率编辑），不猜；两者都对不上 → 不猜；
/// · 布局缺失 / 非法、Sample Rate 或 Edit Rate 不合法（分子分母 ≤ 0）→ None。
fn mxf_frame_rate(
  layout : Int32?,
  num : Int64,
  den : Int64,
  edit_num~ : Int64,
  edit_den~ : Int64,
) -> Rational? {
  if num <= 0L || den <= 0L {
    return None
  }
  match layout {
    None => None
    Some(l) =>
      if l == 1 || l == 4 {
        // 一致性：num/den ÷ 2 == edit_num/edit_den ⇔ num × edit_den == 2 × den × edit_num（防溢出先核位数）
        if edit_num <= 0L || edit_den <= 0L || den > 0x3FFFFFFFFFFFFFFFL {
          return None
        }
        let lhs_ok = num <= 0x3FFFFFFFFFFFFFFFL / edit_den
        let rhs_ok = edit_num <= 0x3FFFFFFFFFFFFFFFL / (2L * den)
        if lhs_ok && rhs_ok && num * edit_den == 2L * den * edit_num {
          Rational::make(num~, den=den * 2L)
        } else {
          None
        }
      } else if l == 0 || l == 2 || l == 3 {
        Rational::make(num~, den~)
      } else {
        None
      }
  }
}

///|
/// 隔行：布局 0 → 逐行（false）；1–4 → 隔行（true）；未知 / 非法值 → None。
fn mxf_interlaced(layout : Int32?) -> Bool? {
  match layout {
    None => None
    Some(l) =>
      if l == 0 {
        Some(false)
      } else if l >= 1 && l <= 4 {
        Some(true)
      } else {
        None
      }
  }
}

///|
/// 包的 Instance UID → 种类（36h / 37h；找不到 → -1）；线性比对，每比一个包计一步。
fn mxf_pkg_kind(layout : MxfLayout, um : Bytes) -> Int32 {
  let mut found = -1
  for i in 0..<layout.packages.length() {
    if !mxf_step(layout~) {
      return -1
    }
    if layout.packages[i].um == um {
      found = layout.packages[i].kind
    }
  }
  found
}

///|
/// 一条时间码轨的整轨校验（调用前已确认：轨归属可信包、序列里至少一个组件解析到 14h）。
/// 返回 (complete, reason)；首个失败即返，不拿好段拼出看似完整的轨。预算中途耗尽 → reason = 预算。
fn mxf_tc_check(
  layout : MxfLayout,
  t : Int32,
  s : Int32,
  pkg_kind~ : Int32,
  mp_tc_count~ : Int32,
) -> (Bool, Int32) {
  let tr = layout.tracks[t]
  let sq = layout.seqs[s]
  let comps = sq.components
  let n = comps.length()
  if n == 0 {
    return (false, mxf_tc_r_empty)
  }
  if pkg_kind == mxf_kind_mp {
    // 3875 行：材料包至多一条时间码轨、恰一个组件（连续）；B.17 注只对 Origin = 0 给出零点定义 → Origin 缺失 / 非 0 不可证
    if mp_tc_count > 1 || n != 1 {
      return (false, mxf_tc_r_material)
    }
    if tr.origin != Some(0L) {
      return (false, mxf_tc_r_material)
    }
  }
  if tr.edit_num <= 0L || tr.edit_den <= 0L {
    return (false, mxf_tc_r_edit)
  }
  if sq.data_def != Some(mxf_ul_data_def_tc) {
    return (false, mxf_tc_r_seq_dd)
  }
  let want = mxf_rounded_base(tr.edit_num, tr.edit_den)
  let want_v = match want {
    Some(w) => w
    None => return (false, mxf_tc_r_edit)
  }
  let mut sum = 0L
  for k in 0..<n {
    let ci = mxf_find_tc(layout, comps[k])
    if layout.capped {
      return (false, mxf_tc_r_budget)
    }
    if ci < 0 {
      return (false, mxf_tc_r_ref)
    }
    let tc = layout.tcs[ci]
    // 归属：无冲突、归本轨、包一致、段号 / 段数与本序列一致（全部真实读取，不假读）
    if tc.owner_conflict ||
      tc.track != t ||
      tc.pkg != tr.pkg ||
      tc.seg_index != k ||
      tc.seg_count != n {
      return (false, mxf_tc_r_owner)
    }
    // 同段重复：同一 Instance UID 在本序列里再次出现（归属循环已把第二次标成冲突，这里再核一遍）
    for j in 0..<k {
      if !mxf_step(layout~) {
        return (false, mxf_tc_r_budget)
      }
      if comps[j] == comps[k] {
        return (false, mxf_tc_r_owner)
      }
    }
    if tc.data_def != Some(mxf_ul_data_def_tc) {
      return (false, mxf_tc_r_comp_dd)
    }
    // Drop Frame：原字节在（00–FF 解码器都得能解释，行 985–988）且派生布尔与原字节一致
    let d = match (tc.start, tc.base, tc.drop_raw, tc.drop, tc.duration) {
      (Some(_), Some(b), Some(raw), Some(dr), Some(d)) => {
        if b != want_v {
          return (false, mxf_tc_r_base)
        }
        if dr != (raw != 0) {
          return (false, mxf_tc_r_field)
        }
        d
      }
      _ => return (false, mxf_tc_r_field)
    }
    if d < 0L || sum > 0x7FFFFFFFFFFFFFFFL - d {
      return (false, mxf_tc_r_sum)
    }
    sum = sum + d
  }
  match sq.duration {
    Some(d) if d == sum => (true, mxf_tc_ok)
    _ => (false, mxf_tc_r_sum)
  }
}

///|
/// 时间码轨整轨校验（mxf_tc_validate1）：只看归属到可信包的轨（pkg 非空、无冲突）；序列里至少一个组件解析到 14h 才算时间码轨；
/// 先数材料包里的时间码轨条数（3875 行至多一条），再逐轨判。每条轨 / 每个组件各计一步（查找自身也计）；
/// 预算耗尽 → 剩下的时间码轨一律 reason = 预算、不放行。一条时间码轨一项，按轨下标升序。
fn mxf_tc_validate(layout : MxfLayout) -> Unit {
  let idx : Array[Int32] = []
  let seq_idx : Array[Int32] = []
  let kinds : Array[Int32] = []
  let mp_ums : Array[Bytes] = []
  let mp_counts : Array[Int32] = []
  for t in 0..<layout.tracks.length() {
    if !mxf_step(layout~) {
      return
    }
    let tr = layout.tracks[t]
    if tr.pkg.length() == 0 || tr.pkg_conflict {
      continue
    }
    let s = mxf_find_seq(layout, tr.seq)
    if s < 0 {
      continue
    }
    let comps = layout.seqs[s].components
    let mut is_tc = false
    for c in comps {
      if !mxf_step(layout~) {
        return
      }
      if mxf_find_tc(layout, c) >= 0 {
        is_tc = true
      }
    }
    if !is_tc {
      continue
    }
    let kind = mxf_pkg_kind(layout, tr.pkg)
    idx.push(t)
    seq_idx.push(s)
    kinds.push(kind)
    if kind == mxf_kind_mp {
      let mut found = -1
      for i in 0..<mp_ums.length() {
        if !mxf_step(layout~) {
          return
        }
        if mp_ums[i] == tr.pkg {
          found = i
        }
      }
      if found < 0 {
        mp_ums.push(tr.pkg)
        mp_counts.push(1)
      } else {
        mp_counts[found] = mp_counts[found] + 1
      }
    }
  }
  for i in 0..<idx.length() {
    let t = idx[i]
    let pkg = layout.tracks[t].pkg
    if layout.capped {
      for j in i..<idx.length() {
        layout.tc_bad.push((idx[j], mxf_tc_r_budget))
      }
      return
    }
    let mut mp_count = 0
    for i2 in 0..<mp_ums.length() {
      if !mxf_step(layout~) {
        for j in i..<idx.length() {
          layout.tc_bad.push((idx[j], mxf_tc_r_budget))
        }
        return
      }
      if mp_ums[i2] == pkg {
        mp_count = mp_counts[i2]
      }
    }
    let (complete, reason) = mxf_tc_check(
      layout,
      t,
      seq_idx[i],
      pkg_kind=kinds[i],
      mp_tc_count=mp_count,
    )
    if complete {
      layout.tc_good.push(t)
    } else {
      layout.tc_bad.push((t, reason))
    }
    if layout.capped {
      return
    }
  }
}

///|
/// 引用补全（先建一次索引；步数有闸，耗尽即停）：
/// ① Track 归属到 Package（只看可证包；Instance UID 重复过的包对象不可引用 → 跳过记 bad_order）：同一个 Instance UID 重复过 → 不可引用（bad_order）；
///    轨对象被第二个可信包列入 → 归属冲突（pkg_conflict，两个包都不出这条轨）；同包重复同一轨引用只是重复（dup_um）。
/// ② 描述符归属：源包的 47.01 → 描述符；若指向 Multiple Descriptor（F.3），其 3F.01 子描述也归本包（哈希集合去重）。
///    同一描述符被两个不同源包引用 → 归属冲突（owner_conflict），之后再被第三个包引用也不恢复。
/// ③ 包内按 Linked Track ID 关联：没写且是 47.01 直引、本包恰一条轨 → 归该轨；**写了但不合法**（短体 / 高位 / 冲突，linked_bad）或
///    **有项失映射**（Primer 标签歧义，unmap：30.06 可能写了但读不出）→ 不关联、不兜底；经 Multiple Descriptor 来的子描述没写 → 不猜唯一轨。
///    本包里该轨号不存在 → 显式非法；同包两条轨同一个轨号 → 歧义 → 挂上的描述符都不关联。
///    同一轨挂了多个带媒体类型的描述符：值全同 → 只算一个（其余记重复）；值不同 → 冲突，一个都不关联（两两比较都计步）。
/// ⑤ 时间码轨整轨校验（mxf_tc_validate1，在①②③④之后）：沿可信包的轨 → 序列 → 组件判「整轨完整可证」，结果只进 layout.tc_good / tc_bad；
///    材料包至多一条、恰一段、Origin = 0；文件源包可多段、按引用顺序；所有组件都是 14h、归本轨、无冲突无重复；序列与组件的
///    02.01 都是 Timecode；start / base / drop / duration 齐全；Edit Rate 合法；base = int_part(Edit Rate + 0.5)；时长求和不溢出
///    且 = 序列 Duration。预算耗尽 → 不放行。原始事实一个不改，结构计数一个不动。
fn mxf_attach(layout : MxfLayout) -> Unit {
  mxf_index(layout)
  // 只处理可证包引用关系里的包（Preface → ContentStorage 列出的）；别的同型包不收
  let trusted : Map[Int64, Array[Bytes]] = Map([])
  for p in mxf_trusted(layout) {
    if !mxf_step(layout~) {
      return
    }
    ignore(mxf_set_add(trusted, p, layout~))
  }
  for pi in 0..<layout.packages.length() {
    if layout.capped {
      return
    }
    let pum = layout.packages[pi].um
    if !mxf_set_has(trusted, pum, layout~) {
      continue
    }
    if mxf_is_ambiguous(layout, pum) {
      // 同一个 Instance UID 两个包对象：谁都不能被引用
      layout.bad_order = layout.bad_order + 1
      continue
    }
    let seen_refs : Map[Int64, Array[Bytes]] = Map([])
    for tum in layout.packages[pi].tracks {
      if !mxf_step(layout~) {
        return
      }
      if !mxf_set_add(seen_refs, tum, layout~) {
        // 同包重复同一轨引用：只是重复
        layout.dup_um = layout.dup_um + 1
        continue
      }
      let t = mxf_find_track(layout, tum)
      if t < 0 {
        // 引用缺失 / Instance UID 重复过（不可引用）
        layout.bad_order = layout.bad_order + 1
      } else if layout.tracks[t].pkg.length() == 0 {
        layout.tracks[t].pkg = pum
      } else if layout.tracks[t].pkg != pum {
        // 轨对象被两个可信包复用 → 归属冲突，两个包都不出
        layout.tracks[t].pkg_conflict = true
        layout.bad_order = layout.bad_order + 1
      }
    }
  }
  // ④ Timecode Component（14h）归属（mxf_tc_header1；只回填 tcs，不动轨 / 描述符 / 报告）：沿可信包的轨 → Sequence → 1001 组件强引用；
  //    一条组件只归第一条引用它的轨；第二条轨（同包或跨包）或同序列重复引用 → owner_conflict（归属不采信）；没人引用 = 孤儿（track -1）；
  //    材料包 / 文件源包的 TrackID 同为 1 也能分（归属按包 Instance UID）。每条轨 / 每个组件各计一步。
  for t in 0..<layout.tracks.length() {
    if !mxf_step(layout~) {
      return
    }
    let tr = layout.tracks[t]
    if tr.pkg.length() == 0 || tr.pkg_conflict {
      continue
    }
    let s = mxf_find_seq(layout, tr.seq)
    if s < 0 {
      continue
    }
    let comps = layout.seqs[s].components
    for k in 0..<comps.length() {
      if !mxf_step(layout~) {
        return
      }
      let ci = mxf_find_tc(layout, comps[k])
      if ci < 0 {
        continue
      }
      if layout.tcs[ci].track >= 0 {
        // 已有归属：第二条轨（同包 / 跨包）或同序列重复引用 → 冲突标记（已标记过的不重复记）
        if !layout.tcs[ci].owner_conflict {
          layout.tcs[ci].owner_conflict = true
        }
      } else {
        layout.tcs[ci].track = t
        layout.tcs[ci].pkg = tr.pkg
        layout.tcs[ci].seg_index = k
        layout.tcs[ci].seg_count = comps.length()
        // 原始事实（data_def / duration / start / base / drop / drop_raw / pkg / seg_index / seg_count）与轨的 Origin
        // 由下面的整轨校验（mxf_tc_validate）真实读取——mxf_tc_header1 的 ignore 假读已由实际校验取代。
      }
    }
  }
  // ⑤ 时间码轨整轨校验（mxf_tc_validate1）：所有引用冲突判完后，按包 → 轨 → 序列 → 组件判完整可证；只写 layout.tc_tracks，
  //    不动轨 / 描述符 / 报告 / 结构计数；预算耗尽 → 剩下的时间码轨一律不放行。
  mxf_tc_validate(layout)
  for pi in 0..<layout.packages.length() {
    if layout.capped {
      return
    }
    let pkg = layout.packages[pi]
    if pkg.kind != mxf_kind_sp ||
      !mxf_set_has(trusted, pkg.um, layout~) ||
      mxf_is_ambiguous(layout, pkg.um) {
      continue
    }
    let pum = pkg.um
    // 本包的描述符（按引用顺序，哈希集合去重）：(描述符 UM, 是否经 Multiple Descriptor 来的)
    let members : Array[(Bytes, Bool)] = []
    let member_set : Map[Int64, Array[Bytes]] = Map([])
    match pkg.desc_ref {
      None => ()
      Some(dref) => {
        let di = mxf_find_desc(layout, dref)
        if di < 0 {
          layout.bad_order = layout.bad_order + 1
        } else {
          members.push((dref, false))
          ignore(mxf_set_add(member_set, dref, layout~))
          let d = layout.descs[di]
          if d.kind == mxf_kind_multi_desc {
            for s in d.subs {
              if !mxf_step(layout~) {
                return
              }
              let si = mxf_find_desc(layout, s)
              if si < 0 {
                layout.bad_order = layout.bad_order + 1
              } else if !mxf_set_add(member_set, s, layout~) {
                layout.dup_um = layout.dup_um + 1
              } else {
                members.push((s, true))
              }
            }
          }
        }
      }
    }
    // 归属：冲突（被第二个源包引用）后不恢复，第三个包再引用也不认
    for m in members {
      if !mxf_step(layout~) {
        return
      }
      let di = mxf_find_desc(layout, m.0)
      if di < 0 {
        continue
      }
      if layout.descs[di].owner_conflict {
        continue
      }
      if layout.descs[di].pkg.length() == 0 {
        layout.descs[di].pkg = pum
      } else if layout.descs[di].pkg != pum {
        layout.descs[di].owner_conflict = true
        layout.descs[di].pkg = b""
        layout.descs[di].linked = None
        layout.bad_order = layout.bad_order + 1
      }
    }
    // 本包可解析的轨（Instance UID 重复过的不算）与轨号计数
    let track_count = pkg.tracks.length()
    let pkg_track_ids : Array[Int32] = []
    let id_seen : Map[Int64, Array[Bytes]] = Map([])
    for tum in pkg.tracks {
      if !mxf_step(layout~) {
        return
      }
      // 同一轨引用重复只算一个轨号（重复本身在第一段已记 dup_um）；两个不同对象同轨号才是歧义
      if !mxf_set_add(id_seen, tum, layout~) {
        continue
      }
      let ti = mxf_find_track(layout, tum)
      if ti >= 0 {
        pkg_track_ids.push(layout.tracks[ti].id)
      }
    }
    // 没写且是 47.01 直引、本包恰一条轨 → 归该轨；写了但不合法 → 不关联、不兜底；经 Multiple 来的不猜
    for m in members {
      if !mxf_step(layout~) {
        return
      }
      let di = mxf_find_desc(layout, m.0)
      if di < 0 {
        continue
      }
      let d = layout.descs[di]
      if d.pkg != pum ||
        d.kind == mxf_kind_file_desc ||
        d.kind == mxf_kind_multi_desc {
        continue
      }
      // 写了但不合法、或有项失映射且 30.06 读不出（可能写了但读不出 ≠ 缺失）→ 不关联、不兜底，记一次；
      // 失映射但 30.06 读得出（丢的是别的属性）→ 照常按读出的值关联
      if d.linked_bad || (d.unmap && d.linked is None) {
        d.linked = None
        layout.bad_order = layout.bad_order + 1
      } else if d.linked is None &&
        !m.1 &&
        track_count == 1 &&
        pkg_track_ids.length() == 1 {
        d.linked = Some(pkg_track_ids[0])
      }
    }
    // 本包里挂上的媒体描述符，按轨号分组（只收本包轨号表里能对上的；对不上 = 显式非法）
    let by_id : Map[Int32, Array[Int32]] = Map([])
    let amb_ids : Array[Int32] = []
    for di in 0..<layout.descs.length() {
      if !mxf_step(layout~) {
        return
      }
      let d = layout.descs[di]
      if d.pkg != pum || d.linked is None {
        continue
      }
      let lt = d.linked.unwrap_or(-1)
      let mut count = 0
      for id in pkg_track_ids {
        if id == lt {
          count = count + 1
        }
      }
      if count == 0 {
        // 显式写了但本包没有这个轨号 → 显式非法，不关联
        d.linked = None
        layout.bad_order = layout.bad_order + 1
      } else if count > 1 {
        // 同包两条轨同一个轨号 → 歧义 → 挂上的都不关联；每个歧义轨号只记一次
        d.linked = None
        let mut known = false
        for a in amb_ids {
          if a == lt {
            known = true
          }
        }
        if !known {
          amb_ids.push(lt)
          layout.bad_order = layout.bad_order + 1
        }
      } else {
        match by_id.get(lt) {
          None => by_id[lt] = [di.to_int()]
          Some(bucket) => bucket.push(di.to_int())
        }
      }
    }
    // 同轨多描述符裁定（按轨号分组，两两比较都计步）：值全同只留第一个（其余记重复）；值不同 → 冲突，一个都不关联
    for kv in by_id {
      if !mxf_step(layout~) {
        return
      }
      let bucket = kv.1
      let mut differ = false
      for a in 0..<bucket.length() {
        for b in 0..<a {
          if !mxf_step(layout~) {
            return
          }
          let x = layout.descs[bucket[b].to_int()]
          let y = layout.descs[bucket[a].to_int()]
          if !mxf_desc_same_facts(x, y) {
            differ = true
          }
        }
      }
      if differ {
        for i in bucket {
          layout.descs[i.to_int()].linked = None
        }
        layout.bad_order = layout.bad_order + 1
      } else {
        for i in 1..<bucket.length() {
          layout.descs[bucket[i].to_int()].linked = None
          layout.dup_um = layout.dup_um + 1
        }
      }
    }
  }
}

///|
/// 两个媒体描述符「会进报告的事实」是否全同（种类、尺寸、帧布局、采样率、声道、位深、编码 UL / 容器时长）。
fn mxf_desc_same_facts(a : MxfDesc, b : MxfDesc) -> Bool {
  a.kind == b.kind &&
  a.stored_w == b.stored_w &&
  a.stored_h == b.stored_h &&
  a.sampled_w == b.sampled_w &&
  a.sampled_h == b.sampled_h &&
  a.display_w == b.display_w &&
  a.display_h == b.display_h &&
  a.frame_layout == b.frame_layout &&
  a.channels == b.channels &&
  a.quant == b.quant &&
  a.audio_num == b.audio_num &&
  a.audio_den == b.audio_den &&
  a.essence_ul == b.essence_ul &&
  a.codec_ul == b.codec_ul &&
  a.picture_coding == b.picture_coding &&
  a.sample_num == b.sample_num &&
  a.sample_den == b.sample_den &&
  a.sound_coding == b.sound_coding &&
  a.container_duration == b.container_duration &&
  a.comp_depth == b.comp_depth &&
  a.h_sub == b.h_sub &&
  a.v_sub == b.v_sub
}

///|
/// 本质容器走查的诊断标签：轨数、每条轨的元素数 / 载荷字节，以及完整走到文件尾或停因。
fn mxf_essence_tag(layout : MxfLayout) -> Array[Tag] {
  let out : Array[Tag] = []
  let mut v = "tracks " + layout.essence.length().to_string()
  for e in layout.essence {
    v = v + ", " + e.units.to_string() + "u/" + e.bytes.to_string() + "B"
  }
  v = v +
    ", " +
    (if layout.essence_complete {
      "complete"
    } else {
      "stop " + layout.essence_stop
    })
  out.push({ key: "mxf_essence", value: v, })
  out
}

///|
/// 空报告（不出轨、无时长、无码率）：分区包不合规 / 引用链不可证 / 预算耗尽 / 19.02 不可证时统一用。
fn mxf_empty_report(container~ : Container, file_size~ : Int64) -> Report {
  {
    container,
    file_size,
    duration: None,
    bitrate: None,
    tags: [],
    tracks: [],
    chapters: [],
    profile: None,
    is_streamable: None,
    created: None,
    modified: None,
    header_size: None,
    data_size: None,
    footer_size: None,
    stream_size: None,
    container_version: None,
    bitrate_mode: None,
  }
}

///|
/// 已证时间码轨 → 公开轨（mxf_tc_api1）。遍历顺序 = 可信包 → 包的 44.03 Tracks 数组（= 包内强引用顺序）→ 轨，
/// 材料包先、源包后；不按 tc_good 的解析先后出。只出 tc_good（整轨校验已过）且再核：
/// · 所属包在可信集合（Preface → ContentStorage 列出）且无歧义；源包与音视频同门：19.02 列了 ECD → 只出内嵌 ECD 指的包
///   （按包 UMID；外部本质 BodySID 0 的不出），没列且 OP1a → 不筛；
/// · 材料包（3875 行至多一条）：包里序列 02.01 完整等于 Timecode 标签的轨都算时间码轨——组件全失也算，≥ 2 条即歧义，
///   该包时间码一条都不出；
/// · TrackID ≥ 1 且包内唯一（B.7 行 7171）：同一包里任何轨对象（含音视频轨）同号 → 这条时间码不出；跨包同号各自保留；
/// · 段沿序列引用顺序重核一遍（每个组件都解析到 14h、归本轨、无冲突、字段齐全）——不凭 tc_good 放过。
/// 旧 tmcd 五个字段全 None，不拿首段冒充整轨；时长不进 longest。每个扫描点都计步（复用既有索引与冲突标记，不抬上限）；
/// 预算耗尽 → None。
fn mxf_tc_public(
  layout~ : MxfLayout,
  trusted_set~ : Map[Int64, Array[Bytes]],
  ecd_pkgs~ : Map[Int64, Array[Bytes]],
  ecd_filter~ : Bool,
) -> Array[Track]? {
  let out : Array[Track] = []
  // 材料包先、源包后（无候选的跳过放在报告调用层：这里直接调用仍按集合扫包，
  // B 的 mxf_tc_budget_wbtest ⑤ 量的是这种人工集合调用，不是生产路径）
  for want_mp in [true, false] {
    for pi in 0..<layout.packages.length() {
      if !mxf_step(layout~) {
        return None
      }
      let pkg = layout.packages[pi]
      let is_mp = pkg.kind == mxf_kind_mp
      if is_mp != want_mp {
        continue
      }
      if !mxf_set_has(trusted_set, pkg.um, layout~) ||
        mxf_is_ambiguous(layout, pkg.um) {
        continue
      }
      // 源包：与音视频同一条门——19.02 列了 ECD → 只出内嵌 ECD 指的包（按 UMID；外部本质 BodySID 0 的不出）；没列且 OP1a → 不筛
      if !is_mp && ecd_filter {
        let pkg_umid = pkg.umid.unwrap_or(b"")
        if !mxf_set_has(ecd_pkgs, pkg_umid, layout~) {
          continue
        }
      }
      if layout.capped {
        return None
      }
      // 包的 Tracks 数组顺序 = 包内强引用顺序
      for k in 0..<pkg.tracks.length() {
        if !mxf_step(layout~) {
          return None
        }
        let t = mxf_find_track(layout, pkg.tracks[k])
        if layout.capped {
          return None
        }
        if t < 0 {
          continue
        }
        let tr = layout.tracks[t]
        // 只出 tc_good 里的轨（线性查，计步）
        let mut in_good = false
        for g in layout.tc_good {
          if !mxf_step(layout~) {
            return None
          }
          if g == t {
            in_good = true
          }
        }
        if !in_good || tr.id < 1 {
          continue
        }
        // 材料包歧义：包里序列 02.01 明示时间码的轨条数（含本轨；组件全失也算）
        if is_mp {
          let mut declared = 0
          for k2 in 0..<pkg.tracks.length() {
            if !mxf_step(layout~) {
              return None
            }
            let t2 = mxf_find_track(layout, pkg.tracks[k2])
            if layout.capped {
              return None
            }
            if t2 < 0 {
              continue
            }
            let sq2 = mxf_find_seq(layout, layout.tracks[t2].seq)
            if layout.capped {
              return None
            }
            if sq2 >= 0 && layout.seqs[sq2].data_def == Some(mxf_ul_data_def_tc) {
              declared = declared + 1
            }
          }
          if declared > 1 {
            continue
          }
        }
        // 包内 TrackID 唯一（B.7）：同一包里任何轨对象同号 → 不出
        let mut same_id = 0
        for k2 in 0..<pkg.tracks.length() {
          if !mxf_step(layout~) {
            return None
          }
          let t2 = mxf_find_track(layout, pkg.tracks[k2])
          if layout.capped {
            return None
          }
          if t2 >= 0 && layout.tracks[t2].id == tr.id {
            same_id = same_id + 1
          }
        }
        if same_id != 1 {
          continue
        }
        // 段：沿序列引用顺序重核
        let sq = mxf_find_seq(layout, tr.seq)
        if layout.capped {
          return None
        }
        if sq < 0 {
          continue
        }
        let seq = layout.seqs[sq]
        if seq.data_def != Some(mxf_ul_data_def_tc) ||
          seq.components.length() == 0 {
          continue
        }
        let segs : Array[MxfTimecodeSegment] = []
        let mut data_def : Bytes? = None
        let mut ok = true
        for c in seq.components {
          if !mxf_step(layout~) {
            return None
          }
          let ci = mxf_find_tc(layout, c)
          if layout.capped {
            return None
          }
          if ci < 0 {
            ok = false
            break
          }
          let tc = layout.tcs[ci]
          if tc.track != t || tc.owner_conflict || tc.pkg != pkg.um {
            ok = false
            break
          }
          match (tc.start, tc.base, tc.drop, tc.duration, tc.data_def) {
            (Some(st), Some(b), Some(d), Some(dur), Some(dd)) => {
              if dur < 0L || dd != mxf_ul_data_def_tc {
                ok = false
                break
              }
              segs.push({
                start_frame: st,
                base: b,
                drop_frame: d,
                duration_units: dur,
              })
              if data_def is None {
                data_def = Some(dd)
              }
            }
            _ => {
              ok = false
              break
            }
          }
        }
        if !ok || segs.length() != seq.components.length() {
          continue
        }
        let dd = match data_def {
          Some(x) => x
          None => continue
        }
        match Rational::make(num=tr.edit_num, den=tr.edit_den) {
          None => continue
          Some(rate) =>
            out.push(
              Track::Timecode({
                id: tr.id,
                codec: Some("mxf_tc"),
                codec_id: Some(mxf_ul_hex(dd)),
                title: None,
                language: None,
                duration: None,
                playback_duration: None,
                bitrate: None,
                start_frame: None,
                timescale: None,
                frame_duration: None,
                frame_count: None,
                flags: None,
                mxf: Some({
                  package_role: if is_mp {
                    "material"
                  } else {
                    "source"
                  },
                  package_instance_uid: mxf_ul_hex(pkg.um),
                  edit_rate: rate,
                  origin: tr.origin,
                  segments: segs,
                }),
                created: None,
                modified: None,
              }),
            )
        }
      }
    }
  }
  Some(out)
}

///|
/// 报告：分区包不合规 / 引用步数耗尽（capped，事实不全）→ 空报告；包引用关系不可证（Preface → ContentStorage 链断或冲突、
/// ContentStorage 没列任何包）→ 空报告；OP 不是 1a 且 19.02 没列任何 ECD → 空报告；
/// 19.02 列了 ECD 但任一条关联不可证（引用找不到唯一对象 / 必需项 27.01·3F.07 缺失·错长·冲突·失映射 / Linked UMID 被共用）→ 空报告。
/// 只从「文件包」（ContentStorage 列出 + 19.02 列的内嵌 ECD 指认 / 有描述符归属的源包）出轨；外部本质（BodySID 0）的包不出、不计本文件媒体；
/// 素材包只贡献时长（OP1a：素材包 SourceClip 指向唯一文件包与轨），素材包与源包不重复算；同一轨在包的 Tracks 数组里重复出现只出一次；
/// 轨对象被两个包复用（pkg_conflict）、描述符给不出媒体类型、视频尺寸 / 布局证不出的轨不出。孤立 ECD（不在 19.02 批里）不参与。
/// 头元数据曾截断 / 触上限 / BER 出错 / 引用有冲突 → 不借素材包回退时长，只用文件包轨自己的 Sequence 或描述符的 Container Duration。
/// 已证时间码轨（整轨校验 tc_good）追加在音视频之后，材料包在源包前（mxf_tc_public）；不进总时长 / 总码率。
fn mxf_report(
  container~ : Container,
  file_size~ : Int64,
  layout~ : MxfLayout,
) -> Report {
  let tracks : Array[Track] = []
  if layout.bad_pack {
    return {
      container,
      file_size,
      duration: None,
      bitrate: None,
      tags: [],
      tracks: [],
      chapters: [],
      profile: None,
      is_streamable: None,
      created: None,
      modified: None,
      header_size: None,
      data_size: None,
      footer_size: None,
      stream_size: None,
      container_version: None,
      bitrate_mode: None,
    }
  }
  mxf_attach(layout)
  if layout.capped {
    // 步数耗尽：引用关系没补完，报告的事实不全 → 不出
    return {
      container,
      file_size,
      duration: None,
      bitrate: None,
      tags: [],
      tracks: [],
      chapters: [],
      profile: None,
      is_streamable: None,
      created: None,
      modified: None,
      header_size: None,
      data_size: None,
      footer_size: None,
      stream_size: None,
      container_version: None,
      bitrate_mode: None,
    }
  }
  // 可证的包引用关系：Preface 的 3B.03 必须指向 ContentStorage 的 Instance UID，且它的 Packages 批非空；
  // 只有批里列出的包才参与出轨（孤立包、别的同型包一律不收）
  let trusted = mxf_trusted(layout)
  if trusted.length() == 0 {
    layout.bad_order = layout.bad_order + 1
    return {
      container,
      file_size,
      duration: None,
      bitrate: None,
      tags: [],
      tracks: [],
      chapters: [],
      profile: None,
      is_streamable: None,
      created: None,
      modified: None,
      header_size: None,
      data_size: None,
      footer_size: None,
      stream_size: None,
      container_version: None,
      bitrate_mode: None,
    }
  }
  let trusted_set : Map[Int64, Array[Bytes]] = Map([])
  for p in trusted {
    if !mxf_step(layout~) {
      return mxf_empty_report(container~, file_size~)
    }
    ignore(mxf_set_add(trusted_set, p, layout~))
  }
  // 19.02 写了但批坏 / 项失映射 → 不能当「没有 ECD」放过筛选
  if layout.cs_ecds_bad {
    return mxf_empty_report(container~, file_size~)
  }
  // EssenceContainerData（A.5 行 6857–6871）：27.01 Linked Package UID（32 字节）与 3F.07 BodySID（UInt32）都是 Req，BodySID 0 = 本质在文件外。
  // 只认 ContentStorage 19.02（行 6830 / 10542）列出的 ECD，逐个引用按 Instance UID 索引查一次（不再对每个引用扫全部 ECD）：
  // · 19.02 没列任何 ECD：OP1a → 不靠 ECD 筛（ecd_filter = false）；非 OP1a → 包关系不可证 → 空报告；
  // · 列了的引用找不到恰好一个可引用的 ECD 对象（不存在 / UID 重复过）→ 不可证 → 空报告；
  // · 列了的 ECD 必需项缺失 / 错长 / 冲突 / 有项失映射（bad）→ 关联不可证 → 空报告（不能因为关联失效就放宽筛选）；
  // · Linked Package UID 被两个包共用 → 不可证 → 空报告；
  // · BodySID 0 = 外部本质 → 它指的包不出轨（不计本文件媒体、不读文件）；非零 = 内嵌 → 进 ecd_pkgs；
  // · 没被 19.02 列的 ECD（孤立）不参与。
  let ecd_pkgs : Map[Int64, Array[Bytes]] = Map([])
  let listed_seen : Map[Int64, Array[Bytes]] = Map([])
  let mut listed = 0
  for u in layout.cs_ecds {
    if !mxf_step(layout~) {
      return mxf_empty_report(container~, file_size~)
    }
    if !mxf_set_add(listed_seen, u, layout~) {
      // 重复引用同一条：只算一次
      layout.dup_um = layout.dup_um + 1
      continue
    }
    listed = listed + 1
    // 恰好一个可引用的 ECD 对象
    let mut hit = -1
    let mut n = 0
    match layout.idx_ecd.get(mxf_um_hash(u)) {
      None => ignore(mxf_step(layout~))
      Some(bucket) =>
        for i in bucket {
          if !mxf_step(layout~) {
            return mxf_empty_report(container~, file_size~)
          }
          let e = layout.ecds[i.to_int()]
          if e.um == u && !mxf_is_ambiguous(layout, e.um) {
            n = n + 1
            if hit < 0 {
              hit = i
            }
          }
        }
    }
    if n != 1 {
      layout.cs_ecds_bad = true
      layout.bad_order = layout.bad_order + 1
      continue
    }
    let e = layout.ecds[hit.to_int()]
    if e.bad {
      layout.cs_ecds_bad = true
      layout.bad_order = layout.bad_order + 1
      continue
    }
    // bad = false → linked_pkg 与 body_sid 都读得出
    let linked = e.linked_pkg.unwrap_or(b"")
    let body = e.body_sid.unwrap_or(0L)
    if mxf_is_ambiguous_umid(layout, linked) {
      layout.cs_ecds_bad = true
      layout.bad_order = layout.bad_order + 1
    } else if body != 0L {
      ignore(mxf_set_add(ecd_pkgs, linked, layout~))
    }
  }
  if layout.cs_ecds_bad {
    return mxf_empty_report(container~, file_size~)
  }
  // 19.02 列了（哪怕全是外部 ECD）→ 按内嵌 ECD 筛文件包；没列 → 非 OP1a 不可证
  let ecd_filter = listed > 0
  if !ecd_filter && !layout.op_is_1a {
    return mxf_empty_report(container~, file_size~)
  }
  let trust_mp = !(layout.truncated ||
    layout.capped ||
    layout.bad_ber > 0 ||
    layout.bad_order > 0)
  let mut longest : Duration? = None
  for pi in 0..<layout.packages.length() {
    if !mxf_step(layout~) {
      return mxf_empty_report(container~, file_size~)
    }
    let p = layout.packages[pi]
    if p.kind != mxf_kind_sp {
      continue
    }
    if !mxf_set_has(trusted_set, p.um, layout~) ||
      mxf_is_ambiguous(layout, p.um) {
      continue
    }
    let pkg_umid = p.umid.unwrap_or(b"")
    // 19.02 列了 ECD → 只出内嵌 ECD 指的包（外部本质 BodySID 0 的包不出；没列任何 ECD 且 OP1a → 不筛）；
    // 这个包的 UMID 被两个不同 Instance UID 的包共用时，包本身照出（身份来自 ContentStorage 列出 + 描述符），
    // 但 Clip / ECD 按 UMID 找不到唯一包（mxf_find_pkg_umid 拒；19.02 列的 ECD 指向它 → 上面已判不可证）
    if ecd_filter && !mxf_set_has(ecd_pkgs, pkg_umid, layout~) {
      continue
    }
    let mut has_desc = false
    for di in 0..<layout.descs.length() {
      if !mxf_step(layout~) {
        return mxf_empty_report(container~, file_size~)
      }
      if layout.descs[di].pkg == p.um &&
        layout.descs[di].kind != mxf_kind_file_desc &&
        layout.descs[di].kind != mxf_kind_multi_desc {
        has_desc = true
      }
    }
    if !has_desc {
      continue
    }
    let emitted : Map[Int64, Array[Bytes]] = Map([])
    for tum in p.tracks {
      if !mxf_step(layout~) {
        return mxf_empty_report(container~, file_size~)
      }
      let ti = mxf_find_track(layout, tum)
      if ti < 0 {
        continue
      }
      if !mxf_set_add(emitted, tum, layout~) {
        // 同一轨引用重复：补全段已记 dup_um，这里只跳过
        continue
      }
      let tr = layout.tracks[ti]
      // 轨对象被两个可信包复用 → 归属冲突，不出
      if tr.pkg_conflict {
        continue
      }
      // 描述符：本包里 Linked Track ID == 轨号、带媒体类型的第一个
      let mut dj = -1
      for di in 0..<layout.descs.length() {
        if !mxf_step(layout~) {
          return mxf_empty_report(container~, file_size~)
        }
        let d = layout.descs[di]
        if d.pkg == p.um &&
          d.linked == Some(tr.id) &&
          d.kind != mxf_kind_file_desc &&
          d.kind != mxf_kind_multi_desc {
          dj = di
          break
        }
      }
      if dj < 0 {
        continue
      }
      let desc = layout.descs[dj]
      // 时长：素材包里指向（本包 UMID, 本轨号）的轨的 Sequence 时长（按素材包轨的 Edit Rate）；
      // 没有就用本轨自己的 Sequence 时长；再没有用描述符的 Container Duration（按本轨 Edit Rate）
      let mut duration : Duration? = None
      if trust_mp {
        for mpi in 0..<layout.packages.length() {
          if !mxf_step(layout~) {
            return mxf_empty_report(container~, file_size~)
          }
          let mp = layout.packages[mpi]
          if mp.kind != mxf_kind_mp ||
            duration is Some(_) ||
            !mxf_set_has(trusted_set, mp.um, layout~) {
            continue
          }
          for mtum in mp.tracks {
            if !mxf_step(layout~) {
              return mxf_empty_report(container~, file_size~)
            }
            let mt = mxf_find_track(layout, mtum)
            if mt < 0 {
              continue
            }
            let (tp, st) = mxf_clip_target(layout, mt)
            if tp < 0 ||
              layout.packages[tp].umid.unwrap_or(b"") != pkg_umid ||
              st != tr.id {
              continue
            }
            let s = mxf_find_seq(layout, layout.tracks[mt].seq)
            if s < 0 {
              continue
            }
            duration = mxf_duration_of(
              layout.seqs[s].duration,
              layout.tracks[mt].edit_num,
              layout.tracks[mt].edit_den,
            )
            if duration is Some(_) {
              break
            }
          }
        }
      }
      if duration is None {
        let s = mxf_find_seq(layout, tr.seq)
        if s >= 0 {
          duration = mxf_duration_of(
            layout.seqs[s].duration,
            tr.edit_num,
            tr.edit_den,
          )
        }
      }
      if duration is None {
        duration = mxf_duration_of(
          desc.container_duration,
          tr.edit_num,
          tr.edit_den,
        )
      }
      // 总时长只在轨真的出出去时才累计（被拒轨——证不出尺寸 / 步数耗尽——的时长不污染已报轨）
      let (codec, codec_id) = mxf_codec(desc)
      let title = match tr.name {
        Some(n) => if n.length() > 0 { Some(n) } else { p.name }
        None => p.name
      }
      // 位深 / 色度只给 CDCI（28h）与其子类 MPEG Video（51h）：33.01 / 33.02 / 33.08 是 CDCI 的项；RGBA / Generic Picture 不冒充
      let cdci_facts = desc.kind == mxf_kind_cdci ||
        desc.kind == mxf_kind_mpeg_video
      let video_depth = if cdci_facts { desc.comp_depth } else { None }
      let video_chroma = if cdci_facts {
        mxf_chroma(desc.h_sub, desc.v_sub)
      } else {
        None
      }
      // MPEG Video（51h）是 CDCI 的子类：图片族；宽高 / 帧率仍按 FrameLayout（32.0C）政策核，不因 MPEG-2 帧编码放宽
      if desc.kind == mxf_kind_picture ||
        desc.kind == mxf_kind_cdci ||
        desc.kind == mxf_kind_rgba ||
        desc.kind == mxf_kind_mpeg_video {
        // 尺寸与帧率按 Frame Layout（32.0C）核：
        // · 宽高必须来自同一个矩形（Display → Sampled → Stored，显示矩形优先），不拼接；三个矩形各自成对、各自按表换算；
        // · 三张高度表同构（Stored 行 9565 / Sampled 9592 / Display 9676）：布局 1/2 → 矩形高是场高，帧高 = 2 × 场高；0/3/4 → 就是帧高；
        //   布局缺失 / 非 0–4 / 非 1 字节 → 不猜，不出轨；
        // · 帧率取描述符的 30.01 Sample Rate（G.2.2）：布局 0/2/3（矩形 = 帧）→ Sample Rate；1/4（矩形 = 场）→ Sample Rate / 2；
        //   不拿轨的 Edit Rate 折半；Sample Rate 缺失 / 非法 → 帧率不猜；隔行：0 → 逐行，1–4 → 隔行。
        // 宽高 1..=65535、2 × 场高不溢出；都证不出就不出轨（VideoTrack 的宽高不是可空字段）。
        let rect = mxf_video_rect(desc)
        match rect {
          None => ()
          Some((w, h)) =>
            match mxf_frame_height(desc.frame_layout, h) {
              None => ()
              Some(frame_h) =>
                if w > 0 && w <= 65535 && frame_h > 0 && frame_h <= 65535 {
                  if !mxf_step(layout~) {
                    return mxf_empty_report(container~, file_size~)
                  }
                  tracks.push(
                    Track::Video({
                      id: tr.id,
                      codec,
                      codec_id,
                      title,
                      language: None,
                      duration,
                      playback_duration: duration,
                      // 码率：本质容器该轨 GC 元素载荷字节 × 8 ÷ 轨时长（mxf_essence.mbt；走查完整才有）
                      bitrate: mxf_essence_bitrate(
                        layout,
                        tr.track_number,
                        duration,
                      ),
                      width: w,
                      height: frame_h,
                      frame_rate: mxf_frame_rate(
                        desc.frame_layout,
                        desc.sample_num,
                        desc.sample_den,
                        edit_num=tr.edit_num,
                        edit_den=tr.edit_den,
                      ),
                      bit_depth: video_depth,
                      chroma_subsampling: video_chroma,
                      color: None,
                      static_hdr: None,
                      rotation: None,
                      interlaced: mxf_interlaced(desc.frame_layout),
                      // 采样计时：GC 元素数（一元素一帧）、间隔 = 编辑率分之一（mxf_essence.mbt；走查完整才有）
                      sampling: mxf_essence_sampling(
                        layout,
                        tr.track_number,
                        tr.edit_num,
                        tr.edit_den,
                      ),
                      // 档位 / 级别：首个元素载荷头的 MPEG-1/2 序列头 + 扩展（mxf_essence.mbt；其它编码 None）
                      profile: mxf_essence_mpeg_grade(layout, tr.track_number).0,
                      level: mxf_essence_mpeg_grade(layout, tr.track_number).1,
                      tier: None,
                      created: None,
                      modified: None,
                      ref_frames: None,
                      matrix_default: mxf_essence_mpeg_matrix_default(
                        layout,
                        tr.track_number,
                      ),
                      // 1.4：首个 GOP 头（同一 m12_facts 解析）
                      mpeg2_gop_timecode: mxf_essence_mpeg_gop(
                        layout,
                        tr.track_number,
                      ).0,
                      mpeg2_first_gop_closed: mxf_essence_mpeg_gop(
                        layout,
                        tr.track_number,
                      ).1,
                      // 1.5：VBV 缓冲区大小（同一 m12_facts 解析）
                      vbv_buffer_size: mxf_essence_mpeg_vbv(
                        layout,
                        tr.track_number,
                      ),
                      // 1.6：图像头 GOP 长度与 B 帧标志（逐元素 6 字节头扫描）
                      mpeg2_gop_length: mxf_essence_mpeg_gop_scan(
                        layout,
                        tr.track_number,
                      ).0,
                      mpeg2_b_frames: mxf_essence_mpeg_gop_scan(
                        layout,
                        tr.track_number,
                      ).1,
                      // 1.7：本质封装（描述符 Essence UL 精确匹配：D-10 Picture → frame）
                      mxf_wrapping: mxf_wrapping_of(desc.essence_ul),
                      alternate_group: None,
                      stream_size: None,
                      default: None,
                      cabac: None,
                      forced: None,
                      bitrate_mode: None,
                      stored_width: None,
                      stored_height: None,
                      first_packet_order: None,
                    }),
                  )
                  longest = mxf_longest_of(longest, duration)
                }
            }
        }
      } else if desc.kind == mxf_kind_sound ||
        desc.kind == mxf_kind_wave ||
        desc.kind == mxf_kind_aes3 {
        // 采样率：有理数恰为整数 Hz 才报（AudioTrack.sample_rate 是 Int32）
        let sample_rate : Int32? = match (desc.audio_num, desc.audio_den) {
          (n, d) if n > 0L && d > 0L && n % d == 0L && n / d <= 1_000_000L =>
            Some((n / d).to_int())
          _ => None
        }
        let bit_depth = match desc.quant {
          Some(q) if q >= 1 && q <= 64 => Some(q)
          _ => None
        }
        if !mxf_step(layout~) {
          return mxf_empty_report(container~, file_size~)
        }
        tracks.push(
          Track::Audio({
            id: tr.id,
            codec,
            codec_id,
            title,
            language: None,
            duration,
            playback_duration: duration,
            // 码率：本质容器该轨 GC 元素载荷字节 × 8 ÷ 轨时长（mxf_essence.mbt；走查完整才有）
            bitrate: mxf_essence_bitrate(layout, tr.track_number, duration),
            channels: match desc.channels {
              Some(c) if c >= 1 && c <= 65535 => Some(c)
              _ => None
            },
            sample_rate,
            bit_depth,
            // 每声道采样数：PCM 本质载荷字节 ÷（声道 × 每样本字节），只在整除时给（mxf_essence.mbt）
            samples: mxf_essence_pcm_samples(
              layout,
              tr.track_number,
              desc.channels,
              bit_depth,
            ),
            created: None,
            modified: None,
            ac3_acmod: None,
            ac3_lfeon: None,
            ac3_bsid: None,
            mp3_version: None,
            mp3_layer: None,
            aac_profile: None,
            samples_per_frame: None,
            block_align: None,
            default: None,
            alternate_group: None,
            // 1.3：本质容器该轨 GC 元素载荷字节（与码率同一来源）
            stream_size: mxf_essence_payload_bytes(layout, tr.track_number),
            // 1.7：本质封装（描述符 Essence UL 精确匹配：AES3 / BWF PCM → frame_aes）
            mxf_wrapping: mxf_wrapping_of(desc.essence_ul),
            aac_object_type: None,
            sbr: None,
            // 1.3：PCM 且采样数可算（整除）→ 块对齐恒定 → 恒定码率；其它不判
            bitrate_mode: match
              (
                codec,
                mxf_essence_pcm_samples(
                  layout,
                  tr.track_number,
                  desc.channels,
                  bit_depth,
                ),
              ) {
              (Some("pcm"), Some(_)) => Some("cbr")
              _ => None
            },
            encoder: None,
            ac3_service_kind: None,
            first_packet_order: None,
          }),
        )
        longest = mxf_longest_of(longest, duration)
      } else {
        // Generic Data Essence Descriptor：只报标识
        if !mxf_step(layout~) {
          return mxf_empty_report(container~, file_size~)
        }
        tracks.push(
          Track::Data({
            id: tr.id,
            codec,
            codec_id,
            title,
            language: None,
            duration,
            playback_duration: duration,
            bitrate: None,
            handler: None,
            created: None,
            modified: None,
          }),
        )
        longest = mxf_longest_of(longest, duration)
      }
    }
  }
  // ⑥ 已证时间码轨接公开报告（mxf_tc_api1）：只出 tc_good；材料包在源包前、包内按引用顺序；追加在音视频之后，
  //    不进总时长 / 总码率；预算耗尽 → None → 空报告。
  //    没有已证候选（tc_good 空）→ 不走接线、不扫包：时间码路径零花销，原音视频报告的步数不受无时间码文件影响
  if layout.tc_good.length() > 0 {
    match mxf_tc_public(layout~, trusted_set~, ecd_pkgs~, ecd_filter~) {
      None => return mxf_empty_report(container~, file_size~)
      Some(tc_tracks) =>
        for tc in tc_tracks {
          tracks.push(tc)
        }
    }
  }
  // 出轨期间预算耗尽（上面每步都查，这里兜底）→ 事实不全，空报告
  if layout.capped {
    return mxf_empty_report(container~, file_size~)
  }
  Report::{
    container,
    file_size,
    duration: longest,
    bitrate: iso_total_bitrate(file_size, longest, tracks),
    tags: mxf_essence_tag(layout),
    tracks,
    chapters: [],
    // 容器 profile = 头分区包的 Operational Pattern；修改时间 = Preface 的 Last Modified Date；MXF 没有头尾流式布局语义
    profile: mxf_op_name(layout.op_ul),
    is_streamable: None,
    created: None,
    modified: if layout.modified_unix >= 0L {
      Some(layout.modified_unix)
    } else {
      None
    },
    header_size: None,
    data_size: None,
    footer_size: None,
    stream_size: None,
    container_version: None,
    bitrate_mode: None,
  }
}

///|
/// 总时长：取更长的（只在轨真的出出去时累计；None 不覆盖已有值）。
fn mxf_longest_of(cur : Duration?, d : Duration?) -> Duration? {
  match (cur, d) {
    (None, x) => x
    (Some(c), Some(x)) => if mxf_dur_gt(x, c) { Some(x) } else { Some(c) }
    (Some(c), None) => Some(c)
  }
}

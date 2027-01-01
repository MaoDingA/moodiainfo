// mxf_op1a_file1 白盒 → mxf_avdesc1 补强（夹具不动；只改注释 / 标题 / 断言 + 追加对照）：用首份自制 OP1a 文件的真实头字节做内存夹具，
// 按产品的解析链分步对照：
// ① Header Partition Pack → ② Primer → ③ Header Metadata 集合链（Preface → ContentStorage → Package → Track → Sequence →
// SourceClip → Descriptor）→ ④ mxf_report 的轨。夹具字节只读取自 C/samples/mpeg2_pcm_op1a.mxf（900153 B，SHA f8f0e13a…）：
// [0, 0x200) 分区包 + KLV Fill；[0x200, 0x1800) = HeaderByteCount 5632 圈出的头元数据窗（ST 377-1 §7.2：从 Primer 键首字节起算，
// 行 2436–2446）；[0x1A00, 0x1B00) 首个 Body 分区包。每步独立用例，首处失败不遮盖后续。
// 已核事实：分区包 major 1 / KAG 512 / This=Previous=0 / HeaderByteCount 5632 / OP 06.0E.2B.34.04.01.01.01.0D.01.02.01.01.01.09.00 /
// 本质容器 3 项；Primer 100 项 × 18；集合项用 §6.3.5 第 1 种形式「2 字节标签 + 2 字节长度」（产品 key[5]=53h 走 two_byte_len）；
// MediaInfo 26.12 报 MPEG-2 320×240 25fps + PCM 48kHz 双声道（C/work/mi）；U 的 CLI 只报 mxf 零轨（C/work/u）。
// 期望按事实写（至少视频 + 音频两条轨）；当前产品若为 0 → 正式红例，不改成现行为凑绿。
// 勘误（mxf_avdesc1，对 X 交报）：表17 行 4220–4221，14h 是 Timecode Component、41h 才是 DM Segment；47h 是 AES3 Audio Essence
// Descriptor（ST 382:2023 A.2 / Table A.3 / A.4，Wave 子类；Groups Register 登记名 AES3 PCM Descriptor，parent 0148），不是 PCM 的同义词
//——3D.06 缺失时按 ST 382 §7.2.1 解码器应按 04.02.02.01.01.00.00.00（非压缩）处理；51h 是 MPEG Video Descriptor（CDCI 子类，
// Groups Register MPEGVideoDescriptor parent 0128，SMPTE 381M / ST 381），32.01 = 06.0E.2B.34.04.01.01.03.04.01.02.02.01.01.11.00 =
// Labels Register「MPEG-2 MP-ML Long GOP」（ISO 13818-2）。51h 集合里有 32.0C FrameLayout = 0（FULL_FRAME；X 的 header_scan.mbtx:152 k<16
// 只列前 16 项、尾部 135 字节未列，初版据此误判「缺失→视频不出」，已纠正：帧高 240、帧率 25/1）。时间码轨（14h Timecode Component →
// 45h 链，41h 才是 DM Segment）另列，本单不实现。

///|
/// [0, 0x200) 真实字节：Header Partition Pack（键 06 0E 2B 34 02 05 01 01 0D 01 02 01 01 02 04 00，BER 83 00 00 88）+ KLV Fill Item（0x9C，336 B）
let of_pack_fill_hex : String = "060e2b34020501010d0102010102040083000088000100030000020000000000" +
  "00000000000000000000000000000000000db600000000000000160000000000" +
  "0000000000000000000000000000000000000000060e2b34040101010d010201" +
  "010109000000000300000010060e2b34040101020d01030102046001060e2b34" +
  "040101010d01030102060300060e2b34040101030d010301027f0100060e2b34" +
  "0101010203010210010000008300015000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000"

///|
/// [0x200, 0x1800) 真实字节：Primer（0x200，1808 B）+ Fill（0x923，201 B）+ 结构集合
let of_meta_hex : String = "060e2b34020501010d0102010105010082071000000064000000123c0a060e2b" +
  "340101010101011502000000003b02060e2b340101010207020110020400003b" +
  "05060e2b340101010203010201050000003b07060e2b34010101020301020104" +
  "0000003b06060e2b340101010206010104060400003b03060e2b340101010206" +
  "010104020100003b09060e2b340101010501020203000000003b0a060e2b3401" +
  "01010501020210020100003b0b060e2b340101010501020210020200003c0906" +
  "0e2b340101010205200701010000003c01060e2b340101010205200701020100" +
  "003c02060e2b340101010205200701030100003c03060e2b3401010102052007" +
  "01040000003c04060e2b340101010205200701050100003c05060e2b34010101" +
  "0205200701070000003c06060e2b340101010207020110020300003c07060e2b" +
  "3401010102052007010a0000003c08060e2b3401010102052007010601000019" +
  "01060e2b340101010206010104050100001902060e2b34010101020601010405" +
  "0200002701060e2b340101010206010106010000003f07060e2b340101010401" +
  "030404000000004401060e2b340101010101011510000000004405060e2b3401" +
  "01010207020110010300004404060e2b34010101020702011002050000440206" +
  "0e2b340101010101030302010000004403060e2b340101010206010104060500" +
  "004701060e2b340101010206010104020300004801060e2b3401010102010701" +
  "01000000004804060e2b340101010201040103000000004b01060e2b34010101" +
  "0205300405000000004b02060e2b340101010207020103010300004803060e2b" +
  "340101010206010104020400000201060e2b3401010102040701000000000002" +
  "02060e2b340101010207020201010300001001060e2b34010101020601010406" +
  "0900001201060e2b340101010207020103010400001101060e2b340101010206" +
  "010103010000001102060e2b340101010206010103020000001501060e2b3401" +
  "01010207020103010500001502060e2b34010101020404010102060000150306" +
  "0e2b340101010104040101050000003f01060e2b340101010406010104060b00" +
  "003006060e2b340101010506010103050000003001060e2b3401010101040601" +
  "01000000003002060e2b340101010104060102000000003004060e2b34010101" +
  "020601010401020000320c060e2b34010101010401030104000000320d060e2b" +
  "340101010204010302050000003203060e2b3401010101040105020200000032" +
  "02060e2b340101010104010502010000003216060e2b34010101050401030208" +
  "0000003205060e2b340101010104010501080000003204060e2b340101010104" +
  "010501070000003206060e2b340101010104010501090000003207060e2b3401" +
  "010101040105010a0000003209060e2b3401010101040105010c000000320806" +
  "0e2b3401010101040105010b000000320a060e2b3401010101040105010d0000" +
  "00320b060e2b3401010101040105010e0000003217060e2b3401010105040103" +
  "0207000000320e060e2b340101010104010101010000003210060e2b34010101" +
  "020401020101010200321a060e2b340101010204010201010301003219060e2b" +
  "340101010904010201010601003213060e2b3401010102041801020000000032" +
  "14060e2b340101010204180103000000003201060e2b34010101020401060100" +
  "0000003212060e2b340101010204010301060000003215060e2b340101010504" +
  "050113000000003301060e2b3401010102040105030a0000003302060e2b3401" +
  "01010104010501050000003308060e2b34010101020401050110000000330306" +
  "0e2b340101010104010501060000003307060e2b340101010204180104000000" +
  "003304060e2b340101010104010503030000003305060e2b3401010101040105" +
  "03040000003306060e2b340101010204010503050000003d02060e2b34010101" +
  "0404020301040000003d03060e2b340101010504020301010100003d04060e2b" +
  "340101010104020101030000003d07060e2b340101010504020101040000003d" +
  "01060e2b340101010404020303040000003d06060e2b34010101020402040200" +
  "0000003f0b060e2b340101010505300406000000003f0c060e2b340101010507" +
  "020103010a00003f0d060e2b340101010507020201010200003f05060e2b3401" +
  "01010404060201000000003f06060e2b340101010401030405000000003f0806" +
  "0e2b340101010404040401010000003f09060e2b340101010504040401060000" +
  "003f0a060e2b340101010504040402050000008000060e2b3401010105040106" +
  "02010b00008003060e2b340101010504010602010500008004060e2b34010101" +
  "0504010602010600008006060e2b340101010504010602010800008007060e2b" +
  "340101010504010602010a00008008060e2b340101010504010602010900003d" +
  "09060e2b340101010504020303050000003d0a060e2b34010101050402030201" +
  "000000060e2b34010101020301021001000000830000c9000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "060e2b34025301010d01010101012f0081ba3c0a0010adab44242f254dc792ff" +
  "000b000000003b02000807ea0101000000003b05000201033b07000400000001" +
  "3b0600180000000100000010adab44242f254dc792ff000c000000003b030010" +
  "adab44242f254dc792ff000d000000003b090010060e2b34040101010d010201" +
  "010109003b0a00380000000300000010060e2b34040101020d01030102046001" +
  "060e2b34040101010d01030102060300060e2b34040101030d010301027f0100" +
  "3b0b00080000000000000000060e2b34025301010d0101010101300081c63c0a" +
  "0010adab44242f254dc792ff000c000000003c090010adab44242f254dc792ff" +
  "000c000000013c01000e00460046006d00700065006700003c020016004f0050" +
  "003100610020004d007500780065007200003c03000a003f0001006600000000" +
  "3c04001200360033002e0031002e00310030003200003c08001c004c00610076" +
  "00660020002800640061007200770069006e002900003c050010adab44242f25" +
  "4dc792ff29bd000c00023c06000807ea0101000000003c07000a003f00010066" +
  "00000000060e2b34025301010d010101010118005c3c0a0010adab44242f254d" +
  "c792ff000d00000000190100280000000200000010adab44242f254dc792ff00" +
  "0100000000adab44242f254dc792ff0002000000011902001800000001000000" +
  "10adab44242f254dc792ff001000000000060e2b34025301010d010101010136" +
  "00818c3c0a0010adab44242f254dc792ff00010000000044010020060a2b3401" +
  "01010501010d0013ebb25d529471346eebb25d00529471346eeb004405000807" +
  "ea0101000000004404000807ea010100000000440300380000000300000010ad" +
  "ab44242f254dc792ff000900000000adab44242f254dc792ff000900000001ad" +
  "ab44242f254dc792ff000900000002060e2b34025301010d01010101013b0050" +
  "3c0a0010adab44242f254dc792ff000900000000480100040000000148040004" +
  "000000004b01000800000019000000014b020008000000000000000048030010" +
  "adab44242f254dc792ff000600000000060e2b34025301010d01010101010f00" +
  "503c0a0010adab44242f254dc792ff00060000000002010010060e2b34040101" +
  "0101030201010000000202000800000000000000321001001800000001000000" +
  "10adab44242f254dc792ff000400000000060e2b34025301010d010101010114" +
  "004b3c0a0010adab44242f254dc792ff00040000000002010010060e2b340401" +
  "0101010302010100000002020008000000000000003215010008000000000000" +
  "00001502000200191503000100060e2b34025301010d01010101013b00503c0a" +
  "0010adab44242f254dc792ff0009000000014801000400000002480400040000" +
  "00004b01000800000019000000014b020008000000000000000048030010adab" +
  "44242f254dc792ff000600000001060e2b34025301010d01010101010f00503c" +
  "0a0010adab44242f254dc792ff00060000000102010010060e2b340401010101" +
  "03020201000000020200080000000000000032100100180000000100000010ad" +
  "ab44242f254dc792ff000300000001060e2b34025301010d010101010111006c" +
  "3c0a0010adab44242f254dc792ff00030000000102010010060e2b3404010101" +
  "0103020201000000020200080000000000000032120100080000000000000000" +
  "11010020060a2b340101010501010d0013ebb25d529471346eebb25d00529471" +
  "346eeb011102000400000002060e2b34025301010d01010101013b00503c0a00" +
  "10adab44242f254dc792ff000900000002480100040000000348040004000000" +
  "004b01000800000019000000014b020008000000000000000048030010adab44" +
  "242f254dc792ff000600000002060e2b34025301010d01010101010f00503c0a" +
  "0010adab44242f254dc792ff00060000000202010010060e2b34040101010103" +
  "020202000000020200080000000000000032100100180000000100000010adab" +
  "44242f254dc792ff000300000002060e2b34025301010d010101010111006c3c" +
  "0a0010adab44242f254dc792ff00030000000202010010060e2b340401010101" +
  "0302020200000002020008000000000000003212010008000000000000000011" +
  "010020060a2b340101010501010d0013ebb25d529471346eebb25d0052947134" +
  "6eeb011102000400000003060e2b34025301010d0101010101370081a03c0a00" +
  "10adab44242f254dc792ff00020000000144010020060a2b340101010501010d" +
  "0013ebb25d529471346eebb25d00529471346eeb014405000807ea0101000000" +
  "004404000807ea010100000000440300380000000300000010adab44242f254d" +
  "c792ff000900000003adab44242f254dc792ff000900000004adab44242f254d" +
  "c792ff00090000000547010010adab44242f254dc792ff000700000000060e2b" +
  "34025301010d01010101014400603c0a0010adab44242f254dc792ff00070000" +
  "000030010008000000190000000130040010060e2b34040101030d010301027f" +
  "01003f0100280000000200000010adab44242f254dc792ff000e00000000adab" +
  "44242f254dc792ff000e00000001060e2b34025301010d01010101013b00503c" +
  "0a0010adab44242f254dc792ff00090000000348010004000000014804000400" +
  "0000004b01000800000019000000014b020008000000000000000048030010ad" +
  "ab44242f254dc792ff000600000003060e2b34025301010d01010101010f0050" +
  "3c0a0010adab44242f254dc792ff00060000000302010010060e2b3404010101" +
  "0103020101000000020200080000000000000032100100180000000100000010" +
  "adab44242f254dc792ff000400000003060e2b34025301010d01010101011400" +
  "4b3c0a0010adab44242f254dc792ff00040000000302010010060e2b34040101" +
  "0101030201010000000202000800000000000000321501000800000000000000" +
  "001502000200191503000100060e2b34025301010d01010101013b00503c0a00" +
  "10adab44242f254dc792ff000900000004480100040000000248040004150105" +
  "004b01000800000019000000014b020008000000000000000048030010adab44" +
  "242f254dc792ff000600000004060e2b34025301010d01010101010f00503c0a" +
  "0010adab44242f254dc792ff00060000000402010010060e2b34040101010103" +
  "020201000000020200080000000000000032100100180000000100000010adab" +
  "44242f254dc792ff000300000004060e2b34025301010d010101010111006c3c" +
  "0a0010adab44242f254dc792ff00030000000402010010060e2b340401010101" +
  "0302020100000002020008000000000000003212010008000000000000000011" +
  "0100200000000000000000000000000000000000000000000000000000000000" +
  "0000001102000400000000060e2b34025301010d01010101015100830001233c" +
  "0a0010adab44242f254dc792ff000e0000000030060004000000023001000800" +
  "0000190000000130040010060e2b34040101020d010301020460013203000400" +
  "00014032020004000000f0320500040000014032040004000000f03206000400" +
  "0000003207000400000000320900040000014032080004000000f0320a000400" +
  "000000320b000400000000330100040000000833020004000000023308000400" +
  "00000233030001ff330700020000330400040000001033050004000000eb3306" +
  "0004000000e1320c000100320d00100000000200000004000000000000000032" +
  "0e0008000000040000000332010010060e2b3404010103040102020101110080" +
  "000004001e848080070001488003000100800400010080060002000c80080002" +
  "0000060e2b34025301010d01010101013b00503c0a0010adab44242f254dc792" +
  "ff000900000005480100040000000348040004160103004b0100080000001900" +
  "0000014b020008000000000000000048030010adab44242f254dc792ff000600" +
  "000005060e2b34025301010d01010101010f00503c0a0010adab44242f254dc7" +
  "92ff00060000000502010010060e2b3404010101010302020200000002020008" +
  "0000000000000032100100180000000100000010adab44242f254dc792ff0003" +
  "00000005060e2b34025301010d010101010111006c3c0a0010adab44242f254d" +
  "c792ff00030000000502010010060e2b34040101010103020202000000020200" +
  "0800000000000000321201000800000000000000001101002000000000000000" +
  "0000000000000000000000000000000000000000000000000011020004000000" +
  "00060e2b34025301010d010101010147008300006b3c0a0010adab44242f254d" +
  "c792ff000e000000013006000400000003300100080000bb8000000001300400" +
  "10060e2b34040101010d010301020603003d020001013d0300080000bb800000" +
  "00013d070004000000023d010004000000103d0a000200043d0900040002ee00" +
  "060e2b34025301010d01010101012300483c0a0010adab44242f254dc792ff00" +
  "100000000027010020060a2b340101010501010d0013ebb25d529471346eebb2" +
  "5d00529471346eeb013f070004000000013f06000400000002060e2b34010101" +
  "020301021001000000830000d300000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000"

///|
/// [0x1A00, 0x1B00) 真实字节：首个 Body Partition Pack（状态字节 04）与后续
let of_body_hex : String = "060e2b34020501010d01030104010100830000395c040000000000060e2b3404" +
  "0101030d010301027f0100000000000000000000000000000000000081000000" +
  "00000000000000000000000000060e2b34024301010d01030104010201830000" +
  "23830020060a2b340101010501010d0013ebb25d529471346eebb25d00529471" +
  "346eeb01060e2b34010101020301021001000000830001680000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000" +
  "0000000000000000000000000000000000000000000000000000000000000000"

///|
fn ofx_hex(hex : String) -> Bytes {
  let out : Array[Byte] = []
  let mut i = 0
  while i + 1 < hex.length() {
    let hi = hex[i].to_int()
    let lo = hex[i + 1].to_int()
    let h = if hi >= 97 { hi - 87 } else { hi - 48 }
    let l = if lo >= 97 { lo - 87 } else { lo - 48 }
    out.push(((h << 4) | l).to_byte())
    i = i + 2
  }
  Bytes::from_array(out)
}

///|
/// 喂完分区包 + 集合链的 layout（解析到哪一级由各用例自己再断言）。
fn ofx_layout_parsed() -> MxfLayout {
  let pf = ofx_hex(of_pack_fill_hex)
  let layout = mxf_layout_default()
  let pack = pf[20:156].to_owned()
  // 分区包是否合规由「分步①」单独断言；这里只喂
  let _ = mxf_parse_partition(pack, len=136L, want=136L, head_len=4L, layout~)
  mxf_parse_meta(ofx_hex(of_meta_hex), layout)
  layout
}

///|
test "op1a 事实：首个 Body 分区包在 0x1A00——键 06 0E 2B 34 02 05 01 01 0D 01 03 01 04 01 01 00（与头分区包的 0D 01 02 01 01 02 04 00 不同族，产品 mxf_is_header_partition_key 判否是正确行为）、BER 83 00 00 39 = 57 字节体" {
  let body = ofx_hex(of_body_hex)
  assert_eq(
    body[0:16].to_owned(),
    b"\x06\x0E\x2B\x34\x02\x05\x01\x01\x0D\x01\x03\x01\x04\x01\x01\x00",
  )
  assert_false(mxf_is_header_partition_key(body[0:16].to_owned()))
  let (len, hl, ok) = mxf_ber(body, at=16)
  assert_eq((len, hl, ok), (57L, 4, true))
}

///|
test "op1a 分步①：真实 Header Partition Pack 合规——major 1、This=Previous=0、KAG 512、HeaderByteCount 5632、OP1a、本质容器 3 项、不标 bad" {
  let pf = ofx_hex(of_pack_fill_hex)
  let layout = mxf_layout_default()
  let ok = mxf_parse_partition(
    pf[20:156].to_owned(),
    len=136L,
    want=136L,
    head_len=4L,
    layout~,
  )
  assert_true(ok)
  assert_eq(
    (layout.header_bytes, layout.op_is_1a, layout.bad_pack, layout.bad_order),
    (5632L, true, false, 0),
  )
  assert_eq(pf[20 + 64 + 0].to_int(), 0x06)
  assert_eq(pf[20 + 64 + 13].to_int(), 0x01)
  assert_eq(pf[20 + 64 + 14].to_int(), 0x09)
  assert_eq(mxf_be(pf, at=20 + 4, n=4), 512L)
  assert_eq(mxf_be(pf, at=20 + 80, n=4), 3L)
}

///|
test "op1a 分步①b：分区包后的 KLV Fill Item 被识别为 Fill（产品 mxf_is_fill_key），其长度 336、头 20，恰接到 0x200" {
  let pf = ofx_hex(of_pack_fill_hex)
  assert_eq(pf[156].to_int(), 0x06)
  assert_true(mxf_is_fill_key(pf[156:172].to_owned()))
  let (len, hl, ok) = mxf_ber(pf, at=172)
  assert_eq((len, hl, ok), (336L, 4, true))
  assert_eq(156L + 16L + hl.to_int64() + len, 512L)
}

///|
test "op1a 分步②：Primer 在窗首、100 项 × 18 字节；产品解出 100 个标签映射，含 3C0A→Instance UID、3B03→ContentStorage 引用、1901→Packages 批、4803→Track Sequence" {
  let meta = ofx_hex(of_meta_hex)
  assert_true(mxf_is_primer_key(meta[0:16].to_owned()))
  let layout = mxf_layout_default()
  mxf_parse_primer(meta[19:19 + 1808].to_owned(), layout~)
  assert_eq(layout.primer.length(), 100)
  assert_eq(layout.primer.get(0x3C0A), Some(mxf_ul_instance))
  assert_eq(layout.primer.get(0x3B03), Some(mxf_ul_content_storage))
  assert_eq(layout.primer.get(0x1901), Some(mxf_ul_cs_packages))
  assert_eq(layout.primer.get(0x4803), Some(mxf_ul_track_sequence))
}

///|
test "op1a 分步③a：集合链解析后无坏标记——bad_ber 0、truncated false、capped false、dup_um 0、cs_conflict false" {
  let layout = ofx_layout_parsed()
  assert_eq(
    (
      layout.bad_ber,
      layout.truncated,
      layout.capped,
      layout.dup_um,
      layout.cs_conflict,
    ),
    (0, false, false, 0, false),
  )
}

///|
test "op1a 分步③b：Preface 的 ContentStorage 引用与 ContentStorage 的 Instance UID 都读到且相等（可信包链的前提）" {
  let layout = ofx_layout_parsed()
  assert_true(layout.cs_ref is Some(_), msg="cs_ref missing")
  assert_true(layout.cs_um is Some(_), msg="cs_um missing")
  assert_eq(layout.cs_ref, layout.cs_um)
}

///|
test "op1a 分步③c：ContentStorage 的 Packages 批非空；Package 集合 ≥ 2（Material + Source）" {
  let layout = ofx_layout_parsed()
  assert_true(
    layout.cs_pkgs.length() >= 1,
    msg="cs_pkgs=\{layout.cs_pkgs.length()}",
  )
  assert_true(
    layout.packages.length() >= 2,
    msg="packages=\{layout.packages.length()}",
  )
}

///|
test "op1a 分步③d：Timeline Track 集合 ≥ 2、Sequence ≥ 2、SourceClip ≥ 2、Descriptor ≥ 2（视频 + 音频各一条链；时间码轨另算）" {
  let layout = ofx_layout_parsed()
  assert_true(
    layout.tracks.length() >= 2,
    msg="tracks=\{layout.tracks.length()}",
  )
  assert_true(layout.seqs.length() >= 2, msg="seqs=\{layout.seqs.length()}")
  assert_true(layout.clips.length() >= 2, msg="clips=\{layout.clips.length()}")
  assert_true(layout.descs.length() >= 2, msg="descs=\{layout.descs.length()}")
}

///|
test "op1a 分步③f【X 的第一个失效处】：SourcePackage 的描述符链 = MultipleDescriptor(44h) → 子描述符 AES3 Audio Essence(47h, Wave 子类, ST 382 行 1293) + MPEG Video(51h, CDCI 子类, SMPTE 381M)；期望 layout.descs 含这两种" {
  let layout = ofx_layout_parsed()
  let mut has_pcm = false
  let mut has_mpeg = false
  let mut has_multi = false
  for d in layout.descs {
    if d.kind == 0x47 {
      has_pcm = true
    }
    if d.kind == 0x51 {
      has_mpeg = true
    }
    if d.kind == mxf_kind_multi_desc {
      has_multi = true
    }
  }
  let mut kinds = ""
  for d in layout.descs {
    kinds = kinds + " " + d.kind.to_int().to_string()
  }
  assert_eq(
    (has_multi, has_pcm, has_mpeg),
    (true, true, true),
    msg="descs=\{layout.descs.length()} kinds=\{kinds}",
  )
}

///|
test "op1a 分步③e：可信包（mxf_trusted）非空" {
  let layout = ofx_layout_parsed()
  let trusted = mxf_trusted(layout)
  assert_true(trusted.length() >= 1, msg="trusted=\{trusted.length()}")
}

///|
test "op1a 分步③g：报告装配后 bad_order 应为 0；当前 = 2（MultipleDescriptor 下两条子描述符引用在 descs 里找不到，各 +1）" {
  let layout = ofx_layout_parsed()
  let _ = mxf_report(container=Container::Mxf, file_size=900153L, layout~)
  assert_eq(
    layout.bad_order,
    0,
    msg="bad_order=\{layout.bad_order}（attach：mxf_find_desc 对 0x51 / 0x47 子描述符返回 -1）",
  )
}

///|
test "op1a 分步④：mxf_report 出至少 2 条轨（视频 + 音频）；当前产品若 0 条 → 正式红例" {
  let layout = ofx_layout_parsed()
  let r = mxf_report(container=Container::Mxf, file_size=900153L, layout~)
  assert_true(
    r.tracks.length() >= 2,
    msg="tracks=\{r.tracks.length()} bad_pack=\{layout.bad_pack} bad_order=\{layout.bad_order} capped=\{layout.capped} trusted=\{mxf_trusted(layout).length()} pkgs=\{layout.packages.length()} tracks=\{layout.tracks.length()} seqs=\{layout.seqs.length()} clips=\{layout.clips.length()} descs=\{layout.descs.length()}",
  )
}

///|
/// 按 kind 找描述符下标（找不到 -1）。
fn ofx_find_desc(layout : MxfLayout, kind : Int32) -> Int32 {
  let mut found = -1
  for i in 0..<layout.descs.length() {
    if layout.descs[i].kind == kind {
      found = i
    }
  }
  found
}

///|
/// 在真实头元数据窗（相对 0x200）里按偏移改字节后重新解析（夹具不动，只改副本）。
fn ofx_layout_patched(patches : Array[(Int32, Byte)]) -> MxfLayout {
  let pf = ofx_hex(of_pack_fill_hex)
  let layout = mxf_layout_default()
  let _ = mxf_parse_partition(
    pf[20:156].to_owned(),
    len=136L,
    want=136L,
    head_len=4L,
    layout~,
  )
  let m = ofx_hex(of_meta_hex)
  let arr : Array[Byte] = Array::make(m.length(), b'\x00')
  for i in 0..<m.length() {
    arr[i] = m[i]
  }
  for p in patches {
    let (at, b) = p
    arr[at] = b
  }
  mxf_parse_meta(Bytes::from_array(arr), layout)
  layout
}

///|
/// 真实 51h 集合里 32.01 的标签（MPEG-2 MP-ML Long GOP，Labels Register MPEG2MPMLLongGOP，ISO 13818-2；初版抄成 I-Frame 的 …10.00，已纠正）。
fn ofx_mpeg2_label() -> Bytes {
  b"\x06\x0E\x2B\x34\x04\x01\x01\x03\x04\x01\x02\x02\x01\x01\x11\x00"
}

///|
test "avdesc 47h 独立事实：AES3 描述符 kind 0x47、Linked Track 3、2 声道、采样率 48000/1、量化 16、Sample Rate 48000/1、3D.06 缺失、本质容器 GC Sound；编码 pcm + 缺省标签（ST 382 §7.2.1）" {
  let layout = ofx_layout_parsed()
  let i = ofx_find_desc(layout, 0x47)
  assert_true(i >= 0, msg="no 0x47 in descs")
  let d = layout.descs[i]
  assert_eq(
    (d.kind, d.linked, d.channels, d.quant),
    (0x47, Some(3), Some(2), Some(16)),
  )
  assert_eq(
    (d.audio_num, d.audio_den, d.sample_num, d.sample_den),
    (48000L, 1L, 48000L, 1L),
  )
  assert_eq(d.sound_coding, None)
  assert_eq(
    d.essence_ul,
    Some(b"\x06\x0E\x2B\x34\x04\x01\x01\x01\x0D\x01\x03\x01\x02\x06\x03\x00"),
  )
  assert_eq((d.unmap, d.linked_bad), (false, false))
  assert_eq(
    mxf_codec(d),
    (Some("pcm"), Some("06.0E.2B.34.04.01.01.0A.04.02.02.01.01.00.00.00")),
  )
}

///|
test "avdesc 51h 独立事实：MPEG Video 描述符 kind 0x51、Linked Track 2、Stored/Sampled/Display 320×240、Sample Rate 25/1、32.0C FrameLayout 0（FULL_FRAME，初版误判缺失：X 扫描器只列前 16 项，32 0C 00 01 00 在 32 0D 前）、32.01 = MPEG-2 MP-ML Long GOP；编码名空 + 标签带点大写；帧高 240、帧率 25/1" {
  let layout = ofx_layout_parsed()
  let i = ofx_find_desc(layout, 0x51)
  assert_true(i >= 0, msg="no 0x51 in descs")
  let d = layout.descs[i]
  assert_eq((d.kind, d.linked, d.frame_layout), (0x51, Some(2), Some(0)))
  assert_eq(
    (d.stored_w, d.stored_h, d.sampled_w, d.sampled_h, d.display_w, d.display_h),
    (Some(320), Some(240), Some(320), Some(240), Some(320), Some(240)),
  )
  assert_eq((d.sample_num, d.sample_den), (25L, 1L))
  assert_eq(d.picture_coding, Some(ofx_mpeg2_label()))
  assert_eq(
    d.essence_ul,
    Some(b"\x06\x0E\x2B\x34\x04\x01\x01\x02\x0D\x01\x03\x01\x02\x04\x60\x01"),
  )
  assert_eq(
    mxf_codec(d),
    (
      Some("mpeg2video"),
      Some("06.0E.2B.34.04.01.01.03.04.01.02.02.01.01.11.00"),
    ),
  )
  assert_eq(mxf_video_rect(d), Some((320, 240)))
  assert_eq(mxf_frame_height(d.frame_layout, 240), Some(240))
  let fr = mxf_frame_rate(d.frame_layout, 25L, 1L, edit_num=25L, edit_den=1L)
  match fr {
    Some(r) => assert_eq((r.num, r.den), (25L, 1L))
    None => fail("frame rate missing")
  }
}

///|
test "avdesc 报告（修复后）：恰 2 条轨 = 视频（51h：320×240 / 25/1 / 标签 MPEG-2 MP-ML Long GOP）+ 音频（47h：48000 / 2 / 16 / pcm）；bad_order 0" {
  let layout = ofx_layout_parsed()
  let r = mxf_report(container=Container::Mxf, file_size=900153L, layout~)
  assert_eq(
    (layout.bad_order, r.tracks.length()),
    // mxf_tc_api1：+2 条已证时间码轨（两包各一条，均完整）→ 4；音视频仍 视频 + 音频
    (0, 4),
    msg="bad_order=\{layout.bad_order} tracks=\{r.tracks.length()}",
  )
  let mut seen_v = false
  let mut seen_a = false
  for t in r.tracks {
    match t {
      Track::Video(v) => {
        seen_v = true
        assert_eq(
          (v.id, v.width, v.height, v.codec, v.codec_id),
          (
            2,
            320,
            240,
            Some("mpeg2video"),
            Some("06.0E.2B.34.04.01.01.03.04.01.02.02.01.01.11.00"),
          ),
        )
        match v.frame_rate {
          Some(fr) => assert_eq((fr.num, fr.den), (25L, 1L))
          None => fail("video frame rate missing")
        }
      }
      Track::Audio(a) => {
        seen_a = true
        assert_eq(
          (a.id, a.channels, a.sample_rate, a.bit_depth, a.codec),
          (3, Some(2), Some(48000), Some(16), Some("pcm")),
        )
      }
      _ => ()
    }
  }
  assert_eq((seen_v, seen_a), (true, true))
}

///|
test "avdesc 独立对照·只去掉 47h（键字节 15：47→46，不是描述符）：descs 无 0x47、bad_order 1、报告恰 1 条视频（音频不伪造）" {
  // 47h 集合键 @0x1641 → meta 相对 0x1441，字节 15（下标 14）在 0x144F
  let layout = ofx_layout_patched([(0x144F, 0x46)])
  assert_eq(ofx_find_desc(layout, 0x47), -1)
  assert_true(ofx_find_desc(layout, 0x51) >= 0)
  let r = mxf_report(container=Container::Mxf, file_size=900153L, layout~)
  assert_eq(
    (layout.bad_order, r.tracks.length()),
    // mxf_tc_api1：+2 条已证时间码轨 → 1 视频 + 2
    (1, 3),
    msg="bad_order=\{layout.bad_order} tracks=\{r.tracks.length()}",
  )
  match r.tracks[0] {
    Track::Video(v) => assert_eq(v.width, 320)
    _ => fail("expected the video track to survive")
  }
}

///|
test "avdesc 独立对照·只去掉 51h（键字节 15：51→52）：descs 无 0x51、bad_order 1，但 47h 仍有效 → 报告恰 1 条音频（一条坏不拖累另一条）" {
  // 51h 集合键 @0x13CB → meta 相对 0x11CB，字节 15 在 0x11D9
  let layout = ofx_layout_patched([(0x11D9, 0x52)])
  assert_eq(ofx_find_desc(layout, 0x51), -1)
  assert_true(ofx_find_desc(layout, 0x47) >= 0)
  let r = mxf_report(container=Container::Mxf, file_size=900153L, layout~)
  assert_eq(
    (layout.bad_order, r.tracks.length()),
    // mxf_tc_api1：+2 条已证时间码轨 → 1 音频 + 2
    (1, 3),
    msg="bad_order=\{layout.bad_order} tracks=\{r.tracks.length()}",
  )
  match r.tracks[0] {
    Track::Audio(a) => assert_eq(a.sample_rate, Some(48000))
    _ => fail("expected the audio track to survive")
  }
}

///|
test "avdesc 对照·未知编码：32.01 标签末字节 00→FF（…01.01.11.FF，登记表里没有）：51h 照解析、编码名留空、原始标识给改后的 UL；不猜编码" {
  // 32.01 值 @0x14CF..0x14DE → meta 相对末字节 0x12DE
  let layout = ofx_layout_patched([(0x12DE, 0xFF)])
  let i = ofx_find_desc(layout, 0x51)
  assert_true(i >= 0)
  assert_eq(
    mxf_codec(layout.descs[i]),
    (None, Some("06.0E.2B.34.04.01.01.03.04.01.02.02.01.01.11.FF")),
  )
  assert_eq(layout.bad_order, 0)
}

///|
test "avdesc 对照·缺映射：Primer 里 3D03 的 UL 首字节 06→05 → 3D.03 项对不上任何已知元素（不进 props、不算歧义）：采样率不猜（None）、声道 2 照出" {
  // 找 Primer 项 tag 3D 03 后紧跟 06 0E 的位置
  let m = ofx_hex(of_meta_hex)
  let mut at = -1
  for i in 19..<(m.length() - 4) {
    if m[i] == 0x3D && m[i + 1] == 0x03 && m[i + 2] == 0x06 && m[i + 3] == 0x0E {
      at = i + 2
    }
  }
  assert_true(at > 0)
  let layout = ofx_layout_patched([(at, b'\x05')])
  let i = ofx_find_desc(layout, 0x47)
  assert_true(i >= 0)
  assert_eq(
    (
      layout.descs[i].audio_num,
      layout.descs[i].audio_den,
      layout.descs[i].channels,
      layout.descs[i].unmap,
    ),
    (0L, 0L, Some(2), false),
  )
  let r = mxf_report(container=Container::Mxf, file_size=900153L, layout~)
  let mut found : AudioTrack? = None
  for t in r.tracks {
    match t {
      Track::Audio(a) => found = Some(a)
      _ => ()
    }
  }
  match found {
    Some(a) => assert_eq((a.sample_rate, a.channels), (None, Some(2)))
    None => fail("audio track missing: tracks=\{r.tracks.length()}")
  }
}

///|
test "avdesc 对照·Instance UID 冲突：47h 集合的 Instance UID 改成与 51h 相同 → 解析期判重（第二个集合不采信、dup_um +1）；装配期两条子引用都落空（bad_order 2）、0 条轨——不掩盖、不伪造" {
  // 51h 的 3C0A 值 @0x13E3（16 字节）；47h 的 3C0A 值 @0x1659（meta 相对 0x1459）。初版把 51h 的标签 + 长度当前 12 字节抄了过去、
  // 又把值打在标签上，两处偏移都错，已纠正。
  let m = ofx_hex(of_meta_hex)
  let src = m[0x13E3 - 0x200:0x13E3 - 0x200 + 16].to_owned()
  let patches : Array[(Int32, Byte)] = []
  for k in 0..<16 {
    patches.push((0x1459 + k, src[k]))
  }
  let layout = ofx_layout_patched(patches)
  // 解析期判重：第二个同 UM 的集合（47h，在文件里排在 51h 之后）不采信 → descs 无 0x47、dup_um +1
  let d47 = ofx_find_desc(layout, 0x47)
  let d51 = ofx_find_desc(layout, 0x51)
  assert_eq((d47, d51 >= 0), (-1, true))
  assert_true(layout.dup_um >= 1, msg="dup_um=\{layout.dup_um}")
  // 装配：这个 UM 现在被两个集合共用 → 谁都不能被引用；MultipleDescriptor 的两条子引用都找不到 → bad_order 2、0 条音视频轨；
  // mxf_tc_api1：描述符冲突不碰时间码 → 另出 2 条已证时间码轨 → 2
  let r = mxf_report(container=Container::Mxf, file_size=900153L, layout~)
  assert_eq(
    (layout.dup_um, layout.bad_order, r.tracks.length()),
    (1, 2, 2),
    msg="dup_um=\{layout.dup_um} bad_order=\{layout.bad_order} tracks=\{r.tracks.length()}",
  )
}

///|
test "avdesc 对照·错误引用：MultipleDescriptor 的 3F.01 批某一项改成全 FF → 该子描述符找不到（bad_order +1）、对应轨描述符解析不到（再 +1）、不掩盖；另一条轨照出" {
  // 44h 集合 @0x10FD、BER 60（1 字节）→ 值 @0x110E；项 3C0A(20)+3001(12)+3004(20) → 3F01 tag @0x1142、批值 @0x1146，
  // 首项 @0x114E（= 51h 视频 UM）、次项 @0x115E（= 47h 音频 UM）。初版偏移偏了 3 字节（0x1151 / 0x1161），已纠正。
  for (item, label) in [(0x114E, "首项(视频)"), (0x115E, "次项(音频)")] {
    let patches : Array[(Int32, Byte)] = []
    for k in 0..<16 {
      patches.push((item - 0x200 + k, 0xFF))
    }
    let layout = ofx_layout_patched(patches)
    let r = mxf_report(container=Container::Mxf, file_size=900153L, layout~)
    let mut kinds = ""
    for t in r.tracks {
      match t {
        Track::Video(v) =>
          kinds = kinds +
            " video(" +
            v.width.to_string() +
            "x" +
            v.height.to_string() +
            ")"
        Track::Audio(a) =>
          kinds = kinds + " audio(" + a.sample_rate.unwrap().to_string() + ")"
        _ => kinds = kinds + " other"
      }
    }
    assert_eq(
      (layout.bad_order, r.tracks.length()),
      // mxf_tc_api1：+2 条已证时间码轨 → 幸存的 1 条音视频 + 2
      (1, 3),
      msg="\{label}：bad_order=\{layout.bad_order} tracks=\{r.tracks.length()}\{kinds}",
    )
    // 另一条轨照出且事实正确：坏视频引用 → 音频 48000 幸存；坏音频引用 → 视频 320×240 幸存
    match r.tracks[0] {
      Track::Video(v) => {
        assert_eq(label, "次项(音频)")
        assert_eq((v.width, v.height), (320, 240))
      }
      Track::Audio(a) => {
        assert_eq(label, "首项(视频)")
        assert_eq((a.sample_rate, a.channels), (Some(48000), Some(2)))
      }
      _ => fail("unexpected track kind")
    }
  }
}

///|
/// 记录型 Reader：记录 (at, len)，给全量。
pub(all) struct OfxRecReader {
  data : Bytes
  log : Array[(Int64, Int32)]
}

///|
pub impl Reader for OfxRecReader with fn length(self : OfxRecReader) -> Int64 {
  self.data.length().to_int64()
}

///|
pub impl Reader for OfxRecReader with fn read(
  self : OfxRecReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise ReaderError {
  self.log.push((at, len))
  let n = self.data.length().to_int64()
  let to = if at + len.to_int64() > n { n } else { at + len.to_int64() }
  if at >= to {
    return b""
  }
  self.data[at.to_int():to.to_int()].to_owned()
}

///|
pub extend OfxRecReader with Reader::{length, read, read_exactly}

///|
async test "avdesc Reader 偏移 / 实回 / 上限：头夹具 6400 B 经公开 probe（2 条轨）——首请求 (0, 16) 键、头元数据窗请求恰 (512, 5632)、无请求落进本质区 [0x1B00, 6400)、请求总量 ≤ 2×文件长" {
  let pf = ofx_hex(of_pack_fill_hex)
  let meta = ofx_hex(of_meta_hex)
  let body = ofx_hex(of_body_hex)
  let file = pf + meta + body
  assert_eq(file.length(), 6400)
  let r : OfxRecReader = { data: file, log: [], }
  let report = probe(r)
  // mxf_tc_api1：+2 条已证时间码轨
  assert_eq((report.container, report.tracks.length()), (Container::Mxf, 4))
  assert_eq((r.log[0].0, r.log[0].1), (0L, 16))
  assert_true(r.log.contains((512L, 5632)), msg="log=\{r.log.length()}")
  let mut sum = 0L
  for entry in r.log {
    let (at, len) = entry
    assert_false(at >= 0x1B00L, msg="essence read at \{at}")
    sum = sum + len.to_int64()
  }
  assert_true(sum <= 2L * 6400L, msg="sum=\{sum}")
}

///|
/// 32.01 Picture Essence Coding 的 16 字节值在 meta 相对 0x12CF..0x12DE（值下标 13 = 字节 14 → 0x12DC、下标 14 = 字节 15 → 0x12DD、
/// 下标 15 = 字节 16 → 0x12DE）。真实样本：…04.01.02.02.01.01.11.00（字节 14 = 01 MP-ML、字节 15 = 11 Long GOP、字节 16 = 00）。

///|
test "mpeg2video 命名·12 个登记表叶项（Labels Register 04.01.01.03.04.01.02.02：MP-ML / 422P-ML / MP-HL / 422P-HL × I-Frame / Long GOP / No I-Frames）→ 编码名 mpeg2video、原始标识 = 该 UL" {
  // (字节 14 Profile, 字节 15 变体)：MP-ML 01.10 / 01.11 / 01.12；422P-ML 02.02 / 02.03 / 02.04；MP-HL 03.02 / 03.03 / 03.04；422P-HL 04.02 / 04.03 / 04.04；字节 16 = 00
  let leaves = [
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
  for p in leaves {
    let (profile, variant) = p
    // 32.01 值在 meta 相对 0x12CF..0x12DE：下标 13（字节 14）→ 0x12DC、下标 14（字节 15）→ 0x12DD；下标 15 样本已是 00
    let layout = ofx_layout_patched([(0x12DC, profile), (0x12DD, variant)])
    let i = ofx_find_desc(layout, 0x51)
    assert_true(i >= 0)
    let id = "06.0E.2B.34.04.01.01.03.04.01.02.02.01." +
      ofx_hex2(profile) +
      "." +
      ofx_hex2(variant) +
      ".00"
    assert_eq(
      mxf_codec(layout.descs[i]),
      (Some("mpeg2video"), Some(id)),
      msg="\{profile}.\{variant}",
    )
    let r = mxf_report(container=Container::Mxf, file_size=900153L, layout~)
    match r.tracks[0] {
      Track::Video(v) =>
        assert_eq((v.codec, v.codec_id), (Some("mpeg2video"), Some(id)))
      _ => fail("expected video track")
    }
  }
}

///|
/// 两个十六进制位（大写）。
fn ofx_hex2(b : Byte) -> String {
  let digits = "0123456789ABCDEF"
  let hi = (b.to_int() >> 4) & 0xF
  let lo = b.to_int() & 0xF
  digits[hi:hi + 1].to_owned() + digits[lo:lo + 1].to_owned()
}

///|
/// 51h 描述符的编码名核：描述符不在 → 返回 (None, None, false)（调用方另核报告无视频轨）；在 → (名, 标识, true)。
fn ofx_codec51(layout : MxfLayout) -> (String?, String?, Bool) {
  let i = ofx_find_desc(layout, 0x51)
  if i < 0 {
    return (None, None, false)
  }
  let (name, id) = mxf_codec(layout.descs[i])
  (name, id, true)
}

///|
/// 报告里有没有视频轨
fn ofx_has_video(r : Report) -> Bool {
  let mut seen = false
  for t in r.tracks {
    match t {
      Track::Video(_) => seen = true
      _ => ()
    }
  }
  seen
}

///|
/// 反例核：描述符在 → 编码名必空（标识可给）；描述符不在 → 报告里不能有视频轨。
fn ofx_assert_no_mpeg_name(layout : MxfLayout, label : String) -> Unit raise {
  let (name, _id, present) = ofx_codec51(layout)
  if present {
    assert_eq(
      name is None,
      true,
      msg="\{label}: 描述符在，编码名应空（实为 \{name is Some(_)}）",
    )
  } else {
    let r = mxf_report(container=Container::Mxf, file_size=900153L, layout~)
    assert_false(
      ofx_has_video(r),
      msg="\{label}: 描述符不在，报告不该有视频轨",
    )
  }
}

///|
test "mpeg2video 命名·反例：节点 UL（MP-HL 03.00、422P-HL 04.00）、MPEG-1、MPEG-4、IEC-HDV（组 04.01.01.08）、中间字节错、标签缺失 / 截断 / 失映射 → 编码名留空、不猜；音频 47h 不受影响" {
  // 节点：MP-HL 03.00.00 / 422P-HL 04.00.00（登记表里是 NODE，不是叶）→ 字节 14 = 03 / 04、字节 15 = 00
  for p in [(b'\x03', b'\x00'), (b'\x04', b'\x00')] {
    let (profile, variant) = p
    ofx_assert_no_mpeg_name(
      ofx_layout_patched([
        (0x12DC, profile),
        (0x12DD, variant),
        (0x12DE, b'\x00'),
      ]),
      "node \{profile}.\{variant}",
    )
  }
  // MPEG-1 Constrained Profile：…02.02.01.10.01.00（字节 14–16 = 10.01.00）
  ofx_assert_no_mpeg_name(
    ofx_layout_patched([(0x12DC, b'\x10'), (0x12DD, b'\x01'), (0x12DE, b'\x00')]),
    "mpeg1",
  )
  // MPEG-4 Part 2 Simple Studio Profile Level 1：…02.02.01.20.10.01（字节 14–16 = 20.10.01）
  ofx_assert_no_mpeg_name(
    ofx_layout_patched([(0x12DC, b'\x20'), (0x12DD, b'\x10'), (0x12DE, b'\x01')]),
    "mpeg4",
  )
  // IEC-HDV Constrained：组 04.01.01.08（字节 7 = 08）、…02.02.01.01.20.00（字节 15 = 20）
  ofx_assert_no_mpeg_name(
    ofx_layout_patched([(0x12D6, b'\x08'), (0x12DD, b'\x20'), (0x12DE, b'\x00')]),
    "iechdv",
  )
  // 字节 16 非 00（…01.01.11.01）：登记表里没有 → 不猜（防止只看前 15 字节）
  ofx_assert_no_mpeg_name(ofx_layout_patched([(0x12DE, b'\x01')]), "byte16")
  // 中间字节错（字节 9：01 → 02）：标识照给（16 字节 UL 可读），名字不猜
  let mid = ofx_layout_patched([(0x12D8, b'\x02')])
  let (mid_name, mid_id, mid_present) = ofx_codec51(mid)
  assert_eq((mid_present, mid_name, mid_id is Some(_)), (true, None, true))
  // 标签缺失：32.01 的标签改成 Primer 没有的 32 FF
  ofx_assert_no_mpeg_name(
    ofx_layout_patched([(0x12CB, b'\x32'), (0x12CC, b'\xFF')]),
    "missing",
  )
  // 截断：长度 0x10 → 0x0F（值 15 字节）
  ofx_assert_no_mpeg_name(ofx_layout_patched([(0x12CD, b'\x0F')]), "truncated")
  // 失映射：Primer 里 3201 的 UL 首字节 06 → 05（只在 Primer 区内找：Primer 值止于 meta 相对 0x723）
  let m = ofx_hex(of_meta_hex)
  let mut at = -1
  for i in 19..<0x723 {
    if m[i] == 0x32 && m[i + 1] == 0x01 && m[i + 2] == 0x06 && m[i + 3] == 0x0E {
      at = i + 2
    }
  }
  assert_true(at > 0)
  ofx_assert_no_mpeg_name(ofx_layout_patched([(at, b'\x05')]), "unmapped")
  // 音频 47h 不受影响：仍是 pcm + 缺省标识
  let base = ofx_layout_parsed()
  assert_eq(
    mxf_codec(base.descs[ofx_find_desc(base, 0x47)]),
    (Some("pcm"), Some("06.0E.2B.34.04.01.01.0A.04.02.02.01.01.00.00.00")),
  )
}

///|
test "mpeg2video 命名·按标签不按描述符种类：51h 的键改成 CDCI 28h → 标签仍是 Long GOP → 照样 mpeg2video；标签未知（11.FF）在 CDCI 下也留空" {
  let cdci = ofx_layout_patched([(0x11D9, b'\x28')])
  let i = ofx_find_desc(cdci, 0x28)
  assert_true(i >= 0)
  assert_eq(
    mxf_codec(cdci.descs[i]),
    (
      Some("mpeg2video"),
      Some("06.0E.2B.34.04.01.01.03.04.01.02.02.01.01.11.00"),
    ),
  )
  let cdci_unknown = ofx_layout_patched([(0x11D9, b'\x28'), (0x12DE, b'\xFF')])
  assert_eq(
    mxf_codec(cdci_unknown.descs[ofx_find_desc(cdci_unknown, 0x28)]).0,
    None,
  )
}

///|
/// 把 4 字节大端整数展开成 (偏移, 字节) 补丁
fn ofx_be32_patches(at : Int32, v : Int32) -> Array[(Int32, Byte)] {
  [
    (at, ((v >> 24) & 0xFF).to_byte()),
    (at + 1, ((v >> 16) & 0xFF).to_byte()),
    (at + 2, ((v >> 8) & 0xFF).to_byte()),
    (at + 3, (v & 0xFF).to_byte()),
  ]
}

///|
/// 把 16 字节 UL 展开成 (偏移, 字节) 补丁
fn ofx_ul_patches(at : Int32, hex : String) -> Array[(Int32, Byte)] {
  let u = ofx_hex(hex)
  let out : Array[(Int32, Byte)] = []
  for i in 0..<u.length() {
    out.push((at + i, u[i]))
  }
  out
}

///|
fn ofx_video_track(r : Report) -> VideoTrack raise {
  for t in r.tracks {
    match t {
      Track::Video(v) => return v
      _ => ()
    }
  }
  fail("没有视频轨")
}

///|
test "cdci VC-3 / DNxHR：32.01 = 06.0E.2B.34.04.01.01.0A.04.01.02.02.71.26.00.00（ffmpeg 以 dnxhr_hq 写出的 DNxHR HQ 本质编码标签）→ codec vc3、标签照旧；宽高取 Display 矩形（Stored 320×240 不动、Display 改 1920×1080）→ 1920×1080；端到端报告同；同一 VC-3 组的 Application 字节 01 变体同样 vc3；相邻但不同的组仍不命名" {
  // 32.09 Display Width @4687、32.08 Display Height @4695、32.01 Picture Essence Coding @4815（夹具 of_meta_hex 的字节偏移）
  let label = "060e2b340401010a0401020271260000"
  let patches = ofx_be32_patches(4687, 1920) +
    ofx_be32_patches(4695, 1080) +
    ofx_ul_patches(4815, label)
  let layout = ofx_layout_patched(patches)
  let i = ofx_find_desc(layout, 0x51)
  assert_true(i >= 0, msg="no 0x51 in descs")
  let d = layout.descs[i]
  assert_eq(d.picture_coding, Some(ofx_hex(label)))
  assert_eq(
    mxf_codec(d),
    (Some("vc3"), Some("06.0E.2B.34.04.01.01.0A.04.01.02.02.71.26.00.00")),
  )
  // 宽高：Display 矩形优先（Stored 320×240 / Sampled 320×240 不动）
  assert_eq(mxf_video_rect(d), Some((1920, 1080)))
  assert_eq(mxf_frame_height(d.frame_layout, 1080), Some(1080))
  let r = mxf_report(container=Container::Mxf, file_size=900153L, layout~)
  let v = ofx_video_track(r)
  assert_eq(v.codec, Some("vc3"))
  assert_eq((v.width, v.height), (1920, 1080))
  // Application 字节 01 的同组变体（ffmpeg 解复用表里的 13 字节前缀）→ 同样 vc3
  let p2 = ofx_ul_patches(4815, "060e2b34040101010401020271010000")
  let l2 = ofx_layout_patched(p2)
  let j = ofx_find_desc(l2, 0x51)
  assert_eq(mxf_codec(l2.descs[j]).0, Some("vc3"))
  // 相邻但不同的组（…04.01.02.02.03 = JPEG 2000）→ 不命名（本单只补 VC-3）
  let p3 = ofx_ul_patches(4815, "060e2b34040101070401020203010100")
  let l3 = ofx_layout_patched(p3)
  let k = ofx_find_desc(l3, 0x51)
  assert_eq(mxf_codec(l3.descs[k]).0, None)
}

///|
/// 视频矩形 0 值守卫：Display 为 0×0 / 0×1080 / 1920×0 → 不是合法矩形，退回 Sampled；Sampled 也为 0 → 退回 Stored。
/// 夹具 of_meta_hex 的偏移：32.05 Sampled Width @4655、32.04 Sampled Height @4663、32.09 Display Width @4687、
/// 32.08 Display Height @4695（Stored 32.03/32.02 保持 320×240）
test "mxf_video_rect 0 值守卫：Display 0×0 / 0×1080 / 1920×0 → 退回 Sampled 320×240；Sampled 也 0 → 退回 Stored 320×240；端到端报告同" {
  // Display 0×0
  let p0 = ofx_be32_patches(4687, 0) + ofx_be32_patches(4695, 0)
  let l0 = ofx_layout_patched(p0)
  let d0 = l0.descs[ofx_find_desc(l0, 0x51)]
  assert_eq((d0.display_w, d0.display_h), (Some(0), Some(0)))
  assert_eq(mxf_video_rect(d0), Some((320, 240)))
  // Display 0×1080（宽为 0）
  let p1 = ofx_be32_patches(4687, 0) + ofx_be32_patches(4695, 1080)
  let l1 = ofx_layout_patched(p1)
  assert_eq(mxf_video_rect(l1.descs[ofx_find_desc(l1, 0x51)]), Some((320, 240)))
  // Display 1920×0（高为 0）
  let p2 = ofx_be32_patches(4687, 1920) + ofx_be32_patches(4695, 0)
  let l2 = ofx_layout_patched(p2)
  assert_eq(mxf_video_rect(l2.descs[ofx_find_desc(l2, 0x51)]), Some((320, 240)))
  // Display 0×0 且 Sampled 0×0 → 退回 Stored 320×240；端到端轨宽高同
  let p3 = ofx_be32_patches(4687, 0) +
    ofx_be32_patches(4695, 0) +
    ofx_be32_patches(4655, 0) +
    ofx_be32_patches(4663, 0)
  let l3 = ofx_layout_patched(p3)
  let d3 = l3.descs[ofx_find_desc(l3, 0x51)]
  assert_eq(
    (d3.sampled_w, d3.sampled_h, d3.stored_w, d3.stored_h),
    (Some(0), Some(0), Some(320), Some(240)),
  )
  assert_eq(mxf_video_rect(d3), Some((320, 240)))
  let r = mxf_report(container=Container::Mxf, file_size=900153L, layout=l3)
  let v = ofx_video_track(r)
  assert_eq((v.width, v.height), (320, 240))
  // 合法 Display 1920×1080 仍优先（不被守卫误伤）
  let p4 = ofx_be32_patches(4687, 1920) + ofx_be32_patches(4695, 1080)
  let l4 = ofx_layout_patched(p4)
  assert_eq(
    mxf_video_rect(l4.descs[ofx_find_desc(l4, 0x51)]),
    Some((1920, 1080)),
  )
}

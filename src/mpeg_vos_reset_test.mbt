///|
// mpeg_mdta_ps_joint2 · B0（新 VOS）/ B5（visual_object 切换）不清状态的独立测试（内存、黑盒；夹具与 joint1 同字面）。
// joint1 的 two_seq 在第二个 B0 后插了 vo2（触发 00–1F 清状态），掩盖了 B0 自身未清——本文件每类独立 test。
// 规范校核：B0 / B5 须与新对象同样清状态；B2 user_data / B3 GOV 不得误重置。

///|
let j2_vos : Bytes = b"\x00\x00\x01\xB0\x01"

///|
let j2_vo : Bytes = b"\x00\x00\x01\x00"

///|
/// VOL 时基 30 → tib 5
let j2_vol : Bytes = b"\x00\x00\x01\x20\x00\x84\x40\x07\xA8\x50\x20\xF0\x80"

///|
let j2_vop : Bytes = b"\x00\x00\x01\xB6\x10\xC0"

///|
let j2_vos_end : Bytes = b"\x00\x00\x01\xB1"

///|
test "B0·VOL1 + B0（新 VOS，中间不带 VO / 新 VOL）+ VOP1 → 拒（B0 须清状态，VOP 不得借前一时基）" {
  let data = j2_vo + j2_vol + j2_vos + j2_vop
  assert_eq(@moodiainfo.sniff(data), @moodiainfo.Container::Unknown)
}

///|
test "B0·VOL1 + VOP1（合法）+ B0 + VOP1 → 第一段合法但第二段借时基 → 拒" {
  let data = j2_vo + j2_vol + j2_vop + j2_vos + j2_vop
  assert_eq(@moodiainfo.sniff(data), @moodiainfo.Container::Unknown)
}

///|
test "B5·VOL1 + B5（visual_object 切换，不带 VO / 新 VOL）+ VOP1 → 拒（跨对象借时基）" {
  let vis : Bytes = b"\x00\x00\x01\xB5\x01" // is_visual_object 1 + visual_object_type… 最短
  let data = j2_vo + j2_vol + vis + j2_vop
  assert_eq(@moodiainfo.sniff(data), @moodiainfo.Container::Unknown)
}

///|
test "B5·VOL1 + VOP1（合法）+ B5 + VOP1 → 拒（第二段借）" {
  let vis : Bytes = b"\x00\x00\x01\xB5\x01"
  let data = j2_vo + j2_vol + j2_vop + vis + j2_vop
  assert_eq(@moodiainfo.sniff(data), @moodiainfo.Container::Unknown)
}

///|
test "正对照·新序列自带 VOL + VOP：VOL1 + B0 + VO + VOL1' + VOP1' → 认；B5 后新 VO + VOL + VOP → 认" {
  let ok1 = j2_vo + j2_vol + j2_vos + j2_vo + j2_vol + j2_vop
  assert_eq(@moodiainfo.sniff(ok1), @moodiainfo.Container::Mpeg4Visual)
  let vis : Bytes = b"\x00\x00\x01\xB5\x01"
  let ok2 = j2_vo + j2_vol + vis + j2_vo + j2_vol + j2_vop
  assert_eq(@moodiainfo.sniff(ok2), @moodiainfo.Container::Mpeg4Visual)
}

///|
test "B2 / B3 不误重置：VOL1 + user_data（B2）+ VOP1 → 认；VOL1 + GOV（B3）+ VOP1 → 认；VOL1 + B2 + B3 + VOP1 → 认" {
  let ud : Bytes = b"\x00\x00\x01\xB2" + Bytes::make(4, b'\x00')
  let gov : Bytes = b"\x00\x00\x01\xB3" + Bytes::make(3, b'\x00')
  assert_eq(
    @moodiainfo.sniff(j2_vo + j2_vol + ud + j2_vop),
    @moodiainfo.Container::Mpeg4Visual,
  )
  assert_eq(
    @moodiainfo.sniff(j2_vo + j2_vol + gov + j2_vop),
    @moodiainfo.Container::Mpeg4Visual,
  )
  assert_eq(
    @moodiainfo.sniff(j2_vo + j2_vol + ud + gov + j2_vop),
    @moodiainfo.Container::Mpeg4Visual,
  )
}

///|
test "B1 尾与原有正反例照旧：VOS…VOL…VOP…B1 → 认；VOL1 + B1 + VOL2 + VOP2 → 拒；无 VOL 直接 VOP → 拒；VOL 前 VOP → 拒" {
  assert_eq(
    @moodiainfo.sniff(j2_vos + j2_vo + j2_vol + j2_vop + j2_vos_end),
    @moodiainfo.Container::Mpeg4Visual,
  )
  assert_eq(
    @moodiainfo.sniff(j2_vo + j2_vol + j2_vos_end + j2_vol + j2_vop),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(@moodiainfo.sniff(j2_vo + j2_vop), @moodiainfo.Container::Unknown)
  assert_eq(
    @moodiainfo.sniff(j2_vo + j2_vop + j2_vol),
    @moodiainfo.Container::Unknown,
  )
}

///|
test "组合·B0 后 B2 不恢复：VOL1 + B0 + B2 + VOP1 → 拒（B0 清状态后 user_data 不给回 VOL）" {
  let ud : Bytes = b"\x00\x00\x01\xB2" + Bytes::make(4, b'\x00')
  assert_eq(
    @moodiainfo.sniff(j2_vo + j2_vol + j2_vos + ud + j2_vop),
    @moodiainfo.Container::Unknown,
  )
}

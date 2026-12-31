///|
// ts_descriptors 结构完整性白盒直测（ts_reg_verify1；只加测试，产品零改动）。
// 验收原则 = G 已定：第三项 true 当且仅当「描述符逐个铺满到界尾 ∧ 恰一个注册 ∧ 长度 4 ∧ 41 43 2D 33」。
// 疑点：循环先 i += 2、len 越界直接 break、末尾只看 i == run.length() → 「05 04」「0A 04」「09 01」这种只有头没有体的尾巴会让 i 恰等于界长。

///|
/// 十六进制字串 → 字节（白盒包里拿不到黑盒的 tst_hex，自带一份）
fn trw_hex(hex : String) -> Bytes {
  let out : Array[Byte] = []
  let mut hi = -1
  for c in hex {
    let d = c.to_int()
    let v = if d >= '0'.to_int() && d <= '9'.to_int() {
      d - '0'.to_int()
    } else if d >= 'a'.to_int() && d <= 'f'.to_int() {
      d - 'a'.to_int() + 10
    } else if d >= 'A'.to_int() && d <= 'F'.to_int() {
      d - 'A'.to_int() + 10
    } else {
      -1
    }
    if v >= 0 {
      if hi < 0 {
        hi = v
      } else {
        out.push((hi * 16 + v).to_byte())
        hi = -1
      }
    }
  }
  Bytes::from_array(out)
}

///|
fn trw_view(hex : String) -> BytesView {
  trw_hex(hex).exact_view()
}

///|
test "trw 白盒：完整 AC-3 注册后跟「05 04」零字节体 → 第三项应为 false（头在体不算是结构不完整）" {
  let (reg, _, ac3, _) = ts_descriptors(trw_view("050441432D330504"))
  assert_eq(reg, Some("AC-3"))
  assert_false(
    ac3,
    msg="05 04 尾巴没有体，描述符结构不完整，不得判 ac3",
  )
}

///|
test "trw 白盒：完整 AC-3 注册后跟「0A 04」无体语言头 → 第三项应为 false" {
  let (reg, lang, ac3, _) = ts_descriptors(trw_view("050441432D330A04"))
  assert_eq((reg, lang), (Some("AC-3"), None))
  assert_false(ac3)
}

///|
test "trw 白盒：完整 AC-3 注册后跟「09 01」声明 1 字节但无体 → 第三项应为 false" {
  let (_, _, ac3, _) = ts_descriptors(trw_view("050441432D330901"))
  assert_false(ac3)
}

///|
test "trw 白盒对照：无尾巴 → true；尾巴只剩 1 个头字节 → false；尾巴 05 04 体剩 1 → false" {
  let (_, _, a0, _) = ts_descriptors(trw_view("050441432D33"))
  assert_true(a0)
  let (_, _, a1, _) = ts_descriptors(trw_view("050441432D3305"))
  assert_false(a1)
  let (_, _, a2, _) = ts_descriptors(trw_view("050441432D33050441"))
  assert_false(a2)
}

///|
test "trw 白盒对照：完整合法语言 eng → true 且语言 eng；两个 AC-3 注册 → false；其它注册 DTS 空格 → false 且注册原文保留" {
  let (_, l0, a0, _) = ts_descriptors(trw_view("050441432D330A04656E6700"))
  assert_eq((l0, a0), (Some("eng"), true))
  let (r1, _, a1, _) = ts_descriptors(trw_view("050441432D33050441432D33"))
  assert_eq((r1, a1), (Some("AC-3"), false))
  let (r2, _, a2, _) = ts_descriptors(trw_view("050444545320"))
  assert_eq((r2, a2), (Some("DTS "), false))
}

///|
test "trw 白盒：语言在前、注册在后且各自完整 → true；语言头 0A 04 把后面的注册字节吃成语言体（剩 2D 33 不是描述符头）→ 第三项 false（没有注册描述符）" {
  let (_, l0, a0, _) = ts_descriptors(trw_view("0A04656E6700050441432D33"))
  assert_eq((l0, a0), (Some("eng"), true))
  let (r1, l1, a1, _) = ts_descriptors(trw_view("0A04050441432D33"))
  assert_eq((r1, l1, a1), (None, None, false))
}

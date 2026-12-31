///|
/// 严格良构性校验器（纯同步，测试用）：声明必须是 `<?xml version="1.0" encoding="UTF-8"?>`；
/// 标签配对闭合（栈比对，含命名空间前缀）；文本里不允许裸 `<` / `>` / 非法 `Char`（控制字符、U+FFFE / U+FFFF），
/// `&` 只能是五种预定义实体；属性值必须 `"` 闭合、值内不允许裸 `<`、`&` 同上。
/// 返回根元素名（含前缀）或第一条错误。

///|
fn sb_read_name(xml : String, from : Int32) -> (String, Int32) {
  let n = xml.length()
  let mut i = from
  while i < n {
    let c = xml[i]
    let ok = (c >= 'A' && c <= 'Z') ||
      (c >= 'a' && c <= 'z') ||
      (c >= '0' && c <= '9') ||
      c == '-' ||
      c == '.' ||
      c == '_' ||
      c == ':'
    if !ok {
      break
    }
    i += 1
  }
  (xml[from:i].to_owned(), i)
}

///|
fn sb_is_entity(xml : String, at : Int32) -> Int32? {
  // 返回实体结束（';' 之后）的位置；不是预定义实体 → None
  let names = ["amp", "lt", "gt", "quot", "apos"]
  for name in names {
    if xml[at + 1:].has_prefix(name) && xml[at + 1 + name.length()] == ';' {
      return Some(at + 1 + name.length() + 1)
    }
  }
  None
}

///|
fn sb_illegal_char(xml : String, at : Int32) -> Bool {
  match xml.get_char(at) {
    None => true
    Some(c) => {
      let code = c.to_int()
      !((code >= 0x20 && code <= 0xD7FF) ||
      (code >= 0xE000 && code <= 0xFFFD) ||
      (code >= 0x10000 && code <= 0x10FFFF) ||
      code == 0x9 ||
      code == 0xA ||
      code == 0xD)
    }
  }
}

///|
fn sb_wellformed(xml : String) -> Result[String, String] {
  let decl = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
  if !xml.has_prefix(decl) {
    return Err("缺少规范 XML 声明")
  }
  let n = xml.length()
  let mut i = decl.length()
  let stack : Array[String] = []
  let mut root = ""
  while i < n {
    let ch = xml[i]
    if ch == '<' {
      if i + 1 >= n {
        return Err("末尾孤立的 <")
      }
      let next = xml[i + 1]
      if next == '?' {
        let end = xml[i:].find("?>").unwrap_or(-1)
        if end < 0 {
          return Err("处理指令未闭合")
        }
        i += end + 2
        continue
      }
      if next == '!' {
        if xml[i:].has_prefix("<!--") {
          let end = xml[i + 4:].find("-->").unwrap_or(-1)
          if end < 0 {
            return Err("注释未闭合")
          }
          // XML 1.0：`<!--` 与 `-->` 之间不得出现 `--`（注释体自己不能含连续连字符）
          if xml[i + 4:i + 4 + end].contains("--") {
            return Err("注释体内含 --")
          }
          i += 4 + end + 3
          continue
        }
        return Err("不支持的 <!…> 构造")
      }
      if next == '/' {
        let (name, after) = sb_read_name(xml, i + 2)
        if name is "" {
          return Err("空闭标签名")
        }
        if after >= n || xml[after] != '>' {
          return Err("闭标签未以 > 结束：\{name}")
        }
        match stack.pop() {
          None => return Err("多余的闭标签 \{name}")
          Some(open) =>
            if open != name {
              return Err(
                "标签不配对：期望 </\{open}>，实际 </\{name}>",
              )
            }
        }
        i = after + 1
        continue
      }
      // 开标签
      let (name, after_name) = sb_read_name(xml, i + 1)
      if name is "" {
        return Err("标签名非法或文本含裸 <")
      }
      if stack.length() == 0 && !(root is "") {
        return Err("根元素之后还有内容")
      }
      if stack.length() == 0 && root is "" {
        root = name
      }
      let mut j = after_name
      let mut self_closing = false
      let mut closed = false
      while j < n {
        let c = xml[j]
        if c == '>' {
          j += 1
          closed = true
          break
        }
        if c == '/' {
          if j + 1 < n && xml[j + 1] == '>' {
            self_closing = true
            j += 2
            closed = true
            break
          }
          return Err("开标签内孤立的 /")
        }
        if c is (' ' | '\n' | '\t' | '\r') {
          j += 1
          continue
        }
        // 属性
        let (attr_name, after_attr) = sb_read_name(xml, j)
        if attr_name is "" {
          return Err("属性名非法：<\{name}>")
        }
        j = after_attr
        while j < n && xml[j] is (' ' | '\n' | '\t' | '\r') {
          j += 1
        }
        if j >= n || xml[j] != '=' {
          return Err("属性 \{attr_name} 缺 =")
        }
        j += 1
        while j < n && xml[j] is (' ' | '\n' | '\t' | '\r') {
          j += 1
        }
        if j >= n || xml[j] != '"' {
          return Err("属性 \{attr_name} 的值未以 \" 开始")
        }
        j += 1
        // 值
        let mut value_closed = false
        while j < n {
          let vc = xml[j]
          if vc == '"' {
            value_closed = true
            j += 1
            break
          }
          if vc == '<' {
            return Err("属性 \{attr_name} 的值含裸 <")
          }
          if vc == '&' {
            match sb_is_entity(xml, j) {
              Some(after) => j = after
              None => return Err("属性 \{attr_name} 的值含未知实体")
            }
          } else {
            if sb_illegal_char(xml, j) {
              return Err("属性 \{attr_name} 的值含非法控制字符")
            }
            j += 1
          }
        }
        if !value_closed {
          return Err("属性 \{attr_name} 的值未闭合")
        }
      }
      if !closed {
        return Err("开标签 \{name} 未闭合")
      }
      if !self_closing {
        stack.push(name)
      }
      i = j
      continue
    }
    if ch == '&' {
      match sb_is_entity(xml, i) {
        Some(after) => i = after
        None => return Err("文本含未知实体或裸 &")
      }
      continue
    }
    if ch == '>' {
      return Err("文本含裸 >")
    }
    if sb_illegal_char(xml, i) {
      return Err("文本含非法控制字符 / 非字符，位置 \{i}")
    }
    i += if xml[i] >= 0xD800 && xml[i] <= 0xDBFF { 2 } else { 1 }
  }
  if stack.length() > 0 {
    return Err("未闭合的元素：\{stack[stack.length() - 1]}")
  }
  if root is "" {
    return Err("没有根元素")
  }
  Ok(root)
}

///|
test "wellformed checker: accepts nested, prefixed, self-closing and entities; rejects the broken shapes" {
  // 注释：合法体通过；体内含 `--` 或未闭合都拒绝（XML 1.0）
  assert_eq(
    sb_wellformed(
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<r><!--a-b--></r>\n",
    ),
    Ok("r"),
  )
  assert_eq(
    sb_wellformed(
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<r><!--a--b--></r>\n",
    ),
    Err("注释体内含 --"),
  )
  assert_eq(
    sb_wellformed(
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<r><!--a---b--></r>\n",
    ),
    Err("注释体内含 --"),
  )
  // `a- --b` 里 `--b` 仍是两个连字符：同样拒绝；`a- -b` 才合法
  assert_eq(
    sb_wellformed(
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<r><!--a- --b--></r>\n",
    ),
    Err("注释体内含 --"),
  )
  assert_eq(
    sb_wellformed(
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<r><!--a- -b--></r>\n",
    ),
    Ok("r"),
  )
  assert_eq(
    sb_wellformed(
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<a:root xmlns:a=\"u\"><b x=\"&quot;&amp;&lt;\">t &amp; u</b><c/></a:root>\n",
    ),
    Ok("a:root"),
  )
  assert_eq(
    sb_wellformed(
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<r><a>1</a></r>\n",
    ),
    Ok("r"),
  )
  assert_eq(
    sb_wellformed("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<r>a > b</r>\n"),
    Err("文本含裸 >"),
  )
  assert_eq(
    sb_wellformed(
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<r><a>1</a></s>\n",
    ),
    Err("标签不配对：期望 </r>，实际 </s>"),
  )
  assert_eq(
    sb_wellformed(
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<r><a x=1/></r>\n",
    ),
    Err("属性 x 的值未以 \" 开始"),
  )
  assert_eq(
    sb_wellformed(
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<r><a>1</a></r><b/>\n",
    ),
    Err("根元素之后还有内容"),
  )
  assert_eq(
    sb_wellformed(
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<r><a>1</a></r></b>\n",
    ),
    Err("多余的闭标签 b"),
  )
  assert_eq(
    sb_wellformed(
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<r>\u{0001}</r>\n",
    ),
    Err("文本含非法控制字符 / 非字符，位置 42"),
  )
  assert_eq(
    sb_wellformed("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<r>&foo;</r>\n"),
    Err("文本含未知实体或裸 &"),
  )
  assert_eq(sb_wellformed("<r/>"), Err("缺少规范 XML 声明"))
}

///|
test "parse_standard_format: case-insensitive, separators, and unknown names" {
  assert_eq(@standards.parse_standard_format("pbcore"), Some(@standards.Pbcore))
  assert_eq(
    @standards.parse_standard_format("  PBCore2.1 "),
    Some(@standards.Pbcore),
  )
  assert_eq(
    @standards.parse_standard_format("EBU_Core"),
    Some(@standards.Ebucore),
  )
  assert_eq(@standards.parse_standard_format("fims_1.3"), Some(@standards.Fims))
  assert_eq(
    @standards.parse_standard_format("NISO_Z39.87"),
    Some(@standards.NisoMix),
  )
  assert_eq(@standards.parse_standard_format("mix"), Some(@standards.NisoMix))
  assert_eq(@standards.parse_standard_format("reVTMD"), Some(@standards.Revtmd))
  assert_eq(@standards.parse_standard_format("mpeg_7"), Some(@standards.Mpeg7))
  assert_eq(@standards.parse_standard_format(""), None)
  assert_eq(@standards.parse_standard_format("xml"), None)
  // PREMIS 是另一个真实的保存元数据标准，但不在本包六种之内
  assert_eq(@standards.parse_standard_format("premis"), None)
  for
    fmt in [
      @standards.Pbcore,
      @standards.Ebucore,
      @standards.Fims,
      @standards.NisoMix,
      @standards.Revtmd,
      Mpeg7,
    ] {
    assert_eq(
      @standards.parse_standard_format(@standards.standard_name(fmt)),
      Some(fmt),
    )
  }
  assert_eq(@standards.standard_name(@standards.NisoMix), "niso-mix")
}

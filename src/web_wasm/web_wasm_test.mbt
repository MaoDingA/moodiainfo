///|
// web_wasm_test.mbt — 浏览器桥接核心的黑盒测试（四目标；不碰 wasm 导出层）。
// 核心是单例状态（浏览器里单线程使用），而测试默认并行，所以全部流程放在一个 async test 里按序跑，
// 用 helper 分节：①缓冲区表 ②槽位与参数反例 ③页缓存读取器 ④探测（缺页→补页→完成）⑤规范核对 ⑥两文件对比 ⑦盘点。

///|
/// 最小 WAV（PCM 48 kHz 立体声 16 位，4 帧）——与 wasm 宿主示例同一夹具
fn ww_wav() -> Bytes {
  let fmt = b"fmt " +
    b"\x10\x00\x00\x00" +
    b"\x01\x00" +
    b"\x02\x00" +
    b"\x80\xBB\x00\x00" +
    b"\x00\xEE\x02\x00" +
    b"\x04\x00" +
    b"\x10\x00"
  let data = b"data" + b"\x10\x00\x00\x00" + Bytes::make(16, b'\x00')
  let body = b"WAVE" + fmt + data
  b"RIFF" + Bytes::from_array([b'\x34', b'\x00', b'\x00', b'\x00']) + body
}

///|
/// 44.1 kHz 版（只差采样率 / 字节率）
fn ww_wav_44k() -> Bytes {
  let fmt = b"fmt " +
    b"\x10\x00\x00\x00" +
    b"\x01\x00" +
    b"\x02\x00" +
    b"\x44\xAC\x00\x00" +
    b"\x00\xB1\x02\x00" +
    b"\x04\x00" +
    b"\x10\x00"
  let data = b"data" + b"\x10\x00\x00\x00" + Bytes::make(16, b'\x00')
  let body = b"WAVE" + fmt + data
  b"RIFF" + Bytes::from_array([b'\x34', b'\x00', b'\x00', b'\x00']) + body
}

///|
/// 把一段字节分页推进槽位（每页 `page` 字节；从 `from` 起到 `to` 止）
fn ww_feed(
  handle : Int32,
  data : Bytes,
  from~ : Int32,
  to~ : Int32,
  page~ : Int32,
) -> Unit raise {
  let mut at = from
  while at < to {
    let end = if at + page > to { to } else { at + page }
    let idx = @web_wasm.ww_alloc(end - at)
    assert_eq(@web_wasm.ww_fill(idx, data[at:end].to_owned()), 0)
    assert_eq(@web_wasm.ww_push_page(handle, at.to_int64(), idx), 0)
    ignore(@web_wasm.ww_free(idx))
    at = end
  }
}

///|
/// 取最近结果的文本
fn ww_result_text() -> String raise {
  let idx = @web_wasm.ww_result()
  assert_true(idx >= 0, msg="应有结果缓冲区")
  let text = @utf8.decode_lossy(@web_wasm.ww_buf(idx))
  ignore(@web_wasm.ww_free(idx))
  text
}

///|
/// 把文本放进缓冲区（测试用）
fn ww_text(text : String) -> Int32 {
  @web_wasm.ww_alloc_text(text)
}

///|
/// ① 缓冲区表
fn ww_case_buffers() -> Unit raise {
  assert_eq(@web_wasm.web_schema_version, "0.1")
  assert_eq(@web_wasm.web_page_size, 262144L)
  let idx = @web_wasm.ww_alloc(8)
  assert_true(idx >= 0)
  assert_eq(@web_wasm.ww_buf_len(idx), 8)
  assert_eq(@web_wasm.ww_buf_len(idx + 1000), -1)
  assert_eq(@web_wasm.ww_alloc(0), -1)
  assert_eq(@web_wasm.ww_alloc(-4), -1)
  assert_eq(@web_wasm.ww_alloc(67108865), -1)
  let big = @web_wasm.ww_alloc(67108864)
  assert_true(big >= 0)
  ignore(@web_wasm.ww_free(big))
  assert_eq(@web_wasm.ww_free(idx), 0)
  assert_eq(@web_wasm.ww_buf_len(idx), 0)
  assert_eq(@web_wasm.ww_free(-1), 3)
  assert_eq(@web_wasm.ww_fill(-1, b""), 3)
  let t = ww_text("规范")
  assert_eq(@web_wasm.ww_buf_len(t), 6)
  assert_eq(@utf8.decode_lossy(@web_wasm.ww_buf(t)), "规范")
  assert_eq(@web_wasm.ww_buf(-1), b"")
}

///|
/// ② 槽位与参数反例（错误信封单行 JSON）
fn ww_case_slots() -> Unit raise {
  let n = ww_text("a.wav")
  assert_eq(@web_wasm.ww_open(0, 100L, n), 0)
  assert_eq(@web_wasm.ww_size(0), 100L)
  assert_eq(@web_wasm.ww_size(5), -1L)
  assert_eq(@web_wasm.ww_open(16, 1L, n), 3)
  let j = ww_result_text()
  assert_true(j.contains("\"code\":3"), msg=j)
  assert_true(j.contains("槽位下标越界"))
  assert_true(j.contains("\"schema_version\":\"0.1\""))
  assert_true(j.contains("\"ok\":false"))
  assert_false(j.contains("\n"))
  assert_eq(@web_wasm.ww_open(1, -1L, n), 3)
  assert_eq(@web_wasm.ww_open(1, 10L, 9999), 3)
  assert_eq(@web_wasm.ww_close(0), 0)
  assert_eq(@web_wasm.ww_close(0), 0)
  assert_eq(@web_wasm.ww_close(99), 3)
  assert_eq(@web_wasm.ww_push_page(0, 0L, n), 3)
  assert_eq(@web_wasm.ww_page_count(0), -1)
  assert_eq(@web_wasm.ww_bytes_read(0), -1L)
  assert_eq(@web_wasm.ww_need_at(0), -1L)
  assert_eq(@web_wasm.ww_need_len(0), -1L)
  assert_eq(@web_wasm.ww_report(0) is None, true)
  assert_eq(@web_wasm.ww_reader(0) is None, true)
  assert_eq(@web_wasm.ww_slot_info(0) is None, true)
}

///|
/// ③ 页缓存读取器：命中返回切片、跨页缺页按页对齐记需求、末尾短读、读取计数、页裁到文件末尾
async fn ww_case_reader() -> Unit {
  let data = ww_wav()
  let size = data.length().to_int64()
  let name = ww_text("p.wav")
  assert_eq(@web_wasm.ww_open(3, size, name), 0)
  ww_feed(3, data, from=0, to=40, page=40)
  ww_feed(3, data, from=40, to=60, page=100)
  assert_eq(@web_wasm.ww_page_count(3), 2)
  guard @web_wasm.ww_reader(3) is Some(reader) else { abort("读取器缺失") }
  assert_eq(reader.length(), size)
  assert_eq(reader.read(at=0, len=16), data[0:16].to_owned())
  assert_eq(@web_wasm.ww_bytes_read(3), 16L)
  assert_eq(reader.read(at=40, len=100), data[40:60].to_owned())
  assert_eq(@web_wasm.ww_bytes_read(3), 36L)
  assert_eq(reader.read(at=60, len=1), b"")
  assert_eq(reader.read_exactly(at=4, len=8), data[4:12].to_owned())
  // 两页 [0,40) [40,60) 首尾相接：跨页窗口 [8,48) 拼接命中
  assert_eq(reader.read(at=8, len=40), data[8:48].to_owned())
  assert_eq(@web_wasm.ww_bytes_read(3), 84L)
  // 只留第一页：窗口 [8,48) 在 40 处断页 → 抛 I/O 错误，需求从断点按页对齐到文件末尾
  assert_eq(@web_wasm.ww_clear_pages(3), 0)
  ww_feed(3, data, from=0, to=40, page=40)
  let mut caught = ""
  ignore(reader.read(at=8, len=40)) catch {
    @moodiainfo.ReaderError::Io(source~) => caught = source
    _ => caught = "wrong error"
  }
  assert_eq(caught, "page missing")
  assert_eq(@web_wasm.ww_need_at(3), 0L)
  assert_eq(@web_wasm.ww_need_len(3), size)
  guard @web_wasm.ww_slot_info(3) is Some(info) else {
    abort("槽位快照缺失")
  }
  assert_eq(info.2, 1)
  assert_eq(@web_wasm.ww_bytes_cached(3), 40L)
  // 页起点越界 / 空页 → 3
  let empty = ww_text("")
  assert_eq(@web_wasm.ww_push_page(3, size, empty), 3)
  assert_eq(@web_wasm.ww_push_page(3, 0L, empty), 3)
  assert_eq(@web_wasm.ww_clear_pages(3), 0)
  assert_eq(@web_wasm.ww_page_count(3), 0)
  assert_eq(@web_wasm.ww_bytes_cached(3), 0L)
  assert_eq(@web_wasm.ww_close(3), 0)
}

///|
/// ④ 探测：缺页 → 补页 → 完成；报告 JSON 与 memory_reader 直探逐字节同；读取计数 ≤ 文件大小
async fn ww_case_probe() -> Unit {
  let data = ww_wav()
  let size = data.length().to_int64()
  let name = ww_text("probe.wav")
  assert_eq(@web_wasm.ww_open(0, size, name), 0)
  assert_eq(@web_wasm.ww_probe(0), 1)
  assert_eq(@web_wasm.ww_need_at(0), 0L)
  assert_eq(@web_wasm.ww_need_len(0), size)
  assert_eq(@web_wasm.ww_report(0) is None, true)
  ww_feed(0, data, from=0, to=data.length(), page=data.length())
  assert_eq(@web_wasm.ww_probe(0), 0)
  let json = ww_result_text()
  let direct = @moodiainfo.probe(@moodiainfo.memory_reader(data)).to_json_string()
  assert_eq(
    json,
    direct,
    msg="页缓存版 \{json.length()} 字 / 直探版 \{direct.length()} 字",
  )
  assert_true(json.contains("\"kind\": \"riff\""), msg=json)
  // 宿主实际读进来的字节（页缓存总量）不超过文件大小；探测从缓存取走的量按读取次数计、可能大于文件
  assert_true(@web_wasm.ww_bytes_cached(0) <= size)
  assert_true(@web_wasm.ww_bytes_cached(0) > 0L)
  assert_true(@web_wasm.ww_bytes_read(0) > 0L)
  assert_true(@web_wasm.ww_report(0) is Some(_))
  assert_eq(@web_wasm.ww_probe(9), 3)
  // 换文件：清页后重新探测走同样的缺页流程
  let other = ww_wav_44k()
  assert_eq(@web_wasm.ww_open(0, other.length().to_int64(), name), 0)
  assert_eq(@web_wasm.ww_page_count(0), 0)
  assert_eq(@web_wasm.ww_probe(0), 1)
  ww_feed(0, other, from=0, to=other.length(), page=16)
  assert_eq(@web_wasm.ww_probe(0), 0)
  assert_true(ww_result_text().contains("44100"))
}

///|
/// ⑤ 规范核对：通过 / 未通过（事实）/ 坏规范 4 / 缓冲区越界 3
async fn ww_case_spec() -> Unit {
  let data = ww_wav()
  let name = ww_text("a.wav")
  assert_eq(@web_wasm.ww_open(4, data.length().to_int64(), name), 0)
  ww_feed(4, data, from=0, to=data.length(), page=64)
  assert_eq(@web_wasm.ww_probe(4), 0)
  let ok_spec = ww_text(
    "{\"spec_schema_version\":\"0.1\",\"id\":\"t\",\"name\":\"T\",\"spec_version\":\"1.0.0\",\"container\":{\"kinds\":[\"riff\"],\"riff_form_types\":[\"WAVE\"]},\"track_counts\":{\"audio\":{\"min\":1,\"max\":1}},\"audio\":{\"codecs\":[\"pcm_s16le\"],\"sample_rates\":[48000],\"bit_depths\":[16]}}",
  )
  assert_eq(@web_wasm.ww_spec_check(4, ok_spec), 0)
  let j = ww_result_text()
  assert_true(j.contains("\"passed\": true"), msg=j)
  assert_true(j.contains("\"rule_id\": \"audio.sample_rates\""))
  assert_true(j.contains("\"path\": \"a.wav\""))
  let ng_spec = ww_text(
    "{\"spec_schema_version\":\"0.1\",\"id\":\"t\",\"name\":\"T\",\"spec_version\":\"1.0.0\",\"audio\":{\"sample_rates\":[44100]}}",
  )
  assert_eq(@web_wasm.ww_spec_check(4, ng_spec), 0)
  let j2 = ww_result_text()
  assert_true(j2.contains("\"passed\": false"), msg=j2)
  assert_true(j2.contains("\"expected\": \"44100\""))
  assert_true(j2.contains("\"actual\": \"48000\""))
  let bad = ww_text(
    "{\"spec_schema_version\":\"0.1\",\"id\":\"t\",\"name\":\"T\",\"spec_version\":\"1.0.0\",\"typo\":1}",
  )
  assert_eq(@web_wasm.ww_spec_check(4, bad), 4)
  assert_true(ww_result_text().contains("未知键"))
  assert_eq(@web_wasm.ww_spec_check(4, 9999), 3)
}

///|
/// ⑥ 两文件对比：未探测 2；同文件 identical；44.1k 版差异；槽位未打开 3
async fn ww_case_compare() -> Unit {
  let data = ww_wav()
  let name_b = ww_text("b.wav")
  assert_eq(@web_wasm.ww_open(5, data.length().to_int64(), name_b), 0)
  assert_eq(@web_wasm.ww_compare(4, 5), 2)
  ww_feed(5, data, from=0, to=data.length(), page=64)
  assert_eq(@web_wasm.ww_probe(5), 0)
  assert_eq(@web_wasm.ww_compare(4, 5), 0)
  let same = ww_result_text()
  assert_true(same.contains("\"identical\": true"))
  assert_true(same.contains("\"left_path\": \"a.wav\""))
  let other = ww_wav_44k()
  assert_eq(@web_wasm.ww_open(5, other.length().to_int64(), name_b), 0)
  ww_feed(5, other, from=0, to=other.length(), page=64)
  assert_eq(@web_wasm.ww_probe(5), 0)
  assert_eq(@web_wasm.ww_compare(4, 5), 0)
  let diff = ww_result_text()
  assert_true(diff.contains("\"identical\": false"), msg=diff)
  assert_true(diff.contains("\"path\": \"audio[0].sample_rate\""))
  assert_true(diff.contains("\"left\": \"48000\""))
  assert_true(diff.contains("\"right\": \"44100\""))
  assert_eq(@web_wasm.ww_compare(4, 8), 3)
}

///|
/// ⑦ 盘点：未探测 2 / 槽位未打开 3 / 加入 / 计数 / JSON 计数与逐文件事实 / 清空
async fn ww_case_inventory() -> Unit {
  let data = ww_wav()
  let name = ww_text("inv.wav")
  assert_eq(@web_wasm.ww_inv_clear(), 0)
  assert_eq(@web_wasm.ww_inv_count(), 0)
  assert_eq(@web_wasm.ww_open(6, data.length().to_int64(), name), 0)
  assert_eq(@web_wasm.ww_inv_add(6), 2)
  ww_feed(6, data, from=0, to=data.length(), page=64)
  assert_eq(@web_wasm.ww_probe(6), 0)
  assert_eq(@web_wasm.ww_inv_add(6), 0)
  let other = ww_wav_44k()
  assert_eq(@web_wasm.ww_open(7, other.length().to_int64(), name), 0)
  ww_feed(7, other, from=0, to=other.length(), page=64)
  assert_eq(@web_wasm.ww_probe(7), 0)
  assert_eq(@web_wasm.ww_inv_add(7), 0)
  assert_eq(@web_wasm.ww_inv_count(), 2)
  assert_eq(@web_wasm.ww_inv_add(10), 3)
  assert_eq(@web_wasm.ww_inv_json(), 0)
  let j = ww_result_text()
  assert_true(j.contains("\"report_kind\": \"inventory\""), msg=j)
  assert_true(j.contains("\"files_total\": 2"))
  assert_true(j.contains("\"files_recognized\": 2"))
  assert_true(j.contains("\"files_unknown\": 0"))
  assert_true(j.contains("\"riff\": 2"))
  assert_true(j.contains("\"pcm_s16le\": 2"))
  assert_true(j.contains("\"path\": \"inv.wav\""))
  assert_true(j.contains("\"sample_rate\": 44100"))
  assert_true(j.contains("\"audio\": 1"))
  assert_eq(@web_wasm.ww_inv_clear(), 0)
  assert_eq(@web_wasm.ww_inv_count(), 0)
}

///|
async test "ww）浏览器桥接核心：缓冲区 / 槽位 / 页缓存读取 / 探测 / 规范核对 / 两文件对比 / 盘点（按序）" {
  ww_case_buffers()
  ww_case_slots()
  ww_case_reader()
  ww_case_probe()
  ww_case_spec()
  ww_case_compare()
  ww_case_inventory()
}

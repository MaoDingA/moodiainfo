///|
// disc_recognition1 · BDMV 入口 / DVD-Video IFO 单文件的 CLI 文本报告与 JSON（cmd/main 只在 native 构建）。
// 目录识别是纯函数 `disc_sniff`（输入 = 调用方提供的相对路径 + 头 + 长度），**本单不接宿主**：
//   · FileReader 只读单文件、不跟随目录；接目录需新增目录遍历 + 符号链接判定（lstat），会改 CLI 单文件输出契约；
//   · 保留纯函数 + 单文件接线，未接宿主在交接列出待安排。
// 夹具：有据 INDX（偏移表 @8=78 第 1 对象、第 0 对象 @40 length 34、第 1 对象 @78 length 8）与有据 VMG 首扇区（13 扇区集）。

///|
fn dw_indx() -> Bytes {
  let b : FixedArray[Byte] = FixedArray::makei(90, fn(_i) { b'\x00' })
  b[0] = b'I'
  b[1] = b'N'
  b[2] = b'D'
  b[3] = b'X'
  b[4] = b'0'
  b[5] = b'1'
  b[11] = 78
  b[43] = 34
  b[81] = 8
  b[82] = 0x40
  Bytes::from_array(b)
}

///|
fn dw_vmg() -> Bytes {
  let b : FixedArray[Byte] = FixedArray::makei(2048, fn(_i) { b'\x00' })
  let id = b"DVDVIDEO-VMG"
  for i in 0..<12 {
    b[i] = id[i]
  }
  b[15] = 12
  b[31] = 12
  b[33] = 1
  b[199] = 1
  b[203] = 2
  Bytes::from_array(b)
}

///|
async test "CLI 文本·BDMV 入口 / DVD IFO 单文件：容器名、零轨、无时长 / 码率；JSON kind bdmv / dvd_video 且 tracks 空" {
  let r1 = @moodiainfo.probe(@moodiainfo.memory_reader(dw_indx()))
  let t1 = text_report("index.bdmv", r1)
  assert_true(t1.contains("容器：BDMV"), msg=t1)
  assert_false(t1.contains("轨 #"), msg=t1)
  assert_false(t1.contains("时长："), msg=t1)
  assert_false(t1.contains("码率："), msg=t1)
  assert_true(
    r1.to_json_string(indent=0).contains("\"kind\":\"bdmv\",\"label\":\"BDMV\""),
  )
  assert_true(r1.to_json_string(indent=0).contains("\"tracks\":[]"))
  let vmg_set = dw_vmg() + Bytes::make(12 * 2048, b'\x00')
  let r2 = @moodiainfo.probe(@moodiainfo.memory_reader(vmg_set))
  let t2 = text_report("VIDEO_TS.IFO", r2)
  assert_true(t2.contains("容器：DVD-Video"), msg=t2)
  assert_false(t2.contains("轨 #"), msg=t2)
  assert_false(t2.contains("时长："), msg=t2)
  assert_true(
    r2
    .to_json_string(indent=0)
    .contains("\"kind\":\"dvd_video\",\"label\":\"DVD-Video\""),
  )
  assert_true(r2.to_json_string(indent=0).contains("\"tracks\":[]"))
}

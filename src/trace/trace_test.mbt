///|
/// 异步入口：`trace_reader` 只做读取，解析复用同步 `trace_bytes`。用 `MemoryReader`（根包）验证：
/// 读全量与同步结果一致；`max_bytes` 截断读入时如实标 `truncated_input`；空读取器与超量读取器都安全。

///|
/// 复用同步测试里的 MP4 夹具（同包）
async test "trace_reader on a memory reader equals trace_bytes on the same bytes" {
  let data = sb_mp4_file()
  let reader = @moodiainfo.memory_reader(data)
  let via_reader = @trace.trace_reader(reader)
  let direct = @trace.trace_bytes(data)
  assert_eq(via_reader.format, direct.format)
  assert_eq(via_reader.nodes, direct.nodes)
  assert_eq(via_reader.total_size, data.length().to_int64())
  assert_eq(via_reader.bytes_analyzed, data.length().to_int64())
  assert_eq(via_reader.stop_reason, None)
  assert_eq(@trace.trace_to_text(via_reader), @trace.trace_to_text(direct))
}

///|
async test "trace_reader with a small max_bytes marks truncated_input and keeps partial tree" {
  let data = sb_mp4_file()
  let reader = @moodiainfo.memory_reader(data)
  let r = @trace.trace_reader(reader, limits={
    max_depth: 16,
    max_nodes: 4096,
    max_bytes: 40L,
  })
  assert_eq(r.total_size, data.length().to_int64())
  assert_eq(r.bytes_analyzed, 40L)
  assert_eq(r.format, "isobmff")
  assert_true(r.truncated)
  assert_eq(r.stop_reason, Some("truncated_input"))
  // 只读到 ftyp 与 moov 的前 8 字节头：moov 被裁短、不再下钻
  assert_eq(r.nodes.map(fn(n) { n.name }), ["ftyp", "moov"])
  assert_true(r.nodes[1].truncated)
  assert_eq(r.nodes[1].children.length(), 0)
  // 读入 0 字节：格式未知、不崩
  let r0 = @trace.trace_reader(reader, limits={
    max_depth: 16,
    max_nodes: 4096,
    max_bytes: 0L,
  })
  assert_eq(r0.format, "unknown")
  assert_eq(r0.bytes_analyzed, 0L)
  assert_eq(r0.total_size, data.length().to_int64())
  assert_eq(r0.stop_reason, Some("truncated_input"))
}

///|
async test "trace_reader on empty, wav, mkv, flac and unknown inputs" {
  let empty = @moodiainfo.memory_reader(b"")
  let e = @trace.trace_reader(empty)
  assert_eq(e.total_size, 0L)
  assert_eq(e.format, "unknown")
  assert_eq(e.stop_reason, None)
  let wav = sb_riff(
    b"WAVE",
    sb_chunk(
      b"fmt ", b"\x01\x00\x02\x00\x80\xBB\x00\x00\x00\x65\x04\x00\x06\x00\x18\x00",
    ) +
    sb_chunk(b"data", Bytes::make(4800, b'\x00')),
  )
  let wav_reader = @moodiainfo.memory_reader(wav)
  let w = @trace.trace_reader(wav_reader)
  assert_eq(w.format, "riff")
  assert_eq(w.nodes[0].children.length(), 2)
  let mkv_reader = @moodiainfo.memory_reader(sb_mkv_file())
  let m = @trace.trace_reader(mkv_reader)
  assert_eq(m.format, "ebml")
  assert_eq(m.nodes[1].name, "Segment")
  let flac_reader = @moodiainfo.memory_reader(sb_flac_file(frames=10))
  let f = @trace.trace_reader(flac_reader)
  assert_eq(f.format, "flac")
  assert_eq(f.nodes[0].children[1].size, 10L)
  let unk_reader = @moodiainfo.memory_reader(b"nothing here")
  let u = @trace.trace_reader(unk_reader)
  assert_eq(u.format, "unknown")
  assert_eq(u.nodes, [])
}

///|
/// `max_bytes` 超过 Int32 上限时读入量按 2^31-1 截，不溢出；小输入完整读入、不标截断。
async test "trace_reader caps the requested read length safely" {
  let wav = sb_riff(
    b"WAVE",
    sb_chunk(
      b"fmt ", b"\x01\x00\x02\x00\x80\xBB\x00\x00\x00\x65\x04\x00\x06\x00\x18\x00",
    ) +
    sb_chunk(b"data", Bytes::make(100, b'\x00')),
  )
  let reader = @moodiainfo.memory_reader(wav)
  let r = @trace.trace_reader(reader, limits={
    max_depth: 4,
    max_nodes: 16,
    max_bytes: 9223372036854775807L,
  })
  assert_eq(r.format, "riff")
  assert_eq(r.bytes_analyzed, wav.length().to_int64())
  assert_eq(r.stop_reason, None)
  assert_eq(r.nodes[0].children.length(), 2)
}

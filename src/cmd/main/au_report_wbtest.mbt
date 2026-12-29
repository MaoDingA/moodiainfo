///|
// 大端 AU，固定头 24 字节，数据 16 字节，16 位 PCM，44100 Hz，双声道。
let au_fixture : Bytes = b".snd\x00\x00\x00\x18\x00\x00\x00\x10\x00\x00\x00\x03\x00\x00\xAC\x44\x00\x00\x00\x02" +
  Bytes::make(16, 0)

///|
struct AuReader {
  data : Bytes
  cap : Int32
  error_at : String
  requests : Array[(Int64, Int32, Int32)]
}

///|
impl @moodiainfo.Reader for AuReader with fn length(self) -> Int64 raise @moodiainfo.ReaderError {
  if self.error_at == "length" {
    raise @moodiainfo.ReaderError::Io(source="length")
  }
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for AuReader with fn read(
  self,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  if self.error_at == "read" && self.requests.length() == 1 {
    self.requests.push((at, len, -1))
    raise @moodiainfo.ReaderError::Io(source="read")
  }
  let n = @moodiainfo.readable_count(
    length=self.data.length().to_int64(),
    at~,
    len~,
  )
  let got = if n < self.cap { n } else { self.cap }
  self.requests.push((at, len, got))
  self.data[at.to_int():at.to_int() + got].to_owned()
}

///|
async test "AU: exact CLI text and JSON" {
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(au_fixture))
  assert_eq(
    text_report("a.au", r),
    "文件：a.au\n容器：AU\n文件大小：40 字节\n未读到轨道信息",
  )
  let expected =
    #|{"schema_version":"0.1","container":{"kind":"au","label":"AU"},"file_size":40,"duration":null,"bitrate":null,"tags":[],"tracks":[],"chapters":[]}
  assert_eq(r.to_json_string(indent=0), expected)
}

///|
async test "AU: bounded reads even with a 1 MiB data offset" {
  let tail = b"\xFF\xFF\xFF\xFF" +
    au_fixture[12:24].to_owned() +
    Bytes::make(1048576 + 65536, 0)
  for
    data in [
      au_fixture,
      au_fixture[:8].to_owned() + tail,
      b".snd\x00\x10\x00\x00" + tail,
    ] {
    let rd : AuReader = { data, cap: 512, error_at: "", requests: [], }
    let r = @moodiainfo.probe(rd)
    assert_eq(r.container.label(), "AU")
    let want = if data.length() == 40 { 40 } else { 512 }
    assert_eq(rd.requests, [(0L, 16, 16), (0L, want, want)])
    assert_true(r.duration is None && r.tracks.is_empty())
  }
}

///|
async test "AU: short second read with unchanged file length" {
  for (cap, label) in [(20, "Unknown"), (23, "Unknown"), (24, "AU")] {
    let rd : AuReader = { data: au_fixture, cap, error_at: "", requests: [], }
    let r = @moodiainfo.probe(rd)
    assert_eq(r.file_size, 40L)
    assert_eq(r.container.label(), label)
    assert_eq(rd.requests, [(0L, 16, 16), (0L, 40, cap)])
  }
}

///|
async test "AU: preserve IO errors and stop immediately" {
  for error_at in ["length", "read"] {
    let rd : AuReader = { data: au_fixture, cap: 512, error_at, requests: [], }
    try @moodiainfo.probe(rd) catch {
      @moodiainfo.ReaderError::Io(source~) => assert_eq(source, error_at)
      _ => fail("expected Io")
    } noraise {
      _ => fail("unexpected success")
    }
    if error_at == "length" {
      assert_true(rd.requests.is_empty())
    } else {
      assert_eq(rd.requests, [(0L, 16, 16), (0L, 40, -1)])
    }
  }
}

///|
async test "AU: neighboring formats in text reports" {
  for
    (data, label) in [
      (b"RIFF\x00\x00\x00\x10WAVEfmt ", "WAV  窗体类型：「WAVE」"),
      (b"FORM\x00\x00\x00\x10AIFF", "AIFF"),
      (b"caff\x00\x00\x00\x00", "CAF"),
      (au_fixture, "AU"),
    ] {
    let r = @moodiainfo.probe(@moodiainfo.memory_reader(data))
    assert_true(text_report("sample", r).contains("\n容器：\{label}\n"))
  }
}

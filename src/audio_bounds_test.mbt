///|
async test "audio bounds: RIFF ends inside the format or data chunk" {
  let fmt = wv_chunk(b"fmt ", wv_fmt(tag=1))
  let data = wv_chunk(b"data", wv_zeros(16))
  let short_fmt = wv_probe(wv_wave(fmt + data, size=27L))
  assert_true(short_fmt.tracks.is_empty())
  let short_data = wv_probe(wv_wave(fmt + data, size=51L))
  assert_eq(wv_audio(short_data).duration, None)
  assert_eq(short_data.bitrate, None)
  let outside = wv_probe(wv_wave(fmt + data, size=48L))
  assert_eq(wv_audio(outside).duration, None)
  let exact = wv_probe(wv_wave(fmt + data, size=52L))
  assert_eq(exact.duration, Some({ units: 4, timescale: 48000, }))
}

///|
async test "audio bounds: unsigned BWF time reference" {
  let bext = wv_bext(time_ref_high=0xFFFFFFFFL, time_ref_low=0xFFFFFFFFL)
  let r = wv_probe(wv_wave(wv_chunk(b"bext", bext)))
  assert_true(
    wv_tags(r).contains(("bext.TimeReference", "18446744073709551615")),
  )
}

///|
async test "audio bounds: reject empty FLAC keys and keep later comments" {
  let comment = fl_comment(vendor=b"", comment=[
    (b"", b"bad"),
    (b"TITLE", b"ok"),
  ])
  let r = fl_probe(fl_file(fl_block(body=comment, typ=4, last=true)))
  assert_eq(wv_tags(r), [("TITLE", "ok")])
}

///|
async test "audio bounds: RF64 uses ds64 to find the chunk after odd-sized data" {
  let ds64 = wv_chunk(
    b"ds64",
    wv_le64(0L) + wv_le64(3L) + wv_le64(3L) + wv_le32(0L),
  )
  let body = ds64 +
    wv_chunk(b"fmt ", wv_fmt(tag=1, channels=1, bits=8)) +
    b"data" +
    wv_le32(0xFFFFFFFFL) +
    b"abc\x00" +
    wv_info([(b"INAM", b"take")])
  let r = wv_probe(wv_wave(body, kind=b"RF64", size=0xFFFFFFFFL))
  assert_eq(wv_tags(r), [("INAM", "take")])
  assert_eq(r.duration, Some({ units: 3, timescale: 48000, }))
}

///|
async test "audio bounds: short metadata and IO failures after the head window" {
  let wav = wv_wave(
    wv_chunk(b"JUNK", wv_zeros(512)) + wv_chunk(b"fmt ", wv_fmt(tag=1)),
  )
  let flac = fl_file(
    fl_block(body=wv_zeros(512), typ=1, last=false) +
    fl_block(
      body=fl_comment(vendor=b"", comment=[(b"TITLE", b"ok")]),
      typ=4,
      last=true,
    ),
  )
  for (data, at, want) in [(wav, 532L, 8), (flac, 520L, 4)] {
    for io in [true, false] {
      let rd : MetaReader = { data, io, calls: [], }
      try @moodiainfo.probe(rd) catch {
        @moodiainfo.ReaderError::Io(source~) => {
          assert_true(io)
          assert_eq(source, "metadata")
        }
        _ => fail("wrong reader error")
      } noraise {
        report => {
          assert_false(io)
          assert_true(report.tags.is_empty() && report.tracks.is_empty())
        }
      }
      assert_eq(rd.calls, [(0L, 16), (0L, 512), (at, want)])
    }
  }
}

///|
struct MetaReader {
  data : Bytes
  io : Bool
  calls : Array[(Int64, Int32)]
}

///|
impl @moodiainfo.Reader for MetaReader with fn length(self) -> Int64 {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for MetaReader with fn read(
  self,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.calls.push((at, len))
  if at >= 512 && self.io {
    raise @moodiainfo.ReaderError::Io(source="metadata")
  }
  let want = if at >= 512 { len - 1 } else { len }
  @moodiainfo.memory_reader(self.data).read(at~, len=want)
}

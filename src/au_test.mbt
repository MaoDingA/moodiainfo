///|
fn au_word(v : Int32) -> Bytes {
  Bytes::makei(4, i => ((v >> (24 - 8 * i)) & 255).to_byte())
}

///|
fn au_header(
  offset~ : Int32 = 24,
  size~ : Int32 = 16,
  encoding~ : Int32 = 3,
  rate~ : Int32 = 44100,
  channels~ : Int32 = 2,
) -> Bytes {
  b".snd" +
  au_word(offset) +
  au_word(size) +
  au_word(encoding) +
  au_word(rate) +
  au_word(channels)
}

///|
test "AU: known encodings and JSON container" {
  for code in [1, 2, 3, 4, 5, 6, 7, 23, 24, 25, 26, 27] {
    let c = @moodiainfo.sniff(au_header(encoding=code))
    assert_eq(c.label(), "AU")
    json_inspect(c.to_json(), content={ "kind": "au", "label": "AU" })
  }
}

///|
test "AU: unknown data size and annotation before audio" {
  let data = au_header(offset=32, size=-1) + b"note\x00\x00\x00\x00"
  assert_eq(@moodiainfo.sniff(data).label(), "AU")
  for (rate, channels) in [(1, 1), (8000, 1), (192000, 6)] {
    assert_eq(@moodiainfo.sniff(au_header(rate~, channels~)).label(), "AU")
  }
}

///|
test "AU: every truncated prefix is unknown" {
  let data = au_header()
  for n in 0..<24 {
    assert_eq(@moodiainfo.sniff(data[:n]), @moodiainfo.Unknown)
  }
  assert_eq(@moodiainfo.sniff(data).label(), "AU")
}

///|
test "AU: magic must start at the view origin" {
  let data = b"\x00" + au_header()
  assert_eq(@moodiainfo.sniff(data), @moodiainfo.Unknown)
  assert_eq(@moodiainfo.sniff(data[1:]).label(), "AU")
  for magic in [b".snD", b".sND", b".sn\x00"] {
    assert_eq(
      @moodiainfo.sniff(magic + data[5:].to_owned()),
      @moodiainfo.Unknown,
    )
  }
}

///|
test "AU: invalid data offsets" {
  for offset in [0, 23, -2147483648, -1] {
    assert_eq(@moodiainfo.sniff(au_header(offset~)), @moodiainfo.Unknown)
  }
  for offset in [24, 100, 2147483647] {
    assert_eq(@moodiainfo.sniff(au_header(offset~)).label(), "AU")
  }
}

///|
test "AU: unsupported encoding or invalid audio parameters" {
  for encoding in [0, 8, 22, 28, -1] {
    assert_eq(@moodiainfo.sniff(au_header(encoding~)), @moodiainfo.Unknown)
  }
  for v in [0, -2147483648, -1] {
    assert_eq(@moodiainfo.sniff(au_header(rate=v)), @moodiainfo.Unknown)
    assert_eq(@moodiainfo.sniff(au_header(channels=v)), @moodiainfo.Unknown)
  }
}

///|
test "AU: other signatures retain their labels" {
  for
    (data, label) in [
      (b"RIFF\x00\x00\x00\x10WAVEfmt ", "WAV"),
      (b"FORM\x00\x00\x00\x10AIFF", "AIFF"),
      (b"caff\x00\x00\x00\x00", "CAF"),
      (b"fLaC", "FLAC"),
      (b"OggS", "Ogg"),
      (b"ID3\x04\x00", "MP3"),
      (b"\x00\x00\x00\x18ftypisom\x00\x00\x00\x00isomiso2", "MP4"),
    ] {
    assert_eq(@moodiainfo.sniff(data).label(), label)
  }
}

///|
async test "AU: probe reports only the container and file size" {
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(au_header(size=-1)))
  assert_eq(r.container.label(), "AU")
  assert_eq(r.file_size, 24L)
  assert_true(r.duration is None && r.bitrate is None)
  assert_true(r.tracks.is_empty() && r.chapters.is_empty() && r.tags.is_empty())
}

///|
test "AU: a large offset does not require a large header window" {
  let data = au_header(offset=1048576, size=-1) + Bytes::make(488, 0)
  assert_eq(data.length(), 512)
  assert_eq(@moodiainfo.sniff(data).label(), "AU")
}

///|
test "AU: reversed signatures are unsupported" {
  let tail = au_header()[4:].to_owned()
  for magic in [b"\x00ds.", b"dns."] {
    assert_eq(@moodiainfo.sniff(magic + tail), @moodiainfo.Unknown)
  }
}

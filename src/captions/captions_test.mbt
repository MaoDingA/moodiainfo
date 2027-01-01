///|
fn cap_doc_cues(doc : @captions.CaptionDocument) -> Int32 {
  doc.cues.length()
}

///|
fn cap_sample_text(text : String) -> Bytes {
  @utf8.encode(text)
}

///|
/// tx3g 样本：u16 大端长度 + UTF-8 文本 + 可选尾部盒（type 4 字节, payload 字节）
fn cap_tx3g(text : String, tail : Array[(String, Bytes)]) -> Bytes {
  let body = @utf8.encode(text)
  let len = body.length()
  let head : Bytes = [((len >> 8) & 0xFF).to_byte(), (len & 0xFF).to_byte()]
  let mut out = head + body
  for box in tail {
    let size = 8 + box.1.length()
    let header : Bytes = [
      ((size >> 24) & 0xFF).to_byte(),
      ((size >> 16) & 0xFF).to_byte(),
      ((size >> 8) & 0xFF).to_byte(),
      (size & 0xFF).to_byte(),
    ]
    let name = @utf8.encode(box.0)
    out = out + header + name + box.1
  }
  out
}

///|
test "srt: basic two cues with index, times and text" {
  let doc = @captions.parse_srt(
    (
      #|1
      #|00:00:01,000 --> 00:00:03,500
      #|Hello there.
      #|
      #|2
      #|00:00:04,250 --> 00:00:06,000
      #|Second line.
      #|
    ),
  )
  assert_eq(doc.format, "srt")
  assert_eq(cap_doc_cues(doc), 2)
  assert_eq(doc.cues[0].index, 1)
  assert_eq(doc.cues[0].start_ms, 1000L)
  assert_eq(doc.cues[0].end_ms, 3500L)
  assert_eq(doc.cues[0].raw_text, "Hello there.")
  assert_eq(doc.cues[0].plain_text, "Hello there.")
  assert_eq(doc.cues[1].index, 2)
  assert_eq(doc.cues[1].start_ms, 4250L)
  assert_eq(doc.cues[1].end_ms, 6000L)
  assert_eq(doc.cues[1].speaker, None)
  assert_eq(doc.cues[1].style, None)
  assert_eq(doc.language, None)
  assert_eq(doc.header_title, None)
}

///|
test "srt: utf-8 bom and crlf line endings" {
  let text = "\u{FEFF}1\r\n00:00:01,000 --> 00:00:02,000\r\nLine one\r\nLine two\r\n\r\n2\r\n00:00:03,000 --> 00:00:04,000\r\nNext\r\n"
  let doc = @captions.parse_srt(text)
  assert_eq(cap_doc_cues(doc), 2)
  assert_eq(doc.cues[0].raw_text, "Line one\nLine two")
  assert_eq(doc.cues[0].plain_text, "Line one\nLine two")
  assert_eq(doc.cues[1].raw_text, "Next")
}

///|
test "srt: html tags and entities stripped from plain text, raw kept" {
  let doc = @captions.parse_srt(
    (
      #|1
      #|00:00:01,000 --> 00:00:02,000
      #|<i>Hello</i> &amp; <b>world</b>
      #|<font face="Arial" color="red">Red &lt;text&gt;</font>
    ),
  )
  assert_eq(
    doc.cues[0].raw_text,
    "<i>Hello</i> &amp; <b>world</b>\n<font face=\"Arial\" color=\"red\">Red &lt;text&gt;</font>",
  )
  assert_eq(doc.cues[0].plain_text, "Hello & world\nRed <text>")
}

///|
test "srt: missing index lines get sequential numbering" {
  let doc = @captions.parse_srt(
    (
      #|00:00:01,000 --> 00:00:02,000
      #|First
      #|
      #|00:00:03,000 --> 00:00:04,000
      #|Second
      #|
      #|7
      #|00:00:05,000 --> 00:00:06,000
      #|Third
    ),
  )
  assert_eq(cap_doc_cues(doc), 3)
  assert_eq(doc.cues[0].index, 1)
  assert_eq(doc.cues[1].index, 2)
  assert_eq(doc.cues[2].index, 7)
}

///|
test "srt: dot milliseconds, single-digit hours and positions settings ignored" {
  let doc = @captions.parse_srt(
    (
      #|1
      #|0:00:01.250 --> 0:00:02.500 X1:00:00:00 X2:00:00:00
      #|Hi
    ),
  )
  assert_eq(doc.cues[0].start_ms, 1250L)
  assert_eq(doc.cues[0].end_ms, 2500L)
  assert_eq(doc.cues[0].style, None)
  assert_eq(doc.cues[0].region, None)
}

///|
test "srt: invalid blocks are skipped and later cues still parse" {
  let doc = @captions.parse_srt(
    (
      #|1
      #|not a timestamp --> at all
      #|Broken
      #|
      #|2
      #|00:00:01,000 --> 00:00:02,000
      #|Good
      #|
      #|3
      #|00:00:03,000 --> 00:00:02,000
      #|End before start is still a fact
      #|
      #|just some text without a cue line
    ),
  )
  assert_eq(cap_doc_cues(doc), 2)
  assert_eq(doc.cues[0].index, 2)
  assert_eq(doc.cues[1].end_ms, 2000L)
  assert_eq(doc.cues[1].start_ms, 3000L)
}

///|
test "srt: empty or whitespace-only input yields an empty document" {
  let doc = @captions.parse_srt("   \n\n  \r\n")
  assert_eq(doc, @captions.CaptionDocument::empty("srt"))
}

///|
test "srt: two-digit milliseconds are scaled to 10ms" {
  let doc = @captions.parse_srt("1\n00:00:01,25 --> 00:00:02,5\nHi\n")
  assert_eq(doc.cues[0].start_ms, 1250L)
  assert_eq(doc.cues[0].end_ms, 2500L)
}

///|
test "webvtt: header title, cue ids, mm:ss.mmm and settings" {
  let doc = @captions.parse_webvtt(
    (
      #|WEBVTT Made by hand
      #|
      #|1
      #|00:01.000 --> 00:03.000 line:0 position:50%
      #|First cue
      #|
      #|intro
      #|00:00:04.000 --> 00:00:05.500 align:start
      #|Second cue
    ),
  )
  assert_eq(doc.format, "webvtt")
  assert_eq(doc.header_title, Some("Made by hand"))
  assert_eq(cap_doc_cues(doc), 2)
  assert_eq(doc.cues[0].index, 1)
  assert_eq(doc.cues[0].start_ms, 1000L)
  assert_eq(doc.cues[0].end_ms, 3000L)
  assert_eq(doc.cues[0].style, Some("line:0 position:50%"))
  assert_eq(doc.cues[0].region, None)
  assert_eq(doc.cues[1].index, 2)
  assert_eq(doc.cues[1].start_ms, 4000L)
  assert_eq(doc.cues[1].end_ms, 5500L)
  assert_eq(doc.cues[1].style, Some("align:start"))
}

///|
test "webvtt: speaker from v tag, class and timestamp tags stripped" {
  let doc = @captions.parse_webvtt(
    (
      #|WEBVTT
      #|
      #|00:01.000 --> 00:02.000
      #|<v Fred>Hi <c.loud>there</c>.</v>
      #|<v Wilma.laugh>Hello.</v> <00:01.500><i>Bye</i>
    ),
  )
  assert_eq(doc.cues[0].speaker, Some("Fred"))
  assert_eq(
    doc.cues[0].raw_text,
    "<v Fred>Hi <c.loud>there</c>.</v>\n<v Wilma.laugh>Hello.</v> <00:01.500><i>Bye</i>",
  )
  assert_eq(doc.cues[0].plain_text, "Hi there.\nHello. Bye")
}

///|
test "webvtt: note style and region blocks are skipped" {
  let doc = @captions.parse_webvtt(
    (
      #|WEBVTT
      #|
      #|NOTE This is a comment
      #|spanning two lines
      #|
      #|STYLE
      #|::cue {
      #|  color: red;
      #|}
      #|
      #|REGION
      #|id:fred width:40%
      #|
      #|NOTE - another note
      #|
      #|00:00:01.000 --> 00:00:02.000 region:fred
      #|Real cue
    ),
  )
  assert_eq(cap_doc_cues(doc), 1)
  assert_eq(doc.cues[0].plain_text, "Real cue")
  assert_eq(doc.cues[0].region, Some("fred"))
  assert_eq(doc.cues[0].style, Some("region:fred"))
}

///|
test "webvtt: text without WEBVTT header yields empty document" {
  let doc = @captions.parse_webvtt("00:01.000 --> 00:02.000\nNope\n")
  assert_eq(doc, @captions.CaptionDocument::empty("webvtt"))
  let bom = @captions.parse_webvtt(
    "\u{FEFF}WEBVTT\n\n00:01.000 --> 00:02.000\nOk\n",
  )
  assert_eq(cap_doc_cues(bom), 1)
}

///|
test "webvtt: hours and numeric cue id larger than Int32 falls back to sequence" {
  let doc = @captions.parse_webvtt(
    (
      #|WEBVTT
      #|
      #|99999999999
      #|01:02:03.456 --> 01:02:04.000
      #|Long
    ),
  )
  assert_eq(doc.cues[0].index, 1)
  assert_eq(doc.cues[0].start_ms, 3723456L)
}

///|
test "ass: standard format, title, speaker, style and override stripping" {
  let doc = @captions.parse_ass(
    (
      #|[Script Info]
      #|Title: Test Title
      #|ScriptType: v4.00+
      #|
      #|[V4+ Styles]
      #|Format: Name, Fontname, Fontsize, PrimaryColour, Bold
      #|Style: Default,Arial,20,&H00FFFFFF,0
      #|
      #|[Events]
      #|Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
      #|Dialogue: 0,0:00:01.00,0:00:03.25,Default,Fred,0,0,0,,Hello {\i1}world{\i0}.\NNew line
      #|Dialogue: 0,0:00:04.50,0:00:05.00,Default,,0,0,0,,No speaker here
      #|Comment: 0,0:00:00.00,0:00:10.00,Default,,0,0,0,,This is a comment event
      #|; a semicolon comment
    ),
  )
  assert_eq(doc.format, "ass")
  assert_eq(doc.header_title, Some("Test Title"))
  assert_eq(cap_doc_cues(doc), 2)
  assert_eq(doc.cues[0].index, 1)
  assert_eq(doc.cues[0].start_ms, 1000L)
  assert_eq(doc.cues[0].end_ms, 3250L)
  assert_eq(doc.cues[0].speaker, Some("Fred"))
  assert_eq(doc.cues[0].style, Some("Default"))
  assert_eq(doc.cues[0].raw_text, "Hello {\\i1}world{\\i0}.\\NNew line")
  assert_eq(doc.cues[0].plain_text, "Hello world.\nNew line")
  assert_eq(doc.cues[1].speaker, None)
  assert_eq(doc.cues[1].plain_text, "No speaker here")
}

///|
test "ass: ssa with V4 Styles section is reported as ssa" {
  let doc = @captions.parse_ass(
    (
      #|[Script Info]
      #|ScriptType: v4.00
      #|
      #|[V4 Styles]
      #|Format: Name, Fontname, Fontsize
      #|Style: Default,Arial,20
      #|
      #|[Events]
      #|Format: Marked, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
      #|Dialogue: Marked=0,0:00:01.00,0:00:02.00,Default,Bob,0,0,0,,Old school
    ),
  )
  assert_eq(doc.format, "ssa")
  assert_eq(cap_doc_cues(doc), 1)
  assert_eq(doc.cues[0].speaker, Some("Bob"))
  assert_eq(doc.cues[0].plain_text, "Old school")
}

///|
test "ass: custom format column order is followed" {
  let doc = @captions.parse_ass(
    (
      #|[Events]
      #|Format: Text, Start, End, Name, Style
      #|Dialogue: Text comes first,0:00:10.00,0:00:12.50,Ann,Sign
    ),
  )
  assert_eq(cap_doc_cues(doc), 1)
  assert_eq(doc.cues[0].plain_text, "Text comes first")
  assert_eq(doc.cues[0].start_ms, 10000L)
  assert_eq(doc.cues[0].end_ms, 12500L)
  assert_eq(doc.cues[0].speaker, Some("Ann"))
  assert_eq(doc.cues[0].style, Some("Sign"))
}

///|
test "ass: text column keeps commas and hard space, lowercase h escapes" {
  let doc = @captions.parse_ass(
    (
      #|[Events]
      #|Format: Start, End, Text
      #|Dialogue: 0:00:01.00,0:00:02.00,"Quoted, with commas", and more\hhere\nsoft break
    ),
  )
  assert_eq(
    doc.cues[0].raw_text,
    "\"Quoted, with commas\", and more\\hhere\\nsoft break",
  )
  assert_eq(
    doc.cues[0].plain_text,
    "\"Quoted, with commas\", and more here\nsoft break",
  )
}

///|
test "ass: dialogue with too few fields or bad time is skipped" {
  let doc = @captions.parse_ass(
    (
      #|[Events]
      #|Format: Start, End, Style, Name, Text
      #|Dialogue: 0:00:01.00,0:00:02.00,Default,Fred
      #|Dialogue: bad,0:00:02.00,Default,Fred,Hello
      #|Dialogue: 0:00:03.00,0:00:04.00,Default,Fred,Good
    ),
  )
  assert_eq(cap_doc_cues(doc), 1)
  assert_eq(doc.cues[0].plain_text, "Good")
}

///|
test "ass: events without a format line or missing text column yield no cues" {
  let doc = @captions.parse_ass(
    "[Events]\nDialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,Hello\n",
  )
  assert_eq(cap_doc_cues(doc), 0)
  let doc2 = @captions.parse_ass(
    "[Events]\nFormat: Start, End\nDialogue: 0:00:01.00,0:00:02.00\n",
  )
  assert_eq(cap_doc_cues(doc2), 0)
}

///|
test "tx3g: plain sample with utf-8 text and given timing" {
  let payload = cap_tx3g("Hello tx3g", [])
  let cue = @captions.parse_tx3g_sample(payload, 1000L, 2500L).unwrap()
  assert_eq(cue.index, 0)
  assert_eq(cue.start_ms, 1000L)
  assert_eq(cue.end_ms, 3500L)
  assert_eq(cue.raw_text, "Hello tx3g")
  assert_eq(cue.plain_text, "Hello tx3g")
  assert_eq(cue.speaker, None)
  assert_eq(@captions.tx3g_sample_boxes(payload), [])
}

///|
test "tx3g: trailing styl and hlit boxes are ignored but listed" {
  let styl : Bytes = [
    0x00, 0x01, 0x00, 0x00, 0x00, 0x05, 0x00, 0x01, 0x01, 0x18, 0xFF, 0xFF, 0xFF,
    0xFF,
  ]
  let hlit : Bytes = [0x00, 0x00, 0x00, 0x05, 0x00, 0x00, 0x00, 0x00]
  let payload = cap_tx3g("Styled", [("styl", styl), ("hlit", hlit)])
  let cue = @captions.parse_tx3g_sample(payload, 0L, 1000L).unwrap()
  assert_eq(cue.raw_text, "Styled")
  assert_eq(cue.style, None)
  assert_eq(@captions.tx3g_sample_boxes(payload), ["styl", "hlit"])
}

///|
test "tx3g: empty payload, zero length and out-of-range length return none" {
  assert_eq(@captions.parse_tx3g_sample(b"", 0L, 1000L), None)
  assert_eq(@captions.parse_tx3g_sample(b"\x00", 0L, 1000L), None)
  assert_eq(@captions.parse_tx3g_sample(b"\x00\x00", 0L, 1000L), None)
  assert_eq(@captions.parse_tx3g_sample(b"\x00\x10Hi", 0L, 1000L), None)
  assert_eq(@captions.parse_tx3g_sample(b"\x00\x02H", 0L, 1000L), None)
}

///|
test "tx3g: utf-16le bom text decodes and document aggregates samples" {
  let text : Bytes = [0xFF, 0xFE, 0x48, 0x00, 0x69, 0x00]
  let head : Bytes = [0x00, 0x06]
  let sample1 = head + text
  let sample2 = cap_tx3g("Second", [])
  let doc = @captions.tx3g_document([
    (sample1, 0L, 1000L),
    (b"", 1000L, 1000L),
    (sample2, 2000L, 1000L),
  ])
  assert_eq(doc.format, "tx3g")
  assert_eq(cap_doc_cues(doc), 2)
  assert_eq(doc.cues[0].index, 1)
  assert_eq(doc.cues[0].raw_text, "Hi")
  assert_eq(doc.cues[1].index, 2)
  assert_eq(doc.cues[1].start_ms, 2000L)
  assert_eq(doc.cues[1].raw_text, "Second")
}

///|
test "tx3g: box enumeration stops on a box whose declared size overruns the payload" {
  // 文本 "Hi"（长度 2）后跟一个声明 32 字节、实际只有 12 字节的 styl 盒
  let truncated : Bytes = [
    0x00, 0x02, 0x48, 0x69, 0x00, 0x00, 0x00, 0x20, 0x73, 0x74, 0x79, 0x6C,
  ]
  assert_eq(@captions.tx3g_sample_boxes(truncated), [])
  assert_eq(
    @captions.parse_tx3g_sample(truncated, 0L, 1000L).unwrap().raw_text,
    "Hi",
  )
  let boxes = cap_tx3g("Hi", [
    ("styl", [0x00, 0x01, 0x00, 0x00, 0x00, 0x05]),
    ("twrt", [0x00, 0x00, 0x00, 0x00]),
  ])
  assert_eq(@captions.tx3g_sample_boxes(boxes), ["styl", "twrt"])
}

///|
test "auto: sniffs webvtt, ass and srt from bytes" {
  let vtt = @captions.parse_captions_auto(
    cap_sample_text("WEBVTT\n\n00:01.000 --> 00:02.000\nHi\n"),
  )
  assert_eq(vtt.unwrap().format, "webvtt")
  assert_eq(vtt.unwrap().cues[0].plain_text, "Hi")
  let ass = @captions.parse_captions_auto(
    cap_sample_text(
      "[Script Info]\nTitle: T\n\n[Events]\nFormat: Start, End, Text\nDialogue: 0:00:01.00,0:00:02.00,Hi\n",
    ),
  )
  assert_eq(ass.unwrap().format, "ass")
  assert_eq(ass.unwrap().header_title, Some("T"))
  let srt = @captions.parse_captions_auto(
    cap_sample_text("\u{FEFF}1\n00:00:01,000 --> 00:00:02,000\nHi\n"),
  )
  assert_eq(srt.unwrap().format, "srt")
  assert_eq(srt.unwrap().cues[0].start_ms, 1000L)
}

///|
test "auto: unrecognized bytes return none" {
  assert_eq(
    @captions.parse_captions_auto(cap_sample_text("just plain text\n")),
    None,
  )
  assert_eq(
    @captions.parse_captions_auto(cap_sample_text("1\nnot --> a cue\n")),
    None,
  )
  assert_eq(@captions.parse_captions_auto(b""), None)
}

///|
fn cap_chapter_report(
  chapters : Array[@moodiainfo.Chapter],
) -> @moodiainfo.Report {
  {
    container: @moodiainfo.Matroska("matroska"),
    file_size: 0L,
    duration: None,
    bitrate: None,
    profile: None,
    is_streamable: None,
    created: None,
    modified: None,
    tags: [],
    tracks: [],
    chapters,
    header_size: None,
    data_size: None,
    footer_size: None,
    stream_size: None,
    container_version: None,
    bitrate_mode: None,
  }
}

///|
test "chapters_from_report: nanosecond and media-timescale durations to milliseconds" {
  let report = cap_chapter_report([
    {
      title: Some("Intro"),
      start: { units: 0L, timescale: 1000000000L, },
      end: Some({ units: 2500000000L, timescale: 1000000000L, }),
    },
    {
      title: Some("Part 2"),
      start: { units: 2500000000L, timescale: 1000000000L, },
      end: Some({ units: 10001000000L, timescale: 1000000000L, }),
    },
    { title: None, start: { units: 1001L, timescale: 30000L, }, end: None, },
  ])
  let doc = @captions.chapters_from_report(report)
  assert_eq(doc.format, "report_chapters")
  assert_eq(doc.chapters.length(), 3)
  assert_eq(doc.chapters[0], {
    index: 1,
    start_ms: 0L,
    end_ms: Some(2500L),
    title: "Intro",
    language: None,
  })
  assert_eq(doc.chapters[1].start_ms, 2500L)
  assert_eq(doc.chapters[1].end_ms, Some(10001L))
  // 1001/30000 s = 33.366… ms → 33
  assert_eq(doc.chapters[2], {
    index: 3,
    start_ms: 33L,
    end_ms: None,
    title: "",
    language: None,
  })
  assert_eq(doc.cues, [])
}

///|
test "chapters_from_report: rounding at half a millisecond and empty chapters" {
  let report = cap_chapter_report([
    {
      title: Some("A"),
      start: { units: 1L, timescale: 2000L, },
      end: Some({ units: 3L, timescale: 2000L, }),
    },
    { title: Some("B"), start: { units: 7L, timescale: 2000L, }, end: None, },
  ])
  let doc = @captions.chapters_from_report(report)
  // 1/2000 s = 0.5 ms → 1；3/2000 s = 1.5 ms → 2；7/2000 s = 3.5 ms → 4
  assert_eq(doc.chapters[0].start_ms, 1L)
  assert_eq(doc.chapters[0].end_ms, Some(2L))
  assert_eq(doc.chapters[1].start_ms, 4L)
  let empty = @captions.chapters_from_report(cap_chapter_report([]))
  assert_eq(empty.chapters, [])
  assert_eq(empty.format, "report_chapters")
}

///|
test "json: cues and chapters serialize with nulls and int64 milliseconds" {
  let doc = @captions.parse_srt("1\n00:00:01,000 --> 00:00:02,000\n<i>Hi</i>\n")
  inspect(
    doc.to_json_string(indent=0),
    content=(
      #|{"format":"srt","language":null,"header_title":null,"cues":[{"index":1,"start_ms":1000,"end_ms":2000,"speaker":null,"style":null,"region":null,"raw_text":"<i>Hi</i>","plain_text":"Hi"}],"chapters":[]}
    ),
  )
  let chapters = @captions.chapters_from_report(
    cap_chapter_report([
      { title: Some("Intro"), start: { units: 5L, timescale: 1L, }, end: None, },
    ]),
  )
  assert_eq(
    chapters.to_json_string(indent=0),
    "{\"format\":\"report_chapters\",\"language\":null,\"header_title\":null,\"cues\":[],\"chapters\":[{\"index\":1,\"start_ms\":5000,\"end_ms\":null,\"title\":\"Intro\",\"language\":null}]}",
  )
  assert_true(doc.to_json_string().contains("\n  \"format\": \"srt\","))
  assert_eq(
    doc.cues[0].to_json().stringify(),
    "{\"index\":1,\"start_ms\":1000,\"end_ms\":2000,\"speaker\":null,\"style\":null,\"region\":null,\"raw_text\":\"<i>Hi</i>\",\"plain_text\":\"Hi\"}",
  )
  assert_eq(ToJson::to_json(doc.chapters).stringify(), "[]")
}

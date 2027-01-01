///|
/// 测试用的完整报告：每种轨道一条，字段尽量都有值。
fn full_report() -> @moodiainfo.Report {
  let five_seconds = @moodiainfo.Duration::make(units=150000, timescale=30000)
  let five_seconds = five_seconds.unwrap()
  // 播放时长比源时长短 0.1 s：编辑表掐掉了尾部
  let trimmed = @moodiainfo.Duration::make(units=147000, timescale=30000)
  let trimmed = trimmed.unwrap()
  let bt709 : @moodiainfo.ColorInfo = {
    primaries: Some(1),
    transfer: Some(1),
    matrix: Some(1),
    full_range: None,
  }
  {
    container: @moodiainfo.Isobmff(["isom", "iso2", "avc1", "mp41"]),
    file_size: 9007199254740993L,
    duration: Some(five_seconds),
    bitrate: Some(2000000L),
    tags: [
      { key: "©ART", value: "某人", },
      { key: "©nam", value: "某片", },
    ],
    tracks: [
      @moodiainfo.Track::Video({
        id: 1,
        codec: Some("h264"),
        codec_id: Some("avc1"),
        title: None,
        language: Some("und"),
        duration: Some(five_seconds),
        playback_duration: Some(trimmed),
        bitrate: None,
        width: 1920,
        height: 1080,
        frame_rate: @moodiainfo.Rational::make(num=30000, den=1001),
        bit_depth: Some(8),
        chroma_subsampling: Some(@moodiainfo.ChromaFormat::Yuv420),
        color: Some(bt709),
        static_hdr: None,
        rotation: Some(0),
        interlaced: Some(false),
        // mp4_timing1：0.5 起视频轨多一个可选键；本例没有采样表 → None
        sampling: None,
        profile: None,
        level: None,
        tier: None,
        created: None,
        modified: None,
        ref_frames: None,
        matrix_default: None,
        default: None,
        alternate_group: None,
        stream_size: None,
        cabac: None,
        forced: None,
        bitrate_mode: None,
        mpeg2_gop_timecode: None,
        mpeg2_first_gop_closed: None,
        vbv_buffer_size: None,
        mpeg2_gop_length: None,
        mpeg2_b_frames: None,
        stored_width: None,
        stored_height: None,
        mxf_wrapping: None,
        first_packet_order: None,
      }),
      @moodiainfo.Track::Audio({
        id: 2,
        codec: Some("aac"),
        codec_id: Some("mp4a"),
        title: None,
        language: None,
        duration: Some(five_seconds),
        playback_duration: Some(five_seconds),
        bitrate: Some(128000L),
        channels: Some(2),
        sample_rate: Some(48000),
        bit_depth: None,
        samples: None,
        created: None,
        modified: None,
        ac3_acmod: None,
        ac3_lfeon: None,
        ac3_bsid: None,
        mp3_version: None,
        mp3_layer: None,
        aac_profile: None,
        samples_per_frame: None,
        block_align: None,
        default: None,
        alternate_group: None,
        stream_size: None,
        aac_object_type: None,
        sbr: None,
        bitrate_mode: None,
        encoder: None,
        ac3_service_kind: None,
        mxf_wrapping: None,
        first_packet_order: None,
      }),
      @moodiainfo.Track::Subtitle({
        id: 3,
        codec: Some("tx3g"),
        codec_id: Some("tx3g"),
        title: Some("中字"),
        language: Some("zho"),
        duration: Some(five_seconds),
        playback_duration: None,
        bitrate: None,
        created: None,
        modified: None,
      }),
      @moodiainfo.Track::Data({
        id: 4,
        codec: None,
        codec_id: Some("meta"),
        title: None,
        language: None,
        duration: None,
        playback_duration: None,
        bitrate: None,
        handler: Some("meta"),
        created: None,
        modified: None,
      }),
      @moodiainfo.Track::Timecode({
        id: 5,
        codec: Some("tmcd"),
        codec_id: Some("tmcd"),
        title: None,
        language: None,
        duration: Some(five_seconds),
        playback_duration: None,
        bitrate: None,
        start_frame: Some(0),
        timescale: Some(30000L),
        frame_duration: Some(1001),
        frame_count: Some(150),
        flags: Some(0),
        mxf: None,
        created: None,
        modified: None,
      }),
      @moodiainfo.Track::Chapter({
        id: 6,
        codec: None,
        codec_id: Some("text"),
        title: None,
        language: None,
        duration: Some(five_seconds),
        playback_duration: None,
        bitrate: None,
        created: None,
        modified: None,
      }),
    ],
    chapters: [{ title: Some("开场"), start: five_seconds, end: None, }],
    profile: None,
    is_streamable: None,
    created: None,
    modified: None,
    header_size: None,
    data_size: None,
    footer_size: None,
    stream_size: None,
    container_version: None,
    bitrate_mode: None,
  }
}

///|
/// 解析一段 JSON 文本，取它的对象字段；不是对象就报错。
fn json_fields(text : String) -> Map[String, @json.Json] raise {
  guard @json.parse(text) is @json.Json::Object(fields) else {
    fail("not a JSON object")
  }
  fields
}

///|
/// 一条轨道 JSON 的 `kind`。
fn json_kind(track : @json.Json) -> String raise {
  guard track is @json.Json::Object(fields) else {
    fail("track is not an object")
  }
  guard fields.get("kind") is Some(@json.Json::String(kind)) else {
    fail("track without kind")
  }
  kind
}

///|
/// 完整报告的 JSON（indent=0）。手工写死，锁住 schema 的形状：
/// 键序固定、`None` 是 `null`、Int64 原样写成数字（2^53+1 也不丢）。
let full_report_json : String =
  #|{"schema_version":"1.7","container":{"kind":"isobmff","label":"MP4","brands":["isom","iso2","avc1","mp41"]},"file_size":9007199254740993,"duration":{"units":150000,"timescale":30000},"bitrate":2000000,"profile":null,"is_streamable":null,"created":null,"modified":null,"tags":[{"key":"©ART","value":"某人"},{"key":"©nam","value":"某片"}],"tracks":[{"kind":"video","id":1,"codec":"h264","codec_id":"avc1","title":null,"language":"und","duration":{"units":150000,"timescale":30000},"playback_duration":{"units":147000,"timescale":30000},"bitrate":null,"created":null,"modified":null,"width":1920,"height":1080,"frame_rate":{"num":30000,"den":1001},"bit_depth":8,"chroma_subsampling":"4:2:0","color":{"primaries":1,"transfer":1,"matrix":1,"full_range":null},"static_hdr":null,"rotation":0,"interlaced":false,"sampling":null,"profile":null,"level":null,"tier":null},{"kind":"audio","id":2,"codec":"aac","codec_id":"mp4a","title":null,"language":null,"duration":{"units":150000,"timescale":30000},"playback_duration":{"units":150000,"timescale":30000},"bitrate":128000,"created":null,"modified":null,"channels":2,"sample_rate":48000,"bit_depth":null,"samples":null},{"kind":"subtitle","id":3,"codec":"tx3g","codec_id":"tx3g","title":"中字","language":"zho","duration":{"units":150000,"timescale":30000},"playback_duration":null,"bitrate":null,"created":null,"modified":null},{"kind":"data","id":4,"codec":null,"codec_id":"meta","title":null,"language":null,"duration":null,"playback_duration":null,"bitrate":null,"created":null,"modified":null,"handler":"meta"},{"kind":"timecode","id":5,"codec":"tmcd","codec_id":"tmcd","title":null,"language":null,"duration":{"units":150000,"timescale":30000},"playback_duration":null,"bitrate":null,"created":null,"modified":null,"start_frame":0,"timescale":30000,"frame_duration":1001,"frame_count":150,"flags":0},{"kind":"chapter","id":6,"codec":null,"codec_id":"text","title":null,"language":null,"duration":{"units":150000,"timescale":30000},"playback_duration":null,"bitrate":null,"created":null,"modified":null}],"chapters":[{"title":"开场","start":{"units":150000,"timescale":30000},"end":null}]}

///|
test "JSON：完整报告，键序固定，None 是 null，Int64 原样" {
  assert_eq(full_report().to_json_string(indent=0), full_report_json)
}

///|
test "JSON：playback_duration 紧跟 duration，不等 / 相等 / 未知都原样写，未知不拿 duration 顶替" {
  let five_seconds = @moodiainfo.Duration::make(units=150000, timescale=30000)
  let five_seconds = five_seconds.unwrap()
  let trimmed = @moodiainfo.Duration::make(units=147000, timescale=30000)
  let trimmed = trimmed.unwrap()
  let base : @moodiainfo.AudioTrack = {
    id: 2,
    codec: Some("aac"),
    codec_id: Some("mp4a"),
    title: None,
    language: None,
    duration: Some(five_seconds),
    playback_duration: None,
    bitrate: None,
    channels: Some(2),
    sample_rate: Some(48000),
    bit_depth: None,
    samples: None,
    created: None,
    modified: None,
    ac3_acmod: None,
    ac3_lfeon: None,
    ac3_bsid: None,
    mp3_version: None,
    mp3_layer: None,
    aac_profile: None,
    samples_per_frame: None,
    block_align: None,
    default: None,
    alternate_group: None,
    stream_size: None,
    aac_object_type: None,
    sbr: None,
    bitrate_mode: None,
    encoder: None,
    ac3_service_kind: None,
    mxf_wrapping: None,
    first_packet_order: None,
  }
  let head = "{\"kind\":\"audio\",\"id\":2,\"codec\":\"aac\",\"codec_id\":\"mp4a\",\"title\":null,\"language\":null,\"duration\":{\"units\":150000,\"timescale\":30000},\"playback_duration\":"
  let tail = ",\"bitrate\":null,\"created\":null,\"modified\":null,\"channels\":2,\"sample_rate\":48000,\"bit_depth\":null,\"samples\":null}"
  // 不相等：源 5 s，编辑表后播放 4.9 s
  let shorter = { ..base, playback_duration: Some(trimmed), }
  assert_eq(
    @moodiainfo.Track::Audio(shorter).to_json().stringify(),
    head + "{\"units\":147000,\"timescale\":30000}" + tail,
  )
  // 相等：没有编辑表，播放时长就是源时长，两边都写
  let same = { ..base, playback_duration: Some(five_seconds), }
  assert_eq(
    @moodiainfo.Track::Audio(same).to_json().stringify(),
    head + "{\"units\":150000,\"timescale\":30000}" + tail,
  )
  // 未知：源时长有、播放时长 None → null，不从 duration 抄
  assert_eq(
    @moodiainfo.Track::Audio(base).to_json().stringify(),
    head + "null" + tail,
  )
  // 两者都未知：都是 null
  let neither = { ..base, duration: None, playback_duration: None, }
  assert_true(
    @moodiainfo.Track::Audio(neither)
    .to_json()
    .stringify()
    .contains("\"duration\":null,\"playback_duration\":null,"),
  )
  // 六类轨的 JSON 里 playback_duration 都紧跟在 duration 后面、在 bitrate 前面
  for track in full_report().tracks {
    let text = track.to_json().stringify()
    let d = text.find("\"duration\":").unwrap()
    let p = text.find("\"playback_duration\":").unwrap()
    let b = text.find("\"bitrate\":").unwrap()
    assert_true(d < p && p < b)
  }
}

///|
test "JSON：schema_version 跟着常量走" {
  guard @json.parse(full_report_json)
    is { "schema_version": String(version), .. } else {
    fail("missing schema_version")
  }
  assert_eq(version, @moodiainfo.schema_version)
  assert_eq(version, "1.7")
}

///|
test "JSON：能被 @json 解析回来，轨道带 kind" {
  guard json_fields(full_report_json).get("tracks")
    is Some(@json.Json::Array(tracks)) else {
    fail("missing tracks")
  }
  let kinds = tracks.map(track => json_kind(track))
  assert_eq(kinds, ["video", "audio", "subtitle", "data", "timecode", "chapter"])
}

///|
test "JSON：Track::kind 和 JSON 的 kind 一致" {
  for track in full_report().tracks {
    guard @json.parse(track.to_json().stringify())
      is { "kind": String(kind), .. } else {
      fail("track without kind")
    }
    assert_eq(kind, track.kind())
  }
}

///|
test "JSON：容器的 kind、label 和参数" {
  let isom = "{\"kind\":\"isobmff\",\"label\":\"MP4\",\"brands\":[\"isom\"]}"
  let quicktime = "{\"kind\":\"isobmff\",\"label\":\"QuickTime\",\"brands\":[]}"
  let webm = "{\"kind\":\"matroska\",\"label\":\"WebM\",\"doctype\":\"webm\"}"
  let avi = "{\"kind\":\"riff\",\"label\":\"AVI\",\"form_type\":\"AVI \"}"
  let m2ts = "{\"kind\":\"mpeg_ts\",\"label\":\"M2TS\",\"m2ts\":true}"
  let flac = "{\"kind\":\"flac\",\"label\":\"FLAC\"}"
  let unknown = "{\"kind\":\"unknown\",\"label\":\"Unknown\"}"
  let cases : Array[(@moodiainfo.Container, String)] = [
    (@moodiainfo.Isobmff(["isom"]), isom),
    (@moodiainfo.Isobmff([]), quicktime),
    (@moodiainfo.Matroska("webm"), webm),
    (@moodiainfo.Riff("AVI "), avi),
    (@moodiainfo.MpegTs(true), m2ts),
    (@moodiainfo.Flac, flac),
    (@moodiainfo.Unknown, unknown),
  ]
  for case in cases {
    let (container, expected) = case
    assert_eq(container.to_json().stringify(), expected)
  }
}

///|
test "JSON：Duration、Rational、ChromaFormat 的写法" {
  let d = @moodiainfo.Duration::make(units=150000, timescale=30000).unwrap()
  let units = "{\"units\":150000,\"timescale\":30000}"
  assert_eq(d.to_json().stringify(), units)
  let r = @moodiainfo.Rational::make(num=30000, den=1001).unwrap()
  let num_den = "{\"num\":30000,\"den\":1001}"
  assert_eq(r.to_json().stringify(), num_den)
  assert_eq(@moodiainfo.ChromaFormat::Yuv422.to_json().stringify(), "\"4:2:2\"")
  assert_eq(@moodiainfo.ChromaFormat::Monochrome.label(), "4:0:0")
}

///|
test "JSON：带缩进时每层两个空格，斜杠不转义" {
  let report : @moodiainfo.Report = {
    ..full_report(),
    tracks: [],
    tags: [{ key: "a/b", value: "c\"d", }],
  }
  assert_eq(
    report.to_json_string(indent=2),
    (
      #|{
      #|  "schema_version": "1.7",
      #|  "container": {
      #|    "kind": "isobmff",
      #|    "label": "MP4",
      #|    "brands": [
      #|      "isom",
      #|      "iso2",
      #|      "avc1",
      #|      "mp41"
      #|    ]
      #|  },
      #|  "file_size": 9007199254740993,
      #|  "duration": {
      #|    "units": 150000,
      #|    "timescale": 30000
      #|  },
      #|  "bitrate": 2000000,
      #|  "profile": null,
      #|  "is_streamable": null,
      #|  "created": null,
      #|  "modified": null,
      #|  "tags": [
      #|    {
      #|      "key": "a/b",
      #|      "value": "c\"d"
      #|    }
      #|  ],
      #|  "tracks": [],
      #|  "chapters": [
      #|    {
      #|      "title": "开场",
      #|      "start": {
      #|        "units": 150000,
      #|        "timescale": 30000
      #|      },
      #|      "end": null
      #|    }
      #|  ]
      #|}
    ),
  )
}

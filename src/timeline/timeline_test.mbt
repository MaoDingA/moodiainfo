///|
fn tl_ok(
  report : Result[@timeline.TimelineReport, String],
) -> @timeline.TimelineReport {
  report.unwrap()
}

///|
fn tl_err(report : Result[@timeline.TimelineReport, String]) -> String {
  report.unwrap_err()
}

///|
/// FCPXML 1.10：资源、多 spine、lane 音频、字幕、标记。
fn tl_fcpxml_110() -> String {
  (
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<!DOCTYPE fcpxml>
    #|<fcpxml version="1.10">
    #|  <resources>
    #|    <format id="r1" name="FFVideoFormat1080p2398" frameDuration="1001/24000s" width="1920" height="1080"/>
    #|    <asset id="r2" name="A001C001_210520.mov" uid="aaa" start="0s" duration="5s" hasVideo="1" format="r1">
    #|      <media-rep kind="original-media" sig="abc" src="file:///Media/A/A001C001_210520.mov"/>
    #|    </asset>
    #|    <asset id="r3" name="A001C002_210520.mov" uid="bbb" start="0s" duration="4s" hasVideo="1" hasAudio="1" format="r1">
    #|      <media-rep kind="original-media" sig="def" src="file:///Media/A/A001C002_210520.mov"/>
    #|    </asset>
    #|  </resources>
    #|  <library location="file:///Media/Library.fcpbundle/">
    #|    <event name="2021-05-20">
    #|      <project name="Test Project" uid="ppp" modDate="2021-05-20">
    #|        <sequence format="r1" duration="9s" tcStart="3600s" tcFormat="NDF">
    #|          <spine>
    #|            <asset-clip name="A001C001" ref="r2" offset="0s" duration="5s" start="1s" enabled="1"/>
    #|            <gap name="Gap" offset="5s" duration="1s" start="0s"/>
    #|            <asset-clip name="A001C002" ref="r3" offset="6s" duration="3s" start="0s"/>
    #|            <marker start="2s" duration="1s" value="Marker One" note="first marker"/>
    #|            <chapter-marker start="7200/24000s" value="Chapter 1" posterOffset="0s"/>
    #|          </spine>
    #|          <spine lane="-1">
    #|            <audio name="A001C002" ref="r3" offset="0s" duration="4s" start="0s"/>
    #|          </spine>
    #|          <spine lane="1">
    #|            <title name="Lower Third" offset="6s" duration="3s" start="0s">
    #|              <text>A title</text>
    #|            </title>
    #|          </spine>
    #|        </sequence>
    #|      </project>
    #|    </event>
    #|  </library>
    #|</fcpxml>
    #|
  )
}

///|
test "fcpxml 1.10: format, resources, frame rate, size, tc and duration" {
  let r = tl_ok(@timeline.parse_fcpxml(tl_fcpxml_110()))
  assert_eq(r.format, "fcpxml")
  assert_eq(r.format_version, Some("1.10"))
  assert_eq(r.timeline_name, Some("Test Project"))
  assert_eq(r.frame_rate, Some({ num: 24000, den: 1001, }))
  assert_eq(r.width, Some(1920))
  assert_eq(r.height, Some(1080))
  assert_eq(r.timecode_start, Some({ num: 3600, den: 1, }))
  assert_eq(r.drop_frame, Some(false))
  assert_eq(r.duration, Some({ num: 9, den: 1, }))
}

///|
test "fcpxml 1.10: clips with lanes, gaps skipped, media refs and track indexes" {
  let r = tl_ok(@timeline.parse_fcpxml(tl_fcpxml_110()))
  assert_eq(r.video_track_count, 2)
  assert_eq(r.audio_track_count, 1)
  assert_eq(r.clips.length(), 4)
  let c0 = r.clips[0]
  assert_eq(c0.name, "A001C001")
  assert_eq(c0.track_kind, "video")
  assert_eq(c0.track_index, 1)
  assert_eq(c0.record_start, { num: 0, den: 1, })
  assert_eq(c0.duration, { num: 5, den: 1, })
  assert_eq(c0.source_start, Some({ num: 1, den: 1, }))
  assert_eq(c0.media_ref, Some("file:///Media/A/A001C001_210520.mov"))
  assert_eq(c0.enabled, true)
  let c1 = r.clips[1]
  assert_eq(c1.name, "A001C002")
  assert_eq(c1.record_start, { num: 6, den: 1, })
  assert_eq(c1.duration, { num: 3, den: 1, })
  assert_eq(c1.source_start, Some({ num: 0, den: 1, }))
  let audio = r.clips[2]
  assert_eq(audio.track_kind, "audio")
  assert_eq(audio.track_index, 1)
  assert_eq(audio.name, "A001C002")
  assert_eq(audio.media_ref, Some("file:///Media/A/A001C002_210520.mov"))
  let title = r.clips[3]
  assert_eq(title.track_kind, "title")
  assert_eq(title.track_index, 2)
  assert_eq(title.record_start, { num: 6, den: 1, })
  assert_eq(title.media_ref, None)
}

///|
test "fcpxml 1.10: sequence markers and chapter markers in seconds" {
  let r = tl_ok(@timeline.parse_fcpxml(tl_fcpxml_110()))
  assert_eq(r.markers.length(), 2)
  assert_eq(r.markers[0], {
    name: "Marker One",
    start: { num: 2, den: 1, },
    note: Some("first marker"),
  })
  // 7200/24000 s = 3/10 s
  assert_eq(r.markers[1], {
    name: "Chapter 1",
    start: { num: 3, den: 10, },
    note: None,
  })
}

///|
test "fcpxml: nested spine and in-clip markers are offset by the host clip" {
  let xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<fcpxml version="1.11">
    #|  <resources>
    #|    <format id="r1" frameDuration="1/25s" width="1280" height="720"/>
    #|    <asset id="r2" name="synced" start="0s" duration="10s" format="r1">
    #|      <media-rep kind="original-media" sig="x" src="file:///media/synced.mov"/>
    #|    </asset>
    #|    <asset id="r3" name="aud" start="0s" duration="10s" format="r1">
    #|      <media-rep kind="original-media" sig="y" src="file:///media/aud.wav"/>
    #|    </asset>
    #|  </resources>
    #|  <project name="Nested">
    #|    <sequence format="r1" duration="15s" tcStart="01:00:00:00" tcFormat="DF">
    #|      <spine>
    #|        <asset-clip name="synced" ref="r2" offset="10s" duration="5s" start="1s" enabled="0">
    #|          <spine lane="-1">
    #|            <audio name="synced audio" ref="r3" offset="10s" duration="5s" start="1s"/>
    #|          </spine>
    #|          <marker start="2s" value="In clip"/>
    #|        </asset-clip>
    #|      </spine>
    #|    </sequence>
    #|  </project>
    #|</fcpxml>
    #|
  let r = tl_ok(@timeline.parse_fcpxml(xml))
  assert_eq(r.frame_rate, Some({ num: 25, den: 1, }))
  assert_eq(r.format_version, Some("1.11"))
  // 25 fps 不是丢帧帧率，但 tcFormat 明写了 DF → 照记；01:00:00:00 = 3600 s
  assert_eq(r.drop_frame, Some(true))
  assert_eq(r.timecode_start, Some({ num: 3600, den: 1, }))
  assert_eq(r.clips.length(), 2)
  assert_eq(r.clips[0].enabled, false)
  assert_eq(r.clips[0].track_index, 1)
  assert_eq(r.clips[1].track_kind, "audio")
  // 片段内标记：10 s + (2 s - 1 s)
  assert_eq(r.markers, [
    { name: "In clip", start: { num: 11, den: 1, }, note: None, },
  ])
}

///|
test "fcpxml 1.8: clip element without library or event wrapper" {
  let xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<fcpxml version="1.8">
    #|  <resources>
    #|    <format id="r1" frameDuration="1/25s" width="1280" height="720"/>
    #|    <asset id="r2" name="clip1" start="0s" duration="5s" format="r1">
    #|      <media-rep kind="original-media" src="file:///media/clip1.mov"/>
    #|    </asset>
    #|  </resources>
    #|  <project name="P1">
    #|    <sequence format="r1" duration="5s">
    #|      <spine>
    #|        <clip name="clip1" ref="r2" offset="0s" duration="5s" start="0s" enabled="0"/>
    #|      </spine>
    #|    </sequence>
    #|  </project>
    #|</fcpxml>
    #|
  let r = tl_ok(@timeline.parse_fcpxml(xml))
  assert_eq(r.format_version, Some("1.8"))
  assert_eq(r.timeline_name, Some("P1"))
  assert_eq(r.clips.length(), 1)
  assert_eq(r.clips[0].name, "clip1")
  assert_eq(r.clips[0].enabled, false)
  assert_eq(r.clips[0].media_ref, Some("file:///media/clip1.mov"))
  assert_eq(r.drop_frame, None)
  assert_eq(r.timecode_start, None)
  assert_eq(r.video_track_count, 1)
  assert_eq(r.audio_track_count, 0)
}

///|
test "fcpxml: asset without media-rep falls back to the resource id and missing duration stays zero" {
  let xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<fcpxml version="1.10">
    #|  <resources>
    #|    <asset id="r2" name="bare" start="0s" duration="5s"/>
    #|  </resources>
    #|  <sequence duration="5s">
    #|    <spine>
    #|      <asset-clip name="bare" ref="r2" offset="0s" start="0s"/>
    #|    </spine>
    #|  </sequence>
    #|</fcpxml>
    #|
  let r = tl_ok(@timeline.parse_fcpxml(xml))
  assert_eq(r.frame_rate, None)
  assert_eq(r.clips.length(), 1)
  assert_eq(r.clips[0].media_ref, Some("r2"))
  assert_eq(r.clips[0].duration, { num: 0, den: 1, })
  assert_eq(r.timeline_name, None)
}

///|
test "fcpxml: broken xml, wrong root and missing sequence return clear errors" {
  assert_eq(
    tl_err(@timeline.parse_fcpxml("<fcpxml version=\"1.10\"><sequence")),
    "FCPXML：XML 结构无法解析",
  )
  assert_eq(
    tl_err(@timeline.parse_fcpxml("<foo><bar/></foo>")),
    "FCPXML：根元素不是 <fcpxml>，而是 <foo>",
  )
  assert_eq(
    tl_err(
      @timeline.parse_fcpxml("<fcpxml version=\"1.10\"><resources/></fcpxml>"),
    ),
    "FCPXML：没有 <sequence>",
  )
}

///|
/// Resolve 导出的 FCP7 XML：NTSC 23.976、多视频轨 + 音频轨、禁用片段、过渡项、标记。
fn tl_xmeml_resolve() -> String {
  (
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<!DOCTYPE xmeml>
    #|<xmeml version="5">
    #|  <sequence id="sequence-1">
    #|    <name>Sequence 01</name>
    #|    <duration>240</duration>
    #|    <rate><timebase>24</timebase><ntsc>TRUE</ntsc></rate>
    #|    <timecode>
    #|      <rate><timebase>24</timebase><ntsc>TRUE</ntsc></rate>
    #|      <string>01:00:00:00</string>
    #|      <frame>86400</frame>
    #|      <displayformat>NDF</displayformat>
    #|    </timecode>
    #|    <media>
    #|      <video>
    #|        <format>
    #|          <samplecharacteristics>
    #|            <rate><timebase>24</timebase><ntsc>TRUE</ntsc></rate>
    #|            <width>1920</width>
    #|            <height>1080</height>
    #|            <anamorphic>FALSE</anamorphic>
    #|            <pixelaspectratio>square</pixelaspectratio>
    #|            <fielddominance>none</fielddominance>
    #|          </samplecharacteristics>
    #|        </format>
    #|        <track>
    #|          <clipitem id="clipitem-1">
    #|            <name>A001C001_210520.mov</name>
    #|            <duration>120</duration>
    #|            <rate><timebase>24</timebase><ntsc>TRUE</ntsc></rate>
    #|            <start>0</start>
    #|            <end>48</end>
    #|            <in>0</in>
    #|            <out>48</out>
    #|            <enabled>TRUE</enabled>
    #|            <file id="file-1">
    #|              <name>A001C001_210520.mov</name>
    #|              <pathurl>file:///Media/A/A001C001_210520.mov</pathurl>
    #|              <duration>120</duration>
    #|            </file>
    #|            <sourcetrack><mediatype>video</mediatype></sourcetrack>
    #|          </clipitem>
    #|          <clipitem id="clipitem-2">
    #|            <name>B002C001.mov</name>
    #|            <rate><timebase>25</timebase><ntsc>FALSE</ntsc></rate>
    #|            <start>48</start>
    #|            <end>96</end>
    #|            <in>25</in>
    #|            <out>73</out>
    #|            <enabled>FALSE</enabled>
    #|            <file id="file-2"><pathurl>file:///Media/B/B002C001.mov</pathurl></file>
    #|          </clipitem>
    #|          <transitionitem id="transition-1">
    #|            <start>44</start>
    #|            <end>52</end>
    #|          </transitionitem>
    #|        </track>
    #|        <track>
    #|          <clipitem id="clipitem-3">
    #|            <name>V2_title.mov</name>
    #|            <start>0</start>
    #|            <end>24</end>
    #|            <in>0</in>
    #|            <out>24</out>
    #|            <enabled>TRUE</enabled>
    #|            <file id="file-3"><pathurl>file:///Media/V2.mov</pathurl></file>
    #|          </clipitem>
    #|        </track>
    #|      </video>
    #|      <audio>
    #|        <format>
    #|          <samplecharacteristics><depth>24</depth><samplerate>48000</samplerate></samplecharacteristics>
    #|        </format>
    #|        <outputs><group><index>1</index><numchannels>2</numchannels><downmix>0</downmix></group></outputs>
    #|        <track>
    #|          <clipitem id="clipitem-4">
    #|            <name>A001C001_210520.mov</name>
    #|            <start>0</start>
    #|            <end>48</end>
    #|            <in>0</in>
    #|            <out>48</out>
    #|            <file id="file-1"/>
    #|            <sourcetrack><mediatype>audio</mediatype><trackindex>1</trackindex></sourcetrack>
    #|          </clipitem>
    #|        </track>
    #|        <track/>
    #|      </audio>
    #|    </media>
    #|    <marker>
    #|      <comment>Marker 1</comment>
    #|      <name>Marker 1</name>
    #|      <in>48</in>
    #|      <out>48</out>
    #|    </marker>
    #|    <marker>
    #|      <comment></comment>
    #|      <name>Marker 2</name>
    #|      <in>96</in>
    #|      <out>96</out>
    #|    </marker>
    #|  </sequence>
    #|</xmeml>
    #|
  )
}

///|
test "xmeml: ntsc 23.976 rate, frames to rational seconds, size and timecode frame" {
  let r = tl_ok(@timeline.parse_xmeml(tl_xmeml_resolve()))
  assert_eq(r.format, "xmeml")
  assert_eq(r.format_version, Some("5"))
  assert_eq(r.timeline_name, Some("Sequence 01"))
  assert_eq(r.frame_rate, Some({ num: 24000, den: 1001, }))
  assert_eq(r.width, Some(1920))
  assert_eq(r.height, Some(1080))
  // 240 帧 @ 24000/1001 → 240 * 1001 / 24000 = 1001/100 s
  assert_eq(r.duration, Some({ num: 1001, den: 100, }))
  // 86400 帧 → 86400 * 1001 / 24000 = 18018/5 s
  assert_eq(r.timecode_start, Some({ num: 18018, den: 5, }))
  assert_eq(r.drop_frame, Some(false))
  assert_eq(r.video_track_count, 2)
  assert_eq(r.audio_track_count, 1)
}

///|
test "xmeml: clip items with source frame rates, disabled state, media refs and markers" {
  let r = tl_ok(@timeline.parse_xmeml(tl_xmeml_resolve()))
  assert_eq(r.clips.length(), 4)
  let c0 = r.clips[0]
  assert_eq(c0.name, "A001C001_210520.mov")
  assert_eq(c0.track_kind, "video")
  assert_eq(c0.track_index, 1)
  assert_eq(c0.record_start, { num: 0, den: 1, })
  // 48 帧 @ 24000/1001 → 48 * 1001 / 24000 = 1001/500
  assert_eq(c0.duration, { num: 1001, den: 500, })
  assert_eq(c0.source_start, Some({ num: 0, den: 1, }))
  assert_eq(c0.enabled, true)
  assert_eq(c0.media_ref, Some("file:///Media/A/A001C001_210520.mov"))
  let c1 = r.clips[1]
  assert_eq(c1.record_start, { num: 1001, den: 500, })
  assert_eq(c1.enabled, false)
  // 源入点 25 帧按片段自身 25 fps → 1 s
  assert_eq(c1.source_start, Some({ num: 1, den: 1, }))
  assert_eq(c1.media_ref, Some("file:///Media/B/B002C001.mov"))
  let c2 = r.clips[2]
  assert_eq(c2.track_index, 2)
  assert_eq(c2.duration, { num: 1001, den: 1000, })
  let c3 = r.clips[3]
  assert_eq(c3.track_kind, "audio")
  assert_eq(c3.track_index, 1)
  // 没有 pathurl 时退回片段名
  assert_eq(c3.media_ref, Some("A001C001_210520.mov"))
  assert_eq(r.markers.length(), 2)
  assert_eq(r.markers[0], {
    name: "Marker 1",
    start: { num: 1001, den: 500, },
    note: None,
  })
  assert_eq(r.markers[1], {
    name: "Marker 2",
    start: { num: 1001, den: 250, },
    note: None,
  })
}

///|
test "xmeml: integer frame rate, drop-frame timecode string and displayformat" {
  let xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<xmeml version="4">
    #|  <sequence>
    #|    <name>DF Seq</name>
    #|    <duration>1800</duration>
    #|    <rate><timebase>30</timebase><ntsc>TRUE</ntsc></rate>
    #|    <timecode>
    #|      <rate><timebase>30</timebase><ntsc>TRUE</ntsc></rate>
    #|      <string>01:00:00;00</string>
    #|      <displayformat>DF</displayformat>
    #|    </timecode>
    #|    <media>
    #|      <video>
    #|        <track>
    #|          <clipitem><name>c</name><start>0</start><end>30</end><in>0</in><out>30</out><enabled>TRUE</enabled></clipitem>
    #|        </track>
    #|      </video>
    #|    </media>
    #|  </sequence>
    #|</xmeml>
    #|
  let r = tl_ok(@timeline.parse_xmeml(xml))
  assert_eq(r.frame_rate, Some({ num: 30000, den: 1001, }))
  // 01:00:00;00 丢帧：一小时丢掉 54 帧共 107892 帧 → 107892 * 1001 / 30000 = 3599.9964 s（= 8999991/2500）
  assert_eq(r.timecode_start, Some({ num: 8999991, den: 2500, }))
  assert_eq(r.drop_frame, Some(true))
  let xml2 =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<xmeml version="4">
    #|  <sequence>
    #|    <name>Pal</name>
    #|    <rate><timebase>25</timebase><ntsc>FALSE</ntsc></rate>
    #|    <timecode><rate><timebase>25</timebase><ntsc>FALSE</ntsc></rate><frame>250</frame></timecode>
    #|  </sequence>
    #|</xmeml>
    #|
  let r2 = tl_ok(@timeline.parse_xmeml(xml2))
  assert_eq(r2.frame_rate, Some({ num: 25, den: 1, }))
  assert_eq(r2.timecode_start, Some({ num: 10, den: 1, }))
  assert_eq(r2.clips, [])
  assert_eq(r2.video_track_count, 0)
}

///|
test "xmeml: broken xml, wrong root and missing sequence return clear errors" {
  assert_eq(
    tl_err(@timeline.parse_xmeml("<xmeml version=\"5\"><sequence><name>x")),
    "xmeml：XML 结构无法解析",
  )
  assert_eq(
    tl_err(@timeline.parse_xmeml("<foo/>")),
    "xmeml：根元素不是 <xmeml>，而是 <foo>",
  )
  assert_eq(
    tl_err(
      @timeline.parse_xmeml("<xmeml version=\"5\"><project id=\"p\"/></xmeml>"),
    ),
    "xmeml：没有 <sequence>",
  )
}

///|
fn tl_otio_json() -> String {
  (
    #|{
    #|  "OTIO_SCHEMA": "Timeline.1",
    #|  "name": "OTIO Test",
    #|  "global_start_time": {"OTIO_SCHEMA": "RationalTime.1", "value": 3600.0, "rate": 24.0},
    #|  "tracks": {
    #|    "OTIO_SCHEMA": "Stack.1",
    #|    "children": [
    #|      {
    #|        "OTIO_SCHEMA": "Track.1", "name": "V1", "kind": "Video",
    #|        "markers": [
    #|          {"OTIO_SCHEMA": "Marker.1", "name": "TrackMark", "comment": "on track",
    #|           "marked_range": {"OTIO_SCHEMA": "TimeRange.1",
    #|             "start_time": {"OTIO_SCHEMA": "RationalTime.1", "value": 6, "rate": 24},
    #|             "duration": {"OTIO_SCHEMA": "RationalTime.1", "value": 0, "rate": 24}},
    #|           "color": "RED"}
    #|        ],
    #|        "children": [
    #|          {"OTIO_SCHEMA": "Gap.1", "name": "Gap1",
    #|           "source_range": {"OTIO_SCHEMA": "TimeRange.1",
    #|             "start_time": {"OTIO_SCHEMA": "RationalTime.1", "value": 0, "rate": 24},
    #|             "duration": {"OTIO_SCHEMA": "RationalTime.1", "value": 24, "rate": 24}}},
    #|          {"OTIO_SCHEMA": "Clip.1", "name": "Clip1",
    #|           "source_range": {"OTIO_SCHEMA": "TimeRange.1",
    #|             "start_time": {"OTIO_SCHEMA": "RationalTime.1", "value": 12, "rate": 24},
    #|             "duration": {"OTIO_SCHEMA": "RationalTime.1", "value": 48, "rate": 24}},
    #|           "media_reference": {"OTIO_SCHEMA": "ExternalReference.1", "target_url": "file:///media/clip1.mov", "name": "clip1.mov",
    #|             "available_range": {"OTIO_SCHEMA": "TimeRange.1",
    #|               "start_time": {"OTIO_SCHEMA": "RationalTime.1", "value": 0, "rate": 24},
    #|               "duration": {"OTIO_SCHEMA": "RationalTime.1", "value": 120, "rate": 24}}},
    #|           "markers": [
    #|             {"OTIO_SCHEMA": "Marker.1", "name": "ClipMark",
    #|              "marked_range": {"OTIO_SCHEMA": "TimeRange.1",
    #|                "start_time": {"OTIO_SCHEMA": "RationalTime.1", "value": 12, "rate": 24},
    #|                "duration": {"OTIO_SCHEMA": "RationalTime.1", "value": 0, "rate": 24}},
    #|              "comment": "halfway"}
    #|           ],
    #|           "active_media_reference_key": "DEFAULT"},
    #|          {"OTIO_SCHEMA": "Clip.2", "name": "NoRange",
    #|           "media_reference": {"OTIO_SCHEMA": "ExternalReference.1", "target_url": "file:///media/norange.mov",
    #|             "available_range": {"OTIO_SCHEMA": "TimeRange.1",
    #|               "start_time": {"OTIO_SCHEMA": "RationalTime.1", "value": 0, "rate": 24},
    #|               "duration": {"OTIO_SCHEMA": "RationalTime.1", "value": 60, "rate": 24}}}}
    #|        ]
    #|      },
    #|      {
    #|        "OTIO_SCHEMA": "Track.1", "name": "A1", "kind": "Audio",
    #|        "children": [
    #|          {"OTIO_SCHEMA": "Clip.1", "name": "Audio1",
    #|           "source_range": {"OTIO_SCHEMA": "TimeRange.1",
    #|             "start_time": {"OTIO_SCHEMA": "RationalTime.1", "value": 0, "rate": 24},
    #|             "duration": {"OTIO_SCHEMA": "RationalTime.1", "value": 72, "rate": 24}},
    #|           "media_reference": {"OTIO_SCHEMA": "ExternalReference.1", "target_url": "file:///media/audio1.wav"}}
    #|        ]
    #|      }
    #|    ]
    #|  },
    #|  "markers": [
    #|    {"OTIO_SCHEMA": "Marker.1", "name": "TLMark",
    #|     "marked_range": {"OTIO_SCHEMA": "TimeRange.1",
    #|       "start_time": {"OTIO_SCHEMA": "RationalTime.1", "value": 3, "rate": 24},
    #|       "duration": {"OTIO_SCHEMA": "RationalTime.1", "value": 0, "rate": 24}}}
    #|  ],
    #|  "metadata": {"foo": "bar"}
    #|}
    #|
  )
}

///|
test "otio: gaps advance the cursor, clips carry ranges and external references" {
  let r = tl_ok(@timeline.parse_otio(tl_otio_json()))
  assert_eq(r.format, "otio")
  assert_eq(r.format_version, Some("Timeline.1"))
  assert_eq(r.timeline_name, Some("OTIO Test"))
  assert_eq(r.frame_rate, Some({ num: 24, den: 1, }))
  // RationalTime.value 以 rate 为单位：3600 / 24 = 150 s
  assert_eq(r.timecode_start, Some({ num: 150, den: 1, }))
  assert_eq(r.drop_frame, None)
  assert_eq(r.width, None)
  assert_eq(r.video_track_count, 1)
  assert_eq(r.audio_track_count, 1)
  assert_eq(r.clips.length(), 3)
  let c0 = r.clips[0]
  assert_eq(c0.name, "Clip1")
  assert_eq(c0.track_kind, "video")
  assert_eq(c0.track_index, 1)
  // Gap 24 帧 → 1 s，Clip1 从 1 s 起，源入点 12/24 = 1/2 s，时长 2 s
  assert_eq(c0.record_start, { num: 1, den: 1, })
  assert_eq(c0.source_start, Some({ num: 1, den: 2, }))
  assert_eq(c0.duration, { num: 2, den: 1, })
  assert_eq(c0.media_ref, Some("file:///media/clip1.mov"))
  assert_eq(c0.enabled, true)
  let c1 = r.clips[1]
  // 没有 source_range：用 available_range.duration = 60/24 = 5/2 s，从 3 s 起，源入点 None
  assert_eq(c1.name, "NoRange")
  assert_eq(c1.record_start, { num: 3, den: 1, })
  assert_eq(c1.duration, { num: 5, den: 2, })
  assert_eq(c1.source_start, None)
  assert_eq(c1.media_ref, Some("file:///media/norange.mov"))
  let c2 = r.clips[2]
  assert_eq(c2.track_kind, "audio")
  assert_eq(c2.duration, { num: 3, den: 1, })
  // 总时长取各轨游标最大值：视频轨 1 + 2 + 5/2 = 11/2，音频轨 3
  assert_eq(r.duration, Some({ num: 11, den: 2, }))
}

///|
test "otio: markers at timeline, track and clip level with clip-relative offsets" {
  let r = tl_ok(@timeline.parse_otio(tl_otio_json()))
  assert_eq(r.markers.length(), 3)
  assert_eq(r.markers[0], {
    name: "TLMark",
    start: { num: 1, den: 8, },
    note: None,
  })
  assert_eq(r.markers[1], {
    name: "TrackMark",
    start: { num: 1, den: 4, },
    note: Some("on track"),
  })
  // 片段起点 1 s + 12/24 s
  assert_eq(r.markers[2], {
    name: "ClipMark",
    start: { num: 3, den: 2, },
    note: Some("halfway"),
  })
}

///|
test "otio: decimal rates are kept as exact rationals from the source text" {
  let json =
    #|{
    #|  "OTIO_SCHEMA": "Timeline.1",
    #|  "name": "Odd",
    #|  "global_start_time": {"OTIO_SCHEMA": "RationalTime.1", "value": 0.0, "rate": 23.976},
    #|  "tracks": {"OTIO_SCHEMA": "Stack.1", "children": [
    #|    {"OTIO_SCHEMA": "Track.1", "name": "V1", "kind": "Video", "children": [
    #|      {"OTIO_SCHEMA": "Clip.1", "name": "c",
    #|       "source_range": {"OTIO_SCHEMA": "TimeRange.1",
    #|         "start_time": {"OTIO_SCHEMA": "RationalTime.1", "value": 23976, "rate": 23.976},
    #|         "duration": {"OTIO_SCHEMA": "RationalTime.1", "value": 47952, "rate": 23.976}},
    #|       "media_reference": {"OTIO_SCHEMA": "MissingReference.1", "name": "missing.mov"}}
    #|    ]}
    #|  ]}
    #|}
    #|
  let r = tl_ok(@timeline.parse_otio(json))
  // 23.976 按原文 → 2997/125，不猜成 24000/1001
  assert_eq(r.frame_rate, Some({ num: 2997, den: 125, }))
  assert_eq(r.clips[0].source_start, Some({ num: 1000, den: 1, }))
  assert_eq(r.clips[0].duration, { num: 2000, den: 1, })
  assert_eq(r.clips[0].media_ref, Some("missing.mov"))
}

///|
test "otio: wrong schema, non-object, bad children and broken json return errors" {
  assert_eq(
    tl_err(@timeline.parse_otio("{\"OTIO_SCHEMA\": \"Stack.1\"}")),
    "OTIO：schema 是 Stack.1，不是 Timeline.*",
  )
  assert_eq(
    tl_err(@timeline.parse_otio("[1,2]")),
    "OTIO：顶层不是 JSON 对象",
  )
  assert_eq(
    tl_err(@timeline.parse_otio("{\"name\": \"x\"}")),
    "OTIO：缺少 OTIO_SCHEMA",
  )
  assert_eq(
    tl_err(
      @timeline.parse_otio(
        "{\"OTIO_SCHEMA\": \"Timeline.1\", \"tracks\": {\"children\": {}}}",
      ),
    ),
    "OTIO：tracks.children 不是数组",
  )
  assert_eq(
    tl_err(@timeline.parse_otio("{\"OTIO_SCHEMA\": \"Timeline.1\"}")),
    "OTIO：没有 tracks",
  )
  assert_true(
    tl_err(@timeline.parse_otio("{not json")).has_prefix(
      "OTIO：JSON 无法解析",
    ),
  )
}

///|
test "auto: fcpxml, xmeml and otio are recognised from content" {
  let f = tl_ok(@timeline.parse_timeline(tl_fcpxml_110()))
  assert_eq(f.format, "fcpxml")
  let x = tl_ok(@timeline.parse_timeline(tl_xmeml_resolve()))
  assert_eq(x.format, "xmeml")
  let o = tl_ok(@timeline.parse_timeline("  \n" + tl_otio_json()))
  assert_eq(o.format, "otio")
  assert_eq(
    tl_err(@timeline.parse_timeline("just text")),
    "无法识别的工程文件格式：既不是 <fcpxml> / <xmeml>，也不是带 OTIO_SCHEMA 的 JSON",
  )
  assert_eq(
    tl_err(@timeline.parse_timeline("{\"a\": 1}")),
    "无法识别的工程文件格式：既不是 <fcpxml> / <xmeml>，也不是带 OTIO_SCHEMA 的 JSON",
  )
}

///|
test "json: report, clips and markers serialize with rational num/den and nulls" {
  let r = tl_ok(@timeline.parse_fcpxml(tl_fcpxml_110()))
  inspect(
    r.to_json_string(indent=0),
    content=(
      #|{"format":"fcpxml","format_version":"1.10","timeline_name":"Test Project","frame_rate":{"num":24000,"den":1001},"width":1920,"height":1080,"timecode_start":{"num":3600,"den":1},"drop_frame":false,"duration":{"num":9,"den":1},"video_track_count":2,"audio_track_count":1,"clips":[{"name":"A001C001","track_kind":"video","track_index":1,"record_start":{"num":0,"den":1},"duration":{"num":5,"den":1},"source_start":{"num":1,"den":1},"media_ref":"file:///Media/A/A001C001_210520.mov","enabled":true},{"name":"A001C002","track_kind":"video","track_index":1,"record_start":{"num":6,"den":1},"duration":{"num":3,"den":1},"source_start":{"num":0,"den":1},"media_ref":"file:///Media/A/A001C002_210520.mov","enabled":true},{"name":"A001C002","track_kind":"audio","track_index":1,"record_start":{"num":0,"den":1},"duration":{"num":4,"den":1},"source_start":{"num":0,"den":1},"media_ref":"file:///Media/A/A001C002_210520.mov","enabled":true},{"name":"Lower Third","track_kind":"title","track_index":2,"record_start":{"num":6,"den":1},"duration":{"num":3,"den":1},"source_start":{"num":0,"den":1},"media_ref":null,"enabled":true}],"markers":[{"name":"Marker One","start":{"num":2,"den":1},"note":"first marker"},{"name":"Chapter 1","start":{"num":3,"den":10},"note":null}]}
    ),
  )
  let empty = @timeline.TimelineReport::empty("otio")
  assert_eq(
    empty.to_json_string(indent=0),
    "{\"format\":\"otio\",\"format_version\":null,\"timeline_name\":null,\"frame_rate\":null,\"width\":null,\"height\":null,\"timecode_start\":null,\"drop_frame\":null,\"duration\":null,\"video_track_count\":0,\"audio_track_count\":0,\"clips\":[],\"markers\":[]}",
  )
  assert_true(r.to_json_string().contains("\n  \"format\": \"fcpxml\","))
  assert_eq(
    ToJson::to_json(r.markers[1]).stringify(),
    "{\"name\":\"Chapter 1\",\"start\":{\"num\":3,\"den\":10},\"note\":null}",
  )
  assert_eq(
    r.clips[0].to_json().stringify(),
    ToJson::to_json(r.clips[0]).stringify(),
  )
}

///|
test "fcpxml: unterminated attribute, bad rational and bad lane degrade without panic" {
  // 属性引号没闭合 → 整体 Err
  assert_eq(
    tl_err(
      @timeline.parse_fcpxml(
        "<fcpxml version=\"1.10\"><sequence format=\"r1></sequence></fcpxml>",
      ),
    ),
    "FCPXML：XML 结构无法解析",
  )
  // 非法有理数：时间当 0 / None，lane 非法回落到父 spine 的 lane
  let xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<fcpxml version="1.10">
    #|  <resources>
    #|    <format id="r1" frameDuration="abc" width="x" height=""/>
    #|  </resources>
    #|  <sequence format="r1" duration="1/0s" tcStart="nonsense" tcFormat="maybe">
    #|    <spine lane="7">
    #|      <asset-clip name="bad" ref="r9" offset="1/0s" duration="abc" start="1/" lane="zz"/>
    #|      <marker start="nope" value="m"/>
    #|    </spine>
    #|  </sequence>
    #|</fcpxml>
    #|
  let r = tl_ok(@timeline.parse_fcpxml(xml))
  assert_eq(r.frame_rate, None)
  assert_eq(r.width, None)
  assert_eq(r.height, None)
  assert_eq(r.duration, None)
  assert_eq(r.timecode_start, None)
  assert_eq(r.drop_frame, None)
  assert_eq(r.clips.length(), 1)
  // lane="zz" 非法 → 回落到 spine 的 lane 7；视频轨只有这一条 → 序号 1
  assert_eq(r.clips[0].track_index, 1)
  assert_eq(r.clips[0].record_start, { num: 0, den: 1, })
  assert_eq(r.clips[0].duration, { num: 0, den: 1, })
  assert_eq(r.clips[0].source_start, None)
  assert_eq(r.markers, [])
}

///|
test "xmeml: zero timebase, missing rate and non-numeric frames degrade to none or zero" {
  let xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<xmeml version="5">
    #|  <sequence>
    #|    <name>Bad</name>
    #|    <duration>abc</duration>
    #|    <rate><timebase>0</timebase><ntsc>TRUE</ntsc></rate>
    #|    <timecode><frame>-1</frame><string>99:99:99:99</string></timecode>
    #|    <media>
    #|      <video>
    #|        <track>
    #|          <clipitem><name>c</name><start>x</start><end>10</end><in>y</in><enabled>maybe</enabled></clipitem>
    #|        </track>
    #|      </video>
    #|    </media>
    #|    <marker><comment>m</comment><in>zz</in></marker>
    #|  </sequence>
    #|</xmeml>
    #|
  let r = tl_ok(@timeline.parse_xmeml(xml))
  assert_eq(r.frame_rate, None)
  assert_eq(r.duration, None)
  assert_eq(r.timecode_start, None)
  assert_eq(r.drop_frame, None)
  assert_eq(r.clips.length(), 1)
  assert_eq(r.clips[0].record_start, { num: 0, den: 1, })
  assert_eq(r.clips[0].duration, { num: 0, den: 1, })
  assert_eq(r.clips[0].source_start, None)
  assert_eq(r.clips[0].enabled, true)
  assert_eq(r.markers, [])
}

///|
test "otio: empty children, null durations and non-clip items are tolerated" {
  let json =
    #|{
    #|  "OTIO_SCHEMA": "Timeline.1",
    #|  "name": "Sparse",
    #|  "tracks": {"OTIO_SCHEMA": "Stack.1", "children": [
    #|    {"OTIO_SCHEMA": "Track.1", "name": "V1", "kind": "Video", "children": [
    #|      {"OTIO_SCHEMA": "Clip.1", "name": "nullDuration",
    #|       "source_range": {"OTIO_SCHEMA": "TimeRange.1",
    #|         "start_time": {"OTIO_SCHEMA": "RationalTime.1", "value": 5, "rate": 25},
    #|         "duration": null},
    #|       "media_reference": {"OTIO_SCHEMA": "ExternalReference.1", "name": "only_name.mov"}},
    #|      {"OTIO_SCHEMA": "Unknown.9", "name": "ignored"},
    #|      42,
    #|      "text"
    #|    ]}
    #|  ]}
    #|}
    #|
  let r = tl_ok(@timeline.parse_otio(json))
  assert_eq(r.frame_rate, Some({ num: 25, den: 1, }))
  assert_eq(r.timecode_start, None)
  assert_eq(r.video_track_count, 1)
  assert_eq(r.clips.length(), 1)
  assert_eq(r.clips[0].duration, { num: 0, den: 1, })
  assert_eq(r.clips[0].source_start, Some({ num: 1, den: 5, }))
  assert_eq(r.clips[0].media_ref, Some("only_name.mov"))
  assert_eq(r.duration, Some({ num: 0, den: 1, }))
  let empty = tl_ok(
    @timeline.parse_otio(
      "{\"OTIO_SCHEMA\": \"Timeline.1\", \"tracks\": {\"children\": []}}",
    ),
  )
  assert_eq(empty.video_track_count, 0)
  assert_eq(empty.clips, [])
  assert_eq(empty.duration, None)
  // 截断的 JSON → Err 而不是 panic
  let full = tl_otio_json()
  let truncated = full[:40].to_owned()
  assert_true(tl_err(@timeline.parse_otio(truncated)).has_prefix("OTIO：JSON"))
}

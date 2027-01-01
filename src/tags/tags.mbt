///|
// tags.mbt — 统一只读元数据标签块解析的公开类型、ID3v1 / ID3v1.1、文本与 JSON 渲染。
// 全部是同步纯函数：调用方把字节交给它（文件尾 / 头 / 块体），它只报文件里证实的事实。
// 解析不了的（坏魔数、坏长度、超上限、非法编码）要么整块不认，要么停在那里并标 `truncated` / `stop_reason`，不补默认值。

///|
/// 本包 schema 版本（JSON 输出用）
pub let tags_schema_version : String = "1.0"

///|
/// 一条标签：`key` 是文件里的原始键（ID3v2 帧 ID、APE 键、Vorbis 键原样；ID3v1 / Lyrics3 用字段名），
/// `value` 是解码后的文本；APE 二进制项 `binary=true`，`value` 只给字节数摘要（不输出二进制内容）。
#derive(Debug, Eq)
pub(all) struct TagEntry {
  key : String
  value : String
  binary : Bool
}

///|
/// 一个标签块（文件里连续的一段）。只读：由各 `parse_*` 产出，字段不可变。
#derive(Debug, Eq)
pub(all) struct TagBlock {
  /// `id3v1` / `id3v2.2` / `id3v2.3` / `id3v2.4` / `apev2` / `lyrics3v1` / `lyrics3v2` / `vorbis`
  kind : String
  /// 块在传入字节里的起点
  offset : Int64
  /// 块总大小（含头 / 尾 / 页脚；被截断时是实际解析到的范围）
  size : Int64
  /// ID3v2：2 / 3 / 4；APE：1000 / 2000；Lyrics3：1 / 2；ID3v1：1（有曲目号按 v1.1 报 11）；其它 0
  version : Int32
  /// 块头 / 页脚的原始标志位（ID3v2 头 flags、APE 页脚 flags）；没有的为 0
  flags : Int64
  entries : Array[TagEntry]
  /// 解析是否因截断 / 超限 / 非法结构提前停止（已解析出的条目保留）
  truncated : Bool
  /// 提前停止的原因：`truncated_input` / `invalid` / `limit`；完整解析为 `None`
  stop_reason : String?
  /// 结构合法但按设计不读体的条目数（封面等非文本帧、APE 二进制项、未知 ID3v2 帧）
  skipped : Int32
}

///|
/// 解析期间的私有累积器（可变），完成后冻结成只读 `TagBlock`
priv struct TagBuilder {
  kind : String
  offset : Int64
  size : Int64
  mut version : Int32
  flags : Int64
  entries : Array[TagEntry]
  mut truncated : Bool
  mut stop_reason : String?
  mut skipped : Int32
}

///|
fn tg_block(
  kind~ : String,
  offset~ : Int64,
  size~ : Int64,
  version~ : Int32 = 0,
  flags~ : Int64 = 0L,
) -> TagBuilder {
  {
    kind,
    offset,
    size,
    version,
    flags,
    entries: [],
    truncated: false,
    stop_reason: None,
    skipped: 0,
  }
}

///|
/// 冻结为只读结构
fn tg_finish(b : TagBuilder) -> TagBlock {
  {
    kind: b.kind,
    offset: b.offset,
    size: b.size,
    version: b.version,
    flags: b.flags,
    entries: b.entries,
    truncated: b.truncated,
    stop_reason: b.stop_reason,
    skipped: b.skipped,
  }
}

///|
fn tg_push(b : TagBuilder, key : String, value : String) -> Unit {
  b.entries.push({ key, value, binary: false, })
}

///|
fn tg_stop(b : TagBuilder, reason : String) -> Unit {
  b.truncated = true
  if b.stop_reason is None {
    b.stop_reason = Some(reason)
  }
}

///|
/// 一条标签
pub fn TagEntry::new(
  key~ : String,
  value~ : String,
  binary~ : Bool = false,
) -> TagEntry {
  { key, value, binary, }
}

///|
/// 各格式的上限（防畸形输入放大）
let tg_id3v2_max_bytes : Int64 = 67108864L

///|
let tg_id3v2_max_frames : Int32 = 65536

///|
let tg_ape_max_bytes : Int64 = 16777216L

///|
let tg_ape_max_items : Int32 = 65536

///|
let tg_ape_key_max : Int32 = 1024

///|
let tg_lyrics3_max_bytes : Int64 = 16777216L

///|
let tg_lyrics3_max_fields : Int32 = 4096

///|
let tg_vorbis_max_bytes : Int64 = 16777216L

///|
let tg_vorbis_max_comments : Int32 = 65536

// ---------- ID3v1 / v1.1 ----------

///|
/// ID3v1 尾标（128 字节，从 "TAG" 起）。字段定长、ISO-8859-1、以 NUL / 空格填充：
/// +3 标题 30、+33 艺术家 30、+63 专辑 30、+93 年份 4、+97 注释 28（v1.1：+125 为 0 且 +126 曲目号）/ 30（v1）、+127 流派字节。
/// 空字段不收；流派按 0–147 标准表给名字（表外 / 255 不收）；键写成 `TITLE` / `ARTIST` / `ALBUM` / `YEAR` / `COMMENT` / `TRACK` / `GENRE`。
/// 不是 128 字节或不以 `TAG` 起 → None。
pub fn parse_id3v1(tail : Bytes) -> TagBlock? {
  if tail.length() < 128 || !tg_has(tail, at=0, b"TAG") {
    return None
  }
  let b = tg_block(kind="id3v1", offset=0L, size=128L, version=1)
  let title = tg_latin1(tail, at=3, stop=33).trim().to_owned()
  let artist = tg_latin1(tail, at=33, stop=63).trim().to_owned()
  let album = tg_latin1(tail, at=63, stop=93).trim().to_owned()
  let year = tg_latin1(tail, at=93, stop=97).trim().to_owned()
  let is_v11 = tail[125] == 0 && tail[126] != 0
  let comment_stop = if is_v11 { 125 } else { 127 }
  let comment = tg_latin1(tail, at=97, stop=comment_stop).trim().to_owned()
  if !title.is_empty() {
    tg_push(b, "TITLE", title)
  }
  if !artist.is_empty() {
    tg_push(b, "ARTIST", artist)
  }
  if !album.is_empty() {
    tg_push(b, "ALBUM", album)
  }
  if !year.is_empty() {
    tg_push(b, "YEAR", year)
  }
  if !comment.is_empty() {
    tg_push(b, "COMMENT", comment)
  }
  if is_v11 {
    let track : Int32 = tail[126].to_int()
    tg_push(b, "TRACK", track.to_string())
    b.version = 11
  }
  let genre = tail[127].to_int()
  match id3v1_genre_name(genre) {
    Some(name) => tg_push(b, "GENRE", name)
    None => ()
  }
  Some(tg_finish(b))
}

///|
fn tg_has(data : Bytes, at~ : Int32, pattern : Bytes) -> Bool {
  if at < 0 || at + pattern.length() > data.length() {
    return false
  }
  for i in 0..<pattern.length() {
    if data[at + i] != pattern[i] {
      return false
    }
  }
  true
}

///|
/// ID3v1 流派字节 → 标准名（0–79 原始表 + 80–147 Winamp 扩展，与 FFmpeg `ff_id3v1_genre_str` 逐条一致）；表外 → None。
pub fn id3v1_genre_name(code : Int32) -> String? {
  match code {
    0 => Some("Blues")
    1 => Some("Classic Rock")
    2 => Some("Country")
    3 => Some("Dance")
    4 => Some("Disco")
    5 => Some("Funk")
    6 => Some("Grunge")
    7 => Some("Hip-Hop")
    8 => Some("Jazz")
    9 => Some("Metal")
    10 => Some("New Age")
    11 => Some("Oldies")
    12 => Some("Other")
    13 => Some("Pop")
    14 => Some("R&B")
    15 => Some("Rap")
    16 => Some("Reggae")
    17 => Some("Rock")
    18 => Some("Techno")
    19 => Some("Industrial")
    20 => Some("Alternative")
    21 => Some("Ska")
    22 => Some("Death Metal")
    23 => Some("Pranks")
    24 => Some("Soundtrack")
    25 => Some("Euro-Techno")
    26 => Some("Ambient")
    27 => Some("Trip-Hop")
    28 => Some("Vocal")
    29 => Some("Jazz+Funk")
    30 => Some("Fusion")
    31 => Some("Trance")
    32 => Some("Classical")
    33 => Some("Instrumental")
    34 => Some("Acid")
    35 => Some("House")
    36 => Some("Game")
    37 => Some("Sound Clip")
    38 => Some("Gospel")
    39 => Some("Noise")
    40 => Some("AlternRock")
    41 => Some("Bass")
    42 => Some("Soul")
    43 => Some("Punk")
    44 => Some("Space")
    45 => Some("Meditative")
    46 => Some("Instrumental Pop")
    47 => Some("Instrumental Rock")
    48 => Some("Ethnic")
    49 => Some("Gothic")
    50 => Some("Darkwave")
    51 => Some("Techno-Industrial")
    52 => Some("Electronic")
    53 => Some("Pop-Folk")
    54 => Some("Eurodance")
    55 => Some("Dream")
    56 => Some("Southern Rock")
    57 => Some("Comedy")
    58 => Some("Cult")
    59 => Some("Gangsta")
    60 => Some("Top 40")
    61 => Some("Christian Rap")
    62 => Some("Pop/Funk")
    63 => Some("Jungle")
    64 => Some("Native American")
    65 => Some("Cabaret")
    66 => Some("New Wave")
    67 => Some("Psychedelic")
    68 => Some("Rave")
    69 => Some("Showtunes")
    70 => Some("Trailer")
    71 => Some("Lo-Fi")
    72 => Some("Tribal")
    73 => Some("Acid Punk")
    74 => Some("Acid Jazz")
    75 => Some("Polka")
    76 => Some("Retro")
    77 => Some("Musical")
    78 => Some("Rock & Roll")
    79 => Some("Hard Rock")
    80 => Some("Folk")
    81 => Some("Folk-Rock")
    82 => Some("National Folk")
    83 => Some("Swing")
    84 => Some("Fast Fusion")
    85 => Some("Bebop")
    86 => Some("Latin")
    87 => Some("Revival")
    88 => Some("Celtic")
    89 => Some("Bluegrass")
    90 => Some("Avantgarde")
    91 => Some("Gothic Rock")
    92 => Some("Progressive Rock")
    93 => Some("Psychedelic Rock")
    94 => Some("Symphonic Rock")
    95 => Some("Slow Rock")
    96 => Some("Big Band")
    97 => Some("Chorus")
    98 => Some("Easy Listening")
    99 => Some("Acoustic")
    100 => Some("Humour")
    101 => Some("Speech")
    102 => Some("Chanson")
    103 => Some("Opera")
    104 => Some("Chamber Music")
    105 => Some("Sonata")
    106 => Some("Symphony")
    107 => Some("Booty Bass")
    108 => Some("Primus")
    109 => Some("Porn Groove")
    110 => Some("Satire")
    111 => Some("Slow Jam")
    112 => Some("Club")
    113 => Some("Tango")
    114 => Some("Samba")
    115 => Some("Folklore")
    116 => Some("Ballad")
    117 => Some("Power Ballad")
    118 => Some("Rhythmic Soul")
    119 => Some("Freestyle")
    120 => Some("Duet")
    121 => Some("Punk Rock")
    122 => Some("Drum Solo")
    123 => Some("A Cappella")
    124 => Some("Euro-House")
    125 => Some("Dance Hall")
    126 => Some("Goa")
    127 => Some("Drum & Bass")
    128 => Some("Club-House")
    129 => Some("Hardcore Techno")
    130 => Some("Terror")
    131 => Some("Indie")
    132 => Some("BritPop")
    133 => Some("Negerpunk")
    134 => Some("Polsk Punk")
    135 => Some("Beat")
    136 => Some("Christian Gangsta Rap")
    137 => Some("Heavy Metal")
    138 => Some("Black Metal")
    139 => Some("Crossover")
    140 => Some("Contemporary Christian")
    141 => Some("Christian Rock")
    142 => Some("Merengue")
    143 => Some("Salsa")
    144 => Some("Thrash Metal")
    145 => Some("Anime")
    146 => Some("Jpop")
    147 => Some("Synthpop")
    _ => None
  }
}

// ---------- 渲染 ----------

///|
/// 文本：每块首行 `[kind] offset=N size=M version=V entries=K`，每条 `  key: value`（控制字符转义），
/// 块级 `truncated=true reason=…` 与 `skipped=N` 只在有值时写。末尾带换行。
pub fn tags_to_text(blocks : Array[TagBlock]) -> String {
  let out = StringBuilder()
  for b in blocks {
    let head = "[\{b.kind}] offset=\{b.offset} size=\{b.size} version=\{b.version} entries=\{b.entries.length()}"
    out.write_string(head)
    if b.flags != 0L {
      out.write_string(" flags=\{b.flags}")
    }
    if b.skipped > 0 {
      out.write_string(" skipped=\{b.skipped}")
    }
    if b.truncated {
      out.write_string(" truncated=true")
    }
    match b.stop_reason {
      Some(r) => out.write_string(" reason=\{r}")
      None => ()
    }
    out.write_char('\n')
    for e in b.entries {
      if e.binary {
        out.write_string(
          "  \{tg_escape_controls(e.key)}: <binary \{e.value} bytes>\n",
        )
      } else {
        out.write_string(
          "  \{tg_escape_controls(e.key)}: \{tg_escape_controls(e.value)}\n",
        )
      }
    }
  }
  out.to_string()
}

///|
/// JSON：顶层 `{"schema_version":"1.0","blocks":[…]}`；块键固定序 `kind` / `offset` / `size` / `version` / `flags` /
/// `entries` / `truncated` / `stop_reason` / `skipped`；条目 `{"key","value","binary"}`；Int64 原样数字。
pub fn tags_to_json(blocks : Array[TagBlock]) -> @json.Json {
  let arr : Array[@json.Json] = []
  for b in blocks {
    let entries : Array[@json.Json] = []
    for e in b.entries {
      entries.push(
        tg_json_object([
          ("key", @json.Json::string(e.key)),
          ("value", @json.Json::string(e.value)),
          ("binary", @json.Json::boolean(e.binary)),
        ]),
      )
    }
    arr.push(
      tg_json_object([
        ("kind", @json.Json::string(b.kind)),
        ("offset", tg_json_i64(b.offset)),
        ("size", tg_json_i64(b.size)),
        ("version", @json.Json::number(b.version.to_int64().to_double())),
        ("flags", tg_json_i64(b.flags)),
        ("entries", @json.Json::array(entries)),
        ("truncated", @json.Json::boolean(b.truncated)),
        (
          "stop_reason",
          match b.stop_reason {
            Some(r) => @json.Json::string(r)
            None => @json.Json::null()
          },
        ),
        ("skipped", @json.Json::number(b.skipped.to_int64().to_double())),
      ]),
    )
  }
  tg_json_object([
    ("schema_version", @json.Json::string(tags_schema_version)),
    ("blocks", @json.Json::array(arr)),
  ])
}

///|
/// JSON 文本；`indent` 为缩进空格数，缺省 2
pub fn tags_to_json_string(
  blocks : Array[TagBlock],
  indent~ : Int32 = 2,
) -> String {
  tags_to_json(blocks).stringify(indent~)
}

///|
fn tg_json_object(pairs : Array[(String, @json.Json)]) -> @json.Json {
  let object : Map[String, @json.Json] = Map([])
  for pair in pairs {
    object[pair.0] = pair.1
  }
  @json.Json::object(object)
}

///|
fn tg_json_i64(value : Int64) -> @json.Json {
  @json.Json::number(value.to_double(), repr=value.to_string())
}

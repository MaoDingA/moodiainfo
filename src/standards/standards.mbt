///|
/// 本包能输出的六种外部标准 XML 格式。每种都只映射媒体文件里读出来的技术事实：
/// 读不到的字段整个元素省略，不补默认值、不推断、不打分。
#derive(Debug, Eq)
pub(all) enum StandardFormat {
  /// PBCore 2.1（`http://www.pbcore.org/PBCore#`）。
  Pbcore
  /// EBUCore 1.10（`urn:ebu:metadata-schema:ebuCore`，EBU Tech 3293）。
  Ebucore
  /// FIMS 1.3（`http://base.fims.tv` / `http://description.fims.tv`）。
  Fims
  /// NISO Z39.87-2006 / MIX 2.0（`http://www.loc.gov/mix/v20`）。
  NisoMix
  /// reVTMD 0.1（`http://nysa.nyu.edu/revtmd`）。
  Revtmd
  /// MPEG-7（ISO/IEC 15938-5，`urn:mpeg:mpeg7:schema:2004`）。
  Mpeg7
}

///|
/// 格式的小写短名：`pbcore` / `ebucore` / `fims` / `niso-mix` / `revtmd` / `mpeg7`。
pub fn standard_name(format : StandardFormat) -> String {
  match format {
    Pbcore => "pbcore"
    Ebucore => "ebucore"
    Fims => "fims"
    NisoMix => "niso-mix"
    Revtmd => "revtmd"
    Mpeg7 => "mpeg7"
  }
}

///|
/// 名字 → 格式（大小写无关、去首尾空白、`-` 与 `_` 视同）：接受 `pbcore` / `pbcore2.1` / `pbcore21`、
/// `ebucore` / `ebu-core` / `ebucore1.10`、`fims` / `fims1.3`、`niso` / `niso-mix` / `mix` / `mix2.0`、`revtmd`、
/// `mpeg7` / `mpeg-7` / `mpeg7schema`；其它 → `None`。
///
/// ```mbt check
/// test {
///   assert_eq(@standards.parse_standard_format("PBCore"), Some(Pbcore))
///   assert_eq(@standards.parse_standard_format(" mix2.0 "), Some(NisoMix))
///   assert_eq(@standards.parse_standard_format("MPEG-7"), Some(Mpeg7))
///   assert_eq(@standards.parse_standard_format("nope"), None)
///   assert_eq(@standards.standard_name(Fims), "fims")
/// }
/// ```
pub fn parse_standard_format(name : String) -> StandardFormat? {
  let lower = name.trim().to_lower().replace_all(old="_", new="-").to_owned()
  match lower {
    "pbcore" | "pbcore2.1" | "pbcore21" | "pbcore-2.1" => Some(Pbcore)
    "ebucore" | "ebu-core" | "ebucore1.10" | "ebucore-1.10" | "ebucore110" =>
      Some(Ebucore)
    "fims" | "fims1.3" | "fims-1.3" | "fims13" => Some(Fims)
    "niso"
    | "niso-mix"
    | "mix"
    | "mix2.0"
    | "mix-2.0"
    | "mix20"
    | "niso-z39.87" => Some(NisoMix)
    "revtmd" | "revtmd0.1" | "revtmd-0.1" => Some(Revtmd)
    "mpeg7" | "mpeg-7" | "mpeg-7schema" | "mpeg7schema" => Some(Mpeg7)
    _ => None
  }
}

///|
/// 按格式分派渲染；返回带 XML 声明的完整文档文本。
pub fn render_standard(
  report : @moodiainfo.Report,
  format : StandardFormat,
) -> String {
  match format {
    Pbcore => render_pbcore(report)
    Ebucore => render_ebucore(report)
    Fims => render_fims(report)
    NisoMix => render_niso_mix(report)
    Revtmd => render_revtmd(report)
    Mpeg7 => render_mpeg7(report)
  }
}

///|
/// PBCore 2.1 文档（`pbcoreDescriptionDocument`）。
pub fn render_pbcore(report : @moodiainfo.Report) -> String {
  pbcore_document(report)
}

///|
/// EBUCore 1.10 文档（`ebuCoreMain`）。
pub fn render_ebucore(report : @moodiainfo.Report) -> String {
  ebucore_document(report)
}

///|
/// FIMS 1.3 文档（`bmContent`）。
pub fn render_fims(report : @moodiainfo.Report) -> String {
  fims_document(report)
}

///|
/// NISO Z39.87-2006 / MIX 2.0 文档（`mix`）。
pub fn render_niso_mix(report : @moodiainfo.Report) -> String {
  niso_document(report)
}

///|
/// reVTMD 0.1 文档（`revtmd`）。
pub fn render_revtmd(report : @moodiainfo.Report) -> String {
  revtmd_document(report)
}

///|
/// MPEG-7 文档（`Mpeg7`）。
pub fn render_mpeg7(report : @moodiainfo.Report) -> String {
  mpeg7_document(report)
}

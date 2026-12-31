///|
// html_report.mbt — 自包含语义化 HTML5：`<!DOCTYPE html>`、UTF-8、内联表格样式、零外链零脚本；
// 严格转义 `& < > " '`；`<body data-schema-version>`；常规信息 / 六类轨道 / 标签 / 章节 各一张表；多文件一个 `<section class="media">` 一个。

///|
fn html_escape(s : String) -> String {
  let out = StringBuilder()
  for ch in s {
    match ch {
      '&' => out <+ "&amp;"
      '<' => out <+ "&lt;"
      '>' => out <+ "&gt;"
      '"' => out <+ "&quot;"
      '\'' => out <+ "&#39;"
      _ => out.write_char(ch)
    }
  }
  out.to_string()
}

///|
fn html_report(items : Array[(String, Array[Fact])], lang : String) -> String {
  let out = StringBuilder()
  let lang_attr = if lang == "en" { "en" } else { "zh-CN" }
  out <+
    "<!DOCTYPE html>\n<html lang=\"\{lang_attr}\">\n<head>\n<meta charset=\"utf-8\">\n<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n<title>moodiainfo</title>\n<style>\nbody{font-family:system-ui,sans-serif;margin:2rem;color:#1b1b1f;background:#fafafa}\nh1{font-size:1.25rem}h2{font-size:1rem;margin-top:1.5rem}\ntable{border-collapse:collapse;margin:.5rem 0}\nth,td{border:1px solid #d9d9df;padding:.25rem .6rem;text-align:left;vertical-align:top}\nth{background:#f0f0f4}td.num{text-align:right}\nsection.media{margin-bottom:2.5rem;padding-bottom:1.5rem;border-bottom:1px solid #e3e3e8}\n.missing{color:#7a7a85}\n</style>\n</head>\n<body data-schema-version=\"\{html_escape(@moodiainfo.schema_version)}\">\n<h1>moodiainfo <small>schema \{html_escape(@moodiainfo.schema_version)}</small></h1>\n"
  for (path, facts) in items {
    out <+ "<section class=\"media\">\n"
    out <+
      "<h2>\{html_escape(m5_label("file", lang))}: \{html_escape(path)}</h2>\n"
    html_table(out, facts, "general", lang)
    html_table(out, facts, "track", lang)
    html_table(out, facts, "tag", lang)
    html_table(out, facts, "chapter", lang)
    out <+ "</section>\n"
  }
  out <+ "</body>\n</html>\n"
  out.to_string()
}

///|
/// 一张表：某一段的全部事实（空段不出表）
fn html_table(
  out : StringBuilder,
  facts : Array[Fact],
  section : String,
  lang : String,
) -> Unit {
  let rows = facts.filter(fn(f) { f.section == section })
  if rows.is_empty() {
    return
  }
  out <+ "<h2>\{html_escape(m5_label(section, lang))}</h2>\n<table>\n"
  if section == "track" {
    out <+
      "<tr><th>#</th><th>\{html_escape(m5_label("kind", lang))}</th><th>id</th><th>\{html_escape(m5_label("field", lang))}</th><th>\{html_escape(m5_label("value", lang))}</th></tr>\n"
  } else {
    out <+
      "<tr><th>#</th><th>\{html_escape(m5_label("field", lang))}</th><th>\{html_escape(m5_label("value", lang))}</th></tr>\n"
  }
  for f in rows {
    let v = if f.missing {
      "<td class=\"missing\">\{html_escape(m5_label("none", lang))}</td>"
    } else {
      "<td>\{html_escape(f.value)}</td>"
    }
    if section == "track" {
      out <+
        "<tr><td>\{f.track_index}</td><td>\{html_escape(m5_label(f.track_kind, lang))}</td><td>\{f.track_id}</td><td>\{html_escape(m5_label(f.field, lang))}</td>\{v}</tr>\n"
    } else {
      out <+
        "<tr><td>\{f.track_index}</td><td>\{html_escape(m5_label(f.field, lang))}</td>\{v}</tr>\n"
    }
  }
  out <+ "</table>\n"
}

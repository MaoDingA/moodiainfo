// mp4_av1.mbt — MP4/MOV av01 视觉条目的 av1C（AV1CodecConfigurationBox）→ 可证的位深 / 色度 / 序列头明确写了的色彩。
//
// 复用 MKV CodecPrivate 的同一入口 av1_parse_config（输入 = av1C 记录体：4 字节固定头 + configOBUs，不含 8 字节盒头；
// 记录体长度由盒尺寸界定，< 4 字节 / marker·version 非 1 / 保留位非 0 → None，与 MKV 同口径）。
// 只补条目没写的位深 / 色度；色彩只在序列头 color_description_present（primaries ≥ 0）或 color_range 已知时给 H.273 原值
// （代码 2 未指定 → 该项不给）；容器 colr 优先、colr 损坏不借 VUI（门在 mp4_vc.mbt 的组装函数里）。
// 不从序列头 max_frame_size 推显示尺寸（宽高只认条目）、不猜帧率 / HDR。

///|
/// av1C 记录体解析成功 → 位深 / 色度 / 明确色彩落到 MdiaInfo 的配置盒字段；失败不动（位深 / 色度留 -1、尺寸留 0）。
fn iso_apply_av1c(info : MdiaInfo, cp_bytes : Bytes) -> Unit {
  match av1_parse_config(cp_bytes) {
    Some(a) => {
      info.vc_bit_depth = a.bit_depth
      info.vc_chroma = a.chroma
      // 编码档位原值（av1C 固定头；mp4_facts.mbt 换规范名）
      info.vc_profile = a.profile
      info.vc_level = a.level
      info.vc_tier = a.tier
      // 序列头 color_description_present_flag = 1 → av1.mbt 给显式代码原值（含 2 = unspecified，原样进报告，与 report.mbt「原样存」一致）；
      // 没写 → -1。没写描述但 color_range 已知（full_range 为 Some）也算「明确写了范围」
      if a.primaries >= 0 || a.full_range is Some(_) {
        info.vc_vui = true
        info.vc_primaries = if a.primaries >= 0 { a.primaries } else { -1 }
        info.vc_transfer = if a.transfer >= 0 { a.transfer } else { -1 }
        info.vc_matrix = if a.matrix >= 0 { a.matrix } else { -1 }
        info.vc_full_range = a.full_range
      }
    }
    None => ()
  }
}

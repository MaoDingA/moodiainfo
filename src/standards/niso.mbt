///|
/// NISO Z39.87-2006 / MIX 2.0（命名空间 `http://www.loc.gov/mix/v20`，前缀 `mix`）输出。
///
/// MIX 描述的是静态图像 / 视频首帧这类"图像"的技术元数据，本库只把文件里能诚实对应的视频事实映射进去：
/// - `BasicDigitalObjectInformation`：`fileSize`、`FormatDesignation/formatName`（容器名）/ `formatVersion`（容器档位）、
///   `otherInformation`（总码率、标签原值）；
/// - `BasicImageInformation/BasicImageCharacteristics`：`imageWidth` / `imageHeight`（取第一条视频轨的编码尺寸）；
/// - `ImageCaptureMetadata/ChangeHistory`：`DateTimeCreated`（文件创建时间）、`DateTimeProcessed`（文件修改时间）；
/// - `ImageAssessmentMetadata`：`ImageColorEncoding/BitsPerSample/bitsPerSampleValue`（视频位深）、
///   `ImageCompression/compressionScheme`（视频编码名）。
///
/// MIX 的 `colorSpace` / `PhotometricInterpretation` 是受控词表（RGB / YCbCr …），ITU-T H.273 整数原值不是它的值，所以不写；
/// 宽高比、帧率、像素比、每像素样本数、字节序、定色等元素在本库没有对应事实，一律不写。
/// 没有视频轨时 `BasicImageInformation` / `ImageAssessmentMetadata` 整节不出，只剩对象基础信息。

///|
fn niso_document(report : @moodiainfo.Report) -> String {
  let f = std_facts(report)
  let w = XmlWriter::new()
  w.out.write_string(xml_declaration())
  w.open("mix:mix", attrs=[("xmlns:mix", "http://www.loc.gov/mix/v20")])
  // 对象基础信息
  w.open("mix:BasicDigitalObjectInformation")
  w.leaf("mix:fileSize", std_i64(report.file_size))
  w.open("mix:FormatDesignation")
  w.leaf("mix:formatName", report.container.label())
  // 容器版本是 1.3 的 container_version（Matroska DocTypeVersion / CAF 文件头版本等）；
  // profile（如 OP1a）是档位不是版本，不再写进 formatVersion；没有版本时整个元素省略
  w.leaf_opt("mix:formatVersion", report.container_version)
  w.close("mix:FormatDesignation")
  match report.bitrate {
    Some(b) =>
      w.leaf("mix:otherInformation", b.to_string(), attrs=[
        ("otherInformationType", "overall bit rate (bit/s)"),
      ])
    None => ()
  }
  // 1.2 / 1.3 的容器级尺寸与码率模式：otherInformation 带类型说明；None 不写（版本有专属元素，不重复）
  let nf = std_nf_container(report)
  for pair in nf.ints {
    w.leaf("mix:otherInformation", pair.1.to_string(), attrs=[
      ("otherInformationType", pair.0),
    ])
  }
  for pair in nf.strs {
    w.leaf("mix:otherInformation", pair.1, attrs=[
      ("otherInformationType", pair.0),
    ])
  }
  match report.is_streamable {
    Some(true) =>
      w.leaf("mix:otherInformation", "true", attrs=[
        ("otherInformationType", "streamable layout"),
      ])
    Some(false) =>
      w.leaf("mix:otherInformation", "false", attrs=[
        ("otherInformationType", "streamable layout"),
      ])
    None => ()
  }
  for tag in report.tags {
    w.leaf("mix:otherInformation", tag.value, attrs=[
      ("otherInformationType", "tag: \{tag.key}"),
    ])
  }
  w.close("mix:BasicDigitalObjectInformation")
  if f.videos.length() > 0 {
    let v = f.videos[0]
    // 图像基本信息：`BasicImageCharacteristics` 的 `imageWidth` / `imageHeight` 是必填正整数，
    // 视频轨尺寸没读到（0）时整节 `BasicImageInformation` 不写
    if std_has_size(v) {
      w.open("mix:BasicImageInformation")
      w.open("mix:BasicImageCharacteristics")
      w.leaf("mix:imageWidth", std_i32(v.width))
      w.leaf("mix:imageHeight", std_i32(v.height))
      w.close("mix:BasicImageCharacteristics")
      w.close("mix:BasicImageInformation")
    }
    // 采集 / 变更历史：只有文件写明的时间
    if report.created is Some(_) || report.modified is Some(_) {
      w.open("mix:ImageCaptureMetadata")
      w.open("mix:ChangeHistory")
      match report.created {
        Some(s) => w.leaf("mix:DateTimeCreated", std_iso8601(s))
        None => ()
      }
      match report.modified {
        Some(s) => w.leaf("mix:DateTimeProcessed", std_iso8601(s))
        None => ()
      }
      w.close("mix:ChangeHistory")
      w.close("mix:ImageCaptureMetadata")
    }
    // 评估元数据：位深、编码
    if v.bit_depth is Some(_) || v.codec is Some(_) {
      w.open("mix:ImageAssessmentMetadata")
      match v.bit_depth {
        Some(bits) => {
          w.open("mix:ImageColorEncoding")
          w.open("mix:BitsPerSample")
          w.leaf("mix:bitsPerSampleValue", bits.to_string())
          w.close("mix:BitsPerSample")
          w.close("mix:ImageColorEncoding")
        }
        None => ()
      }
      match v.codec {
        Some(codec) => {
          w.open("mix:ImageCompression")
          w.leaf("mix:compressionScheme", codec)
          w.close("mix:ImageCompression")
        }
        None => ()
      }
      w.close("mix:ImageAssessmentMetadata")
    }
  }
  w.close("mix:mix")
  w.finish()
}

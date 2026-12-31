///|
// audio_samples1 · 读量对照（audio_reads_dump）：同一组输入用 Ac3xReader（记每次 at / len / 实回，支持短读）走公开 probe，
// 把读日志按固定格式 println 出来；本文件在 work（含 samples）与 baseline（B3 原样）两边逐字节相同，两份 stdout 逐行比即为读量差。
// 不碰文件系统、不读样本；只用各格式黑盒已有的内存夹具。输出行格式：READS <格式> <正常|短读> n=<条数> | at:len:give … | TOTAL bytes=<Σgive>

///|
async fn ard_dump(label : String, data : Bytes, short~ : Bool = false) -> Unit {
  let rd = Ac3xReader::{
    data,
    log: [],
    short_from: if short {
      data.length().to_int64() * 6L / 10L
    } else {
      -1L
    },
    short_give: 4,
    length_claim: data.length().to_int64(),
    fail_from: -1L,
  }
  let r = @moodiainfo.probe(rd)
  let sb = StringBuilder()
  let mut total = 0L
  for i, e in rd.log {
    let (at, len, give) = e
    if i > 0 {
      sb.write_char(' ')
    }
    sb.write_string("\{at}:\{len}:\{give}")
    if give > 0 {
      total = total + give.to_int64()
    }
  }
  println(
    "READS \{label} \{if short { "短读" } else { "正常" }} n=\{rd.log.length()} | \{sb.to_string()} | TOTAL bytes=\{total} | container=\{r.container.label()} tracks=\{r.tracks.length()}",
  )
}

///|
async test "READS·dump：7 格式 × 正常 / 短读 读请求日志（与 baseline 逐行比）" {
  // WAV：PCM16 400 帧
  let wav = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    wv_chunk(b"data", Bytes::make(1600, b'\x00')),
  )
  ard_dump("WAV", wav)
  ard_dump("WAV", wav, short=true)
  // FLAC：STREAMINFO + VORBIS_COMMENT + PADDING
  let flac = fl_file(
    fl_block(typ=0, last=false, body=fl_streaminfo()) +
    fl_block(typ=4, last=false, body=fl_comment(comment=[(b"TITLE", b"a")])) +
    fl_block(typ=1, last=true, body=Bytes::make(16, b'\x00')),
    audio=32,
  )
  ard_dump("FLAC", flac)
  ard_dump("FLAC", flac, short=true)
  // MP3：Info 索引 100 帧
  let mp3 = mp3_stream(
    mp3_frame(xing=mp3_xing(tag=b"Info", frames=100L, bytes=41700L)),
    frames=100L,
  )
  ard_dump("MP3", mp3)
  ard_dump("MP3", mp3, short=true)
  // ADTS：3 帧
  let af = adts_frame(adts_hdr(frame_len=200))
  let adts = af + af + af
  ard_dump("ADTS", adts)
  ard_dump("ADTS", adts, short=true)
  // AIFF：COMM + SSND
  let aiff = ax_form(
    kind=b"AIFF",
    chunks=ax_chunk(
        b"COMM",
        ax_comm(ch=2L, frames=44100L, bits=16L, rate=ax_rate(44100L)),
      ) +
      ax_chunk(b"SSND", ax_ssnd(data=176400)),
  )
  ard_dump("AIFF", aiff)
  ard_dump("AIFF", aiff, short=true)
  // CAF：lpcm + pakt 变长
  let caf = cx_file(
    chunks=cx_chunk(
        b"desc",
        cx_desc(
          rate=44100.0,
          fmt=b"aac ",
          flags=0L,
          bpp=0L,
          fpp=1024L,
          ch=2L,
          bits=0L,
        ),
      ) +
      cx_chunk(b"pakt", cx_pakt(packets=2L, valid=2048L, table=b"\x83\x18\x60")) +
      cx_chunk(b"data", cx_data(bytes=504)),
  )
  ard_dump("CAF", caf)
  ard_dump("CAF", caf, short=true)
  // AC-3：4 帧 512
  let ac3 = ac3x_ac3_frame(0, 16, 512) +
    ac3x_ac3_frame(0, 16, 512) +
    ac3x_ac3_frame(0, 16, 512) +
    ac3x_ac3_frame(0, 16, 512)
  ard_dump("AC3", ac3)
  ard_dump("AC3", ac3, short=true)
}

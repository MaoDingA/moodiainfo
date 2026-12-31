///|
// wasm 宿主示例：内存里一段最小合法 WAV（PCM 48 kHz 立体声 16 位，4 帧），先 sniff 认容器，再 probe 出报告，
// 打印自家 JSON。`wasm` 宿主拖拽进来的文件读完字节后也是这条路径（memory_reader → probe）。
//
//   moon run src/examples/wasm_host --target wasm

///|
/// 最小 WAV：RIFF + WAVE + fmt(PCM 48 kHz / 2 声道 / 16 位) + data(4 帧 × 4 字节)。
/// RIFF chunk = id(4) + size(4, 小端, 体长) + 体；fmt 体 16、data 体 16、RIFF 体 4 + 24 + 24 = 52 = 0x34
fn wh_wav() -> Bytes {
  let fmt = b"fmt " +
    b"\x10\x00\x00\x00" +
    b"\x01\x00" +
    b"\x02\x00" +
    b"\x80\xBB\x00\x00" +
    b"\x00\xEE\x02\x00" +
    b"\x04\x00" +
    b"\x10\x00"
  let data = b"data" + b"\x10\x00\x00\x00" + Bytes::make(16, b'\x00')
  let body = b"WAVE" + fmt + data
  b"RIFF" + Bytes::from_array([b'\x34', b'\x00', b'\x00', b'\x00']) + body
}

///|
fn main {
  let data = wh_wav()
  let container = @moodiainfo.sniff(data)
  println("kind: \{container.label()}")
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  println(report.to_json_string())
}

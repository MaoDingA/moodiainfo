///|
/// 读取出错的原因。
#derive(Debug, Eq)
pub(all) suberror ReaderError {
  /// 起点越界：`at` 不在 `0` 到 `length` 之间（等于 `length` 是文件末尾，允许）。
  OutOfRange(at~ : Int64, length~ : Int64)
  /// 要读的长度是负数。
  NegativeLength(len~ : Int32)
  /// `read_exactly` 没读够：在 `at` 想要 `wanted` 个字节，只读到 `got` 个。
  UnexpectedEof(at~ : Int64, wanted~ : Int32, got~ : Int32)
  /// 底层 I/O 失败（文件、网络）。`source` 是宿主给的错误文本。
  Io(source~ : String)
}

///|
/// 随机读取接口：知道总长度，能从任意偏移读一段。
///
/// `read` 在文件末尾附近短读，返回的字节可以少于 `len`；`at` 等于 `length` 时返回空。
/// `at` 越界或 `len` 为负时抛 `ReaderError`。
/// 文件、内存、HTTP range 三个实现共用这一个接口；解析器只认它，不碰具体宿主。
///
/// 接口是 async 的，因为文件和网络的读都是 async；解析器本身是同步纯函数，
/// 由 `probe` 这一层按需读字节再喂给它们。
///
/// `pub(open)`：库外也能给自己的存储实现这个接口（文件读取器 `@file.FileReader` 就在另一个包里）。
pub(open) trait Reader {
  /// 总长度，字节。
  async fn length(Self) -> Int64 raise ReaderError

  /// 从 `at` 起读最多 `len` 个字节。到文件末尾就短读。
  async fn read(Self, at~ : Int64, len~ : Int32) -> Bytes raise ReaderError

  /// 从 `at` 起恰好读 `len` 个字节；不够时抛 `UnexpectedEof`，已经读到的不返回。
  /// 默认实现按 `read` 写，所有实现共用。
  async fn read_exactly(Self, at~ : Int64, len~ : Int32) -> Bytes raise ReaderError = _
}

///|
/// `read_exactly` 的默认实现：拿 `read` 的结果核长度。
impl Reader with fn read_exactly(self, at~ : Int64, len~ : Int32) -> Bytes raise ReaderError {
  exact_or_eof(self.read(at~, len~), at~, len~)
}

///|
/// 内存读取：数据已经整体在内存里。测试、wasm 拖拽进来的文件、已经读进来的小文件都用它。
#derive(Debug, Eq)
pub struct MemoryReader {
  data : Bytes
}

///|
/// 用一段字节建读取器。之后只能读，不能改。
pub fn MemoryReader::from_bytes(data : Bytes) -> MemoryReader {
  { data, }
}

///|
pub impl Reader for MemoryReader with fn length(self : MemoryReader) -> Int64 {
  self.data.length().to_int64()
}

///|
pub impl Reader for MemoryReader with fn read(
  self : MemoryReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise ReaderError {
  read_slice(self.data, at~, len~)
}

///|
pub extend MemoryReader with Reader::{length, read, read_exactly}

///|
/// 建一个内存读取器。给只需要 `Reader` 的调用方少写一个 `MemoryReader::`。
pub fn memory_reader(data : Bytes) -> MemoryReader {
  MemoryReader::from_bytes(data)
}

///|
/// 所有 `Reader` 实现共用的边界规则：`at` 越界或 `len` 为负抛错，否则返回实际能读的字节数
/// （到末尾就短读，最少 0 个）。纯函数，内存、文件、HTTP range 三个实现都先过它。
/// 剩余字节数在 64 位上算：`length` 取 Int64 最大值、`at` 贴着末尾时 `at + len` 也不会回绕。
///
/// ```mbt check
/// test {
///   assert_eq(@moodiainfo.readable_count(length=10, at=0, len=4), 4)
///   assert_eq(@moodiainfo.readable_count(length=10, at=8, len=100), 2)
///   assert_eq(@moodiainfo.readable_count(length=10, at=10, len=1), 0)
///   try @moodiainfo.readable_count(length=10, at=11, len=1) catch {
///     @moodiainfo.ReaderError::OutOfRange(at~, length~) =>
///       inspect("\{at} \{length}", content="11 10")
///     _ => fail("wrong error")
///   } noraise {
///     _ => fail("expected error")
///   }
///   try @moodiainfo.readable_count(length=10, at=0, len=-1) catch {
///     @moodiainfo.ReaderError::NegativeLength(len~) => inspect(len, content="-1")
///     _ => fail("wrong error")
///   } noraise {
///     _ => fail("expected error")
///   }
/// }
/// ```
pub fn readable_count(
  length~ : Int64,
  at~ : Int64,
  len~ : Int32,
) -> Int32 raise ReaderError {
  if at < 0 || at > length {
    raise ReaderError::OutOfRange(at~, length~)
  }
  if len < 0 {
    raise ReaderError::NegativeLength(len~)
  }
  // 范围检查已保证 length - at >= 0；先在 64 位上取 min(len, 剩余)，再窄化。
  // 不先算 at + len：at 贴着 Int64 上限时会回绕成负数，短读就判错。
  let remain = length - at
  let n = if len.to_int64() < remain { len.to_int64() } else { remain }
  n.to_int()
}

///|
/// `MemoryReader::read` 的本体，同步纯函数：按接口的约定从一段字节里切出 `[at, at+n)`。
/// 拆出来是为了在不支持 async 的目标（wasm-gc）上也能单测同一套边界规则。
fn read_slice(
  data : Bytes,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise ReaderError {
  let n = readable_count(length=data.length().to_int64(), at~, len~)
  data[at.to_int():(at + n.to_int64()).to_int()].to_owned()
}

///|
/// `read_exactly` 的本体，同步纯函数：短读了就抛 `UnexpectedEof`，否则原样返回。
fn exact_or_eof(
  got : Bytes,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise ReaderError {
  if got.length() != len {
    raise ReaderError::UnexpectedEof(at~, wanted=len, got=got.length())
  }
  got
}

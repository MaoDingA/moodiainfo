///|
/// 文件读取器：按需定位读，不把整个文件读进内存。moov 在文件尾的 MP4、标签在尾巴的 MKV 靠它。
///
/// 只在原生构建（用了 core 的 async fs）。打开时记下长度，之后每次 `read` 都从这个偏移定位读，
/// 和文件自己的顺序游标无关。用完调 `close`。
pub struct FileReader {
  file : @fs.File
  length : Int64
}

///|
/// 打开文件做随机读取。打不开（不存在、没权限、是目录）抛 `ReaderError::Io`。
/// 打开成功就登记清理（errdefer）：取长度出错或被取消都先把文件关掉再抛，成功才把文件交给调用方。
///
/// ```mbt check
/// async test "open：只读打开仓库里已有的 src/file/moon.pkg，读长度、按偏移读几个字节、关掉（不写不删）" {
///   // 测试工作目录是模块根；只打开已存在的文件，零写入、零删除
///   let r = @file.FileReader::open("src/file/moon.pkg")
///   defer r.close()
///   inspect(r.length() > 0L, content="true")
///   inspect(r.read_exactly(at=0L, len=6) == b"import", content="true")
/// }
/// ```
pub async fn FileReader::open(
  path : String,
) -> FileReader raise @moodiainfo.ReaderError {
  // open 失败时手里没有资源，直接转成 Io
  let file = @fs.open(path, mode=@fs.ReadOnly) catch {
    error => raise @moodiainfo.ReaderError::Io(source=error.to_string())
  }
  // 打开成功就登记清理：取长度出错或被取消都先关掉刚打开的文件（errdefer 管错误和取消两条路，
  // catch 只管错误）；成功走到返回行才算把文件移交给调用方
  errdefer file.close()
  // 有些系统允许打开目录并返回其大小。直接检查已打开的对象。
  if file.kind() is Directory {
    raise @moodiainfo.ReaderError::Io(
      source="不能把目录当作文件读取",
    )
  }
  let length = file.size() catch {
    error => raise @moodiainfo.ReaderError::Io(source=error.to_string())
  }
  { file, length, }
}

///|
/// 关掉文件。之后再用它读会抛 `Io`；`length` 还是打开时记下的那个数。
pub fn FileReader::close(self : FileReader) -> Unit {
  self.file.close()
}

///|
pub impl @moodiainfo.Reader for FileReader with fn length(self : FileReader) -> Int64 {
  self.length
}

///|
pub impl @moodiainfo.Reader for FileReader with fn read(
  self : FileReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  let n = @moodiainfo.readable_count(length=self.length, at~, len~)
  if n == 0 {
    b""
  } else {
    self.file.at(at).read_exactly(n) catch {
      error => {
        let e : Error = error
        raise @moodiainfo.ReaderError::Io(source=e.to_string())
      }
    }
  }
}

///|
pub extend FileReader with @moodiainfo.Reader::{length, read, read_exactly}

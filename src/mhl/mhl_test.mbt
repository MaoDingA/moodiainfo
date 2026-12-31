///|
fn mhl_bytes(text : String) -> Bytes {
  @utf8.encode(text)
}

///|
fn mhl_as(n : Int32) -> Bytes {
  Bytes::make(n, b'a')
}

///|
fn mhl_range256x2() -> Bytes {
  let out : Array[Byte] = []
  for _ in 0..<2 {
    for i in 0..<256 {
      out.push(i.to_byte())
    }
  }
  Bytes::from_array(out)
}

///|
fn mhl_ok(m : Result[@mhl.MhlManifest, String]) -> @mhl.MhlManifest {
  m.unwrap()
}

///|
fn mhl_err(m : Result[@mhl.MhlManifest, String]) -> String {
  m.unwrap_err()
}

// ────────────────────────── 哈希：官方向量 ──────────────────────────

///|
test "crc32: ieee 802.3 official vectors" {
  assert_eq(@mhl.crc32_hex(b""), "00000000")
  assert_eq(@mhl.crc32_hex(b"abc"), "352441c2")
  assert_eq(@mhl.crc32_hex(b"123456789"), "cbf43926")
  assert_eq(
    @mhl.crc32_hex(mhl_bytes("The quick brown fox jumps over the lazy dog")),
    "414fa339",
  )
  assert_eq(@mhl.crc32_hex(b"a"), "e8b7be43")
  // 跨 64 字节块边界
  assert_eq(@mhl.crc32_hex(mhl_as(64)), "89b46555")
  assert_eq(@mhl.crc32_hex(mhl_as(1000)), "9a38da03")
  assert_eq(@mhl.crc32_hex(mhl_range256x2()), "1c613576")
}

///|
test "md5: rfc 1321 test suite" {
  assert_eq(@mhl.md5_hex(b""), "d41d8cd98f00b204e9800998ecf8427e")
  assert_eq(@mhl.md5_hex(b"a"), "0cc175b9c0f1b6a831c399e269772661")
  assert_eq(@mhl.md5_hex(b"abc"), "900150983cd24fb0d6963f7d28e17f72")
  assert_eq(@mhl.md5_hex(b"message digest"), "f96b697d7cb7938d525a2f31aaf161d0")
  assert_eq(
    @mhl.md5_hex(b"abcdefghijklmnopqrstuvwxyz"),
    "c3fcd3d76192e4007dfb496cca67e13b",
  )
  assert_eq(
    @mhl.md5_hex(
      b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789",
    ),
    "d174ab98d277d9f5a5611c2c9f419d9f",
  )
  assert_eq(
    @mhl.md5_hex(
      b"12345678901234567890123456789012345678901234567890123456789012345678901234567890",
    ),
    "57edf4a22be3c955ac49da2e2107b67a",
  )
}

///|
test "md5: padding boundaries at 55 / 56 / 64 / 65 / 119 / 120 bytes" {
  assert_eq(@mhl.md5_hex(mhl_as(55)), "ef1772b6dff9a122358552954ad0df65")
  assert_eq(@mhl.md5_hex(mhl_as(56)), "3b0c8ac703f828b04c6c197006d17218")
  assert_eq(@mhl.md5_hex(mhl_as(64)), "014842d480b571495a4a0363793f7367")
  assert_eq(@mhl.md5_hex(mhl_as(65)), "c743a45e0d2e6a95cb859adae0248435")
  assert_eq(@mhl.md5_hex(mhl_as(119)), "8a7bd0732ed6a28ce75f6dabc90e1613")
  assert_eq(@mhl.md5_hex(mhl_as(120)), "5f61c0ccad4cac44c75ff505e1f1e537")
  assert_eq(@mhl.md5_hex(mhl_range256x2()), "f5c8e3c31c044bae0e65569560b54332")
}

///|
test "sha1: fips 180-4 / nist vectors including one million a" {
  assert_eq(@mhl.sha1_hex(b""), "da39a3ee5e6b4b0d3255bfef95601890afd80709")
  assert_eq(@mhl.sha1_hex(b"abc"), "a9993e364706816aba3e25717850c26c9cd0d89d")
  assert_eq(
    @mhl.sha1_hex(b"abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
    "84983e441c3bd26ebaae4aa1f95129e5e54670f1",
  )
  assert_eq(
    @mhl.sha1_hex(b"123456789"),
    "f7c3bc1d808e04732adf679965ccc34ca7ae3441",
  )
  assert_eq(
    @mhl.sha1_hex(mhl_as(64)),
    "0098ba824b5c16427bd7a1122a5a442a25ec644d",
  )
  assert_eq(
    @mhl.sha1_hex(mhl_as(1000)),
    "291e9a6c66994949b57ba5e650361e98fc36b1ba",
  )
  assert_eq(
    @mhl.sha1_hex(mhl_range256x2()),
    "dbe649daba340bce7a44b809016d914839b99f10",
  )
  assert_eq(
    @mhl.sha1_hex(mhl_as(1000000)),
    "34aa973cd4c4daa4f61eeb2bdbad27316534016f",
  )
}

///|
test "sha256: fips 180-4 / nist vectors including one million a" {
  assert_eq(
    @mhl.sha256_hex(b""),
    "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
  )
  assert_eq(
    @mhl.sha256_hex(b"abc"),
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
  )
  assert_eq(
    @mhl.sha256_hex(b"abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
    "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1",
  )
  assert_eq(
    @mhl.sha256_hex(b"123456789"),
    "15e2b0d3c33891ebb0f1ef609ec419420c20e320ce94c65fbc8c3312448eb225",
  )
  assert_eq(
    @mhl.sha256_hex(mhl_as(55)),
    "9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318",
  )
  assert_eq(
    @mhl.sha256_hex(mhl_as(56)),
    "b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a",
  )
  assert_eq(
    @mhl.sha256_hex(mhl_as(64)),
    "ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb",
  )
  assert_eq(
    @mhl.sha256_hex(mhl_as(65)),
    "635361c48bb9eab14198e76ea8ab7f1a41685d6ad62aa9146d301d4f17eb0ae0",
  )
  assert_eq(
    @mhl.sha256_hex(mhl_range256x2()),
    "110009dcee21620b166f3abfecb5eff7a873be729d1c2d53822e7acc5f34eb9b",
  )
  assert_eq(
    @mhl.sha256_hex(mhl_as(1000000)),
    "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0",
  )
}

///|
test "xxh64: published values for empty, a and abc plus cross-checked vectors" {
  // 公开已知值
  assert_eq(@mhl.xxh64_hex(b""), "ef46db3751d8e999")
  assert_eq(@mhl.xxh64_hex(b"a"), "d24ec4f1a98c6e5b")
  assert_eq(@mhl.xxh64_hex(b"abc"), "44bc2cf5ad770999")
  // 以下按 xxHash 规范独立参考计算交叉验证（空串 / a / abc 三个公开值先对齐）
  assert_eq(@mhl.xxh64_hex(b"123456789"), "8cb841db40e6ae83")
  assert_eq(
    @mhl.xxh64_hex(mhl_bytes("The quick brown fox jumps over the lazy dog")),
    "0b242d361fda71bc",
  )
  assert_eq(@mhl.xxh64_hex(mhl_as(1000)), "56e43b712eda4223")
  assert_eq(@mhl.xxh64_hex(mhl_range256x2()), "7b3bfcaac0348ac0")
  assert_eq(@mhl.xxh64_hex(mhl_as(1000000)), "dc483aaa9b4fdc40")
}

///|
test "xxh64: stripe and tail boundaries at 31 / 32 / 33 / 7 / 8 / 9 / 4 bytes" {
  assert_eq(@mhl.xxh64_hex(mhl_as(4)), "42a70d1abf84bf32")
  assert_eq(@mhl.xxh64_hex(mhl_as(7)), "d6e4ab2829bc82e5")
  assert_eq(@mhl.xxh64_hex(mhl_as(8)), "d5462e501de970f3")
  assert_eq(@mhl.xxh64_hex(mhl_as(9)), "2ce9ba637cfe0ef9")
  assert_eq(@mhl.xxh64_hex(mhl_as(31)), "fe47067cda802916")
  assert_eq(@mhl.xxh64_hex(mhl_as(32)), "856e843298f99ad7")
  assert_eq(@mhl.xxh64_hex(mhl_as(33)), "18f3ff0c21e3b24b")
  assert_eq(@mhl.xxh64_hex(mhl_as(120)), "0e1bd17bff2b7ea0")
  assert_eq(@mhl.xxh64_hex(mhl_as(129)), "a633c13295f18008")
}

///|
test "xxh64: non-zero seed changes the digest (cross-checked)" {
  assert_eq(@mhl.xxh64_hex(b"123456789", seed=1UL), "1a4cc2c9e8079790")
  assert_eq(@mhl.xxh64_hex(mhl_as(1000), seed=1UL), "17cf1c4eef4163e2")
  assert_eq(@mhl.xxh64_hex(mhl_as(1000000), seed=1UL), "796011e59ad76231")
  assert_eq(@mhl.xxh64_hex(b"", seed=0UL), "ef46db3751d8e999")
  assert_not_eq(@mhl.xxh64_hex(b"seed", seed=7UL), @mhl.xxh64_hex(b"seed"))
}

// ────────────────────────── MHL v1.1 ──────────────────────────

///|
/// Classic MHL v1.1：A001 的 MD5 / xxhash64be 与 A002 的 xxhash64（小端写法）/ sha1。
fn mhl_v11_xml() -> String {
  let a001 = mhl_bytes("clip A001")
  let a002 = mhl_bytes("clip A002")
  (
    $|<?xml version="1.0" encoding="UTF-8"?>
    $|<hashlist version="1.1" createStartDate="20210520T120000Z">
    $|  <creatorinfo>
    $|    <name>ShotPut Pro</name>
    $|    <version>2021.1</version>
    $|    <builddate>May 18 2021</builddate>
    $|    <application>macOS</application>
    $|  </creatorinfo>
    $|  <pathseparator>/</pathseparator>
    $|  <hash>
    $|    <file>A001.mov</file>
    $|    <size>\{a001.length()}</size>
    $|    <lastmodificationdate>2021-05-20T12:00:00Z</lastmodificationdate>
    $|    <md5>\{@mhl.md5_hex(a001)}</md5>
    $|    <xxhash64be>\{@mhl.xxh64_hex(a001)}</xxhash64be>
    $|  </hash>
    $|  <hash>
    $|    <file>A002.mov</file>
    $|    <size>\{a002.length()}</size>
    $|    <xxhash64>\{mhl_swap_endian(@mhl.xxh64_hex(a002))}</xxhash64>
    $|    <sha1>\{@mhl.sha1_hex(a002)}</sha1>
    $|  </hash>
    $|  <hash>
    $|    <file>A003.mov</file>
    $|    <size>10</size>
    $|    <sha256>not-a-real-hash</sha256>
    $|  </hash>
    $|  <hash>
    $|    <size>5</size>
    $|    <md5>deadbeef</md5>
    $|  </hash>
    $|</hashlist>
    $|
  )
}

///|
/// 测试辅助：把 16 位十六进制按字节对反转（模拟 v1.1 的 `xxhash64` 小端写法）。
fn mhl_swap_endian(hex : String) -> String {
  let out = StringBuilder()
  let mut i = hex.length() - 2
  while i >= 0 {
    out.write_string(hex[i:i + 2].to_owned())
    i -= 2
  }
  out.to_string()
}

///|
test "mhl v1.1: parses version, creator, date, sizes and every hash node" {
  let m = mhl_ok(@mhl.parse_mhl(mhl_v11_xml()))
  assert_eq(m.version, "1.1")
  assert_eq(m.creator_tool, Some("ShotPut Pro"))
  assert_eq(m.creation_date, Some("20210520T120000Z"))
  assert_eq(m.base_directory, None)
  assert_eq(m.ignore_patterns, [])
  assert_eq(m.chain_refs, [])
  // 两条合法文件条目（A001 两算法、A002 两算法、A003 一算法），缺 file 的那条跳过
  assert_eq(m.entries.length(), 5)
  let e0 = m.entries[0]
  assert_eq(e0.file_path, "A001.mov")
  assert_eq(e0.expected_size, Some(9L))
  assert_eq(e0.algorithm, "md5")
  assert_eq(e0.expected_hex, @mhl.md5_hex(b"clip A001"))
  let e1 = m.entries[1]
  assert_eq(e1.algorithm, "xxh64")
  // xxhash64be 是标准大端写法，原样
  assert_eq(e1.expected_hex, @mhl.xxh64_hex(b"clip A001"))
  let e2 = m.entries[2]
  assert_eq(e2.file_path, "A002.mov")
  assert_eq(e2.algorithm, "xxh64")
  // xxhash64（小端写法）已反转为标准大端
  assert_eq(e2.expected_hex, @mhl.xxh64_hex(b"clip A002"))
  assert_not_eq(e2.expected_hex, mhl_swap_endian(e2.expected_hex))
  let e3 = m.entries[3]
  assert_eq(e3.algorithm, "sha1")
  assert_eq(e3.expected_hex, @mhl.sha1_hex(b"clip A002"))
  let e4 = m.entries[4]
  assert_eq(e4.file_path, "A003.mov")
  assert_eq(e4.expected_hex, "not-a-real-hash")
}

///|
test "mhl v1.1: expected hex is lower-cased and trimmed, unknown nodes keep their names" {
  let xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<hashlist version="1.1">
    #|  <hash>
    #|    <file>  UPPER.mov  </file>
    #|    <md5>  ABCDEF0123456789abcdef0123456789  </md5>
    #|    <xxhash128>00112233445566778899aabbccddeeff</xxhash128>
    #|    <c4>whatever</c4>
    #|    <sha512>ignored-by-verifier</sha512>
    #|  </hash>
    #|</hashlist>
    #|
  let m = mhl_ok(@mhl.parse_mhl(xml))
  assert_eq(m.creation_date, None)
  assert_eq(m.creator_tool, None)
  assert_eq(m.entries.length(), 4)
  assert_eq(m.entries[0].file_path, "UPPER.mov")
  assert_eq(m.entries[0].expected_hex, "abcdef0123456789abcdef0123456789")
  assert_eq(m.entries[1].algorithm, "xxhash128")
  assert_eq(m.entries[2].algorithm, "c4")
  assert_eq(m.entries[3].algorithm, "sha512")
}

///|
test "mhl v1.1: verify reports matched, size mismatch, hash mismatch, missing and unsupported" {
  let m = mhl_ok(@mhl.parse_mhl(mhl_v11_xml()))
  let report = @mhl.verify_mhl_memory(m, [
    ("A001.mov", b"clip A001"),
    ("A002.mov", b"clip A002"),
    ("A003.mov", b"0123456789"),
  ])
  assert_eq(report.manifest_version, "1.1")
  assert_eq(report.total_entries, 5)
  assert_eq(report.matched_count, 4)
  assert_eq(report.mismatch_count, 1)
  assert_eq(report.missing_count, 0)
  assert_eq(report.unsupported_count, 0)
  assert_eq(report.extra_count, 0)
  assert_eq(report.all_verified, false)
  let by_path = report.checks.map(fn(c) {
    (c.file_path + ":" + c.algorithm, c.status)
  })
  assert_eq(by_path, [
    ("A001.mov:md5", "matched"),
    ("A001.mov:xxh64", "matched"),
    ("A002.mov:xxh64", "matched"),
    ("A002.mov:sha1", "matched"),
    ("A003.mov:sha256", "hash_mismatch"),
  ])
}

///|
test "mhl v1.1: size mismatch short-circuits before hashing and keeps actual size" {
  let xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<hashlist version="1.1">
    #|  <hash>
    #|    <file>short.mov</file>
    #|    <size>100</size>
    #|    <md5>d41d8cd98f00b204e9800998ecf8427e</md5>
    #|  </hash>
    #|</hashlist>
    #|
  let m = mhl_ok(@mhl.parse_mhl(xml))
  let report = @mhl.verify_mhl_memory(m, [("short.mov", b"tiny")])
  assert_eq(report.mismatch_count, 1)
  let c = report.checks[0]
  assert_eq(c.status, "size_mismatch")
  assert_eq(c.expected_size, Some(100L))
  assert_eq(c.actual_size, Some(4L))
  assert_eq(c.size_match, Some(false))
  assert_eq(c.actual_hex, None)
  assert_eq(report.all_verified, false)
}

///|
test "mhl v1.1: unsupported algorithm is reported as such even when the file exists" {
  let xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<hashlist version="1.1">
    #|  <hash>
    #|    <file>x.mov</file>
    #|    <c4>abc</c4>
    $|    <md5>\{@mhl.md5_hex(b"x")}</md5>
    #|  </hash>
    #|</hashlist>
    #|
  let m = mhl_ok(@mhl.parse_mhl(xml))
  let report = @mhl.verify_mhl_memory(m, [("x.mov", b"x")])
  assert_eq(report.unsupported_count, 1)
  assert_eq(report.matched_count, 1)
  assert_eq(report.all_verified, false)
  assert_eq(report.checks[0].status, "unsupported_algorithm")
  assert_eq(report.checks[0].actual_hex, None)
  assert_eq(report.checks[1].status, "matched")
  assert_eq(report.checks[1].size_match, None)
}

///|
test "mhl v1.1: missing files, all matched flag and empty manifest" {
  let m = mhl_ok(@mhl.parse_mhl(mhl_v11_xml()))
  let none = @mhl.verify_mhl_memory(m, [])
  assert_eq(none.missing_count, 5)
  assert_eq(none.matched_count, 0)
  assert_eq(none.all_verified, false)
  assert_eq(none.checks[0].actual_size, None)
  assert_eq(none.checks[0].size_match, None)
  // 全部匹配：只放 A001 两条算法的清单
  let only_a001 =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<hashlist version="1.1">
    #|  <hash>
    #|    <file>A001.mov</file>
    #|    <size>9</size>
    $|    <md5>\{@mhl.md5_hex(b"clip A001")}</md5>
    $|    <xxhash64be>\{@mhl.xxh64_hex(b"clip A001")}</xxhash64be>
    #|  </hash>
    #|</hashlist>
    #|
  let all = @mhl.verify_mhl_memory(mhl_ok(@mhl.parse_mhl(only_a001)), [
    ("A001.mov", b"clip A001"),
  ])
  assert_eq(all.total_entries, 2)
  assert_eq(all.matched_count, 2)
  assert_eq(all.all_verified, true)
  // 空清单：total 0 → all_verified false
  let empty = mhl_ok(@mhl.parse_mhl("<hashlist version=\"1.1\"/>"))
  assert_eq(empty.entries, [])
  let empty_report = @mhl.verify_mhl_memory(empty, [("anything.mov", b"z")])
  assert_eq(empty_report.total_entries, 0)
  assert_eq(empty_report.all_verified, false)
  assert_eq(empty_report.extra_count, 1)
  assert_eq(empty_report.checks[0].status, "extra_file")
}

///|
test "mhl v1.1: path normalisation strips leading dot-slash and converts backslashes" {
  let xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<hashlist version="1.1">
    #|  <hash>
    #|    <file>./SUB/A001.mov</file>
    $|    <md5>\{@mhl.md5_hex(b"a")}</md5>
    #|  </hash>
    #|  <hash>
    #|    <file>.\SUB\B001.mov</file>
    $|    <md5>\{@mhl.md5_hex(b"b")}</md5>
    #|  </hash>
    #|  <hash>
    #|    <file>C001.mov</file>
    $|    <md5>\{@mhl.md5_hex(b"c")}</md5>
    #|  </hash>
    #|</hashlist>
    #|
  let m = mhl_ok(@mhl.parse_mhl(xml))
  let report = @mhl.verify_mhl_memory(m, [
    ("SUB/A001.mov", b"a"),
    ("./SUB\\B001.mov", b"b"),
    ("sub/c001.mov", b"c"),
  ])
  // 前两条归一后匹配；第三条大小写不同不匹配（归一不改大小写）
  assert_eq(report.matched_count, 2)
  assert_eq(report.missing_count, 1)
  assert_eq(report.extra_count, 1)
  assert_eq(report.checks[2].status, "missing_file")
  assert_eq(report.checks[3].file_path, "sub/c001.mov")
  assert_eq(report.checks[3].status, "extra_file")
}

// ────────────────────────── ASC MHL v2.0 ──────────────────────────

///|
fn mhl_v20_xml() -> String {
  let clip = mhl_bytes("v2 clip")
  (
    $|<?xml version="1.0" encoding="UTF-8"?>
    $|<mhl xmlns="urn:ASC:MHL:v2.0" version="2.0">
    $|  <hashes>
    $|    <hash size="\{clip.length()}">
    $|      <path>DAY1/A001C001.mov</path>
    $|      <xxh64>\{@mhl.xxh64_hex(clip)}</xxh64>
    $|      <md5>\{@mhl.md5_hex(clip)}</md5>
    $|      <c4>zrh5yhap5f7kxdywcq6ml4vbezvexu4w</c4>
    $|    </hash>
    $|    <hash size="9">
    $|      <path>DAY1/A001C002.mov</path>
    $|      <xxh64>\{@mhl.xxh64_hex(mhl_bytes("v2 clip 2"))}</xxh64>
    $|    </hash>
    $|  </hashes>
    $|  <directory>DAY1</directory>
    $|  <ignore>
    $|    <pattern>.DS_Store</pattern>
    $|    <pattern>Thumbs.db</pattern>
    $|  </ignore>
    $|  <chain>
    $|    <mhl>
    $|      <path>../DAY0/DAY0_0001.mhl</path>
    $|    </mhl>
    $|  </chain>
    $|</mhl>
    $|
  )
}

///|
test "mhl v2.0: parses namespaced root, path size attribute, directory, ignore and chain" {
  let m = mhl_ok(@mhl.parse_mhl(mhl_v20_xml()))
  assert_eq(m.version, "2.0")
  assert_eq(m.base_directory, Some("DAY1"))
  assert_eq(m.ignore_patterns, [".DS_Store", "Thumbs.db"])
  assert_eq(m.chain_refs, ["../DAY0/DAY0_0001.mhl"])
  // 第一个 hash 三个哈希节点 + 第二一个 = 4 条
  assert_eq(m.entries.length(), 4)
  let e0 = m.entries[0]
  assert_eq(e0.file_path, "DAY1/A001C001.mov")
  assert_eq(e0.expected_size, Some(7L))
  assert_eq(e0.algorithm, "xxh64")
  assert_eq(e0.expected_hex, @mhl.xxh64_hex(b"v2 clip"))
  assert_eq(m.entries[1].algorithm, "md5")
  assert_eq(m.entries[2].algorithm, "c4")
  assert_eq(m.entries[2].expected_hex, "zrh5yhap5f7kxdywcq6ml4vbezvexu4w")
  assert_eq(m.entries[3].file_path, "DAY1/A001C002.mov")
  assert_eq(m.entries[3].expected_size, Some(9L))
}

///|
test "mhl v2.0: hash element with inline path text and ascmhl namespace prefix" {
  let xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<ascmhl:hashlist xmlns:ascmhl="urn:ASC:MHL:v2.0" ascmhl:version="2.0">
    #|  <ascmhl:hashes>
    #|    <ascmhl:hash size="3">
    #|      <ascmhl:path size="3">X/Y.mov</ascmhl:path>
    $|      <ascmhl:xxh64>\{@mhl.xxh64_hex(b"abc")}</ascmhl:xxh64>
    #|    </ascmhl:hash>
    #|  </ascmhl:hashes>
    #|</ascmhl:hashlist>
    #|
  let m = mhl_ok(@mhl.parse_mhl(xml))
  assert_eq(m.version, "2.0")
  assert_eq(m.entries.length(), 1)
  assert_eq(m.entries[0].file_path, "X/Y.mov")
  assert_eq(m.entries[0].expected_size, Some(3L))
  assert_eq(m.entries[0].algorithm, "xxh64")
  let report = @mhl.verify_mhl_memory(m, [("X/Y.mov", b"abc")])
  assert_eq(report.all_verified, true)
}

///|
test "mhl v2.0: verify with extra files, matched and unsupported c4" {
  let m = mhl_ok(@mhl.parse_mhl(mhl_v20_xml()))
  let report = @mhl.verify_mhl_memory(m, [
    ("DAY1/A001C001.mov", b"v2 clip"),
    ("DAY1/A001C002.mov", b"v2 clip 2"),
    ("DAY1/extra.mov", b"extra"),
    ("notes.txt", b"note"),
  ])
  assert_eq(report.total_entries, 4)
  assert_eq(report.matched_count, 3)
  assert_eq(report.unsupported_count, 1)
  assert_eq(report.mismatch_count, 0)
  assert_eq(report.missing_count, 0)
  assert_eq(report.extra_count, 2)
  assert_eq(report.all_verified, false)
  let extras = report.checks
    .filter(fn(c) { c.status is "extra_file" })
    .map(fn(c) { c.file_path })
  assert_eq(extras, ["DAY1/extra.mov", "notes.txt"])
  assert_eq(report.checks[2].status, "unsupported_algorithm")
  assert_eq(report.checks[2].algorithm, "c4")
}

///|
test "mhl: wrong root, missing version, broken xml and non-hash roots return errors" {
  assert_eq(
    mhl_err(@mhl.parse_mhl("<foo/>")),
    "MHL：根元素不是 <hashlist> / <mhl>，而是 <foo>",
  )
  assert_eq(
    mhl_err(@mhl.parse_mhl("<hashlist><hash><file>a</file></hash></hashlist>")),
    "MHL：根元素缺少 version 属性",
  )
  assert_eq(
    mhl_err(@mhl.parse_mhl("<hashlist version=\"1.1\"><hash><file>a")),
    "MHL：XML 结构无法解析",
  )
  assert_eq(mhl_err(@mhl.parse_mhl("")), "MHL：XML 结构无法解析")
  assert_eq(mhl_err(@mhl.parse_mhl("not xml")), "MHL：XML 结构无法解析")
}

///|
test "mhl: every supported algorithm verifies against the same bytes" {
  let data = mhl_bytes("all algorithms")
  let xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<hashlist version="1.1">
    #|  <hash>
    #|    <file>all.bin</file>
    $|    <crc32>\{@mhl.crc32_hex(data)}</crc32>
    $|    <md5>\{@mhl.md5_hex(data)}</md5>
    $|    <sha1>\{@mhl.sha1_hex(data)}</sha1>
    $|    <sha256>\{@mhl.sha256_hex(data)}</sha256>
    $|    <xxhash64be>\{@mhl.xxh64_hex(data)}</xxhash64be>
    $|    <xxhash64>\{mhl_swap_endian(@mhl.xxh64_hex(data))}</xxhash64>
    #|  </hash>
    #|</hashlist>
    #|
  let m = mhl_ok(@mhl.parse_mhl(xml))
  let report = @mhl.verify_mhl_memory(m, [("all.bin", data)])
  assert_eq(report.total_entries, 6)
  assert_eq(report.matched_count, 6)
  assert_eq(report.all_verified, true)
  let algos = report.checks.map(fn(c) { c.algorithm })
  assert_eq(algos, ["crc32", "md5", "sha1", "sha256", "xxh64", "xxh64"])
  for c in report.checks {
    assert_eq(c.actual_hex, Some(c.expected_hex))
    assert_eq(c.size_match, None)
  }
}

///|
test "json: manifest, entries and verify report serialise with int64 sizes and nulls" {
  let m = mhl_ok(@mhl.parse_mhl(mhl_v20_xml()))
  inspect(
    ToJson::to_json(m).stringify(indent=0),
    content=(
      $|{"version":"2.0","creator_tool":null,"creation_date":null,"base_directory":"DAY1","ignore_patterns":[".DS_Store","Thumbs.db"],"chain_refs":["../DAY0/DAY0_0001.mhl"],"entries":[{"file_path":"DAY1/A001C001.mov","expected_size":7,"algorithm":"xxh64","expected_hex":"\{@mhl.xxh64_hex(b"v2 clip")}"},{"file_path":"DAY1/A001C001.mov","expected_size":7,"algorithm":"md5","expected_hex":"\{@mhl.md5_hex(b"v2 clip")}"},{"file_path":"DAY1/A001C001.mov","expected_size":7,"algorithm":"c4","expected_hex":"zrh5yhap5f7kxdywcq6ml4vbezvexu4w"},{"file_path":"DAY1/A001C002.mov","expected_size":9,"algorithm":"xxh64","expected_hex":"\{@mhl.xxh64_hex(b"v2 clip 2")}"}]}
    ),
  )
  let report = @mhl.verify_mhl_memory(m, [("DAY1/A001C002.mov", b"wrong")])
  inspect(
    report.to_json_string(indent=0),
    content=(
      $|{"manifest_version":"2.0","total_entries":4,"matched_count":0,"mismatch_count":1,"missing_count":3,"unsupported_count":0,"extra_count":0,"all_verified":false,"checks":[{"file_path":"DAY1/A001C001.mov","algorithm":"xxh64","expected_size":7,"actual_size":null,"size_match":null,"expected_hex":"\{@mhl.xxh64_hex(b"v2 clip")}","actual_hex":null,"status":"missing_file"},{"file_path":"DAY1/A001C001.mov","algorithm":"md5","expected_size":7,"actual_size":null,"size_match":null,"expected_hex":"\{@mhl.md5_hex(b"v2 clip")}","actual_hex":null,"status":"missing_file"},{"file_path":"DAY1/A001C001.mov","algorithm":"c4","expected_size":7,"actual_size":null,"size_match":null,"expected_hex":"zrh5yhap5f7kxdywcq6ml4vbezvexu4w","actual_hex":null,"status":"missing_file"},{"file_path":"DAY1/A001C002.mov","algorithm":"xxh64","expected_size":9,"actual_size":5,"size_match":false,"expected_hex":"\{@mhl.xxh64_hex(b"v2 clip 2")}","actual_hex":null,"status":"size_mismatch"}]}
    ),
  )
  assert_true(report.to_json_string().contains("\n  \"all_verified\": false,"))
  let big : @mhl.MhlHashEntry = {
    file_path: "big",
    expected_size: Some(9007199254740993L),
    algorithm: "md5",
    expected_hex: "00",
  }
  assert_eq(
    ToJson::to_json(big).stringify(),
    "{\"file_path\":\"big\",\"expected_size\":9007199254740993,\"algorithm\":\"md5\",\"expected_hex\":\"00\"}",
  )
}

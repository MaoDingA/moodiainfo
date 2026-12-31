///|
/// 纯 MoonBit 哈希引擎（零 FFI、零外部命令，四个目标通用）：CRC32（IEEE 802.3 多项式 `0xEDB88320`）、
/// MD5（RFC 1321）、SHA-1（FIPS 180-4 / RFC 3174）、SHA-256（FIPS 180-4）、XXH64（xxHash 64 位规范）。
/// 每个算法输出小写十六进制；按字节长度分块处理，跨块边界由测试向量锁死。

///|
/// 字节 → 小写十六进制（每字节两位）。
fn mhl_hex(bytes : Bytes) -> String {
  let out = StringBuilder()
  for b in bytes {
    out.write_string(b.to_hex())
  }
  out.to_string()
}

///|
fn mhl_be32(b : Bytes, at : Int32) -> UInt32 {
  (b[at].to_uint() << 24) |
  (b[at + 1].to_uint() << 16) |
  (b[at + 2].to_uint() << 8) |
  b[at + 3].to_uint()
}

///|
fn mhl_le32(b : Bytes, at : Int32) -> UInt32 {
  b[at].to_uint() |
  (b[at + 1].to_uint() << 8) |
  (b[at + 2].to_uint() << 16) |
  (b[at + 3].to_uint() << 24)
}

///|
fn mhl_le64(b : Bytes, at : Int32) -> UInt64 {
  mhl_le32(b, at).to_uint64() | (mhl_le32(b, at + 4).to_uint64() << 32)
}

///|
/// 32 位循环左移。
fn mhl_rotl32(x : UInt32, r : Int32) -> UInt32 {
  if r == 0 {
    x
  } else {
    (x << r) | (x >> (32 - r))
  }
}

///|
/// 32 位循环右移（SHA-2 系列用）。
fn mhl_rotr32(x : UInt32, r : Int32) -> UInt32 {
  if r == 0 {
    x
  } else {
    (x >> r) | (x << (32 - r))
  }
}

///|
/// 64 位循环左移。
fn mhl_rotl64(x : UInt64, r : Int32) -> UInt64 {
  if r == 0 {
    x
  } else {
    (x << r) | (x >> (64 - r))
  }
}

///|
/// 带填充的分组：末尾补 `0x80`、补零到 56 (mod 64)、再追加 `length_bits` 位的字节序长度（大端 / 小端由调用方决定）。
fn mhl_padded(data : Bytes, little_endian_length~ : Bool) -> FixedArray[Byte] {
  let n = data.length()
  let k = (56 - (n + 1) % 64 + 64) % 64
  let total = n + 1 + k + 8
  let buf = FixedArray::makei(total, fn(_) { b'\x00' })
  for i in 0..<n {
    buf[i] = data[i]
  }
  buf[n] = b'\x80'
  let bits : UInt64 = n.to_int64().reinterpret_as_uint64() * 8UL
  let at = total - 8
  if little_endian_length {
    for i in 0..<8 {
      buf[at + i] = ((bits >> (8 * i)) & 0xFFUL).to_byte()
    }
  } else {
    for i in 0..<8 {
      buf[at + 7 - i] = ((bits >> (8 * i)) & 0xFFUL).to_byte()
    }
  }
  buf
}

// ────────────────────────── CRC32 ──────────────────────────

///|
let mhl_crc_table : FixedArray[UInt32] = {
  let table = FixedArray::makei(256, fn(_) { 0U })
  for i in 0..<256 {
    let mut c = i.reinterpret_as_uint()
    for _ in 0..<8 {
      c = if (c & 1U) != 0U { 0xEDB88320U ^ (c >> 1) } else { c >> 1 }
    }
    table[i] = c
  }
  table
}

///|
/// CRC32（IEEE 802.3，反射多项式 `0xEDB88320`，初值 `0xFFFFFFFF`，结果取反）→ 8 位小写十六进制。
///
/// ```mbt check
/// test {
///   assert_eq(@mhl.crc32_hex(b""), "00000000")
///   assert_eq(@mhl.crc32_hex(b"123456789"), "cbf43926")
/// }
/// ```
pub fn crc32_hex(data : Bytes) -> String {
  let mut crc = 0xFFFFFFFFU
  for b in data {
    let idx = ((crc ^ b.to_uint()) & 0xFFU).reinterpret_as_int()
    crc = (crc >> 8) ^ mhl_crc_table[idx]
  }
  let value = crc ^ 0xFFFFFFFFU
  let bytes : Bytes = [
    ((value >> 24) & 0xFFU).to_byte(),
    ((value >> 16) & 0xFFU).to_byte(),
    ((value >> 8) & 0xFFU).to_byte(),
    (value & 0xFFU).to_byte(),
  ]
  mhl_hex(bytes)
}

// ────────────────────────── MD5 ──────────────────────────

///|
/// MD5 每轮移位量（RFC 1321）。
let mhl_md5_s : FixedArray[Int32] = FixedArray::makei(64, fn(i) {
  let table : Array[Int32] = [
    7, 12, 17, 22, 5, 9, 14, 20, 4, 11, 16, 23, 6, 10, 15, 21,
  ]
  table[i / 16 * 4 + i % 4]
})

///|
/// RFC 1321 的 T 表：`floor(2^32 × |sin(i + 1)|)`。
let mhl_md5_k : FixedArray[UInt32] = FixedArray::makei(64, fn(i) {
  let t : Array[UInt32] = [
    0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613,
    0xfd469501, 0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193,
    0xa679438e, 0x49b40821, 0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d,
    0x02441453, 0xd8a1e681, 0xe7d3fbc8, 0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed,
    0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a, 0xfffa3942, 0x8771f681, 0x6d9d6122,
    0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70, 0x289b7ec6, 0xeaa127fa,
    0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665, 0xf4292244,
    0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
    0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb,
    0xeb86d391,
  ]
  t[i]
})

///|
/// MD5（RFC 1321）→ 32 位小写十六进制。
///
/// ```mbt check
/// test {
///   assert_eq(@mhl.md5_hex(b""), "d41d8cd98f00b204e9800998ecf8427e")
///   assert_eq(@mhl.md5_hex(b"abc"), "900150983cd24fb0d6963f7d28e17f72")
/// }
/// ```
pub fn md5_hex(data : Bytes) -> String {
  let k = mhl_md5_k
  let s = mhl_md5_s
  let bytes = mhl_fixed_to_bytes(mhl_padded(data, little_endian_length=true))
  let mut h0 = 0x67452301U
  let mut h1 = 0xEFCDAB89U
  let mut h2 = 0x98BADCFEU
  let mut h3 = 0x10325476U
  let blocks = bytes.length() / 64
  for blk in 0..<blocks {
    let base = blk * 64
    let m = FixedArray::makei(16, fn(j) { mhl_le32(bytes, base + j * 4) })
    let mut a = h0
    let mut b = h1
    let mut c = h2
    let mut d = h3
    for i in 0..<64 {
      let (f, g) = if i < 16 {
        ((b & c) | (b.lnot() & d), i)
      } else if i < 32 {
        ((d & b) | (d.lnot() & c), (5 * i + 1) % 16)
      } else if i < 48 {
        (b ^ c ^ d, (3 * i + 5) % 16)
      } else {
        (c ^ (b | d.lnot()), 7 * i % 16)
      }
      let temp = d
      d = c
      c = b
      b = b + mhl_rotl32(a + f + k[i] + m[g], s[i])
      a = temp
    }
    h0 = h0 + a
    h1 = h1 + b
    h2 = h2 + c
    h3 = h3 + d
  }
  let out = StringBuilder()
  for word in [h0, h1, h2, h3] {
    out.write_string(
      mhl_hex([
        (word & 0xFFU).to_byte(),
        ((word >> 8) & 0xFFU).to_byte(),
        ((word >> 16) & 0xFFU).to_byte(),
        ((word >> 24) & 0xFFU).to_byte(),
      ]),
    )
  }
  out.to_string()
}

// ────────────────────────── SHA-1 ──────────────────────────

///|
/// SHA-1（FIPS 180-4 / RFC 3174）→ 40 位小写十六进制。
///
/// ```mbt check
/// test {
///   assert_eq(@mhl.sha1_hex(b""), "da39a3ee5e6b4b0d3255bfef95601890afd80709")
///   assert_eq(@mhl.sha1_hex(b"abc"), "a9993e364706816aba3e25717850c26c9cd0d89d")
/// }
/// ```
pub fn sha1_hex(data : Bytes) -> String {
  let buf = mhl_padded(data, little_endian_length=false)
  let bytes = mhl_fixed_to_bytes(buf)
  let mut h0 = 0x67452301U
  let mut h1 = 0xEFCDAB89U
  let mut h2 = 0x98BADCFEU
  let mut h3 = 0x10325476U
  let mut h4 = 0xC3D2E1F0U
  let blocks = bytes.length() / 64
  for blk in 0..<blocks {
    let base = blk * 64
    let w = FixedArray::makei(80, fn(_) { 0U })
    for t in 0..<16 {
      w[t] = mhl_be32(bytes, base + t * 4)
    }
    for t in 16..<80 {
      w[t] = mhl_rotl32(w[t - 3] ^ w[t - 8] ^ w[t - 14] ^ w[t - 16], 1)
    }
    let mut a = h0
    let mut b = h1
    let mut c = h2
    let mut d = h3
    let mut e = h4
    for t in 0..<80 {
      let (f, k) = if t < 20 {
        ((b & c) | (b.lnot() & d), 0x5A827999U)
      } else if t < 40 {
        (b ^ c ^ d, 0x6ED9EBA1U)
      } else if t < 60 {
        ((b & c) | (b & d) | (c & d), 0x8F1BBCDCU)
      } else {
        (b ^ c ^ d, 0xCA62C1D6U)
      }
      let temp = mhl_rotl32(a, 5) + f + e + k + w[t]
      e = d
      d = c
      c = mhl_rotl32(b, 30)
      b = a
      a = temp
    }
    h0 = h0 + a
    h1 = h1 + b
    h2 = h2 + c
    h3 = h3 + d
    h4 = h4 + e
  }
  let words = [h0, h1, h2, h3, h4]
  let out = StringBuilder()
  for word in words {
    out.write_string(
      mhl_hex([
        ((word >> 24) & 0xFFU).to_byte(),
        ((word >> 16) & 0xFFU).to_byte(),
        ((word >> 8) & 0xFFU).to_byte(),
        (word & 0xFFU).to_byte(),
      ]),
    )
  }
  out.to_string()
}

// ────────────────────────── SHA-256 ──────────────────────────

///|
/// FIPS 180-4 的 K 表（前 64 个素数的立方根小数部分）。
let mhl_sha256_k : FixedArray[UInt32] = FixedArray::makei(64, fn(i) {
  let t : Array[UInt32] = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4,
    0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe,
    0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f,
    0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
    0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc,
    0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
    0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116,
    0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7,
    0xc67178f2,
  ]
  t[i]
})

///|
/// SHA-256（FIPS 180-4，消息调度与压缩都用 32 位右旋）→ 64 位小写十六进制。
///
/// ```mbt check
/// test {
///   assert_eq(
///     @mhl.sha256_hex(b""),
///     "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
///   )
///   assert_eq(
///     @mhl.sha256_hex(b"abc"),
///     "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
///   )
/// }
/// ```
pub fn sha256_hex(data : Bytes) -> String {
  let k = mhl_sha256_k
  let bytes = mhl_fixed_to_bytes(mhl_padded(data, little_endian_length=false))
  let h : Array[UInt32] = [
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab,
    0x5be0cd19,
  ]
  let blocks = bytes.length() / 64
  for blk in 0..<blocks {
    let base = blk * 64
    let w = FixedArray::makei(64, fn(_) { 0U })
    for t in 0..<16 {
      w[t] = mhl_be32(bytes, base + t * 4)
    }
    for t in 16..<64 {
      let s0 = mhl_rotr32(w[t - 15], 7) ^
        mhl_rotr32(w[t - 15], 18) ^
        (w[t - 15] >> 3)
      let s1 = mhl_rotr32(w[t - 2], 17) ^
        mhl_rotr32(w[t - 2], 19) ^
        (w[t - 2] >> 10)
      w[t] = w[t - 16] + s0 + w[t - 7] + s1
    }
    let mut a = h[0]
    let mut b = h[1]
    let mut c = h[2]
    let mut d = h[3]
    let mut e = h[4]
    let mut f = h[5]
    let mut g = h[6]
    let mut hh = h[7]
    for t in 0..<64 {
      let s1 = mhl_rotr32(e, 6) ^ mhl_rotr32(e, 11) ^ mhl_rotr32(e, 25)
      let ch = (e & f) ^ (e.lnot() & g)
      let t1 = hh + s1 + ch + k[t] + w[t]
      let s0 = mhl_rotr32(a, 2) ^ mhl_rotr32(a, 13) ^ mhl_rotr32(a, 22)
      let maj = (a & b) ^ (a & c) ^ (b & c)
      let t2 = s0 + maj
      hh = g
      g = f
      f = e
      e = d + t1
      d = c
      c = b
      b = a
      a = t1 + t2
    }
    h[0] = h[0] + a
    h[1] = h[1] + b
    h[2] = h[2] + c
    h[3] = h[3] + d
    h[4] = h[4] + e
    h[5] = h[5] + f
    h[6] = h[6] + g
    h[7] = h[7] + hh
  }
  let out = StringBuilder()
  for word in h {
    out.write_string(
      mhl_hex([
        ((word >> 24) & 0xFFU).to_byte(),
        ((word >> 16) & 0xFFU).to_byte(),
        ((word >> 8) & 0xFFU).to_byte(),
        (word & 0xFFU).to_byte(),
      ]),
    )
  }
  out.to_string()
}

// ────────────────────────── XXH64 ──────────────────────────

///|
let mhl_xxh_p1 : UInt64 = 0x9E3779B185EBCA87UL

///|
let mhl_xxh_p2 : UInt64 = 0xC2B2AE3D27D4EB4FUL

///|
let mhl_xxh_p3 : UInt64 = 0x165667B19E3779F9UL

///|
let mhl_xxh_p4 : UInt64 = 0x85EBCA77C2B2AE63UL

///|
let mhl_xxh_p5 : UInt64 = 0x27D4EB2F165667C5UL

///|
fn mhl_xxh_round(acc : UInt64, lane : UInt64) -> UInt64 {
  mhl_rotl64(acc + lane * mhl_xxh_p2, 31) * mhl_xxh_p1
}

///|
fn mhl_xxh_merge(h : UInt64, v : UInt64) -> UInt64 {
  let merged = mhl_xxh_round(0UL, v)
  (h ^ merged) * mhl_xxh_p1 + mhl_xxh_p4
}

///|
/// XXH64（xxHash 规范，64 位无符号算术，默认种子 0）→ 16 位小写十六进制。
///
/// ```mbt check
/// test {
///   assert_eq(@mhl.xxh64_hex(b""), "ef46db3751d8e999")
///   assert_eq(@mhl.xxh64_hex(b"abc"), "44bc2cf5ad770999")
/// }
/// ```
pub fn xxh64_hex(data : Bytes, seed~ : UInt64 = 0UL) -> String {
  let n = data.length()
  let mut i = 0
  let mut h : UInt64 = 0UL
  if n >= 32 {
    let mut v1 = seed + mhl_xxh_p1 + mhl_xxh_p2
    let mut v2 = seed + mhl_xxh_p2
    let mut v3 = seed
    let mut v4 = seed - mhl_xxh_p1
    while i + 32 <= n {
      v1 = mhl_xxh_round(v1, mhl_le64(data, i))
      v2 = mhl_xxh_round(v2, mhl_le64(data, i + 8))
      v3 = mhl_xxh_round(v3, mhl_le64(data, i + 16))
      v4 = mhl_xxh_round(v4, mhl_le64(data, i + 24))
      i += 32
    }
    h = mhl_rotl64(v1, 1) +
      mhl_rotl64(v2, 7) +
      mhl_rotl64(v3, 12) +
      mhl_rotl64(v4, 18)
    h = mhl_xxh_merge(h, v1)
    h = mhl_xxh_merge(h, v2)
    h = mhl_xxh_merge(h, v3)
    h = mhl_xxh_merge(h, v4)
  } else {
    h = seed + mhl_xxh_p5
  }
  h = h + n.to_uint64()
  while i + 8 <= n {
    h = h ^ mhl_xxh_round(0UL, mhl_le64(data, i))
    h = mhl_rotl64(h, 27) * mhl_xxh_p1 + mhl_xxh_p4
    i += 8
  }
  if i + 4 <= n {
    h = h ^ (mhl_le32(data, i).to_uint64() * mhl_xxh_p1)
    h = mhl_rotl64(h, 23) * mhl_xxh_p2 + mhl_xxh_p3
    i += 4
  }
  while i < n {
    h = h ^ (data[i].to_uint64() * mhl_xxh_p5)
    h = mhl_rotl64(h, 11) * mhl_xxh_p1
    i += 1
  }
  // avalanche
  h = h ^ (h >> 33)
  h = h * mhl_xxh_p2
  h = h ^ (h >> 29)
  h = h * mhl_xxh_p3
  h = h ^ (h >> 32)
  mhl_hex(h.to_be_bytes())
}

///|
fn mhl_fixed_to_bytes(buf : FixedArray[Byte]) -> Bytes {
  let out : Array[Byte] = []
  for b in buf {
    out.push(b)
  }
  Bytes::from_array(out)
}

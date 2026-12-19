// Minimal ZIP extractor (stored + deflate) for the TU8 zip.
// Theft4's installer accepts a raw STFS title-update package or a raw
// default.xexp only -- it has NO zip handling, so a TU8 .zip fails with
// "neither an Xbox 360 ISO nor an STFS/SVOD package" (v5 bug, 2026-12-19).
// Header-only; uses the vendored zlib already linked into the app.
#pragma once
#include <cstdint>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <string>
#include <vector>
#include <algorithm>
#include "zlib.h"

namespace theft4stage {

inline uint16_t Rd16(const uint8_t* p) { return uint16_t(p[0]) | (uint16_t(p[1]) << 8); }
inline uint32_t Rd32(const uint8_t* p) {
  return uint32_t(p[0]) | (uint32_t(p[1]) << 8) | (uint32_t(p[2]) << 16) |
         (uint32_t(p[3]) << 24);
}


struct ZipEntryInfo {
  std::filesystem::path rel;
  uint64_t raw_size = 0;
};

// Minimal SHA-256 (for checking default.xexp against the known USA TU8 hash).
inline std::string Sha256Hex(const std::filesystem::path& path) {
  static const uint32_t K[64] = {
    0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
    0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
    0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
    0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
    0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
    0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
    0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
    0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2};
  uint32_t h[8] = {0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,
                   0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19};
  std::ifstream in(path, std::ios::binary);
  if (!in) return "";
  std::vector<uint8_t> msg((std::istreambuf_iterator<char>(in)),
                           std::istreambuf_iterator<char>());
  const uint64_t bitlen = uint64_t(msg.size()) * 8;
  msg.push_back(0x80);
  while (msg.size() % 64 != 56) msg.push_back(0);
  for (int i = 7; i >= 0; --i) msg.push_back(uint8_t(bitlen >> (i * 8)));
  auto rotr = [](uint32_t x, int n) { return (x >> n) | (x << (32 - n)); };
  for (size_t off = 0; off < msg.size(); off += 64) {
    uint32_t w[64];
    for (int i = 0; i < 16; ++i) w[i] = (uint32_t(msg[off+i*4])<<24)|(uint32_t(msg[off+i*4+1])<<16)|(uint32_t(msg[off+i*4+2])<<8)|msg[off+i*4+3];
    for (int i = 16; i < 64; ++i) {
      uint32_t s0 = rotr(w[i-15],7)^rotr(w[i-15],18)^(w[i-15]>>3);
      uint32_t s1 = rotr(w[i-2],17)^rotr(w[i-2],19)^(w[i-2]>>10);
      w[i] = w[i-16]+s0+w[i-7]+s1;
    }
    uint32_t a=h[0],b=h[1],c=h[2],d=h[3],e=h[4],f=h[5],g=h[6],hh=h[7];
    for (int i = 0; i < 64; ++i) {
      uint32_t S1 = rotr(e,6)^rotr(e,11)^rotr(e,25);
      uint32_t ch = (e&f)^(~e&g);
      uint32_t t1 = hh+S1+ch+K[i]+w[i];
      uint32_t S0 = rotr(a,2)^rotr(a,13)^rotr(a,22);
      uint32_t maj = (a&b)^(a&c)^(b&c);
      uint32_t t2 = S0+maj;
      hh=g; g=f; f=e; e=d+t1; d=c; c=b; b=a; a=t1+t2;
    }
    h[0]+=a;h[1]+=b;h[2]+=c;h[3]+=d;h[4]+=e;h[5]+=f;h[6]+=g;h[7]+=hh;
  }
  const char* hex = "0123456789abcdef";
  std::string out;
  for (uint32_t v : h) for (int i = 28; i >= 0; i -= 4) out += hex[(v>>i)&15];
  return out;
}

// Extract every regular file in `zip_path` under `dest_dir`.
// Returns extracted relative paths; empty + error set on failure.
inline std::vector<std::filesystem::path> ExtractZip(
    const std::filesystem::path& zip_path, const std::filesystem::path& dest_dir,
    std::string& error, std::vector<ZipEntryInfo>* infos = nullptr) {
  std::vector<std::filesystem::path> out;
  std::ifstream in(zip_path, std::ios::binary | std::ios::ate);
  if (!in) { error = "TU8 zip could not be opened"; return out; }
  const uint64_t size = uint64_t(in.tellg());
  if (size < 22 || size > 512ull * 1024 * 1024) {
    error = "TU8 zip has an unexpected size";
    return out;
  }
  std::vector<uint8_t> data(size);
  in.seekg(0);
  if (!in.read(reinterpret_cast<char*>(data.data()), std::streamsize(size))) {
    error = "TU8 zip could not be read";
    return out;
  }
  // Find End Of Central Directory (scan last 64KiB + comment).
  size_t eocd = SIZE_MAX;
  const size_t scan = size > 65557 ? size - 65557 : 0;
  for (size_t i = size - 22 + 1; i-- > scan;) {
    if (Rd32(&data[i]) == 0x06054b50) { eocd = i; break; }
  }
  if (eocd == SIZE_MAX) { error = "TU8 file is not a valid zip (no end record)"; return out; }
  const uint16_t count = Rd16(&data[eocd + 10]);
  uint32_t cd_off = Rd32(&data[eocd + 16]);
  if (count == 0 || count > 1000) { error = "TU8 zip entry count looks wrong"; return out; }

  uint64_t total_out = 0;
  for (uint16_t n = 0; n < count; ++n) {
    if (cd_off + 46 > size || Rd32(&data[cd_off]) != 0x02014b50) {
      error = "TU8 zip central directory is corrupt";
      return {};
    }
    const uint16_t method = Rd16(&data[cd_off + 10]);
    const uint32_t comp_size = Rd32(&data[cd_off + 20]);
    const uint32_t raw_size = Rd32(&data[cd_off + 24]);
    const uint16_t name_len = Rd16(&data[cd_off + 28]);
    const uint16_t extra_len = Rd16(&data[cd_off + 30]);
    const uint16_t comment_len = Rd16(&data[cd_off + 32]);
    const uint32_t local_off = Rd32(&data[cd_off + 42]);
    if (cd_off + 46 + name_len > size) { error = "TU8 zip entry name is corrupt"; return {}; }
    std::string name(reinterpret_cast<const char*>(&data[cd_off + 46]), name_len);
    cd_off += 46 + name_len + extra_len + comment_len;

    // Skip directories; reject traversal / absolute paths.
    if (!name.empty() && (name.back() == '/' || name.back() == '\\')) continue;
    for (char& c : name) if (c == '\\') c = '/';
    if (name.empty() || name[0] == '/' || name.find("..") != std::string::npos ||
        name.find(':') != std::string::npos) {
      error = "TU8 zip contains an unsafe path";
      return {};
    }
    if (raw_size > 200u * 1024 * 1024 || (total_out += raw_size) > 400ull * 1024 * 1024) {
      error = "TU8 zip contents are unexpectedly large";
      return {};
    }
    if (local_off + 30 > size || Rd32(&data[local_off]) != 0x04034b50) {
      error = "TU8 zip local header is corrupt";
      return {};
    }
    const uint16_t lname = Rd16(&data[local_off + 26]);
    const uint16_t lextra = Rd16(&data[local_off + 28]);
    const size_t data_off = size_t(local_off) + 30 + lname + lextra;
    if (data_off + comp_size > size) { error = "TU8 zip entry data is truncated"; return {}; }

    std::vector<uint8_t> raw(raw_size);
    if (method == 0) {
      if (comp_size != raw_size) { error = "TU8 zip stored entry size mismatch"; return {}; }
      std::memcpy(raw.data(), &data[data_off], raw_size);
    } else if (method == 8) {
      z_stream zs{};
      zs.next_in = &data[data_off];
      zs.avail_in = comp_size;
      zs.next_out = raw.data();
      zs.avail_out = raw_size;
      if (inflateInit2(&zs, -MAX_WBITS) != Z_OK) { error = "zlib init failed"; return {}; }
      const int rc = inflate(&zs, Z_FINISH);
      const bool ok = (rc == Z_STREAM_END) && zs.total_out == raw_size;
      inflateEnd(&zs);
      if (!ok) { error = "TU8 zip entry failed to inflate: " + name; return {}; }
    } else {
      error = "TU8 zip uses an unsupported compression method";
      return {};
    }
    const auto dest = dest_dir / std::filesystem::path(name);
    std::error_code ec;
    std::filesystem::create_directories(dest.parent_path(), ec);
    std::ofstream os(dest, std::ios::binary | std::ios::trunc);
    if (!os || !os.write(reinterpret_cast<const char*>(raw.data()), raw_size)) {
      error = "Could not write extracted TU8 file: " + name;
      return {};
    }
    out.push_back(std::filesystem::path(name));
    if (infos) infos->push_back({std::filesystem::path(name), raw_size});
  }
  if (out.empty()) error = "TU8 zip contained no files";
  return out;
}

// Known-good USA TU8 identifiers (Theft4 v0.3.2 requirements):
inline const char* kExactTuName = "tu_1a581vi_000000k000000.0000000000205";
inline const uint64_t kExactTuSize = 3715072;
inline const char* kExactXexpSha256 =
    "480aee5e2b42707791e7571bb8407c5bb3f6c7534f07f9beb426db4cfc648fd3";

// Pick the title-update payload, exact USA TU8 first (v6 picked ANY
// default.xexp first -- if the zip holds several regions/versions or an
// extracted-files layout, that can hand the installer the wrong patch and
// it rejects with "requires the GTA IV v8 (0.0.8.5) title update"):
//   exact TU package name+size > default.xexp with exact SHA-256 >
//   TU_* with exact size > any TU_* > any default.xexp > 000B0000 > largest.
// Also fills `diagnostic` with every zip entry (name + bytes), the picked
// file and hash checks, so a failure screenshot shows the zip contents.
inline std::filesystem::path PickUpdatePayload(
    const std::filesystem::path& dest_dir,
    const std::vector<ZipEntryInfo>& entries,
    std::string* diagnostic = nullptr) {
  auto lower = [](std::string s) {
    for (char& c : s) c = char(std::tolower((unsigned char)c));
    return s;
  };
  std::filesystem::path best;
  int best_score = -1;
  uint64_t best_size = 0;
  std::string diag = "ZIP CONTENTS:";
  for (const auto& e : entries) {
    diag += "\n" + e.rel.string() + " (" + std::to_string(e.raw_size) + " B)";
    const std::string name = lower(e.rel.filename().string());
    const std::string full = lower(e.rel.string());
    int score = 0;
    if (name == kExactTuName && e.raw_size == kExactTuSize) score = 100;
    else if (name == "default.xexp" &&
             Sha256Hex(dest_dir / e.rel) == kExactXexpSha256) score = 95;
    else if (name.rfind("tu_", 0) == 0 && e.raw_size == kExactTuSize) score = 90;
    else if (name == kExactTuName) score = 85;
    else if (name.rfind("tu_", 0) == 0) score = 80;
    else if (name == "default.xexp") score = 70;
    else if (full.find("000b0000") != std::string::npos) score = 60;
    if (score > best_score || (score == best_score && e.raw_size > best_size)) {
      best = dest_dir / e.rel; best_score = score; best_size = e.raw_size;
    }
  }
  if (!best.empty()) {
    diag += "\nPICKED: " + best.filename().string() + " (" +
            std::to_string(best_size) + " B) sha256=" +
            Sha256Hex(best).substr(0, 16) + "...";
    if (best_score < 90)
      diag += "\nNOTE: no exact USA TU8 package / xexp hash found in zip "
              "(exact TU is TU_1A581VI_000000K000000.0000000000205, "
              "3715072 B). This zip may hold a different region/version.";
  }
  if (diagnostic) *diagnostic = diag;
  return best;
}

}  // namespace theft4stage

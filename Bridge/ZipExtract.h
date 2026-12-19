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
#include "zlib.h"

namespace theft4stage {

inline uint16_t Rd16(const uint8_t* p) { return uint16_t(p[0]) | (uint16_t(p[1]) << 8); }
inline uint32_t Rd32(const uint8_t* p) {
  return uint32_t(p[0]) | (uint32_t(p[1]) << 8) | (uint32_t(p[2]) << 16) |
         (uint32_t(p[3]) << 24);
}

// Extract every regular file in `zip_path` under `dest_dir`.
// Returns extracted relative paths; empty + error set on failure.
inline std::vector<std::filesystem::path> ExtractZip(
    const std::filesystem::path& zip_path, const std::filesystem::path& dest_dir,
    std::string& error) {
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
  }
  if (out.empty()) error = "TU8 zip contained no files";
  return out;
}

// Pick the title-update payload from extracted entries:
// default.xexp > TU_* package > anything under 000B0000 > largest file.
inline std::filesystem::path PickUpdatePayload(
    const std::filesystem::path& dest_dir,
    const std::vector<std::filesystem::path>& entries) {
  auto lower = [](std::string s) {
    for (char& c : s) c = char(std::tolower((unsigned char)c));
    return s;
  };
  std::filesystem::path best;
  int best_score = -1;
  uint64_t best_size = 0;
  for (const auto& rel : entries) {
    const std::string name = lower(rel.filename().string());
    const std::string full = lower(rel.string());
    int score = 0;
    if (name == "default.xexp") score = 100;
    else if (name.rfind("tu_", 0) == 0) score = 90;
    else if (full.find("000b0000") != std::string::npos) score = 80;
    std::error_code ec;
    const uint64_t sz = std::filesystem::file_size(dest_dir / rel, ec);
    if (score > best_score || (score == best_score && sz > best_size)) {
      best = dest_dir / rel; best_score = score; best_size = sz;
    }
  }
  return best;
}

}  // namespace theft4stage

#include "StageCore.h"
#include "ZipExtract.h"
#include "gta4_installer.h"
#include <atomic>
#include <cctype>
#include <chrono>
#include <cstring>
#include <thread>
#include <exception>
#include <filesystem>
#include <string>

static std::atomic<unsigned long long> g_copied{0};
static std::atomic<unsigned long long> g_total{0};

extern "C" void theft4_stage_progress(unsigned long long* copied,
                                      unsigned long long* total) {
  if (copied) *copied = g_copied.load();
  if (total) *total = g_total.load();
}

static std::string LowerExt(const std::filesystem::path& p) {
  std::string e = p.extension().string();
  for (char& c : e) c = char(std::tolower((unsigned char)c));
  return e;
}

extern "C" int theft4_stage_run(const char* iso_path, const char* tu_path,
                                const char* new_out_dir, char* error_buf,
                                int error_buf_len) {
  auto set_error = [&](const std::string& msg) {
    if (error_buf && error_buf_len > 0) {
      std::strncpy(error_buf, msg.c_str(), error_buf_len - 1);
      error_buf[error_buf_len - 1] = '\0';
    }
  };
  g_copied = 0; g_total = 0;
  try {
    const auto destination =
        std::filesystem::absolute(new_out_dir).lexically_normal();
    if (destination == destination.root_path() ||
        !std::filesystem::create_directory(destination)) {
      set_error("Output must be a new folder");
      return 1;
    }

    // --- v6 fix -----------------------------------------------------------
    // Theft4 installer MountSource() dispatches ONLY on extension:
    // ".iso" -> disc image, anything else -> STFS package. It has no zip
    // handling, so the user's TU8 .zip (13.6 MB) died as "neither an Xbox
    // 360 ISO nor an STFS/SVOD package" AFTER the ISO had already passed
    // inspection. Unzip the TU here and hand the installer the raw TU
    // package / default.xexp inside it.
    std::filesystem::path game_source = iso_path;
    std::filesystem::path update_source = tu_path;
    const auto work = destination / ".stage-work";
    std::filesystem::create_directories(work);

    std::error_code ec;
    if (!std::filesystem::is_regular_file(game_source, ec)) {
      set_error("ISO file not readable at: " + game_source.string());
      return 1;
    }
    if (LowerExt(game_source) != ".iso") {
      // e.g. picked as .img -- installer would misread it as STFS.
      const auto link = work / "game.iso";
      std::filesystem::create_symlink(game_source, link, ec);
      if (!ec) game_source = link;
      ec.clear();
    }
    if (!std::filesystem::is_regular_file(update_source, ec)) {
      set_error("TU8 file not readable at: " + update_source.string());
      return 1;
    }
    std::string zip_diag;
    if (LowerExt(update_source) == ".zip") {
      const auto tu_dir = work / "tu8-unzipped";
      std::filesystem::create_directories(tu_dir);
      std::string zip_error;
      std::vector<theft4stage::ZipEntryInfo> infos;
      const auto entries =
          theft4stage::ExtractZip(update_source, tu_dir, zip_error, &infos);
      if (entries.empty()) {
        set_error("TU8 zip: " + zip_error);
        return 1;
      }
      // Nested zip inside the zip (some TU downloads wrap twice): unwrap
      // one level and merge its entries into the candidate list.
      std::vector<theft4stage::ZipEntryInfo> all = infos;
      for (const auto& e : infos) {
        if (LowerExt(e.rel) == ".zip") {
          const auto inner_dir = tu_dir / ".nested";
          std::filesystem::create_directories(inner_dir);
          std::vector<theft4stage::ZipEntryInfo> inner;
          std::string inner_err;
          theft4stage::ExtractZip(tu_dir / e.rel, inner_dir, inner_err, &inner);
          for (auto& ie : inner) {
            ie.rel = std::filesystem::path(".nested") / ie.rel;
            all.push_back(ie);
          }
        }
      }
      update_source = theft4stage::PickUpdatePayload(tu_dir, all, &zip_diag);
      if (update_source.empty()) {
        set_error("TU8 zip: no title-update file found inside\n" + zip_diag);
        return 1;
      }
    }
    // --- end v6 fix -------------------------------------------------------

    gta4::install::Progress progress;
    std::atomic<bool> done{false};
    std::thread reporter([&] {
      while (!done.load()) {
        g_copied = progress.copied_bytes.load();
        g_total = progress.total_bytes.load();
        std::this_thread::sleep_for(std::chrono::milliseconds(250));
      }
      g_copied = progress.copied_bytes.load();
      g_total = progress.total_bytes.load();
    });
    const gta4::install::Selection selection{game_source, update_source, {}};
    auto result = gta4::install::Install(selection, destination, progress);
    if (result.success)
      result = gta4::install::VerifyInstall(destination / "game",
                                            destination / "dlc");
    done = true;
    reporter.join();
    if (!result.success) {
      // v7: attach zip contents + picked file so one screenshot diagnoses it.
      set_error(zip_diag.empty() ? result.error
                                 : result.error + "\n" + zip_diag);
      return 1;
    }
    set_error("");
    return 0;
  } catch (const std::exception& e) {
    set_error(e.what());
    return 1;
  }
}

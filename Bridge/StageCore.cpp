#include "StageCore.h"
#include "gta4_installer.h"
#include <atomic>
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
    const gta4::install::Selection selection{iso_path, tu_path, {}};
    auto result = gta4::install::Install(selection, destination, progress);
    if (result.success)
      result = gta4::install::VerifyInstall(destination / "game",
                                            destination / "dlc");
    done = true;
    reporter.join();
    if (!result.success) { set_error(result.error); return 1; }
    set_error("");
    return 0;
  } catch (const std::exception& e) {
    set_error(e.what());
    return 1;
  }
}

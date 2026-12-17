#pragma once
#include <atomic>
namespace rex::diagnostics::runtime_probe {
inline std::atomic<bool> enabled{false};
inline std::atomic<int> native_error{0};
}

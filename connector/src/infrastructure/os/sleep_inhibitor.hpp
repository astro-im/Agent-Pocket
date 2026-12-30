#pragma once

#include <cstdint>
#include <string>

namespace agent_pocket {

/// RAII helper that prevents the host OS from entering idle system sleep
/// while the connector daemon is running. Display sleep is still allowed.
class SleepInhibitor {
 public:
  explicit SleepInhibitor(const std::string& reason = "Agent-Pocket connector active");
  ~SleepInhibitor();

  SleepInhibitor(const SleepInhibitor&) = delete;
  SleepInhibitor& operator=(const SleepInhibitor&) = delete;

  bool active() const { return active_; }

 private:
  bool active_ = false;
  uint32_t assertion_id_ = 0;
};

}  // namespace agent_pocket

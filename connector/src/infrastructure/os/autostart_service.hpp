#pragma once

#include <string>

namespace agent_pocket {

std::string AutoStartConfigPath();
bool IsStandardInstallExecutable(const std::string& exe_path);

bool InstallAndStartSystemService(const std::string& self_exe,
                                  const std::string& log_path,
                                  std::string* out_mode);

void StopSystemServiceIfPresent();
void RemoveAutoStartRegistration();
void ScheduleSelfUninstall(const std::string& state_dir);

}  // namespace agent_pocket

#include "infrastructure/os/sleep_inhibitor.hpp"

#if defined(__APPLE__)
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
#endif

namespace agent_pocket {

SleepInhibitor::SleepInhibitor(const std::string& reason) {
#if defined(__APPLE__)
  CFStringRef cf_reason = CFStringCreateWithCString(
      kCFAllocatorDefault, reason.c_str(), kCFStringEncodingUTF8);
  if (!cf_reason) return;
  IOPMAssertionID aid = 0;
  IOReturn rc = IOPMAssertionCreateWithName(
      kIOPMAssertionTypePreventUserIdleSystemSleep,
      kIOPMAssertionLevelOn,
      cf_reason,
      &aid);
  CFRelease(cf_reason);
  if (rc == kIOReturnSuccess) {
    assertion_id_ = static_cast<uint32_t>(aid);
    active_ = true;
  }
#else
  (void)reason;
#endif
}

SleepInhibitor::~SleepInhibitor() {
#if defined(__APPLE__)
  if (active_) {
    IOPMAssertionRelease(static_cast<IOPMAssertionID>(assertion_id_));
    active_ = false;
    assertion_id_ = 0;
  }
#endif
}

}  // namespace agent_pocket

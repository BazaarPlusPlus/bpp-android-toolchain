#pragma once

#include <cstdint>
#include <cstdio>

namespace dobby {
struct ErrorState {
  unsigned depth = 0;
  unsigned revision = 0;
  char first[256]{};
  char last[256]{};
  char message[544]{};
};
inline thread_local ErrorState error_state;

// Nested code publication must not clear the install failure before rollback.
struct ErrorScope {
  ErrorScope() {
    if (error_state.depth++ == 0) {
      error_state.revision = 0;
      error_state.first[0] = 0;
      error_state.last[0] = 0;
    }
  }
  ~ErrorScope() {
    --error_state.depth;
  }
  int finish(int status) {
    if (status == 0 && error_state.depth == 1) {
      error_state.first[0] = 0;
      error_state.last[0] = 0;
    }
    return status;
  }
  ErrorScope(const ErrorScope &) = delete;
  ErrorScope &operator=(const ErrorScope &) = delete;
};

inline void record_error(const char *stage, uintptr_t address, size_t size = 0, int code = 0, int protection = -1) {
  ++error_state.revision;
  char *destination = error_state.first[0] ? error_state.last : error_state.first;
  std::snprintf(destination, sizeof(error_state.first),
                "stage=%s address=0x%llx size=%zu protection=%d errno=%d", stage,
                static_cast<unsigned long long>(address), size, protection, code);
}

inline void ensure_error(const char *stage, uintptr_t address, unsigned since = 0) {
  if (error_state.revision == since)
    record_error(stage, address);
}

inline const char *last_error() {
  if (!error_state.first[0])
    return "";
  std::snprintf(error_state.message, sizeof(error_state.message), "first={%s}%s%s%s", error_state.first,
                error_state.last[0] ? " last={" : "", error_state.last, error_state.last[0] ? "}" : "");
  return error_state.message;
}
} // namespace dobby

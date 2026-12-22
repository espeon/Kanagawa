#include "MLXMemoryControl.h"

#include <string>

namespace mlx {
namespace core {
void clear_cache();
size_t set_cache_limit(size_t limit);
size_t get_cache_memory();
size_t get_active_memory();
namespace metal {
std::string get_metallib_path();
void set_metallib_path(const std::string& path);
} // namespace metal
} // namespace core
} // namespace mlx

static bool is_metallib_configured(void) {
    try {
        return !mlx::core::metal::get_metallib_path().empty();
    } catch (...) {
        return false;
    }
}

extern "C" {

void et_mlx_set_metallib_path(const char *path) {
    if (path == nullptr || path[0] == '\0') {
        return;
    }
    try {
        mlx::core::metal::set_metallib_path(std::string(path));
    } catch (...) {
    }
}

void et_mlx_clear_cache(void) {
    if (!is_metallib_configured()) {
        return;
    }
    try {
        mlx::core::clear_cache();
    } catch (...) {
    }
}

size_t et_mlx_set_cache_limit(size_t limit) {
    if (!is_metallib_configured()) {
        return 0;
    }
    try {
        return mlx::core::set_cache_limit(limit);
    } catch (...) {
        return 0;
    }
}

size_t et_mlx_get_cache_memory(void) {
    if (!is_metallib_configured()) {
        return 0;
    }
    try {
        return mlx::core::get_cache_memory();
    } catch (...) {
        return 0;
    }
}

size_t et_mlx_get_active_memory(void) {
    if (!is_metallib_configured()) {
        return 0;
    }
    try {
        return mlx::core::get_active_memory();
    } catch (...) {
        return 0;
    }
}

} // extern "C"

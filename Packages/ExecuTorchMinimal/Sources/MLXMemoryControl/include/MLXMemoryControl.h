#ifndef MLX_MEMORY_CONTROL_H
#define MLX_MEMORY_CONTROL_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

void et_mlx_set_metallib_path(const char *path);
void et_mlx_clear_cache(void);
size_t et_mlx_set_cache_limit(size_t limit);
size_t et_mlx_get_cache_memory(void);
size_t et_mlx_get_active_memory(void);

#ifdef __cplusplus
}
#endif

#endif

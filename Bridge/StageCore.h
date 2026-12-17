#pragma once
#ifdef __cplusplus
extern "C" {
#endif
int theft4_stage_run(const char* iso_path, const char* tu_path,
                     const char* new_out_dir, char* error_buf, int error_buf_len);
void theft4_stage_progress(unsigned long long* copied, unsigned long long* total);
#ifdef __cplusplus
}
#endif

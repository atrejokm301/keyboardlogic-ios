#pragma once
#ifdef __cplusplus
extern "C" {
#endif
/// Sets how many threads ExecuTorch's shared thread pool runs (XNNPACK uses it). Returns 1 on success.
int et_set_threads(unsigned int count);
#ifdef __cplusplus
}
#endif

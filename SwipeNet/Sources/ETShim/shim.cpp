#include "ETShim.h"
#include <cstdint>
// ExecuTorch 1.5's prebuilt threadpool library ships no headers; these match its exported symbols
// (_ZN10executorch9extension10threadpool14get_threadpoolEv, ...ThreadPool24_unsafe_reset_threadpoolEj).
namespace executorch { namespace extension { namespace threadpool {
class ThreadPool { public: bool _unsafe_reset_threadpool(uint32_t num_threads); };
ThreadPool* get_threadpool();
}}}
extern "C" int et_set_threads(unsigned int count) {
    auto* pool = executorch::extension::threadpool::get_threadpool();
    if (!pool) return 0;
    return pool->_unsafe_reset_threadpool(count) ? 1 : 0;
}

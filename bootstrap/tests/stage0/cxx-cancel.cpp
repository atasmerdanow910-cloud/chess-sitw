// pthread_cancel through C++ frames: glibc's forced unwind (libgcc_s.so.1)
// passes the personality routine of libc++abi, destructors run, and a
// catch (...) that rethrows lets the unwinding go on.
#include <cstdio>
#include <pthread.h>
#include <unistd.h>

static volatile int destructors, rethrown;

struct Guard {
    ~Guard() { destructors++; }
};

static void *worker(void *)
{
    Guard g;
    try {
        Guard inner;
        for (;;)
            pause();
    } catch (...) {
        rethrown = 1;
        throw; // abi::__forced_unwind must not be swallowed
    }
    return nullptr;
}

int main()
{
    pthread_t t;
    void *ret;
    if (pthread_create(&t, nullptr, worker, nullptr) != 0)
        return 1;
    usleep(100000);
    pthread_cancel(t);
    pthread_join(t, &ret);
    std::printf("cancelled=%d destructors=%d rethrown=%d\n", ret == PTHREAD_CANCELED, destructors, rethrown);
    return ret == PTHREAD_CANCELED && destructors == 2 && rethrown ? 0 : 1;
}

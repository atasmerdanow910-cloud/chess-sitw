// The C++ runtime: libc++, libc++abi and the unwinder. Exceptions, threads,
// thread_local with a destructor, iostream and std::format.
#include <atomic>
#include <format>
#include <iostream>
#include <mutex>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

static std::atomic<int> destroyed{0};

struct PerThread {
    int value = 0;
    ~PerThread() { destroyed++; }
};
thread_local PerThread per_thread;

[[gnu::noinline]] static void deep(int n)
{
    if (n == 0)
        throw std::runtime_error("thrown 10 frames down");
    deep(n - 1);
}

int main()
{
    std::string what;
    try {
        deep(10);
    } catch (const std::exception &e) {
        what = e.what();
    }

    std::mutex m;
    int total = 0;
    std::vector<std::thread> threads;
    for (int i = 1; i <= 4; i++)
        threads.emplace_back([&, i] {
            per_thread.value = i;
            std::lock_guard<std::mutex> lock(m);
            total += per_thread.value;
        });
    for (auto &t : threads)
        t.join();

    std::cout << std::format("caught: {}; threads: {}; thread_local destructors: {}\n", what, total,
                             destroyed.load());
    return what == "thrown 10 frames down" && total == 10 && destroyed == 4 ? 0 : 1;
}

// dlopen a C++ library: its TLS is per thread, and its exceptions are caught
// here (type information shared through libc++).
#include <cstdio>
#include <dlfcn.h>
#include <stdexcept>
#include <string>
#include <thread>

int main(int argc, char **argv)
{
    void *h = dlopen(argc > 1 ? argv[1] : "./libdso.so", RTLD_NOW);
    if (!h) {
        std::printf("dlopen: %s\n", dlerror());
        return 1;
    }
    auto bump = reinterpret_cast<int (*)()>(dlsym(h, "bump"));
    auto thrower = reinterpret_cast<void (*)()>(dlsym(h, "thrower"));
    if (!bump || !thrower)
        return 2;
    bump();
    bump();
    int other = 0;
    std::thread([&] { other = bump(); }).join();
    std::string what;
    try {
        thrower();
    } catch (const std::out_of_range &e) {
        what = e.what();
    }
    int here = bump();
    std::printf("tls main=%d other=%d; caught: %s\n", here, other, what.c_str());
    return here == 3 && other == 1 && what == "from the library" ? 0 : 3;
}

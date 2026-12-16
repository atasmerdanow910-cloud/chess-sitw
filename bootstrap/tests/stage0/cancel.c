/* pthread_cancel: glibc unwinds the cancelled thread with the unwinder of
 * libgcc_s.so.1, which it loads with dlopen at the first cancellation; here
 * that is llvm-libgcc (LLVM's libunwind under the name and symbol versions of
 * libgcc_s). Without it glibc aborts: "libgcc_s.so.1 must be installed for
 * pthread_cancel to work". The cleanup handler must run on the way out. */
#include <pthread.h>
#include <stdio.h>
#include <unistd.h>

static volatile int cleaned;

static void cleanup(void *arg)
{
    (void)arg;
    cleaned = 1;
}

static void *worker(void *arg)
{
    (void)arg;
    pthread_cleanup_push(cleanup, NULL);
    for (;;)
        pause(); /* a cancellation point */
    pthread_cleanup_pop(0);
    return NULL;
}

int main(void)
{
    pthread_t t;
    void *ret;

    if (pthread_create(&t, NULL, worker, NULL) != 0)
        return 1;
    usleep(100000);
    if (pthread_cancel(t) != 0 || pthread_join(t, &ret) != 0)
        return 2;
    printf("cancelled=%d cleanup=%d\n", ret == PTHREAD_CANCELED, cleaned);
    return ret == PTHREAD_CANCELED && cleaned ? 0 : 3;
}

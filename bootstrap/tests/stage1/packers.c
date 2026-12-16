/* Stage 1 test: the four compression libraries of the root, as the programs
 * of stage 2 use them. One buffer goes through zlib, liblzma, libzstd and
 * libbz2 and must come back the same. Prints one line:
 * zlib=OK xz=OK zstd=OK bzip2=OK */
#include <bzlib.h>
#include <lzma.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>
#include <zstd.h>

#define N 65536

static unsigned char in[N], packed[N * 2], out[N];

static const char *check(size_t got)
{
    return got == N && memcmp(in, out, N) == 0 ? "OK" : "BAD";
}

int main(void)
{
    /* Text that compresses, as source code does. */
    for (size_t i = 0; i < N; i++)
        in[i] = "qxd linux, clang and glibc\n"[i % 27];

    uLongf zp = sizeof packed, zo = N;
    const char *z = "BAD";
    if (compress2(packed, &zp, in, N, 9) == Z_OK && uncompress(out, &zo, packed, zp) == Z_OK)
        z = check(zo);

    size_t xp = 0, xin = 0, xo = 0;
    const char *x = "BAD";
    memset(out, 0, N);
    if (lzma_easy_buffer_encode(6, LZMA_CHECK_CRC64, NULL, in, N, packed, &xp, sizeof packed) == LZMA_OK) {
        uint64_t limit = UINT64_MAX;
        if (lzma_stream_buffer_decode(&limit, 0, NULL, packed, &xin, xp, out, &xo, N) == LZMA_OK)
            x = check(xo);
    }

    const char *s = "BAD";
    memset(out, 0, N);
    size_t sp = ZSTD_compress(packed, sizeof packed, in, N, 19);
    if (!ZSTD_isError(sp)) {
        size_t so = ZSTD_decompress(out, N, packed, sp);
        if (!ZSTD_isError(so))
            s = check(so);
    }

    const char *b = "BAD";
    memset(out, 0, N);
    unsigned int bp = sizeof packed, bo = N;
    if (BZ2_bzBuffToBuffCompress((char *)packed, &bp, (char *)in, N, 9, 0, 0) == BZ_OK &&
        BZ2_bzBuffToBuffDecompress((char *)out, &bo, (char *)packed, bp, 0, 0) == BZ_OK)
        b = check(bo);

    printf("zlib=%s xz=%s zstd=%s bzip2=%s\n", z, x, s, b);
    return strcmp(z, "OK") || strcmp(x, "OK") || strcmp(s, "OK") || strcmp(b, "OK");
}

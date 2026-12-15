/* Russian text: the built-in C.UTF-8 locale and the gconv modules that
 * iconv loads at run time (here UTF-8 to CP866, the code page of the boot
 * menu font). */
#include <iconv.h>
#include <locale.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

int main(void)
{
    const char *word = "Привет"; /* 6 letters, 12 bytes of UTF-8 */
    static const unsigned char want[] = {0x8F, 0xE0, 0xA8, 0xA2, 0xA5, 0xE2};
    unsigned char out[16];
    char *in = (char *)word, *op = (char *)out;
    size_t inl = strlen(word), outl = sizeof out;

    if (!setlocale(LC_ALL, "C.UTF-8")) {
        puts("no C.UTF-8 locale");
        return 1;
    }
    size_t letters = mbstowcs(NULL, word, 0);
    iconv_t cd = iconv_open("CP866", "UTF-8");
    if (cd == (iconv_t)-1) {
        puts("iconv_open: no gconv module for CP866");
        return 2;
    }
    if (iconv(cd, &in, &inl, &op, &outl) == (size_t)-1)
        return 3;
    iconv_close(cd);
    size_t n = sizeof out - outl;
    printf("letters=%zu cp866=", letters);
    for (size_t i = 0; i < n; i++)
        printf("%02X", out[i]);
    putchar('\n');
    return letters == 6 && n == sizeof want && !memcmp(out, want, n) ? 0 : 4;
}

/* libm, with the variants glibc picks by CPU at run time (IFUNC). */
#include <math.h>
#include <stdio.h>

int main(int argc, char **argv)
{
    (void)argv;
    double x = argc + 1.0; /* 2, not known at compile time */
    double r = sqrt(x), e = exp(x / 2), s = sin(M_PI / x), l = log(exp(x));
    printf("sqrt2=%.15f e=%.15f sin=%.15f\n", r, e, s);
    return fabs(r - M_SQRT2) < 1e-15 && fabs(e - M_E) < 1e-15 && fabs(s - 1) < 1e-15 && fabs(l - 2) < 1e-15
               ? 0
               : 1;
}

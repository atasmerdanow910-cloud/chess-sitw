#include <greet.h>

int main(int argc, char **argv)
{
    greet(argc > 1 ? argv[1] : "Mars");
    return 0;
}

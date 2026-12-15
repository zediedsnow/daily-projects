// ASCII Mandelbrot set + escape-count checksum (f64 arithmetic, nested loops)
#include "rt.h"
int main(void) {
    long scale = arg_int(1);
    int W = 78 * scale, H = 32 * scale, maxit = 2000;
    uint64_t total = 0;
    const char *shade = " .:-=+*#%@";
    for (int y = 0; y < H; y++) {
        for (int x = 0; x < W; x++) {
            double cr = -2.2 + 3.0 * x / W, ci = -1.2 + 2.4 * y / H;
            double zr = 0, zi = 0;
            int i = 0;
            while (i < maxit && zr * zr + zi * zi < 4.0) {
                double t = zr * zr - zi * zi + cr;
                zi = 2 * zr * zi + ci;
                zr = t;
                i++;
            }
            total += i;
            if (scale == 1) putch(i == maxit ? '@' : shade[i % 9]);
        }
        if (scale == 1) putch('\n');
    }
    puts_("iterations: "); putu(total); putch('\n');
    return 0;
}

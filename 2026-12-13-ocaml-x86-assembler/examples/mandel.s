# ASCII Mandelbrot set in SSE2 double precision.
# Build: anvil examples/mandel.s -o mandel && ./mandel
.intel_syntax noprefix

.equ WIDTH, 96
.equ HEIGHT, 40
.equ MAXIT, 255

.globl _start
.text
_start:
        lea     rdi, [rip + outbuf]     # output cursor
        xor     r12d, r12d              # row
.Lrow:
        xor     r13d, r13d              # column
        cvtsi2sd xmm1, r12d
        mulsd   xmm1, [rip + ystep]
        addsd   xmm1, [rip + ymin]      # ci
.Lcol:
        cvtsi2sd xmm0, r13d
        mulsd   xmm0, [rip + xstep]
        addsd   xmm0, [rip + xmin]      # cr
        pxor    xmm2, xmm2              # zr
        pxor    xmm3, xmm3              # zi
        xor     ecx, ecx                # iteration count
.Liter:
        movapd  xmm4, xmm2
        mulsd   xmm4, xmm4              # zr^2
        movapd  xmm5, xmm3
        mulsd   xmm5, xmm5              # zi^2
        movapd  xmm6, xmm4
        addsd   xmm6, xmm5
        ucomisd xmm6, [rip + four]      # |z|^2 > 4 ?
        ja      .Lescaped
        mulsd   xmm3, xmm2              # zi = 2 zr zi + ci
        addsd   xmm3, xmm3
        addsd   xmm3, xmm1
        subsd   xmm4, xmm5              # zr = zr^2 - zi^2 + cr
        addsd   xmm4, xmm0
        movapd  xmm2, xmm4
        inc     ecx
        cmp     ecx, MAXIT
        jb      .Liter
        mov     al, '@'                 # never escaped: inside the set
        jmp     .Lput
.Lescaped:
        inc     ecx
        bsr     eax, ecx                # shade by log2(iterations)
        lea     rdx, [rip + ramp]
        movzx   eax, byte ptr [rdx + rax]
.Lput:
        mov     [rdi], al
        inc     rdi
        inc     r13d
        cmp     r13d, WIDTH
        jb      .Lcol
        mov     byte ptr [rdi], 10
        inc     rdi
        inc     r12d
        cmp     r12d, HEIGHT
        jb      .Lrow

        lea     rsi, [rip + outbuf]     # write(1, outbuf, len)
        mov     rdx, rdi
        sub     rdx, rsi
        mov     eax, 1
        mov     edi, 1
        syscall
        mov     eax, 60                 # exit(0)
        xor     edi, edi
        syscall

.section .rodata
        .p2align 3
xmin:   .double -2.25
ymin:   .double -1.2
xstep:    .double 0.03125                 # 3.0 / WIDTH
ystep:    .double 0.06                    # 2.4 / HEIGHT
four:   .double 4.0
ramp:   .ascii " .:-=+*#%"

.bss
outbuf: .zero (WIDTH + 1) * HEIGHT

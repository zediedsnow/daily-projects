# A Brainfuck interpreter in x86-64 assembly.
#   anvil examples/bf.s -o bf && ./bf examples/hello.bf
# The program is read from the file named by argv[1], brackets are matched
# once up front into a jump table, then a tight dispatch loop runs it on a
# 64 KiB tape with buffered output.
.intel_syntax noprefix

.equ SYS_READ, 0
.equ SYS_WRITE, 1
.equ SYS_OPEN, 2
.equ SYS_EXIT, 60
.equ PROG_MAX, 1 << 20
.equ TAPE_SIZE, 65536
.equ OUT_SIZE, 4096

.globl _start
.text
_start:
        mov     rax, [rsp]              # argc
        cmp     rax, 2
        jl      usage
        mov     rdi, [rsp + 16]         # argv[1]
        xor     esi, esi                # O_RDONLY
        mov     eax, SYS_OPEN
        syscall
        test    rax, rax
        js      open_failed
        mov     r12, rax                # fd
        xor     r13d, r13d              # bytes read so far
.Lread:
        mov     edi, r12d
        lea     rsi, [rip + prog]
        add     rsi, r13
        mov     edx, PROG_MAX
        sub     rdx, r13
        jz      .Lread_done
        mov     eax, SYS_READ
        syscall
        test    rax, rax
        jle     .Lread_done
        add     r13, rax
        jmp     .Lread
.Lread_done:

# ---- match brackets: jump[i] = index of the partner bracket ----
        lea     rbx, [rip + prog]
        lea     r14, [rip + jump]
        lea     r15, [rip + stack]
        xor     ecx, ecx                # i
        xor     r8d, r8d                # stack depth
.Lscan:
        cmp     rcx, r13
        jae     .Lscan_done
        movzx   eax, byte ptr [rbx + rcx]
        cmp     al, '['
        je      .Lopen
        cmp     al, ']'
        je      .Lclose
.Lscan_next:
        inc     rcx
        jmp     .Lscan
.Lopen:
        mov     [r15 + r8*4], ecx
        inc     r8
        jmp     .Lscan_next
.Lclose:
        test    r8, r8
        jz      unbalanced
        dec     r8
        mov     edx, [r15 + r8*4]       # matching '['
        mov     [r14 + rcx*4], edx
        mov     [r14 + rdx*4], ecx
        jmp     .Lscan_next
.Lscan_done:
        test    r8, r8
        jnz     unbalanced

# ---- dispatch table: every byte is a no-op except the eight commands ----
        lea     r11, [rip + dispatch]
        lea     rax, [rip + op_skip]
        xor     ecx, ecx
.Lfill:
        mov     [r11 + rcx*8], rax
        inc     ecx
        cmp     ecx, 256
        jb      .Lfill
        lea     rax, [rip + op_inc]
        mov     [r11 + '+'*8], rax
        lea     rax, [rip + op_dec]
        mov     [r11 + '-'*8], rax
        lea     rax, [rip + op_right]
        mov     [r11 + '>'*8], rax
        lea     rax, [rip + op_left]
        mov     [r11 + '<'*8], rax
        lea     rax, [rip + op_open]
        mov     [r11 + '['*8], rax
        lea     rax, [rip + op_close]
        mov     [r11 + ']'*8], rax
        lea     rax, [rip + op_out]
        mov     [r11 + '.'*8], rax
        lea     rax, [rip + op_in]
        mov     [r11 + ','*8], rax

# ---- run ----
        lea     rdi, [rip + tape]       # data pointer
        lea     r9, [rip + outbuf]
        xor     r10d, r10d              # output fill
        xor     ecx, ecx                # instruction pointer
        lea     r11, [rip + dispatch]
.Lstep:
        cmp     rcx, r13
        jae     .Lend
        movzx   eax, byte ptr [rbx + rcx]
        jmp     qword ptr [r11 + rax*8]

op_inc: inc     byte ptr [rdi]
        inc     rcx
        jmp     .Lstep
op_dec: dec     byte ptr [rdi]
        inc     rcx
        jmp     .Lstep
op_right:
        inc     rdi
        inc     rcx
        jmp     .Lstep
op_left:
        dec     rdi
        inc     rcx
        jmp     .Lstep
op_open:
        cmp     byte ptr [rdi], 0
        jne     1f
        mov     ecx, [r14 + rcx*4]      # skip to the matching ']'
1:      inc     rcx
        jmp     .Lstep
op_close:
        cmp     byte ptr [rdi], 0
        je      1f
        mov     ecx, [r14 + rcx*4]      # back to the matching '['
1:      inc     rcx
        jmp     .Lstep
op_out: mov     al, [rdi]
        mov     [r9 + r10], al
        inc     r10
        cmp     r10, OUT_SIZE
        jb      1f
        call    flush
1:      inc     rcx
        jmp     .Lstep
op_in:  call    flush
        push    rcx
        push    rdi
        mov     rsi, rdi
        xor     edi, edi
        mov     edx, 1
        mov     eax, SYS_READ
        syscall
        pop     rdi
        pop     rcx
        test    rax, rax
        jg      1f
        mov     byte ptr [rdi], 0       # EOF reads as 0
1:      lea     r11, [rip + dispatch]
        inc     rcx
        jmp     .Lstep
op_skip:
        inc     rcx
        jmp     .Lstep

.Lend:
        call    flush
        mov     eax, SYS_EXIT
        xor     edi, edi
        syscall

# flush: write outbuf[0..r10) to stdout; preserves rcx, rdi, r11
flush:
        test    r10, r10
        jz      2f
        push    rcx
        push    rdi
        push    r11
        mov     edi, 1
        mov     rsi, r9
        mov     rdx, r10
        mov     eax, SYS_WRITE
        syscall
        pop     r11
        pop     rdi
        pop     rcx
        xor     r10d, r10d
2:      ret

usage:
        lea     rsi, [rip + msg_usage]
        mov     edx, offset msg_usage_len
        jmp     die
open_failed:
        lea     rsi, [rip + msg_open]
        mov     edx, offset msg_open_len
        jmp     die
unbalanced:
        lea     rsi, [rip + msg_unbal]
        mov     edx, offset msg_unbal_len
die:    mov     edi, 2
        mov     eax, SYS_WRITE
        syscall
        mov     eax, SYS_EXIT
        mov     edi, 1
        syscall

.section .rodata
msg_usage: .ascii "usage: bf program.bf\n"
.equ msg_usage_len, . - msg_usage
msg_open:  .ascii "bf: cannot open program\n"
.equ msg_open_len, . - msg_open
msg_unbal: .ascii "bf: unbalanced brackets\n"
.equ msg_unbal_len, . - msg_unbal

.bss
prog:   .zero PROG_MAX
jump:   .zero PROG_MAX * 4
stack:  .zero PROG_MAX * 4
tape:   .zero TAPE_SIZE
outbuf: .zero OUT_SIZE
        .p2align 3
dispatch: .zero 256 * 8                 # byte -> handler address

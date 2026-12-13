# Sieve of Eratosthenes over 0..N-1 with a byte map in .bss, then prints the
# number of primes and the largest five. Exercises loops, imul, div and calls.
# Build: anvil examples/sieve.s -o sieve && ./sieve
.intel_syntax noprefix

.equ N, 10000000

.globl _start
.text
_start:
        lea     rbx, [rip + composite]
        mov     ecx, 2                  # p
.Louter:
        mov     rax, rcx
        imul    rax, rcx                # p*p
        cmp     rax, N
        jae     .Lcount
        cmp     byte ptr [rbx + rcx], 0
        jne     .Lnextp
.Lmark:                                 # for (m = p*p; m < N; m += p)
        mov     byte ptr [rbx + rax], 1
        add     rax, rcx
        cmp     rax, N
        jb      .Lmark
.Lnextp:
        inc     rcx
        jmp     .Louter

.Lcount:
        xor     r12d, r12d              # count
        mov     ecx, 2
.Lc:
        cmp     byte ptr [rbx + rcx], 0
        jne     1f
        inc     r12
1:      inc     rcx
        cmp     rcx, N
        jb      .Lc

        mov     rax, r12
        call    print_u64
        lea     rsi, [rip + msg1]
        mov     edx, offset msg1_len
        call    write_out
        mov     rax, N
        call    print_u64
        lea     rsi, [rip + msg2]
        mov     edx, offset msg2_len
        call    write_out

        mov     r13d, 5                 # largest five, scanning down
        mov     ecx, N - 1
.Ldown:
        cmp     byte ptr [rbx + rcx], 0
        jne     2f
        push    rcx
        mov     rax, rcx
        call    print_u64
        lea     rsi, [rip + space]
        mov     edx, 1
        call    write_out
        pop     rcx
        dec     r13d
        jz      .Ldone
2:      dec     rcx
        jmp     .Ldown
.Ldone:
        lea     rsi, [rip + newline]
        mov     edx, 1
        call    write_out
        mov     eax, 60
        xor     edi, edi
        syscall

# print_u64: write rax in decimal to stdout
print_u64:
        lea     rsi, [rip + numbuf + 24]
        mov     r8d, 10
3:      xor     edx, edx
        div     r8
        add     dl, '0'
        dec     rsi
        mov     [rsi], dl
        test    rax, rax
        jnz     3b
        lea     rdx, [rip + numbuf + 24]
        sub     rdx, rsi
        # fall through
# write_out: write(1, rsi, rdx)
write_out:
        mov     eax, 1
        mov     edi, 1
        syscall
        ret

.section .rodata
msg1:   .ascii " primes below "
.equ msg1_len, . - msg1
msg2:   .ascii "; the largest five: "
.equ msg2_len, . - msg2
space:  .ascii " "
newline: .ascii "\n"

.bss
numbuf: .zero 24
composite: .zero N

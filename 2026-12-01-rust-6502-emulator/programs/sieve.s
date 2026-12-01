; sieve.s -- Sieve of Eratosthenes up to 8191, printing every prime
; and the total count, with a 16-bit binary->decimal printer.

LIMIT   = 8192
FLAGS   = $4000         ; one byte per number: 0 = prime candidate
CONSOLE = $F001
HALT    = $F000

n       = $10           ; current number (16 bit)
m       = $12           ; multiple being crossed out
p       = $14           ; pointer
count   = $16
num     = $18           ; printdec input
digits  = $1A           ; 5 decimal digits
col     = $20

        .org $0800
start:  ldx #$FF
        txs
        cld
        jsr clear
        lda #2
        sta n
        lda #0
        sta n+1
        sta count
        sta count+1
        sta col

scan:   lda n                   ; p = FLAGS + n
        sta p
        lda n+1
        clc
        adc #>FLAGS
        sta p+1
        ldy #0
        lda (p),y
        bne next                ; composite

        inc count               ; n is prime
        bne @c
        inc count+1
@c:     lda n
        sta num
        lda n+1
        sta num+1
        jsr printdec
        jsr sep

        lda n                   ; m = n + n, cross out multiples
        asl a
        sta m
        lda n+1
        rol a
        sta m+1
cross:  lda m+1
        cmp #>LIMIT
        bcs next
        lda m
        sta p
        lda m+1
        adc #>FLAGS             ; carry is clear (bcs not taken)
        sta p+1
        lda #1
        ldy #0
        sta (p),y
        clc
        lda m
        adc n
        sta m
        lda m+1
        adc n+1
        sta m+1
        jmp cross

next:   inc n
        bne @t
        inc n+1
@t:     lda n+1
        cmp #>LIMIT
        bcc scan

        lda #10
        sta CONSOLE
        ldx #0
@m:     lda msg,x
        beq @n
        sta CONSOLE
        inx
        bne @m
@n:     lda count
        sta num
        lda count+1
        sta num+1
        jsr printdec
        lda #10
        sta CONSOLE
        lda #0
        sta HALT

msg:    .text "primes below 8192: "
        .byte 0

; clear the flag array (LIMIT bytes)
clear:  lda #<FLAGS
        sta p
        lda #>FLAGS
        sta p+1
        ldx #>LIMIT
        lda #0
        tay
@l:     sta (p),y
        iny
        bne @l
        inc p+1
        dex
        bne @l
        rts

; separator: space, or newline every 12 numbers
sep:    inc col
        lda col
        cmp #12
        bne @sp
        lda #0
        sta col
        lda #10
        sta CONSOLE
        rts
@sp:    lda #' '
        sta CONSOLE
        rts

; print num (16-bit unsigned) right-aligned in 5 columns,
; by repeated subtraction of powers of ten
printdec:
        ldx #0
@digit: ldy #0
@sub:   lda num
        sec
        sbc pow_lo,x
        pha
        lda num+1
        sbc pow_hi,x
        bcc @done
        sta num+1
        pla
        sta num
        iny
        bne @sub
@done:  pla
        tya
        sta digits,x
        inx
        cpx #5
        bne @digit
        ldx #0                  ; print, blanking leading zeros
@lead:  lda digits,x
        bne @pr
        cpx #4
        beq @pr
        lda #' '
        sta CONSOLE
        inx
        bne @lead
@pr:    lda digits,x
        ora #'0'
        sta CONSOLE
        inx
        cpx #5
        bne @pr
        rts

pow_lo: .byte <10000, <1000, <100, <10, <1
pow_hi: .byte >10000, >1000, >100, >10, >1

        .org $FFFC
        .word start, start

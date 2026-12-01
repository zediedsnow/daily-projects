; mandelbrot.s -- 128x96 Mandelbrot set on a stock NMOS 6502
;
; Fixed point is signed 5.11 (2048 = 1.0). The 6502 has no multiply
; instruction, so squares come from a table of quarter-squares built at
; start-up:     a*b = floor((a+b)^2/4) - floor((a-b)^2/4)
; and each iteration needs only three 16-bit squarings, because
;     zr' = zr^2 - zi^2 + cr
;     zi' = (zr+zi)^2 - zr^2 - zi^2 + ci        (= 2*zr*zi + ci)
;
; Machine I/O (see src/bin/oxide65.rs):
;   $2000-$4FFF  framebuffer, one byte per pixel (iteration count)
;   $F001        write a character to the console
;   $F000        write to stop the machine (value = exit code)

FB      = $2000
WIDTH   = 128
HEIGHT  = 96
MAXIT   = 48
STEP    = 40            ; 40/2048 = 0.01953 per pixel
CR0     = -4096         ; real axis starts at -2.0
CI0     = -1920         ; imaginary axis starts at -0.9375
CONSOLE = $F001
HALT    = $F000

SQLO    = $0600         ; floor(n*n/4) low bytes,  n = 0..511
SQHI    = $0800         ; floor(n*n/4) high bytes

; ---- zero page -------------------------------------------------------------
cr      = $10
ci      = $12
zr      = $14
zi      = $16
zr2     = $18
zi2     = $1A
tt      = $1C
V       = $1E           ; sqr16 input  (destroyed)
S       = $20           ; sqr16 output
M1      = $22           ; mul8 inputs
M2      = $23
PR      = $24           ; mul8 output (16 bit)
P0      = $26           ; 32-bit product scratch
P1      = $27
P2      = $28
P3      = $29
ptr     = $2A
iter    = $2C
col     = $2D
row     = $2E
SQ      = $30           ; 24-bit running square (table builder)
ODD     = $33
TMP     = $35
PL      = $38
PH      = $3A
carry16 = $3C

        .org $C000
reset:
        ldx #$FF
        txs
        cld
        ldx #0
@msg:   lda banner,x
        beq @go
        sta CONSOLE
        inx
        bne @msg
@go:    jsr mktab
        jsr mandel
        ldx #0
@done:  lda donemsg,x
        beq @halt
        sta CONSOLE
        inx
        bne @done
@halt:  lda #0
        sta HALT
        jmp @halt

banner: .text "6502 mandelbrot: building quarter-square table...\n"
        .byte 0
donemsg: .text "done.\n"
        .byte 0

; ---- table of floor(n^2/4) for n = 0..511 ---------------------------------
mktab:
        lda #0
        sta SQ
        sta SQ+1
        sta SQ+2
        sta ODD+1
        lda #1
        sta ODD                 ; (n+1)^2 = n^2 + (2n+1)
        lda #<SQLO
        sta PL
        lda #>SQLO
        sta PL+1
        lda #<SQHI
        sta PH
        lda #>SQHI
        sta PH+1
        ldx #2                  ; two 256-entry pages
        ldy #0
@loop:  lda SQ+2                ; TMP = SQ >> 2
        sta TMP+2
        lda SQ+1
        sta TMP+1
        lda SQ
        sta TMP
        lsr TMP+2
        ror TMP+1
        ror TMP
        lsr TMP+2
        ror TMP+1
        ror TMP
        lda TMP
        sta (PL),y
        lda TMP+1
        sta (PH),y
        clc                     ; SQ += ODD
        lda SQ
        adc ODD
        sta SQ
        lda SQ+1
        adc ODD+1
        sta SQ+1
        lda SQ+2
        adc #0
        sta SQ+2
        clc                     ; ODD += 2
        lda ODD
        adc #2
        sta ODD
        lda ODD+1
        adc #0
        sta ODD+1
        iny
        bne @loop
        inc PL+1
        inc PH+1
        dex
        bne @loop
        rts

; ---- PR = M1 * M2 (8x8 -> 16 bit, unsigned) -------------------------------
mul8:
        lda M1
        clc
        adc M2
        tax                     ; X = low 8 bits of a+b
        bcs @big
        lda M1
        sec
        sbc M2
        bcs @pos
        eor #$FF                ; |a-b| (carry is clear here)
        adc #1
@pos:   tay
        lda SQLO,x
        sec
        sbc SQLO,y
        sta PR
        lda SQHI,x
        sbc SQHI,y
        sta PR+1
        rts
@big:   lda M1                  ; a+b >= 256: use the upper table page
        sec
        sbc M2
        bcs @pos2
        eor #$FF
        adc #1
@pos2:  tay
        lda SQLO+256,x
        sec
        sbc SQLO,y
        sta PR
        lda SQHI+256,x
        sbc SQHI,y
        sta PR+1
        rts

; ---- S = V*V >> 11  (V signed 5.11, |V| <= 4.0) ----------------------------
sqr16:
        lda V+1
        bpl @pos
        lda #0                  ; V = -V
        sec
        sbc V
        sta V
        lda #0
        sbc V+1
        sta V+1
@pos:   lda V                   ; l*l -> P1:P0
        sta M1
        sta M2
        jsr mul8
        lda PR
        sta P0
        lda PR+1
        sta P1
        lda V+1                 ; h*h -> P3:P2
        sta M1
        sta M2
        jsr mul8
        lda PR
        sta P2
        lda PR+1
        sta P3
        lda V                   ; h*l
        sta M1
        lda V+1
        sta M2
        jsr mul8
        asl PR                  ; 2*h*l, bit 16 into carry16
        rol PR+1
        lda #0
        rol a
        sta carry16
        clc                     ; P += (2hl) << 8
        lda P1
        adc PR
        sta P1
        lda P2
        adc PR+1
        sta P2
        lda P3
        adc carry16
        sta P3
        lsr P3                  ; S = P >> 11 = (P3:P2:P1) >> 3
        ror P2
        ror P1
        lsr P3
        ror P2
        ror P1
        lsr P3
        ror P2
        ror P1
        lda P1
        sta S
        lda P2
        sta S+1
        rts

; ---- the main loop ---------------------------------------------------------
mandel:
        lda #<FB
        sta ptr
        lda #>FB
        sta ptr+1
        lda #<CI0
        sta ci
        lda #>CI0
        sta ci+1
        lda #0
        sta row
rowloop:
        lda #<CR0
        sta cr
        lda #>CR0
        sta cr+1
        lda #0
        sta col
colloop:
        lda #0
        sta zr
        sta zr+1
        sta zi
        sta zi+1
        sta iter
iterate:
        lda zr+1                ; escape if |zr| > 2 (hi byte of 2.0 is $10)
        bpl @r
        eor #$FF
@r:     cmp #$10
        bcs @far
        lda zi+1                ; ... or |zi| > 2
        bpl @i
        eor #$FF
@i:     cmp #$10
        bcc @ok
@far:   jmp escape
@ok:

        lda zr                  ; zr2 = zr^2
        sta V
        lda zr+1
        sta V+1
        jsr sqr16
        lda S
        sta zr2
        lda S+1
        sta zr2+1
        lda zi                  ; zi2 = zi^2
        sta V
        lda zi+1
        sta V+1
        jsr sqr16
        lda S
        sta zi2
        lda S+1
        sta zi2+1

        clc                     ; escape if zr2 + zi2 >= 4.0 ($2000)
        lda zr2
        adc zi2
        lda zr2+1
        adc zi2+1
        cmp #$20
        bcc @in
        jmp escape              ; (too far for a branch)
@in:

        clc                     ; tt = (zr + zi)^2
        lda zr
        adc zi
        sta V
        lda zr+1
        adc zi+1
        sta V+1
        jsr sqr16

        sec                     ; zi = tt - zr2 - zi2 + ci
        lda S
        sbc zr2
        sta tt
        lda S+1
        sbc zr2+1
        sta tt+1
        sec
        lda tt
        sbc zi2
        sta tt
        lda tt+1
        sbc zi2+1
        sta tt+1
        clc
        lda tt
        adc ci
        sta zi
        lda tt+1
        adc ci+1
        sta zi+1

        sec                     ; zr = zr2 - zi2 + cr
        lda zr2
        sbc zi2
        sta tt
        lda zr2+1
        sbc zi2+1
        sta tt+1
        clc
        lda tt
        adc cr
        sta zr
        lda tt+1
        adc cr+1
        sta zr+1

        inc iter
        lda iter
        cmp #MAXIT
        beq escape
        jmp iterate

escape:
        lda iter                ; plot
        ldy #0
        sta (ptr),y
        inc ptr
        bne @np
        inc ptr+1
@np:    clc                     ; cr += STEP
        lda cr
        adc #<STEP
        sta cr
        lda cr+1
        adc #>STEP
        sta cr+1
        inc col
        lda col
        cmp #WIDTH
        beq @nextrow
        jmp colloop
@nextrow:
        clc                     ; ci += STEP
        lda ci
        adc #<STEP
        sta ci
        lda ci+1
        adc #>STEP
        sta ci+1
        inc row
        lda row
        cmp #HEIGHT
        beq @out
        jmp rowloop
@out:   rts

        .org $FFFA
        .word reset, reset, reset

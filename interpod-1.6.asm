
    .area CODE1 (ABS)

;6532 RIOT (U3)
riot = 0x0400
riot_porta   = riot+0x00
riot_ddra    = riot+0x01
riot_portb   = riot+0x02
riot_ddrb    = riot+0x03

;6522 VIA (U4)
via = 0x8000
via_portb    = via+0x00     ;Input/Ouput Register B
via_ddrb     = via+0x02     ;Data Direction Register B
via_ddra     = via+0x03     ;Data Direction Register A
via_t1cl     = via+0x04     ;read:  T1 counter, low-order
                            ;write: T1 latches, low-order
via_t1ch     = via+0x05     ;T1 counter, high-order
via_t2cl     = via+0x08     ;read:  T2 counter, low-order
                            ;write: T2 latches, low-order
via_t2ch     = via+0x09     ;T2 counter, high-order
via_acr      = via+0x0B     ;Auxiliary Control Register
via_pcr      = via+0x0C     ;Peripheral Control Register
via_ifr      = via+0x0D     ;Interrupt Flag Register
via_ier      = via+0x0E     ;Interrupt Enable Register
via_porta_nh = via+0x0F     ;Input/Output Register A (No Handshaking)

;6850 ACIA (U5)
acia = 0xa000
acia_cr      = acia+0x00    ;Control Register (on write)
acia_sr      = acia+0x00    ;Status Register (on read)
acia_tdr     = acia+0x01    ;Transmit Data Register (on write)
acia_rdr     = acia+0x01    ;Receive Data Register (on read)

    .org 0xf800

messages:
    .ascii "OK"
    .byte 0x8d
    .ascii "CMD ERR"
    .byte 0x8d
    .ascii "I1.6"
    .byte 0x8d
    .ascii "ATT ERR"
    .byte 0x8d

LF818:  ldx     #0x00
        jsr     LF85F
LF81D:  dex
        beq     LF84D
        lda     via_porta_nh
        and     #0x41
        cmp     #0x41
        beq     LF81D
        lda     0x02
        eor     #0xFF
        sta     riot_portb
LF830:  bit     via_porta_nh
        bvc     LF830
        jsr     LF86C
        ldx     #0xFF
        stx     via_t2ch
LF83D:  lda     via_porta_nh
        lsr     a
        bcs     LF852
        lda     via_ifr
        and     #0x20
        beq     LF83D
        lda     #0x01
        .byte   0x2C
LF84D:  lda     #0x80
        jsr     LF8F2
LF852:  jsr     LF85F
        stx     riot_portb
        rts

LF859:  jsr     LF8AC
LF85C:  lda     #0x04
        .byte   0x2C
LF85F:  lda     #0x20
        .byte   0x2C
LF862:  lda     #0x02
        ora     via_porta_nh
        bne     LF877
        lda     #0xFB
        .byte   0x2C
LF86C:  lda     #0xDF
        .byte   0x2C
LF86F:  lda     #0xEF
        .byte   0x2C
LF872:  lda     #0xFD
LF874:  and     via_porta_nh
LF877:  sta     via_porta_nh
        rts

LF87B:  lda     #0x00
        sta     0x01
        lda     0x1D
        beq     LF895
        ldy     0x10
        lda     messages,y
        bpl     LF88E
        ldx     #0x40
        stx     0x01
LF88E:  and     #0x7F
        sta     0x07
        inc     0x10
        rts

LF895:  jsr     LF86F
        jsr     LF862
        lda     #0xFF
        sta     via_t2ch
LF8A0:  lda     via_ifr
        and     #0x20
        beq     LF8B4
        lda     #0x02
        jsr     LF8F2
LF8AC:  lda     #0xED
        jsr     LF874
        lda     #0x0D
        rts

LF8B4:  bit     via_porta_nh
        bmi     LF8A0
        jsr     LF872
        bit     via_portb
        bvs     LF8C6
        lda     #0x40
        jsr     LF8F2
LF8C6:  lda     riot_porta
        eor     #0xFF
        pha
        sta     0x07
        sta     0x04
        lda     #0x01
        sta     0x0B
        lda     0x01
        sta     0x03
        jsr     LFCA8
        lda     via_porta_nh
        ora     #0x10
        sta     via_porta_nh
LF8E3:  bit     via_porta_nh
        bpl     LF8E3
        lda     via_porta_nh
        and     #0xEF
        sta     via_porta_nh
        pla
        rts

LF8F2:  ora     0x01
        sta     0x01
        rts

reset:  sei
        cld
        lda     #0x00
        tax
LF8FC:  pha
        dex
        bne     LF8FC
        stx     riot_ddra
        stx     via_t2cl
        lda     #0xC0
        sta     via_acr
        lda     #0x18
        sta     via_t1cl
        stx     via_t1ch
        lda     #0x8A
        sta     via_ddrb
        lda     #0x36
        sta     via_ddra
        lda     #0x03
        sta     acia_cr
        lda     #0x51
        sta     acia_cr
        lda     #0x0B
        sta     0x40
        lda     #0x04
        sta     0x0E
        dex
        txs
        stx     via_ifr
        stx     riot_ddrb
        stx     riot_porta
        stx     riot_portb
        stx     via_porta_nh
        stx     via_portb
        ldy     #0x1E
LF945:  stx     0x21,y
        dey
        bpl     LF945
        lda     #0xEF
        sta     via_pcr
        lda     #0x7F
        sta     via_ier
        lda     #0x90
        sta     via_ier
        lda     #0x0B
        sta     0x10
        cli
        ldx     #0x28
LF960:  jsr     LF969
        dex
        bne     LF960
        jmp     LFAE3

LF969:  lda     #0xFF
        sta     via_t2ch
LF96E:  lda     via_ifr
        and     #0x20
        beq     LF96E
        lda     via_portb
        eor     #0x02
        sta     via_portb
        rts

irq_or_nmi:
        sta     0x0F
        lda     #0x10
        sta     via_ifr
        lda     via_portb
        and     #0x04
        bne     LF995
        lda     #0xCD
        sta     via_pcr
        lda     #0xFF
        sta     0x15
LF995:  lda     0x0F
        rti

LF998:  jsr     LFCD2
        lda     0x01
        and     #0x40
        beq     LF9A7
        jsr     LFD06
        jsr     LFCF9
LF9A7:  lda     0x01
        and     #0xBF
        beq     LF9B4
        lda     #0x00
        sta     0x0B
        jmp     LFCB0

LF9B4:  jsr     LFCC8
        jsr     LFD06
        lda     #0x08
        sta     0x06
LF9BE:  lda     via_portb
        tay
        eor     via_portb
        and     #0x20
        bne     LF9BE
        tya
        and     #0x20
        beq     LF9F9
        jsr     LFCA8
        ror     0x07
        lda     #0x6F
        ror     a
        ror     a
        ror     a
        sta     via_pcr
        ldx     #0x0B
LF9DD:  dex
        bne     LF9DD
        jsr     LFCD2
        ldx     #0x0A
LF9E5:  dex
        bne     LF9E5
        lda     #0xED
        sta     via_pcr
        dec     0x06
        bne     LF9BE
        jsr     LFCF9
        lda     #0x00
        sta     0x0B
        rts

LF9F9:  lda     #0x03
        jsr     LFCF4
        jsr     LFA04
        jmp     LFCDC

LFA04:  ldx     #0x0A
LFA06:  dex
        bne     LFA06
        rts

LFA0A:  lda     via_porta_nh
        ldy     0x09
        cpy     #0x5F
        bne     LFA15
        ora     #0x12
LFA15:  and     #0xFB
        sta     via_porta_nh
        lda     via_portb
        ora     #0x08
        sta     via_portb
        jsr     LFA6D
        lda     0x23
        bne     LFA2B
        sta     0x01
LFA2B:  rts

LFA2C:  lda     0x09
        sta     0x02
        lda     0x23
        bpl     LFA3F
        lda     0x1D
        beq     LFA3C
        jsr     LFDE5
        rts

LFA3C:  jmp     LFDA3

LFA3F:  lda     via_portb
        bit     0x16
        bvc     LFA49
        and     #0xF7
        .byte   0x2C
LFA49:  ora     #0x08
        sta     via_portb
        lda     0x1E
        beq     LFA55
        jsr     LFE69
LFA55:  jsr     LF818
        lda     0x23
        bne     LFA63
        ldx     0x01
        bne     LFA64
        inx
        stx     0x23
LFA63:  rts

LFA64:  ldx     #0xFF
        stx     0x23
        inx
        stx     0x01
        beq     LFA2C
LFA6D:  lda     0x09
        sta     0x02
        jsr     LF818
        rts

LFA75:  jsr     LFCE2
        bcc     LFA75
        jsr     LFCD5
LFA7D:  lda     via_portb
        and     #0x20
        beq     LFA7D
        lda     #0x01
        sta     via_t2ch
LFA89:  lda     via_portb
        and     #0x10
        beq     LFAAE
        lda     via_ifr
        and     #0x20
        beq     LFA89
        jsr     LFCCB
        ldx     #0x0A
LFA9C:  dex
        bne     LFA9C
        jsr     LFCD5
        lda     #0x40
        jsr     LFCF4
LFAA7:  lda     via_portb
        and     #0x10
        bne     LFAA7
LFAAE:  ldy     #0x08
LFAB0:  lda     via_portb
        and     #0x10
        beq     LFAB0
        lda     via_portb
        rol     a
        rol     a
        rol     a
        ror     0x09
LFABF:  lda     via_portb
        and     #0x10
        bne     LFABF
        dey
        bne     LFAB0
        rts

LFACA:  sei
        lda     via_portb
        and     #0x04
        bne     LFAE3
        lda     0x15
        beq     LFAD8
        bne     LFAE3
LFAD8:  cli
        jsr     LFCDC
LFADC:  lda     via_portb
        and     #0x04
        beq     LFADC
LFAE3:  sei
        ldx     #0x00
        txs
        cli
        lda     via_portb
        and     #0x04
        bne     LFAE3
LFAEF:  lda     #0x00
        sta     0x15
        lda     #0xCD
        sta     via_pcr
        lda     #0xFF
        sta     0x19
        jsr     LFCD2
        jsr     LFA75
        jsr     LFCC8
        lda     #0x02
        sta     via_t2cl
        sta     via_t2ch
        lda     0x09
        cmp     #0x3F
        beq     LFB89
        cmp     #0x5F
        beq     LFB89
        and     #0xF0
        cmp     #0xE0
        beq     LFB50
        cmp     #0xF0
        beq     LFB5C
        and     #0x60
        cmp     #0x20
        beq     LFB3C
        cmp     #0x40
        beq     LFB46
        jsr     LFD16
        cmp     #0x1F
        bne     LFB39
        ldx     0x23
        bne     LFB39
        dex
        stx     0x1D
LFB39:  jmp     LFBC7

LFB3C:  lda     #0xFF
        sta     0x18
        lda     #0x00
        sta     0x17
        beq     LFB68
LFB46:  lda     #0xFF
        sta     0x17
        lda     #0x00
        sta     0x18
        beq     LFB68
LFB50:  jsr     LFD19
        jsr     LFF5D
        jsr     LFF15
        jmp     LFB89

LFB5C:  jsr     LFD19
        jsr     LFF5D
        jsr     LFF15
        jmp     LFBC7

LFB68:  ldx     #0x00
        stx     0x01
        inx
        stx     0x23
        lda     via_porta_nh
        ora     #0x12
        sta     via_porta_nh
        lda     #0x80
        sta     0x0D
        lda     0x09
        and     #0x1F
        sta     0x0C
        eor     0x0E
        bne     LFBA4
        sta     0x23
        beq     LFBA4
LFB89:  lda     0x01
        and     #0xBF
        bne     LFB92
        jsr     LFCCB
LFB92:  lda     #0x00
        sta     0x17
        sta     0x18
        jsr     LFA0A
        jsr     LF85C
        jsr     LF969
        jmp     LFACA

LFBA4:  lda     0x23
        beq     LFBC7
LFBA8:  jsr     LFCE2
        lsr     a
        bcc     LFBB7
        lda     via_ifr
        and     #0x20
        beq     LFBA8
        bne     LFBC7
LFBB7:  jsr     LFCE2
        lsr     a
        bcs     LFBC7
        lda     via_ifr
        and     #0x20
        beq     LFBB7
        jmp     LFAD8

LFBC7:  jsr     LFCCB
        jsr     LFA0A
        lda     0x17
        beq     LFBDE
        jsr     LF969
        lda     via_portb
        and     #0x04
        beq     LFBDE
        jmp     LFC53

LFBDE:  sec
        ror     0x14
        jsr     LFCD2
LFBE4:  lda     via_portb
        tax
        and     #0x04
        bne     LFBF4
        txa
        and     #0x10
        beq     LFBE4
        jmp     LFAEF

LFBF4:  jsr     LF85C
        lda     #0x00
        sta     0x19
LFBFB:  lda     via_portb
        tax
        and     #0x04
        bne     LFC06
        jmp     LFAE3

LFC06:  txa
        and     #0x10
        beq     LFBFB
        lda     0x17
        bne     LFC53
        lda     0x18
        bne     LFC16
        jmp     reset

LFC16:  jsr     LFCD5
        jsr     LFA75
        lda     0x01
        and     #0xBF
        bne     LFC3C
        lda     0x16
        and     #0xBF
        bne     LFC3C
        jsr     LFCCB
        jsr     LFCC8
        jsr     LFA2C
        jsr     LFCD2
LFC34:  lda     via_portb
        tax
        and     #0x04
        bne     LFC4C
LFC3C:  lda     0x1D
        beq     LFC43
        jsr     LFE33
LFC43:  ldx     #0x00
        stx     0x1E
        stx     0x1A
        jmp     LFAE3

LFC4C:  txa
        and     #0x10
        beq     LFC34
        bne     LFC16
LFC53:  jsr     LFF6E
        bcs     LFC5B
        lda     #0x01
        .byte   0x2C
LFC5B:  lda     #0x00
        sta     0x0B
        lda     0x1D
        bne     LFC66
        jsr     LF859
LFC66:  jsr     LFA04
        jsr     LFCC8
        lda     0x0B
        beq     LFC7E
        lda     0x04
        sta     0x07
        lda     0x03
        sta     0x01
        and     #0xBF
        beq     LFC85
        bne     LFCA2
LFC7E:  lda     0x01
        bne     LFCA2
LFC82:  jsr     LF87B
LFC85:  jsr     LFCA8
        jsr     LFCDC
LFC8B:  jsr     LFCA8
        lda     via_portb
        and     #0x20
        beq     LFC8B
        jsr     LFCA8
        jsr     LF998
        lda     0x01
        beq     LFC82
        jsr     LFCD2
LFCA2:  lda     #0x0D
        sta     0x07
        bne     LFC85
LFCA8:  lda     via_portb
        and     #0x04
        beq     LFCB0
        rts

LFCB0:  lda     0x1D
        beq     LFCBA
        jsr     LFE59
        jmp     LFCBD

LFCBA:  jsr     LFF7C
LFCBD:  lda     #0x00
        sta     0x1B
        sta     0x1A
        sta     0x01
        jmp     LFAE3

LFCC8:  lda     #0xFD
        .byte   0x2C
LFCCB:  lda     #0xDF
        and     via_pcr
        bne     LFCDE
LFCD2:  lda     #0x02
        .byte   0x2C
LFCD5:  lda     #0x20
        ora     via_pcr
        bne     LFCDE
LFCDC:  lda     #0xEF
LFCDE:  sta     via_pcr
        rts

LFCE2:  lda     via_portb
        tay
        eor     via_portb
        and     #0x10
        bne     LFCE2
        tya
        lsr     a
        lsr     a
        lsr     a
        lsr     a
        lsr     a
        rts

LFCF4:  ora     0x16
        sta     0x16
        rts

LFCF9:  sei
LFCFA:  jsr     LFCA8
        lda     via_portb
        and     #0x20
        bne     LFCFA
        beq     LFD11
LFD06:  sei
LFD07:  jsr     LFCA8
        lda     via_portb
        and     #0x20
        beq     LFD07
LFD11:  jsr     LFCA8
        cli
        rts

LFD16:  lda     #0x1F
        .byte   0x2C
LFD19:  lda     #0x0F
        and     0x09
        sta     0x0D
        cmp     #0x0F
        bne     LFD26
        ldx     #0xFF
        .byte   0x2C
LFD26:  ldx     #0x00
        stx     0x1E
        rts

LFD2B:
    .byte 0x6F, 0x9F, 0x1A, 0xE6, 0xCE, 0x66, 0x32, 0x18
    .byte 0x0F, 0x0B, 0x07, 0x05, 0x01

LFD38:
    .byte 0x02, 0x01, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00
    .byte 0x00, 0x00, 0x00, 0x00, 0x00

LFD45:  cpx     #0x0D
        bne     LFD51
        lda     0x40
        ora     #0x08
        and     #0xFB
        bne     LFD70
LFD51:  bcs     LFD60
        lda     LFD2B,x
        sta     via_t1cl
        lda     LFD38,x
        sta     via_t1ch
        rts

LFD60:  txa
        clc
        ror     a
        tax
        lda     LFD86,x
        bcs     LFD6E
        eor     #0xFF
        and     0x40
        .byte   0x2C
LFD6E:  ora     0x40
LFD70:  sta     0x40
        and     #0x0F
        tax
        lda     LFD93,x
        bpl     LFD7F
        lda     #0x10
        sta     0x10
        rts

LFD7F:  and     #0x5F
        bit     0x40
        bpl     LFD87
        .byte   0x09
LFD86:  .byte   0x20
LFD87:  ora     #0x40
        sta     acia_cr
        rts

        .byte   0x0C
        .byte   0x02
        ora     (0x40,x)
        .byte   0x80
        .byte   0x20
LFD93:  ora     (0x09,x)
        .byte   0x80
        ora     0x8080,y
        .byte   0x80
        .byte   0x80
        .byte   0x80
        .byte   0x80
        ora     (0x15),y
        ora     0x0D
        .byte   0x80
        .byte   0x1D
LFDA3:  lda     acia_sr
        and     #0x02
        .byte   0xF0
LFDA9:  sbc     0x02A5,y
        bit     0x40
        bvc     LFDC6
        cmp     #0x41
        bcc     LFDC6
        cmp     #0x5B
        bcs     LFDBC
        ora     #0x20
        bne     LFDC6
LFDBC:  cmp     #0xC1
        bcc     LFDC6
        cmp     #0xDB
        bcs     LFDC6
        and     #0x7F
LFDC6:  sta     acia_tdr
        ldx     #0xFF
        cmp     #0x0D
        bne     LFDE4
        lda     0x40
        and     #0x20
        beq     LFDE4
        ldy     #0x04
LFDD7:  stx     via_t2ch
LFDDA:  lda     via_ifr
        and     #0x20
        beq     LFDDA
        dey
        bpl     LFDD7
LFDE4:  rts

LFDE5:  lda     0x1A
        bmi     LFE26
        ldx     0x02
        cpx     #0x0D
        beq     LFE0C
        and     #0x01
        bne     LFDF6
        txa
        lsr     a
        .byte   0x2C
LFDF6:  txa
        asl     a
        eor     0x1B
        clc
        adc     #0x05
        sta     0x1B
        inc     0x1A
        ldx     #0x05
        cpx     0x1A
        beq     LFE0D
        inx
        cpx     0x1A
        beq     LFE1C
LFE0C:  rts

LFE0D:  lda     #0x45
        cmp     0x1B
        bne     LFE0C
        lda     #0x0C
LFE15:  sta     0x12
        lda     #0xFD
        sta     0x1A
        rts

LFE1C:  lda     #0xF2
        cmp     0x1B
        bne     LFE0C
        lda     #0x0E
        bne     LFE15
LFE26:  tay
        iny
        beq     LFE32
        sty     0x1A
        iny
        iny
        lda     0x02
        sta     (0x12),y
LFE32:  rts

LFE33:  lda     0x1A
        bmi     LFE49
        lda     0x1B
        ldx     #0x1A
LFE3B:  dex
        bmi     LFE5C
        cmp     LFF1F,x
        bne     LFE3B
        jsr     LFE59
        jmp     LFD45

LFE49:  lda     0x1B
        cmp     #0x45
        bne     LFE55
        jsr     LFF5D
        jmp     LFE59

LFE55:  cmp     #0xF2
        bne     LFE5C
LFE59:  lda     #0x00
        .byte   0x2C
LFE5C:  lda     #0x03
        sta     0x10
        lda     #0x00
        sta     0x1A
        sta     0x1B
        sta     0x1D
        rts

LFE69:  ldx     0x1A
        bpl     LFE6F
LFE6D:  rts

LFE6E:  inx
LFE6F:  lda     LFF39,x
        bpl     LFE6D
        tay
        iny
        beq     LFEBB
        iny
        beq     LFEA8
        iny
        beq     LFE90
        lda     #0x20
        cmp     0x02
        beq     LFE6D
LFE84:  jsr     LFE6E
        beq     LFEB6
        cmp     0x02
        beq     LFE9F
        inx
        bne     LFE84
LFE90:  jsr     LFE6E
        bne     LFE96
        rts

LFE96:  cmp     0x02
        beq     LFE9F
        inx
        bne     LFE90
        beq     LFEB6
LFE9F:  inx
        lda     0xFF39,x ;todo label
        bmi     LFEB8
        sta     0x1A
        rts

LFEA8:  lda     #0x1F
        cmp     0x02
        bcc     LFEB6
        lda     0x02
        jsr     LFEE9
        jsr     LFEFD
LFEB6:  ldx     #0xFF
LFEB8:  stx     0x1A
        rts

LFEBB:  lda     0x02
        ldx     0x00
        bmi     LFEE8
        beq     LFEDD
        jsr     LFEF1
        bcs     LFED2
        ldx     #0xFF
        stx     0x00
        sec
        sbc     #0x26
        jmp     LFEE9

LFED2:  lda     #0xFE
        sta     0x00
        lda     0x1F
        sbc     #0x30
        jmp     LFEE9

LFEDD:  jsr     LFEF1
        bcs     LFEE8
        sta     0x1F
        lda     #0x01
        sta     0x00
LFEE8:  rts

LFEE9:  sta     0x0D
        jsr     LFF5D
        jmp     LFEB6

LFEF1:  cmp     #0x30
        bcc     LFEFB
        cmp     #0x3A
        bcs     LFEFB
        clc
        rts

LFEFB:  sec
        rts

LFEFD:  jsr     LFF0E
        .byte   0x90
LFF01:  .byte   0x0B
        txa
        bmi     LFF57
        lda     0x0C
        sta     0x24,x
        lda     0x0D
        sta     0x23,x
LFF0D:  rts

LFF0E:  ldx     #0x08
        lda     #0x24
        jmp     LFF9E

LFF15:  jsr     LFF0E
        bcs     LFF1E
        ldx     #0xFF
        stx     0x23,y
LFF1E:  rts

LFF1F:
  .byte 0x5C, 0x4E, 0x09, 0x6B, 0x07, 0x3D, 0x33, 0x15  ; \N.k.=3.
  .byte 0x22, 0x2A, 0x27, 0x45, 0xF2, 0xC5, 0x9E, 0xCD  ; "*'E....
  .byte 0xE6, 0xEB, 0x51, 0x4F, 0x37, 0xEF, 0x85, 0x0D  ; ..QO7...
  .byte 0x62, 0x6E                                      ; bn
LFF39:
  .byte 0xFC, 0x42, 0x08, 0x50, 0xFE, 0x55              ; .B.P.U
  .byte 0x0C, 0x00, 0xFD, 0x2D, 0x16, 0x00, 0xFC, 0x31  ; ...-...1
  .byte 0xFF, 0x32, 0xFF, 0x41, 0xFF, 0x42, 0xFF, 0x00  ; .2.A.B..
  .byte 0xFC, 0x52, 0xFF, 0x50, 0xFF, 0x57, 0xFF, 0x00  ; .R.P.W..

LFF57:  jsr     LF969
        jmp     LFF57

LFF5D:  jsr     LFF67
        bcs     LFF66
        ldx     #0xFF
        stx     0x2B,y
LFF66:  rts

LFF67:  lda     #0x2C
        ldx     #0x0A
        jmp     LFF9E

LFF6E:  jsr     LFF67
        bcs     LFF7B
        ldx     0x36,y
        stx     0x03
        ldx     0x35,y
        stx     0x04
LFF7B:  rts

LFF7C:  lda     0x0B
        beq     LFF5D
        jsr     LFF67
        bcc     LFF93
        txa
        bmi     LFF57
        lda     0x0C
        sta     0x2C,x
        lda     0x0D
        sta     0x2B,x
        jmp     LFF95

LFF93:  tya
        tax
LFF95:  lda     0x01
        sta     0x36,x
        lda     0x04
        sta     0x35,x
        rts

LFF9E:  sta     0x12
        stx     0x1C
        ldx     #0xFF
        ldy     #0xFF
LFFA6:  iny
        cpy     0x1C
        beq     LFFC1
        lda     (0x12),y
        iny
        cmp     #0xFF
        bne     LFFB6
        tya
        tax
        bne     LFFA6
LFFB6:  cmp     0x0D
        bne     LFFA6
        lda     (0x12),y
        cmp     0x0C
        bne     LFFA6
        clc
LFFC1:  rts

        .byte   0xFF
        brk
        ora     (0xFF,x)
        ora     LFF01
        ora     LFF01
        ora     0x0200
        .byte   0xFF
        brk
        ora     (0xFF,x)
        ora     LFF01
        ora     LFF01
        ora     0x0200
        .byte   0xFF
        brk
        ora     (0xFF,x)
        ora     LFF01
        ora     LFF01
        ora     0x0200
        .byte   0xFF
        brk
        ora     (0xFF,x)
        ora     LFF01
        ora     LFF01
        ora     0x0200
        .byte   0xFF, 0x00, 0x01, 0xff

vectors:
    .word irq_or_nmi        ;nmi
    .word reset             ;reset
    .word irq_or_nmi        ;irq

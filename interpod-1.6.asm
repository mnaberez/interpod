;Interpod 1.6
;Reverse-engineered source code
;Assembles with AS6500 (part of Alan R. Baldwin's ASXXXX cross-assemblers package)
;
;The Interpod (Oxford Computer Systems) lets a VIC-20 or C64 use IEEE-488
;peripherals and one RS-232 device.  It sits on the IEC serial bus like any
;other serial peripheral, so no software is needed in the computer.
;
;On the IEC bus the Interpod is a device.  Its IEC code follows the serial
;bus routines of the 1541 DOS (ATNIRQ, ATNSRV, ACPTR, TALK, LISTEN).  On the
;IEEE-488 bus the Interpod is the controller.  Its IEEE-488 code follows the
;PET KERNAL (LIST1, ISOUR, SCATN, TKATN, ACPTR) and even uses the same bit
;assignments on its VIA port as the PET does.
;
;Summary of operation:
;
; - Every command byte the computer sends under ATN (LISTEN, TALK, SECOND,
;   OPEN, CLOSE, UNLISTEN, UNTALK) is received from IEC and repeated on
;   IEEE-488 with IEEE-488 ATN asserted.  Data bytes are then copied one at
;   a time in the direction set by LISTEN or TALK.  EOI is carried across in
;   both directions.
;
; - After a LISTEN or TALK, the Interpod watches the IEC DATA line for about
;   half a millisecond before it acknowledges.  If a serial device holds
;   DATA low for that whole time, that device owns the address and the
;   Interpod stays out of the way until ATN is released.  This is how serial
;   and IEEE-488 devices can share the bus.
;
; - IEEE-488 errors are passed to the computer by withholding the IEC
;   handshake, which makes the KERNAL set its own error bits in ST.
;
; - One device number (default 4, see own_dev) belongs to the Interpod.  Data
;   sent to it goes to an IEEE-488 device with that number if one accepts
;   it, otherwise to the RS-232 port.  Secondary address 31 on that device
;   number is the Interpod's command channel (see cmd_hashes for commands).
;
; - When the Interpod is the IEC talker it reads each byte ahead from the
;   IEEE-488 device, before the computer asks for it.  If the computer
;   stops reading (UNTALK), the read-ahead byte is saved in a read-ahead
;   buffer for that device and secondary address, and is sent first the
;   next time they are told to TALK.
;
; - Data sent to secondary address 15 of an IEEE-488 device is watched for
;   CBM DOS commands that reposition a channel, so that the read-ahead
;   byte for that channel can be discarded.
;
;Hardware:
;
;  6502 CPU, about 1 MHz (the baud rate table only makes sense at 1 MHz)
;  6532 RIOT: 128 bytes of RAM and the IEEE-488 data lines
;  6522 VIA:  IEEE-488 control lines, IEC lines, LED, baud rate clock
;  6850 ACIA: RS-232 transmitter
;  2716 EPROM (2K)
;
;  The RIOT's 128 bytes are the only RAM.  The address decoding ignores
;  A7-A9, so the same 128 bytes are both the zero page and the stack page.
;  The variables are at the bottom and the stack grows down from 0x7f.
;
;  All bus lines are active low.  The bus drivers do not invert, so a 0 in a
;  port bit pulls the line low (true) and a 1 releases it.  The IEEE-488
;  data lines carry inverted data, so data is complemented in software.
;
;  The pin assignments below were worked out from this code and agree with
;  the Interpod emulation in MAME (src/devices/bus/cbmiec/interpod.cpp).
;
;Things in this version that look unfinished are marked NOTE where they
;occur:
;
; - iec_status is never cleared.
; - blk_chan_state is never set back to 0, and the stack overlaps it.
; - rel_table is kept up to date but never used for anything.
; - mem_0014 and mem_0019 are written but never read.
; - The ACIA is set up for 2 stop bits at reset but the flags say 1.
; - sub_f818_ieee_isour leaves the data lines low if no device is present.

;RAM
    blk_chan_state = 0x00   ;State of the channel number parser for block commands:
                            ;  0x00 = looking for the first digit
                            ;  0x01 = first digit is in blk_first_digit
                            ;  bit 7 set = finished
                            ;  NOTE: Nothing in this ROM sets this back to 0 after reset.
                            ;  It is also the first byte used by the stack after the
                            ;  stack pointer is set to 0 at lab_fae3_idle.
    ieee_status = 0x01      ;IEEE-488 status, same bits as the PET's ST (see st_ below)
    ieee_byte = 0x02        ;Byte to send to IEEE-488, RS-232, or the command channel
    ra_status = 0x03        ;IEEE-488 status that goes with ra_byte
    ra_byte = 0x04          ;Read-ahead byte: read from IEEE-488 but not yet sent to IEC
    iec_count = 0x06        ;Count of bits left to send to IEC
    iec_byte_out = 0x07     ;Byte to send to IEC (bits are shifted out)
    iec_byte_in = 0x09      ;Byte received from IEC (bits are shifted in)
    ra_valid = 0x0b         ;1 = ra_byte and ra_status are valid, 0 = not
    cur_pa = 0x0c           ;Primary address (device number) of the last LISTEN or TALK
    cur_sa = 0x0d           ;Secondary address that followed it, 0x80 = none
    own_dev = 0x0e          ;Device number of the RS-232 port and command channel
    irq_save_a = 0x0f       ;Saves A during the interrupt handler
    msg_index = 0x10        ;Offset into messages of the next character to send
    tab_ptr = 0x12          ;Pointer (2 bytes) used for table searches and for storing
                            ;  command parameters.  High byte is always 0.
    mem_0014 = 0x14         ;Bit 7 is set after each forwarded command byte.  Never read.
    atn_pending = 0x15      ;0xff = the interrupt handler saw ATN asserted
    iec_status = 0x16       ;IEC status: st_eoi = talker signalled EOI,
                            ;            st_frame = DATA was low when we wanted to send a bit
                            ;  NOTE: Nothing in this ROM clears this after reset.
    talk_active = 0x17      ;0xff = last primary address was a TALK
    listen_active = 0x18    ;0xff = last primary address was a LISTEN
    mem_0019 = 0x19         ;0xff while receiving a command byte, 0 after ATN.  Never read.
    parse_state = 0x1a      ;Shared by the two parsers.
                            ;  Command channel: count of characters hashed (0-6), then
                            ;    0xfd = next byte is the first parameter
                            ;    0xfe = next byte is the second parameter
                            ;    0xff = ignore the rest
                            ;  DOS command watcher: offset into dos_patterns, 0xff = done
    cmd_hash = 0x1b         ;Hash of the command channel characters so far
    tab_len = 0x1c          ;Length in bytes of the table being searched
    own_chan = 0x1d         ;0xff = the Interpod command channel is addressed
    dos_cmd_chan = 0x1e     ;0xff = the secondary address is 15 (DOS command channel)
    blk_first_digit = 0x1f  ;First digit of a channel number in a block command
    mem_0021 = 0x21         ;First of the 31 bytes (0x21-0x3f) set to 0xff at reset.
                            ;  0x21 and 0x22 are not used.
    dev_route = 0x23        ;Where the current device's data goes:
                            ;  0x01 = IEEE-488
                            ;  0x00 = the address is own_dev: try IEEE-488 first
                            ;  0xff = the address is own_dev and no IEEE-488 device
                            ;         accepted data: RS-232 port or command channel
    rel_table = 0x24        ;Channels that were sent a "P" (position) command.
                            ;  4 entries of 2 bytes: secondary address, primary address.
                            ;  First byte 0xff = entry is free.
                            ;  NOTE: Entries are added and removed but never looked up
                            ;  for any other purpose in this ROM.
    rabuf_chan = 0x2c       ;Read-ahead buffers: which channel each one belongs to.
                            ;  5 entries of 2 bytes: secondary address, primary address.
                            ;  First byte 0xff = this read-ahead buffer is free.
                            ;  One is claimed when ATN stops a TALK with a read-ahead
                            ;  byte unsent.  It is freed when a later TALK is stopped
                            ;  with no read-ahead byte unsent, or the byte is discarded.
    rabuf_data = 0x36       ;Read-ahead buffers: the read-ahead byte and its status.
                            ;  5 entries of 2 bytes: byte, status.
    acia_flags = 0x40       ;RS-232 options (see af_ below)

    rel_table_len = 8       ;Length of rel_table in bytes
    rabuf_chan_len = 10     ;Length of rabuf_chan in bytes

;6532 RIOT (U3)
    riot = 0x0400
    riot_porta = riot+0x00  ;Port A: IEEE-488 data in (DIO1-8), inverted
    riot_ddra = riot+0x01   ;Data Direction Register A
    riot_portb = riot+0x02  ;Port B: IEEE-488 data out (DIO1-8), inverted
    riot_ddrb = riot+0x03   ;Data Direction Register B

;6522 VIA (U4)
    via = 0x8000
    via_portb = via+0x00    ;Input/Output Register B
    via_ddrb = via+0x02     ;Data Direction Register B
    via_ddra = via+0x03     ;Data Direction Register A
    via_t1cl = via+0x04     ;T1 latch, low-order (on write)
    via_t1ch = via+0x05     ;T1 counter, high-order
    via_t2cl = via+0x08     ;T2 latch, low-order (on write)
    via_t2ch = via+0x09     ;T2 counter, high-order.  Writing starts T2.
    via_acr = via+0x0b      ;Auxiliary Control Register
    via_pcr = via+0x0c      ;Peripheral Control Register
    via_ifr = via+0x0d      ;Interrupt Flag Register
    via_ier = via+0x0e      ;Interrupt Enable Register
    via_porta_nh = via+0x0f ;Input/Output Register A (No Handshaking)

;6850 ACIA (U5)
    acia = 0xa000
    acia_cr = acia+0x00     ;Control Register (on write)
    acia_sr = acia+0x00     ;Status Register (on read)
    acia_tdr = acia+0x01    ;Transmit Data Register (on write)
    acia_rdr = acia+0x01    ;Receive Data Register (on read).  Not used.

;VIA Port A: IEEE-488 control lines
;The bits that the PET also has on its VIA (NDAC in, NRFD out, ATN out,
;NRFD in, DAV in) are in the same positions here as on the PET's port B.
    via_pa7_ieee_dav_in = 0x80      ;DAV in
    via_pa6_ieee_nrfd_in = 0x40     ;NRFD in
    via_pa5_ieee_dav_out = 0x20     ;DAV out
    via_pa4_ieee_ndac_out = 0x10    ;NDAC out
    via_pa3_ieee_atn_in = 0x08      ;ATN in.  Not used.
    via_pa2_ieee_atn_out = 0x04     ;ATN out
    via_pa1_ieee_nrfd_out = 0x02    ;NRFD out
    via_pa0_ieee_ndac_in = 0x01     ;NDAC in

;VIA Port B: IEC inputs, IEEE-488 EOI, LED, baud rate clock
    via_pb7_txclk_out = 0x80        ;T1 square wave out to ACIA transmit clock
    via_pb6_ieee_eoi_in = 0x40      ;IEEE-488 EOI in
    via_pb5_iec_data_in = 0x20      ;IEC DATA in
    via_pb4_iec_clk_in = 0x10       ;IEC CLK in
    via_pb3_ieee_eoi_out = 0x08     ;IEEE-488 EOI out
    via_pb2_iec_atn_in = 0x04       ;IEC ATN in (also on CB1, which interrupts)
    via_pb1_led_out = 0x02          ;LED
                                    ;PB0 is an input that is not used

;VIA CA2 and CB2: IEC outputs
;CA2 drives IEC CLK and CB2 drives IEC DATA.  Both are set to manual output
;mode in the PCR, so the lines are changed by writing the PCR.
    pcr_ca2_clk_hi = 0b00000010     ;PCR bit 1: 1=release IEC CLK, 0=hold it low
    pcr_cb2_data_hi = 0b00100000    ;PCR bit 5: 1=release IEC DATA, 0=hold it low
    pcr_released = 0b11101111       ;CLK released, DATA released
    pcr_clk_lo = 0b11101101         ;CLK low, DATA released
    pcr_both_lo = 0b11001101        ;CLK low, DATA low
                                    ;In all three: CB1 interrupts on a negative edge

;VIA Interrupt Flag Register
    via_ifr_t2 = 0x20       ;T2 timed out
    via_ifr_cb1 = 0x10      ;CB1 active edge (IEC ATN asserted)

;ACIA
    acia_sr_tdre = 0x02     ;Status: Transmit Data Register Empty

;RS-232 options in acia_flags
    af_one_stop = 0x01      ;1=one stop bit, 0=two
    af_eight_bits = 0x02    ;1=eight data bits, 0=seven
    af_parity_lo = 0x04     ;\ Parity: both bits clear=even, both set=odd,
    af_parity_hi = 0x08     ;/         high set and low clear=none
    af_parity = af_parity_hi|af_parity_lo
    af_crdelay = 0x20       ;1=pause after sending a carriage return
    af_convert = 0x40       ;1=swap upper and lower case letters
    af_break = 0x80         ;1=send break

;Status flags in ieee_status (same as the PET's ST) and iec_status
    st_ok = 0x00            ;OK (all bits off)
    st_write_timeout = 0x01 ;IEEE-488 timeout while sending
    st_read_timeout = 0x02  ;IEEE-488 timeout while receiving
    st_frame = 0x03         ;IEC only: DATA was low when we wanted to send a bit
    st_eoi = 0x40           ;EOI
    st_notpres = 0x80       ;IEEE-488 device not present
    st_errors = 0xbf        ;Mask for everything except st_eoi

;Bus commands (the same on IEC and IEEE-488)
    cmd_listen = 0x20       ;LISTEN (low 5 bits = primary address)
    cmd_unlisten = 0x3f     ;UNLISTEN
    cmd_talk = 0x40         ;TALK (low 5 bits = primary address)
    cmd_untalk = 0x5f       ;UNTALK
    cmd_second = 0x60       ;SECOND (low 5 bits = secondary address)
    cmd_close = 0xe0        ;CLOSE (low nib = secondary address)
    cmd_open = 0xf0         ;OPEN (low nib = secondary address)
    sa_dos_cmd = 15         ;Secondary address of the CBM DOS command channel
    sa_interpod = 31        ;Secondary address of the Interpod command channel
    sa_none = 0x80          ;Value of cur_sa when no secondary address was sent

;Values of parse_state
    ps_params = 0xfd        ;Command channel: the next two bytes are parameters
    ps_done = 0xff          ;Either parser: ignore the rest

;Hashes of the two command channel commands that take parameter bytes
    hash_clear = 0x45       ;Hash of "CLEAR"
    hash_change = 0xf2      ;Hash of "CHANGE"

;PETSCII characters
    cr = 0x0d               ;Carriage return
    space = 0x20            ;Space

;6502 Opcodes
    opc_bit = 0x2c          ;BIT absaddr

    .area CODE1 (ABS)
    .org 0xf800

;Messages that can be read from the Interpod command channel.
;Bit 7 is set on the last character of each message.
;msg_index holds the offset of the next character to send.
messages:
msg_ok:
    .ascii "OK"
    .byte cr|0x80
msg_cmd_err:
    .ascii "CMD ERR"
    .byte cr|0x80
msg_version:
    .ascii "I1.6"
    .byte cr|0x80
msg_att_err:
    .ascii "ATT ERR"
    .byte cr|0x80

;==================================================================================================
;IEEE-488 controller routines
;==================================================================================================

;Send the byte in ieee_byte to IEEE-488
;
;Like ISOUR in the PET KERNAL.  The caller sets the ATN and EOI lines first.
;
;Unlike the PET, which tests once, this polls up to 255 times (a few
;milliseconds) for a device to pull NRFD or NDAC low before giving up
;with st_notpres.  Sets st_write_timeout if the byte is not accepted
;within about 65 ms.
;
sub_f818_ieee_isour:
    ldx #0                                  ;X = counter for 255 tries
    jsr sub_f85f_ieee_dav_hi                ;Release DAV

lab_f81d_wait_dev:
    dex
    beq lab_f84d_not_present                ;Branch if no device responded in 255 tries
    lda via_porta_nh
    and #via_pa6_ieee_nrfd_in|via_pa0_ieee_ndac_in
    cmp #via_pa6_ieee_nrfd_in|via_pa0_ieee_ndac_in
    beq lab_f81d_wait_dev                   ;NRFD and NDAC both high means nobody is there

    lda ieee_byte
    eor #0xff                               ;Data lines are inverted
    sta riot_portb                          ;Put the data on the bus

lab_f830_wait_nrfd_hi:
    bit via_porta_nh
    bvc lab_f830_wait_nrfd_hi               ;Wait for NRFD high (ready for data)
                                            ;  There is no timeout on this wait.

    jsr sub_f86c_ieee_dav_lo                ;Assert DAV (data valid)

    ldx #0xff
    stx via_t2ch                            ;Start T2 for about 65 ms

lab_f83d_wait_ndac_hi:
    lda via_porta_nh
    lsr a                                   ;Shift NDAC in into carry
    bcs lab_f852_done                       ;Branch if NDAC high (data accepted)
    lda via_ifr
    and #via_ifr_t2
    beq lab_f83d_wait_ndac_hi               ;Keep waiting until T2 times out

    lda #st_write_timeout                   ;A = timeout while sending
    .byte opc_bit                           ;Skip next 2 bytes

lab_f84d_not_present:
    lda #st_notpres                         ;A = device not present
    jsr sub_f8f2_ieee_udst                  ;ieee_status = ieee_status | A

lab_f852_done:
    jsr sub_f85f_ieee_dav_hi                ;Release DAV
    stx riot_portb                          ;Release the data lines (X = 0xff)
                                            ;  NOTE: On the not-present path X is 0 here,
                                            ;  which leaves all eight data lines held low.
    rts

;Become a listener, then release ATN
;Like TKATN in the PET KERNAL.  Used after the secondary address for TALK.
sub_f859_ieee_tkatn:
    jsr sub_f8ac_ieee_nrfd_ndac_lo          ;NRFD low, NDAC low
    ;Fall through

;Release IEEE-488 ATN
;Like SCATN in the PET KERNAL.
sub_f85c_ieee_scatn:
    lda #via_pa2_ieee_atn_out
    .byte opc_bit                           ;Skip next 2 bytes

;Release IEEE-488 DAV
sub_f85f_ieee_dav_hi:
    lda #via_pa5_ieee_dav_out
    .byte opc_bit                           ;Skip next 2 bytes

;Release IEEE-488 NRFD (ready for data)
sub_f862_ieee_nrfd_hi:
    lda #via_pa1_ieee_nrfd_out
    ora via_porta_nh
    bne lab_f877_sta_porta                  ;Branch always

    ;Assert IEEE-488 ATN.  Nothing calls this.
    ;ATN is asserted inline in sub_fa0a_ieee_list1 instead.
    lda #~via_pa2_ieee_atn_out
    .byte opc_bit                           ;Skip next 2 bytes

;Assert IEEE-488 DAV (data valid)
sub_f86c_ieee_dav_lo:
    lda #~via_pa5_ieee_dav_out
    .byte opc_bit                           ;Skip next 2 bytes

;Assert IEEE-488 NDAC (data not accepted)
sub_f86f_ieee_ndac_lo:
    lda #~via_pa4_ieee_ndac_out
    .byte opc_bit                           ;Skip next 2 bytes

;Assert IEEE-488 NRFD (not ready for data)
sub_f872_ieee_nrfd_lo:
    lda #~via_pa1_ieee_nrfd_out
    ;Fall through

;Pull low the IEEE-488 control lines that are 0 in A
sub_f874_ieee_and_porta:
    and via_porta_nh

lab_f877_sta_porta:
    sta via_porta_nh
    rts

;Get the next byte to send to the IEC listener
;
;If the Interpod command channel is addressed, the byte comes from the
;messages table.  Otherwise it is read from IEEE-488.
;
;Returns the byte in iec_byte_out and its status in ieee_status.
;
sub_f87b_get_talk_byte:
    lda #st_ok
    sta ieee_status

    lda own_chan
    beq sub_f895_ieee_acptr                 ;Branch if not the Interpod command channel

    ldy msg_index
    lda messages,y                          ;A = next character of the message
    bpl lab_f88e_not_last                   ;Branch unless it is the last one
    ldx #st_eoi
    stx ieee_status                         ;Last character: send it with EOI

lab_f88e_not_last:
    and #0x7f                               ;Strip the last character flag
    sta iec_byte_out
    inc msg_index
    rts

;Read a byte from IEEE-488
;
;Like ACPTR in the PET KERNAL.  Waits up to about 65 ms for the talker to
;assert DAV.  On timeout, sets st_read_timeout and returns a carriage
;return in A, as the PET does (iec_byte_out is not changed).
;
;Otherwise returns the byte in A and iec_byte_out, and sets st_eoi if the
;talker asserted EOI.
;
;The byte is also recorded as the read-ahead byte for this channel (ra_byte,
;ra_status, ra_valid).  That is done before the handshake is finished,
;because IEC ATN is tested in between and may end this routine early.
;CBM drives fetch their next byte as soon as NRFD goes low (see TLK30 in
;the 4040 DOS), so the byte would be lost if it were not saved.
;
sub_f895_ieee_acptr:
    jsr sub_f86f_ieee_ndac_lo               ;NDAC low (data not accepted)
    jsr sub_f862_ieee_nrfd_hi               ;NRFD high (ready for data)

    lda #0xff
    sta via_t2ch                            ;Start T2 for about 65 ms

lab_f8a0_wait_dav_lo:
    lda via_ifr
    and #via_ifr_t2
    beq lab_f8b4_check_dav                  ;Branch if T2 has not timed out

    lda #st_read_timeout                    ;A = timeout while receiving
    jsr sub_f8f2_ieee_udst                  ;ieee_status = ieee_status | A
    ;Fall through

;Assert NRFD and NDAC, return a carriage return in A
;Like ER001 in the PET KERNAL.
sub_f8ac_ieee_nrfd_ndac_lo:
    lda #~(via_pa4_ieee_ndac_out|via_pa1_ieee_nrfd_out)
    jsr sub_f874_ieee_and_porta
    lda #cr
    rts

lab_f8b4_check_dav:
    bit via_porta_nh
    bmi lab_f8a0_wait_dav_lo                ;Keep waiting while DAV is high

    ;The talker has put a byte on the bus

    jsr sub_f872_ieee_nrfd_lo               ;NRFD low (not ready for more)

    bit via_portb
    bvs lab_f8c6_no_eoi                     ;Branch if EOI is high
    lda #st_eoi                             ;A = EOI (last byte)
    jsr sub_f8f2_ieee_udst                  ;ieee_status = ieee_status | A

lab_f8c6_no_eoi:
    lda riot_porta
    eor #0xff                               ;Data lines are inverted
    pha                                     ;Save the byte
    sta iec_byte_out                        ;It is the next byte for IEC
    sta ra_byte                           ;Record it as the read-ahead byte
    lda #1
    sta ra_valid
    lda ieee_status
    sta ra_status

    jsr sub_fca8_tstatn                     ;If IEC ATN is asserted, do not return.  The
                                            ;  read-ahead byte is saved for the next TALK and the
                                            ;  IEEE-488 handshake is left unfinished.

    lda via_porta_nh
    ora #via_pa4_ieee_ndac_out
    sta via_porta_nh                        ;NDAC high (data accepted)

lab_f8e3_wait_dav_hi:
    bit via_porta_nh
    bpl lab_f8e3_wait_dav_hi                ;Wait for the talker to release DAV
                                            ;  There is no timeout on this wait.

    lda via_porta_nh
    and #~via_pa4_ieee_ndac_out
    sta via_porta_nh                        ;NDAC low

    pla                                     ;A = the byte
    rts

;ieee_status = ieee_status | A
;Like UDST in the PET KERNAL.
sub_f8f2_ieee_udst:
    ora ieee_status
    sta ieee_status
    rts

;==================================================================================================
;Reset and interrupt
;==================================================================================================

;Reset
;
;Entered from the RESET vector.  Also jumped to if ATN is released when the
;Interpod has been told neither to TALK nor to LISTEN (see lab_fc06_atn_hi).
;
lab_f8f7_reset:
    sei
    cld

    ;Fill all 128 bytes of RAM with zeros by pushing 256 times.
    ;The stack pointer has not been set yet but that does not matter
    ;because the stack page wraps around onto the same 128 bytes.

    lda #0
    tax
lab_f8fc_clear_ram:
    pha
    dex
    bne lab_f8fc_clear_ram

    stx riot_ddra                           ;RIOT port A all inputs (IEEE-488 data in)
    stx via_t2cl                            ;T2 latch low = 0

    lda #0b11000000                         ;Set up VIA ACR:
                                            ;ACR7=1 \ Timer 1 = continuous, with
                                            ;ACR6=1 / square wave output on PB7
                                            ;ACR5=0 Timer 2 = One-shot
                                            ;ACR4=0 \
                                            ;ACR3=0  Shift Register Disabled
                                            ;ACR2=0 /
                                            ;ACR1=0 Port B Latch = Disabled
                                            ;ACR0=0 Port A Latch = Disabled
    sta via_acr

    lda #0x18                               ;T1 = 0x0018, which is 1200 baud.
    sta via_t1cl                            ;  See baud_t1_lo.
    stx via_t1ch                            ;Start T1

    lda #via_pb7_txclk_out|via_pb3_ieee_eoi_out|via_pb1_led_out
    sta via_ddrb                            ;VIA port B outputs.  All other bits are inputs.

    lda #via_pa5_ieee_dav_out|via_pa4_ieee_ndac_out|via_pa2_ieee_atn_out|via_pa1_ieee_nrfd_out
    sta via_ddra                            ;VIA port A outputs.  All other bits are inputs.
                                            ;  After a hardware reset the VIA's output
                                            ;  registers hold 0, so these lines are held low
                                            ;  until the ports are written below.

    lda #0b00000011                         ;ACIA master reset
    sta acia_cr

    lda #0b01010001                         ;Set up ACIA Control Register:
                                            ;CR7=0   Receive interrupt disabled
                                            ;CR6=1 \ RTS high,
                                            ;CR5=0 / transmit interrupt disabled
                                            ;CR4=1 \
                                            ;CR3=0   8 data bits, no parity, 2 stop bits
                                            ;CR2=0 /
                                            ;CR1=0 \ Divide clock by 16
                                            ;CR0=1 /
    sta acia_cr

    ;NOTE: The ACIA was just set for 2 stop bits but the flags below say 1.
    ;The ACIA is not set from the flags until one of the commands that
    ;changes them is received.

    lda #af_parity_hi|af_eight_bits|af_one_stop
    sta acia_flags                          ;No parity, 8 data bits, 1 stop bit, no CR delay,
                                            ;  no case conversion, no break

    lda #4
    sta own_dev                             ;RS-232 port and command channel are device 4

    dex                                     ;X = 0xff
    txs                                     ;Set the stack pointer
    stx via_ifr                             ;Clear all VIA interrupt flags
    stx riot_ddrb                           ;RIOT port B all outputs (IEEE-488 data out)
    stx riot_porta
    stx riot_portb                          ;Release the IEEE-488 data lines
    stx via_porta_nh                        ;Release ATN, DAV, NRFD, NDAC
    stx via_portb                           ;Release EOI, set the LED output high

    ;Mark every entry in rel_table and every read-ahead buffer as free

    ldy #0x3f-mem_0021
lab_f945_fill:
    stx mem_0021,y                          ;Set 0x21-0x3f to 0xff (includes dev_route)
    dey
    bpl lab_f945_fill

    lda #pcr_released                       ;Release IEC CLK and DATA.
    sta via_pcr                             ;  CB1 interrupts on a negative edge.

    lda #0b01111111
    sta via_ier                             ;Disable all VIA interrupts
    lda #0x80|via_ifr_cb1
    sta via_ier                             ;Enable the CB1 interrupt (IEC ATN asserted)

    lda #msg_version-messages
    sta msg_index                           ;First read of the command channel gives "I1.6"

    cli

    ;Flash the LED for about 2.6 seconds

    ldx #40
lab_f960_flash:
    jsr sub_f969_delay_led                  ;Wait about 65 ms, then toggle the LED
    dex
    bne lab_f960_flash

    jmp lab_fae3_idle                       ;Go wait for IEC ATN

;Wait about 65 ms, then toggle the LED
sub_f969_delay_led:
    lda #0xff
    sta via_t2ch                            ;Start T2 for about 65 ms

lab_f96e_wait_t2:
    lda via_ifr
    and #via_ifr_t2
    beq lab_f96e_wait_t2                    ;Wait for T2 to time out

    lda via_portb
    eor #via_pb1_led_out
    sta via_portb                           ;Toggle the LED
    rts

;Interrupt handler
;
;The only interrupt enabled is CB1, the falling edge of IEC ATN.  The NMI
;vector also points here.
;
;If ATN is asserted, pull IEC DATA low right away as the response to ATN
;and set atn_pending.  CLK is pulled low as well.
;
;ATN is not serviced from here.  The mainline code polls the ATN line and
;gets to lab_faef_atnsrv by itself.  atn_pending is only looked at by
;lab_faca_unaddressed.
;
lab_f97e_irq:
    sta irq_save_a                          ;Save A

    lda #via_ifr_cb1
    sta via_ifr                             ;Clear the CB1 interrupt flag

    lda via_portb
    and #via_pb2_iec_atn_in
    bne lab_f995_done                       ;Branch if ATN is not asserted now

    lda #pcr_both_lo
    sta via_pcr                             ;Pull IEC CLK and DATA low

    lda #0xff
    sta atn_pending                         ;Remember that ATN was asserted

lab_f995_done:
    lda irq_save_a                          ;Restore A
    rti

;==================================================================================================
;IEC device routines
;==================================================================================================

;Send the byte in iec_byte_out to the IEC listener
;
;Like the body of TALK in the 1541 DOS.  The caller has already released
;CLK (ready to send) and seen the listener release DATA (ready for data).
;If ieee_status has st_eoi, the EOI handshake is done first: hold off
;until the listener pulses DATA low to acknowledge.
;
;If ieee_status has any error bit, nothing is sent and the routine does
;not return.  The lines are left released, so the computer's KERNAL
;times out waiting for the byte and sets its read timeout bit in ST.
;
;Does not return if IEC ATN is asserted (see sub_fca8_tstatn).
;
sub_f998_iec_talk_byte:
    jsr sub_fcd2_iec_clkhi                  ;Release CLK (already released by the caller)

    lda ieee_status
    and #st_eoi
    beq lab_f9a7_no_eoi                     ;Branch if this is not the last byte

    ;Do the EOI
    jsr sub_fd06_iec_wait_data_hi           ;Wait for DATA high (already high)
    jsr sub_fcf9_iec_wait_data_lo           ;Wait for the listener to pull DATA low,
                                            ;  which it does when we leave CLK high too long

lab_f9a7_no_eoi:
    lda ieee_status
    and #st_errors
    beq lab_f9b4_send                       ;Branch if no error

    lda #0
    sta ra_valid                           ;There is no read-ahead byte to save
    jmp lab_fcb0_atn_abort                  ;Give up and go wait for ATN

lab_f9b4_send:
    jsr sub_fcc8_iec_clklo                  ;Pull CLK low
    jsr sub_fd06_iec_wait_data_hi           ;Wait for DATA high (end of the EOI acknowledge)

    lda #8                                  ;Count 8 bits
    sta iec_count

lab_f9be_bit_loop:
    lda via_portb                           ;Debounce DATA
    tay
    eor via_portb
    and #via_pb5_iec_data_in
    bne lab_f9be_bit_loop
    tya
    and #via_pb5_iec_data_in
    beq lab_f9f9_frame_error                ;DATA must be high before we send a bit

    jsr sub_fca8_tstatn                     ;Does not return if ATN is asserted

    ror iec_byte_out                        ;Next bit into carry

    ;Rotating the bit into this constant three times makes
    ;0b11X01101 where X is the bit: CLK low, DATA = the bit

    lda #0b01101111
    ror a
    ror a
    ror a
    sta via_pcr                             ;Put the bit on DATA with CLK low

    ldx #11                                 ;Let the data settle for about 55 us
lab_f9dd_setup_delay:
    dex
    bne lab_f9dd_setup_delay

    jsr sub_fcd2_iec_clkhi                  ;Release CLK: the bit is valid

    ldx #10                                 ;Keep it valid for about 50 us
lab_f9e5_valid_delay:
    dex
    bne lab_f9e5_valid_delay

    lda #pcr_clk_lo
    sta via_pcr                             ;Pull CLK low, release DATA

    dec iec_count
    bne lab_f9be_bit_loop                   ;More bits

    jsr sub_fcf9_iec_wait_data_lo           ;Wait for the listener to acknowledge the byte

    lda #0
    sta ra_valid                           ;The byte got there.  It is no longer a read-ahead byte.
    rts

;The listener was holding DATA low when we were about to send a bit
lab_f9f9_frame_error:
    lda #st_frame
    jsr sub_fcf4_iec_udst                   ;iec_status = iec_status | A
    jsr sub_fa04_delay                      ;Delay about 50 us
    jmp sub_fcdc_iec_release                ;Release CLK and DATA and return to the caller

;Delay about 50 us
sub_fa04_delay:
    ldx #10
lab_fa06_loop:
    dex
    bne lab_fa06_loop
    rts

;==================================================================================================
;Forwarding from IEC to IEEE-488
;==================================================================================================

;Send the command byte in iec_byte_in to IEEE-488 with ATN asserted
;
;Like LIST1 in the PET KERNAL.  IEEE-488 ATN is left asserted.
;
sub_fa0a_ieee_list1:
    lda via_porta_nh
    ldy iec_byte_in
    cpy #cmd_untalk
    bne lab_fa15_atn_lo                     ;Branch unless the command is UNTALK

    ;For UNTALK we may be the IEEE-488 listener.  Stop being one.
    ora #via_pa4_ieee_ndac_out|via_pa1_ieee_nrfd_out

lab_fa15_atn_lo:
    and #~via_pa2_ieee_atn_out
    sta via_porta_nh                        ;Assert ATN

    lda via_portb
    ora #via_pb3_ieee_eoi_out
    sta via_portb                           ;Release EOI

    jsr sub_fa6d_ieee_send_in_byte          ;Send the command byte

    lda dev_route
    bne lab_fa2b_done                       ;Branch unless the address is own_dev and we
                                            ;  do not know yet if an IEEE-488 device has it
    sta ieee_status                         ;No IEEE-488 device is not an error for own_dev

lab_fa2b_done:
    rts

;Forward the data byte in iec_byte_in to wherever it should go
;
;IEEE-488, or for own_dev when no IEEE-488 device accepts the byte: the
;Interpod command channel (secondary address 31) or the RS-232 port.
;
sub_fa2c_forward_byte:
    lda iec_byte_in
    sta ieee_byte

    lda dev_route
    bpl lab_fa3f_to_ieee                    ;Branch if it might go to IEEE-488

    ;The address is own_dev and no IEEE-488 device has it

    lda own_chan
    beq lab_fa3c_to_rs232                   ;Branch if not the Interpod command channel
    jsr sub_fde5_cmd_char                   ;Handle a command channel character
    rts

lab_fa3c_to_rs232:
    jmp sub_fda3_rs232_send                 ;Send the byte to the RS-232 port

lab_fa3f_to_ieee:
    lda via_portb
    bit iec_status
    bvc lab_fa49_eoi_hi                     ;Branch if st_eoi is not set
                                            ;  NOTE: iec_status is never cleared, so once the
                                            ;  computer has sent one byte with EOI this
                                            ;  branch is never taken again.
    and #~via_pb3_ieee_eoi_out              ;Assert EOI
    .byte opc_bit                           ;Skip next 2 bytes
lab_fa49_eoi_hi:
    ora #via_pb3_ieee_eoi_out               ;Release EOI
    sta via_portb

    lda dos_cmd_chan
    beq lab_fa55_send                       ;Branch if the secondary address is not 15
    jsr sub_fe69_watch_dos_cmd              ;Watch for DOS commands that move a channel

lab_fa55_send:
    jsr sub_f818_ieee_isour                 ;Send the byte to IEEE-488

    lda dev_route
    bne lab_fa63_done                       ;Branch if we already know where own_dev goes

    ;This is the first data byte for own_dev.  Decide where it goes.

    ldx ieee_status
    bne lab_fa64_no_ieee_dev                ;Branch if no IEEE-488 device took the byte
    inx
    stx dev_route                           ;dev_route = 1: an IEEE-488 device has own_dev

lab_fa63_done:
    rts

lab_fa64_no_ieee_dev:
    ldx #0xff
    stx dev_route                           ;dev_route = 0xff: RS-232 or command channel
    inx
    stx ieee_status                         ;Clear the error
    beq sub_fa2c_forward_byte               ;Branch always to send the byte there instead

;Send iec_byte_in to IEEE-488
sub_fa6d_ieee_send_in_byte:
    lda iec_byte_in
    sta ieee_byte
    jsr sub_f818_ieee_isour
    rts

;==================================================================================================
;IEC device routines (continued)
;==================================================================================================

;Receive a byte from the IEC talker into iec_byte_in
;
;Like ACPTR in the 1541 DOS.  If the talker waits more than about 256 us
;before starting, that is EOI: acknowledge it and set st_eoi in iec_status.
;The caller acknowledges the byte afterwards.
;
;Unlike in the 1541, none of the waits in here test for ATN.
;
sub_fa75_iec_acptr:
    jsr sub_fce2_iec_debounce               ;Carry = CLK
    bcc sub_fa75_iec_acptr                  ;Wait for CLK high (talker is ready to send)

    jsr sub_fcd5_iec_datahi                 ;Release DATA (we are ready for data)

lab_fa7d_wait_data_hi:
    lda via_portb
    and #via_pb5_iec_data_in
    beq lab_fa7d_wait_data_hi               ;Wait for DATA high (all listeners are ready)

    lda #0x01
    sta via_t2ch                            ;Start T2 for about 256 us

lab_fa89_wait_clk_lo:
    lda via_portb
    and #via_pb4_iec_clk_in
    beq lab_faae_get_bits                   ;Branch if CLK is low (talker is starting)
    lda via_ifr
    and #via_ifr_t2
    beq lab_fa89_wait_clk_lo                ;Keep waiting until T2 times out

    ;Timer ran out.  The talker is signalling EOI.

    jsr sub_fccb_iec_datalo                 ;Pull DATA low to acknowledge the EOI

    ldx #10                                 ;Delay about 50 us
lab_fa9c_eoi_delay:
    dex
    bne lab_fa9c_eoi_delay

    jsr sub_fcd5_iec_datahi                 ;Release DATA

    lda #st_eoi                             ;A = EOI received
    jsr sub_fcf4_iec_udst                   ;iec_status = iec_status | A

lab_faa7_eoi_wait_clk_lo:
    lda via_portb
    and #via_pb4_iec_clk_in
    bne lab_faa7_eoi_wait_clk_lo            ;Wait for CLK low

lab_faae_get_bits:
    ldy #8                                  ;Count 8 bits

lab_fab0_wait_clk_hi:
    lda via_portb
    and #via_pb4_iec_clk_in
    beq lab_fab0_wait_clk_hi                ;Wait for CLK high (the bit is valid)

    lda via_portb
    rol a
    rol a
    rol a                                   ;Shift DATA into carry
    ror iec_byte_in                         ;Rotate the bit in

lab_fabf_wait_clk_lo:
    lda via_portb
    and #via_pb4_iec_clk_in
    bne lab_fabf_wait_clk_lo                ;Wait for CLK low

    dey
    bne lab_fab0_wait_clk_hi                ;More bits
    rts

;==================================================================================================
;Main loop
;==================================================================================================

;An UNLISTEN, UNTALK, or CLOSE has been dealt with
;
;IEC CLK is still held low from handling that command byte, and so is
;DATA if the byte was acknowledged.  If ATN has already been released
;they stay that way while idle, until the next ATN.
;
lab_faca_unaddressed:
    sei
    lda via_portb
    and #via_pb2_iec_atn_in
    bne lab_fae3_idle                       ;Branch if ATN has been released

    ;ATN is asserted

    lda atn_pending
    beq lab_fad8_ignore_atn                 ;No new falling edge: this is still the same
                                            ;  ATN, so ignore whatever else is sent under it
    bne lab_fae3_idle                       ;ATN was released and asserted again: service it

;Release the IEC lines and take no part until ATN is released
lab_fad8_ignore_atn:
    cli
    jsr sub_fcdc_iec_release                ;Release CLK and DATA

lab_fadc_wait_atn_hi:
    lda via_portb
    and #via_pb2_iec_atn_in
    beq lab_fadc_wait_atn_hi                ;Wait for ATN to be released
    ;Fall through

;Idle: wait for the computer to assert ATN
;
;Most routines get back here by jumping, not returning, so the stack
;pointer is reset on every pass.
;
;NOTE: The stack pointer is set to 0x00, not 0xff.  The first byte pushed
;after this goes to 0x0100, which is the same RAM as 0x0000
;(blk_chan_state).  The rest of the stack is at 0x7f and below.
;
lab_fae3_idle:
    sei
    ldx #0
    txs                                     ;Reset the stack pointer
    cli
    lda via_portb
    and #via_pb2_iec_atn_in
    bne lab_fae3_idle                       ;Loop until ATN is asserted
    ;Fall through

;Receive a command byte under ATN and act on it
;
;Like ATNSRV in the 1541 DOS.  Also entered for each further command byte
;sent under the same ATN.
;
lab_faef_atnsrv:
    lda #0
    sta atn_pending                         ;Clear the flag set by the interrupt handler

    lda #pcr_both_lo
    sta via_pcr                             ;Pull DATA low as the response to ATN.
                                            ;  CLK is pulled low too, briefly.

    lda #0xff
    sta mem_0019                            ;Never read

    jsr sub_fcd2_iec_clkhi                  ;Release CLK
    jsr sub_fa75_iec_acptr                  ;Receive the command byte into iec_byte_in

    jsr sub_fcc8_iec_clklo                  ;Pull CLK low until we are ready for the next
                                            ;  byte.  The byte has not been acknowledged yet
                                            ;  (DATA is still released).

    lda #0x02
    sta via_t2cl
    sta via_t2ch                            ;Start T2 for about 0.5 ms.  This is the time
                                            ;  limit for lab_fba4_probe.  It also leaves the
                                            ;  T2 latch low byte at 2 from now on.

    lda iec_byte_in
    cmp #cmd_unlisten
    beq lab_fb89_unaddress                  ;Branch if UNLISTEN
    cmp #cmd_untalk
    beq lab_fb89_unaddress                  ;Branch if UNTALK
    and #0xf0
    cmp #cmd_close
    beq lab_fb50_close                      ;Branch if CLOSE (0xe0-0xef)
    cmp #cmd_open
    beq lab_fb5c_open                       ;Branch if OPEN (0xf0-0xff)
    and #0x60
    cmp #cmd_listen
    beq lab_fb3c_listen                     ;Branch if LISTEN (0x20-0x3e)
    cmp #cmd_talk
    beq lab_fb46_talk                       ;Branch if TALK (0x40-0x5e)

    ;Anything else is treated as SECOND (0x60-0x7f)

    jsr sub_fd16_set_sa_5_bits              ;cur_sa = low 5 bits, set dos_cmd_chan if 15
    cmp #sa_interpod
    bne lab_fb39_forward                    ;Branch if secondary address is not 31
    ldx dev_route
    bne lab_fb39_forward                    ;Branch if the primary address is not own_dev
    dex
    stx own_chan                            ;own_chan = 0xff: Interpod command channel

lab_fb39_forward:
    jmp lab_fbc7_forward_cmd                ;Acknowledge and forward to IEEE-488

;LISTEN
lab_fb3c_listen:
    lda #0xff
    sta listen_active
    lda #0
    sta talk_active
    beq lab_fb68_addressed                  ;Branch always

;TALK
lab_fb46_talk:
    lda #0xff
    sta talk_active
    lda #0
    sta listen_active
    beq lab_fb68_addressed                  ;Branch always

;CLOSE
lab_fb50_close:
    jsr sub_fd19_set_sa_4_bits              ;cur_sa = low 4 bits, set dos_cmd_chan if 15
    jsr sub_ff5d_rabuf_remove                ;Discard any read-ahead byte for this channel
    jsr sub_ff15_rel_remove                 ;Remove this channel from rel_table
    jmp lab_fb89_unaddress                  ;Forward it, then we are done with this device

;OPEN
lab_fb5c_open:
    jsr sub_fd19_set_sa_4_bits              ;cur_sa = low 4 bits, set dos_cmd_chan if 15
    jsr sub_ff5d_rabuf_remove                ;Discard any read-ahead byte for this channel
    jsr sub_ff15_rel_remove                 ;Remove this channel from rel_table
    jmp lab_fbc7_forward_cmd                ;Acknowledge and forward to IEEE-488

;A primary address (LISTEN or TALK) was received
lab_fb68_addressed:
    ldx #st_ok
    stx ieee_status                         ;Start with no errors
    inx
    stx dev_route                           ;dev_route = 1: assume an IEEE-488 device

    lda via_porta_nh
    ora #via_pa4_ieee_ndac_out|via_pa1_ieee_nrfd_out
    sta via_porta_nh                        ;Release NRFD and NDAC

    lda #sa_none
    sta cur_sa                              ;No secondary address yet

    lda iec_byte_in
    and #0x1f
    sta cur_pa                              ;Save the primary address

    eor own_dev
    bne lab_fba4_probe                      ;Branch if it is not own_dev

    sta dev_route                           ;dev_route = 0: the address is own_dev
    beq lab_fba4_probe                      ;Branch always

;UNLISTEN, UNTALK, or CLOSE
;
;Acknowledge the byte and forward it to IEEE-488, then wait about 65 ms.
;If the IEEE-488 device reported an error, the byte is not acknowledged.
;The computer's KERNAL then times out and sets its timeout bits in ST.
;
lab_fb89_unaddress:
    lda ieee_status
    and #st_errors
    bne lab_fb92_no_ack                     ;Branch if there was an IEEE-488 error
    jsr sub_fccb_iec_datalo                 ;Pull DATA low to acknowledge the byte

lab_fb92_no_ack:
    lda #0
    sta talk_active
    sta listen_active

    jsr sub_fa0a_ieee_list1                 ;Send the command byte to IEEE-488 under ATN
    jsr sub_f85c_ieee_scatn                 ;Release IEEE-488 ATN
    jsr sub_f969_delay_led                  ;Wait about 65 ms, then toggle the LED
    jmp lab_faca_unaddressed

;Find out whether a serial device answers to the address just received
;
;The byte has not been acknowledged yet.  Watch the DATA line until T2
;times out, about 0.5 ms after the byte ended.  A serial device with this
;address will be holding DATA low.  (A 1541 that was sent some other
;address also pulls DATA low, but lets go of it almost at once.)
;
;This is skipped for own_dev, which the Interpod always claims.
;
lab_fba4_probe:
    lda dev_route
    beq lab_fbc7_forward_cmd                ;Branch if the address is own_dev

lab_fba8_probe_data_hi:
    jsr sub_fce2_iec_debounce
    lsr a                                   ;Shift DATA into carry
    bcc lab_fbb7_probe_data_lo              ;Branch if something is pulling DATA low
    lda via_ifr
    and #via_ifr_t2
    beq lab_fba8_probe_data_hi              ;Keep watching until T2 times out
    bne lab_fbc7_forward_cmd                ;Timed out with DATA high: the address is ours

lab_fbb7_probe_data_lo:
    jsr sub_fce2_iec_debounce
    lsr a                                   ;Shift DATA into carry
    bcs lab_fbc7_forward_cmd                ;DATA was let go again: the address is ours
    lda via_ifr
    and #via_ifr_t2
    beq lab_fbb7_probe_data_lo              ;Keep watching until T2 times out

    jmp lab_fad8_ignore_atn                 ;Timed out with DATA low: a serial device has
                                            ;  this address, so leave it alone

;Acknowledge a command byte and forward it to IEEE-488
lab_fbc7_forward_cmd:
    jsr sub_fccb_iec_datalo                 ;Pull DATA low to acknowledge the byte
    jsr sub_fa0a_ieee_list1                 ;Send the command byte to IEEE-488 under ATN

    lda talk_active
    beq lab_fbde_next_cmd                   ;Branch if we were not told to TALK

    jsr sub_f969_delay_led                  ;Wait about 65 ms, then toggle the LED

    lda via_portb
    and #via_pb2_iec_atn_in
    beq lab_fbde_next_cmd                   ;Branch if ATN is still asserted
    jmp lab_fc53_talk                       ;ATN was released: start talking

lab_fbde_next_cmd:
    sec
    ror mem_0014                            ;Never read
    jsr sub_fcd2_iec_clkhi                  ;Release CLK

lab_fbe4_wait_clk_or_atn:
    lda via_portb
    tax
    and #via_pb2_iec_atn_in
    bne lab_fbf4_atn_released               ;Branch if ATN was released
    txa
    and #via_pb4_iec_clk_in
    beq lab_fbe4_wait_clk_or_atn            ;Loop while CLK is low
    jmp lab_faef_atnsrv                     ;CLK high: the computer is ready to send the
                                            ;  next command byte

;ATN was released.  Do what we were told to do.
;Like ATNS20 in the 1541 DOS.
lab_fbf4_atn_released:
    jsr sub_f85c_ieee_scatn                 ;Release IEEE-488 ATN

    lda #0
    sta mem_0019                            ;Never read

lab_fbfb_wait_clk_hi:
    lda via_portb
    tax
    and #via_pb2_iec_atn_in
    bne lab_fc06_atn_hi
    jmp lab_fae3_idle                       ;ATN was asserted again: go service it

lab_fc06_atn_hi:
    txa
    and #via_pb4_iec_clk_in
    beq lab_fbfb_wait_clk_hi                ;Loop while CLK is low

    ;CLK is high

    lda talk_active
    bne lab_fc53_talk                       ;Branch if we were told to TALK
    lda listen_active
    bne lab_fc16_listen                     ;Branch if we were told to LISTEN
    jmp lab_f8f7_reset                      ;Neither: start over from reset

;LISTEN: receive data bytes from IEC and forward them
;
;Like LISTEN in the 1541 DOS.  CLK is high here, which means the talker is
;ready to send a byte.
;
;A byte is not acknowledged if the IEEE-488 device has reported an error
;or if st_frame is set in iec_status.  The computer's KERNAL then times
;out and sets its timeout bits in ST.
;
lab_fc16_listen:
    jsr sub_fcd5_iec_datahi                 ;Release DATA (we are ready for data)
    jsr sub_fa75_iec_acptr                  ;Receive a byte into iec_byte_in

    lda ieee_status
    and #st_errors
    bne lab_fc3c_listen_done                ;Branch if there was an IEEE-488 error

    lda iec_status
    and #st_errors
    bne lab_fc3c_listen_done                ;Branch if st_frame is set
                                            ;  NOTE: iec_status is never cleared, so if
                                            ;  st_frame is ever set this is always taken.

    jsr sub_fccb_iec_datalo                 ;Pull DATA low to acknowledge the byte
    jsr sub_fcc8_iec_clklo                  ;Pull CLK low while we are busy with it
    jsr sub_fa2c_forward_byte               ;Send it to IEEE-488, RS-232, or command channel
    jsr sub_fcd2_iec_clkhi                  ;Release CLK

lab_fc34_wait_next:
    lda via_portb
    tax
    and #via_pb2_iec_atn_in
    bne lab_fc4c_atn_hi                     ;Branch if ATN is not asserted
    ;ATN was asserted: the computer is done sending

lab_fc3c_listen_done:
    lda own_chan
    beq lab_fc43_to_idle                    ;Branch if not the Interpod command channel
    jsr sub_fe33_cmd_execute                ;Perform the command that was received

lab_fc43_to_idle:
    ldx #0
    stx dos_cmd_chan
    stx parse_state                         ;Reset the DOS command watcher
    jmp lab_fae3_idle

lab_fc4c_atn_hi:
    txa
    and #via_pb4_iec_clk_in
    beq lab_fc34_wait_next                  ;Loop while CLK is low
    bne lab_fc16_listen                     ;CLK high: talker is ready to send another byte

;TALK: get bytes from IEEE-488 (or the messages table) and send them to IEC
;
;Like TALK in the 1541 DOS.
;
;After sending a byte to IEC, this loop reads the next one from IEEE-488
;right away (lab_fc82_next_byte), before knowing if the computer wants
;it.  If the computer sends UNTALK instead, that read-ahead byte must be
;saved or it is lost: the IEEE-488 device will not send it again.
;
;The IEC protocol forces this read-ahead.  The IEC talker (Interpod)
;goes first: it releases CLK to say it is ready to send
;(lab_fc85_send).  The IEC listener (computer) waits for that before it
;releases DATA to say it wants the byte, so the Interpod can not find
;out if the byte is wanted before saying it is ready.  Once DATA is
;released, the Interpod must pull CLK low to start the byte within about
;250 microseconds.  If it does not, the computer takes the delay to mean
;EOI ("this is the last byte").  A read from IEEE-488 can take far
;longer than that (up to about 65 ms), and it is the read that tells the
;Interpod whether to signal EOI.  So the Interpod must already have the
;byte when it releases CLK.
;
;Example:
;
;  A file on IEEE-488 device 8 contains "ABC".  The computer has it open
;  with secondary address 2 and does GET#2,A$ twice.
;
;  For each GET#2, the computer does this on IEC:
;    1. Asserts ATN, sends 0x48 (TALK device 8) and 0x62 (secondary address 2)
;    2. Releases ATN, receives one byte
;    3. Asserts ATN, sends 0x5f (UNTALK), releases ATN
;
;  Computer sends  Interpod does
;  -------------   ----------------------------------------------------
;  TALK            Finds no read-ahead buffer for device 8, secondary
;                  address 2.  Reads "A" from IEEE-488.  Sends "A" to IEC.
;                  Reads "B" from IEEE-488.  The drive is now at "C".
;
;  UNTALK          "B" was never sent.  sub_fca8_tstatn sees ATN and
;                  saves "B" in a free read-ahead buffer.
;
;  TALK            Finds "B" in the read-ahead buffer and sends it to
;                  IEC without reading from IEEE-488 first.
;                  Then reads "C" from IEEE-488.
;
;  UNTALK          "C" was never sent.  sub_fca8_tstatn sees ATN and
;                  saves "C" in the same read-ahead buffer, over "B".
;
;Without the read-ahead buffer, the second GET#2 would return "C" and
;"B" would be lost.
;
;The read-ahead buffer is freed when a TALK is stopped with nothing
;unsent.  That happens after the last byte of the file: "C" is sent with
;EOI, nothing more is read, and the UNTALK that follows finds no
;read-ahead byte.
;
lab_fc53_talk:
    jsr sub_ff6e_rabuf_load                  ;Look for a read-ahead byte for this channel
    bcs lab_fc5b_rabuf_none                  ;Branch if there is none
    lda #1                                  ;ra_byte and ra_status were loaded
    .byte opc_bit                           ;Skip next 2 bytes
lab_fc5b_rabuf_none:
    lda #0
    sta ra_valid

    lda own_chan
    bne lab_fc66_turnaround                 ;Skip IEEE-488 if Interpod command channel
    jsr sub_f859_ieee_tkatn                 ;Become the IEEE-488 listener, release ATN

lab_fc66_turnaround:
    jsr sub_fa04_delay                      ;Delay about 50 us
    jsr sub_fcc8_iec_clklo                  ;Pull CLK low: we are the IEC talker now

    lda ra_valid
    beq lab_fc7e_no_ra_byte               ;Branch if there is no read-ahead byte

    ;Send the read-ahead byte first

    lda ra_byte
    sta iec_byte_out
    lda ra_status
    sta ieee_status
    and #st_errors
    beq lab_fc85_send                       ;Branch to send it if its status has no error
    bne lab_fca2_send_cr                    ;Branch always

lab_fc7e_no_ra_byte:
    lda ieee_status
    bne lab_fca2_send_cr                    ;Branch if forwarding TALK gave an error

lab_fc82_next_byte:
    jsr sub_f87b_get_talk_byte              ;Get a byte from IEEE-488 or the messages table

lab_fc85_send:
    jsr sub_fca8_tstatn                     ;Does not return if ATN is asserted
    jsr sub_fcdc_iec_release                ;Release CLK (ready to send) and DATA

lab_fc8b_wait_listener:
    jsr sub_fca8_tstatn                     ;Does not return if ATN is asserted
    lda via_portb
    and #via_pb5_iec_data_in
    beq lab_fc8b_wait_listener              ;Wait for DATA high (listener is ready for data)

    jsr sub_fca8_tstatn                     ;Does not return if ATN is asserted
    jsr sub_f998_iec_talk_byte              ;Send the byte to IEC

    lda ieee_status
    beq lab_fc82_next_byte                  ;Branch to read the next byte ahead unless that
                                            ;  was the last one.  The computer has not asked
                                            ;  for it yet (see lab_fc53_talk).

    ;That was the last byte (EOI)

    jsr sub_fcd2_iec_clkhi                  ;Release CLK

;There is nothing more to send, or there was an error.
;If the status is only EOI, any further read gets a carriage return with
;EOI.  If the status has an error, sub_f998_iec_talk_byte sends nothing
;and gives up.
lab_fca2_send_cr:
    lda #cr
    sta iec_byte_out
    bne lab_fc85_send                       ;Branch always

;Return if IEC ATN is not asserted, otherwise stop talking and go service it
;
;Like TSTATN in the 1541 DOS.  The caller is a talker.  If ATN is asserted
;this does not return: the read-ahead byte we were about to send is saved
;for the next TALK and control goes to lab_fae3_idle.
;
sub_fca8_tstatn:
    lda via_portb
    and #via_pb2_iec_atn_in
    beq lab_fcb0_atn_abort                  ;Branch if ATN is asserted
    rts

lab_fcb0_atn_abort:
    lda own_chan
    beq lab_fcba_save_ra_byte                  ;Branch if not the Interpod command channel

    ;The command channel was being read.  The next read starts over with "OK".

    jsr sub_fe59_cmd_ok
    jmp lab_fcbd_clear

lab_fcba_save_ra_byte:
    jsr sub_ff7c_rabuf_save                  ;Save the read-ahead byte for this channel, or
                                            ;  free its read-ahead buffer if there is none

lab_fcbd_clear:
    lda #0
    sta cmd_hash
    sta parse_state
    sta ieee_status
    jmp lab_fae3_idle

;Pull IEC CLK low
sub_fcc8_iec_clklo:
    lda #~pcr_ca2_clk_hi
    .byte opc_bit                           ;Skip next 2 bytes

;Pull IEC DATA low
sub_fccb_iec_datalo:
    lda #~pcr_cb2_data_hi
    and via_pcr
    bne lab_fcde_sta_pcr                    ;Branch always

;Release IEC CLK
sub_fcd2_iec_clkhi:
    lda #pcr_ca2_clk_hi
    .byte opc_bit                           ;Skip next 2 bytes

;Release IEC DATA
sub_fcd5_iec_datahi:
    lda #pcr_cb2_data_hi
    ora via_pcr
    bne lab_fcde_sta_pcr                    ;Branch always

;Release IEC CLK and DATA
sub_fcdc_iec_release:
    lda #pcr_released

lab_fcde_sta_pcr:
    sta via_pcr
    rts

;Read the IEC lines once CLK is stable
;Returns CLK in carry and DATA in bit 0 of A.
sub_fce2_iec_debounce:
    lda via_portb
    tay
    eor via_portb
    and #via_pb4_iec_clk_in
    bne sub_fce2_iec_debounce               ;Read again if CLK changed
    tya
    lsr a
    lsr a
    lsr a
    lsr a
    lsr a                                   ;CLK (bit 4) into carry, DATA (bit 5) into bit 0
    rts

;iec_status = iec_status | A
sub_fcf4_iec_udst:
    ora iec_status
    sta iec_status
    rts

;Wait for IEC DATA to be low
;
;Used when talking.  Does not return if ATN is asserted.  Interrupts are
;off while waiting, so the interrupt handler (which pulls DATA low) can
;not run.  ATN is polled instead.  Interrupts are on again on return.
;
sub_fcf9_iec_wait_data_lo:
    sei
lab_fcfa_loop:
    jsr sub_fca8_tstatn                     ;Does not return if ATN is asserted
    lda via_portb
    and #via_pb5_iec_data_in
    bne lab_fcfa_loop                       ;Loop while DATA is high
    beq lab_fd11_done                       ;Branch always

;Wait for IEC DATA to be high
;See sub_fcf9_iec_wait_data_lo.
sub_fd06_iec_wait_data_hi:
    sei
lab_fd07_loop:
    jsr sub_fca8_tstatn                     ;Does not return if ATN is asserted
    lda via_portb
    and #via_pb5_iec_data_in
    beq lab_fd07_loop                       ;Loop while DATA is low

lab_fd11_done:
    jsr sub_fca8_tstatn                     ;Does not return if ATN is asserted
    cli
    rts

;Save the secondary address from a SECOND command (5 bits)
;Sets cur_sa, returns it in A.  Sets dos_cmd_chan to 0xff if it is 15, else 0.
sub_fd16_set_sa_5_bits:
    lda #0x1f
    .byte opc_bit                           ;Skip next 2 bytes

;Save the secondary address from an OPEN or CLOSE command (4 bits)
sub_fd19_set_sa_4_bits:
    lda #0x0f
    and iec_byte_in
    sta cur_sa
    cmp #sa_dos_cmd
    bne lab_fd26_not_15
    ldx #0xff                               ;Secondary address 15: DOS command channel
    .byte opc_bit                           ;Skip next 2 bytes
lab_fd26_not_15:
    ldx #0
    stx dos_cmd_chan
    rts

;==================================================================================================
;RS-232 port and Interpod command channel
;==================================================================================================

;VIA T1 latch values for the BAUD= commands, indexed by command number
;
;T1 toggles PB7 every N+2 cycles and the ACIA divides that clock by 16,
;so the baud rate is 1000000 / (32 * (N+2)) with a 1 MHz clock.
;
;The last two values can not be selected by any command in the manual:
;their places in cmd_hashes are taken by CLEAR and CHANGE.
;
baud_t1_lo:
    .byte 0x6f              ; 0: N=0x026f     50 baud
    .byte 0x9f              ; 1: N=0x019f     75 baud
    .byte 0x1a              ; 2: N=0x011a    110 baud
    .byte 0xe6              ; 3: N=0x00e6    134.5 baud
    .byte 0xce              ; 4: N=0x00ce    150 baud
    .byte 0x66              ; 5: N=0x0066    300 baud
    .byte 0x32              ; 6: N=0x0032    600 baud
    .byte 0x18              ; 7: N=0x0018   1200 baud
    .byte 0x0f              ; 8: N=0x000f   1800 baud (1838)
    .byte 0x0b              ; 9: N=0x000b   2400 baud
    .byte 0x07              ;10: N=0x0007   3600 baud (3472)
    .byte 0x05              ;11: N=0x0005   closest to 4800 baud (4464)
    .byte 0x01              ;12: N=0x0001   closest to 9600 baud (10417)

baud_t1_hi:
    .byte 0x02, 0x01, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00
    .byte 0x00, 0x00, 0x00, 0x00, 0x00

;Perform command number X (an index into cmd_hashes)
;
;   0-12  Set the baud rate
;     13  Parity none
;  14-25  Clear (even number) or set (odd number) a bit in acia_flags
;
;If the flags change, the ACIA is set up again from them.  If the new
;combination of data bits, parity, and stop bits is one the ACIA can not
;do, the flags stay changed but the ACIA is left alone and the message is
;set to "ATT ERR".
;
sub_fd45_cmd_perform:
    cpx #13
    bne lab_fd51_not_13

    ;Command 13: PARITY=NONE
    lda acia_flags
    ora #af_parity_hi
    and #~af_parity_lo                      ;Parity bits = high set, low clear
    bne lab_fd70_set_flags                  ;Branch always

lab_fd51_not_13:
    bcs lab_fd60_flag_cmd                   ;Branch if command number is 14 or more

    ;Commands 0-12: baud rate
    lda baud_t1_lo,x
    sta via_t1cl
    lda baud_t1_hi,x
    sta via_t1ch                            ;Restart T1 with the new value
    rts

lab_fd60_flag_cmd:
    ;Commands 14-25: clear or set a bit in acia_flags
    txa
    clc
    ror a                                   ;A = command number / 2 (7-12)
    tax                                     ;Carry = 0 to clear the bit, 1 to set it
    lda acia_flag_masks-7,x                 ;A = the bit or bits
    bcs lab_fd6e_set_bit
    eor #0xff
    and acia_flags                          ;Clear
    .byte opc_bit                           ;Skip next 2 bytes
lab_fd6e_set_bit:
    ora acia_flags                          ;Set

lab_fd70_set_flags:
    sta acia_flags

    and #af_parity|af_eight_bits|af_one_stop
    tax
    lda acia_formats,x                      ;A = ACIA control register value for the format
    bpl lab_fd7f_valid                      ;Branch if the ACIA can do this format

    lda #msg_att_err-messages
    sta msg_index                           ;Message = "ATT ERR"
    rts

lab_fd7f_valid:
    and #0b01011111                         ;(This clears nothing that is set in the table)
    bit acia_flags
    bpl lab_fd87_no_break                   ;Branch if af_break is clear
    ora #0b00100000                         ;CR6,CR5 = 11: send break
lab_fd87_no_break:
    ora #0b01000000                         ;CR6 = 1: with CR5 = 0, RTS high and transmit
    sta acia_cr                             ;  interrupt disabled
    rts

;Bits in acia_flags for commands 14-25, indexed by command number / 2 - 7
acia_flag_masks:
    .byte af_parity         ;14: PARITY=EVEN     15: PARITY=ODD
    .byte af_eight_bits     ;16: CHRSIZE=7       17: CHRSIZE=8
    .byte af_one_stop       ;18: STOPBITS=2      19: STOPBITS=1
    .byte af_convert        ;20: UNCONVERT       21: CONVERT
    .byte af_break          ;22: UNBREAK         23: BREAK
    .byte af_crdelay        ;24: CRDELAY=OFF     25: CRDELAY=ON

;ACIA control register values, indexed by the low 4 bits of acia_flags
;All divide the clock by 16.  0x80 means the ACIA can not do that format.
acia_formats:
    .byte 0b00000001        ;0000: 7 data bits, even parity, 2 stop bits
    .byte 0b00001001        ;0001: 7 data bits, even parity, 1 stop bit
    .byte 0x80              ;0010: 8 data bits, even parity, 2 stop bits (invalid)
    .byte 0b00011001        ;0011: 8 data bits, even parity, 1 stop bit
    .byte 0x80              ;0100: (parity bits are never 01)
    .byte 0x80              ;0101:
    .byte 0x80              ;0110:
    .byte 0x80              ;0111:
    .byte 0x80              ;1000: 7 data bits, no parity, 2 stop bits (invalid)
    .byte 0x80              ;1001: 7 data bits, no parity, 1 stop bit (invalid)
    .byte 0b00010001        ;1010: 8 data bits, no parity, 2 stop bits
    .byte 0b00010101        ;1011: 8 data bits, no parity, 1 stop bit
    .byte 0b00000101        ;1100: 7 data bits, odd parity, 2 stop bits
    .byte 0b00001101        ;1101: 7 data bits, odd parity, 1 stop bit
    .byte 0x80              ;1110: 8 data bits, odd parity, 2 stop bits (invalid)
    .byte 0b00011101        ;1111: 8 data bits, odd parity, 1 stop bit

;Send the byte in ieee_byte to the RS-232 port
;
;Waits for the ACIA to be ready with no timeout.  The ACIA is not ready
;while its CTS input is false, which is how a printer holds off the
;Interpod.
;
;With CONVERT on, PETSCII unshifted letters (0x41-0x5a) are sent as ASCII
;lower case and PETSCII shifted letters (0xc1-0xda) as ASCII upper case.
;
;With CRDELAY on, waits about a third of a second after a carriage return.
;
sub_fda3_rs232_send:
    lda acia_sr
    and #acia_sr_tdre
    beq sub_fda3_rs232_send                 ;Wait until the transmit register is empty

    lda ieee_byte
    bit acia_flags
    bvc lab_fdc6_send                       ;Branch if af_convert is clear

    cmp #0x41
    bcc lab_fdc6_send                       ;Branch if below unshifted "A"
    cmp #0x5b
    bcs lab_fdbc_not_unshifted              ;Branch if above unshifted "Z"
    ora #0x20                               ;0x41-0x5a becomes 0x61-0x7a
    bne lab_fdc6_send                       ;Branch always

lab_fdbc_not_unshifted:
    cmp #0xc1
    bcc lab_fdc6_send                       ;Branch if below shifted "A"
    cmp #0xdb
    bcs lab_fdc6_send                       ;Branch if above shifted "Z"
    and #0x7f                               ;0xc1-0xda becomes 0x41-0x5a

lab_fdc6_send:
    sta acia_tdr                            ;Send the byte

    ldx #0xff
    cmp #cr
    bne lab_fde4_done                       ;Done if it was not a carriage return
    lda acia_flags
    and #af_crdelay
    beq lab_fde4_done                       ;Done if CRDELAY is off

    ldy #4                                  ;Wait 5 times about 65 ms
lab_fdd7_delay:
    stx via_t2ch                            ;Start T2 for about 65 ms
lab_fdda_wait_t2:
    lda via_ifr
    and #via_ifr_t2
    beq lab_fdda_wait_t2
    dey
    bpl lab_fdd7_delay

lab_fde4_done:
    rts

;Handle a character sent to the Interpod command channel
;
;Commands are not stored.  Each character is mixed into a one byte hash,
;and when the computer finishes sending (see sub_fe33_cmd_execute) the
;hash is looked up in cmd_hashes.  Carriage returns are ignored, so the
;one that PRINT# adds does not matter.
;
;The hash starts at 0.  For each character, counting from 0:
;
;  hash = ((character / 2) EOR hash) + 5     if the count is even
;  hash = ((character * 2) EOR hash) + 5     if the count is odd
;
;CLEAR and CHANGE are followed by parameter bytes.  They are recognised
;as soon as their last letter arrives and the bytes after that are stored:
;
;  "CLEAR" + device + secondary address    stored in cur_pa, cur_sa
;  "CHANGE" + device                       stored in own_dev
;
;A second byte after CHANGE, such as the carriage return from PRINT#,
;lands in irq_save_a, where it does no harm.
;
sub_fde5_cmd_char:
    lda parse_state
    bmi lab_fe26_parameter                  ;Branch if expecting a parameter byte

    ldx ieee_byte                           ;X = the character
    cpx #cr
    beq lab_fe0c_done                       ;Ignore carriage returns

    and #0x01
    bne lab_fdf6_odd                        ;Branch if this is an odd numbered character

    txa
    lsr a                                   ;Even: A = character / 2
    .byte opc_bit                           ;Skip next 2 bytes
lab_fdf6_odd:
    txa
    asl a                                   ;Odd: A = character * 2

    eor cmd_hash
    clc
    adc #5
    sta cmd_hash                            ;Update the hash

    inc parse_state                         ;Count the character

    ldx #5
    cpx parse_state
    beq lab_fe0d_five_chars                 ;Branch if that was the fifth character
    inx
    cpx parse_state
    beq lab_fe1c_six_chars                  ;Branch if that was the sixth character

lab_fe0c_done:
    rts

lab_fe0d_five_chars:
    lda #hash_clear
    cmp cmd_hash
    bne lab_fe0c_done                       ;Done unless the five characters are "CLEAR"
    lda #cur_pa                             ;Two parameters go into cur_pa and cur_sa

lab_fe15_parameters:
    sta tab_ptr                             ;Set the pointer to where parameters will go
    lda #ps_params
    sta parse_state                         ;The next two bytes are parameters
    rts

lab_fe1c_six_chars:
    lda #hash_change
    cmp cmd_hash
    bne lab_fe0c_done                       ;Done unless the six characters are "CHANGE"
    lda #own_dev                            ;One parameter goes into own_dev
    bne lab_fe15_parameters                 ;Branch always

;Store a parameter byte
;parse_state is 0xfd for the first one, 0xfe for the second, 0xff after that.
lab_fe26_parameter:
    tay
    iny
    beq lab_fe32_done                       ;Ignore the byte if parse_state is 0xff
    sty parse_state                         ;parse_state = parse_state + 1
    iny
    iny                                     ;Y = 0 for the first parameter, 1 for the second
    lda ieee_byte
    sta (tab_ptr),y                         ;Store it

lab_fe32_done:
    rts

;Perform the command that was sent to the Interpod command channel
;
;Called when the computer has finished sending.  Sets the message to
;"OK" or to "CMD ERR".
;
sub_fe33_cmd_execute:
    lda parse_state
    bmi lab_fe49_had_parameters             ;Branch if it was CLEAR or CHANGE

    ;Look up the hash.  The table index is the command number.

    lda cmd_hash
    ldx #cmd_hashes_end-cmd_hashes
lab_fe3b_search:
    dex
    bmi lab_fe5c_cmd_err                    ;Branch if not found
    cmp cmd_hashes,x
    bne lab_fe3b_search

    jsr sub_fe59_cmd_ok                     ;Message = "OK"
    jmp sub_fd45_cmd_perform                ;Perform command number X

lab_fe49_had_parameters:
    lda cmd_hash
    cmp #hash_clear
    bne lab_fe55_not_clear

    ;CLEAR: discard the read-ahead byte for a device and secondary address.
    ;The parameters are already in cur_pa and cur_sa.

    jsr sub_ff5d_rabuf_remove
    jmp sub_fe59_cmd_ok                     ;Message = "OK"

lab_fe55_not_clear:
    cmp #hash_change
    bne lab_fe5c_cmd_err

    ;CHANGE: the new device number is already in own_dev.

    ;Fall through

;Set the message to "OK" and reset the command channel
sub_fe59_cmd_ok:
    lda #msg_ok-messages
    .byte opc_bit                           ;Skip next 2 bytes

lab_fe5c_cmd_err:
    lda #msg_cmd_err-messages

    sta msg_index                           ;Set the message
    lda #0
    sta parse_state
    sta cmd_hash
    sta own_chan
    rts

;==================================================================================================
;Watching CBM DOS commands
;==================================================================================================

;Look at a byte being sent to the DOS command channel of an IEEE-488 device
;
;Called for each byte sent to secondary address 15, with the byte in
;ieee_byte.  The byte is still forwarded as usual.  This finds commands
;that move the position of another channel on the same device:
;
;  "P" + channel            Position (relative files)
;  "U1" "U2" "UA" "UB"      Block read and write
;  "B-R" "B-P" "B-W"        Block read, buffer pointer, block write
;
;The read-ahead byte for that channel (see ra_byte) would be stale after
;one of these, so it is discarded.
;
;The work is done by a small state machine.  parse_state holds an offset
;into dos_patterns, where the byte at that offset says what to do with
;the next character.  It is reset to 0 at the end of each LISTEN.
;
sub_fe69_watch_dos_cmd:
    ldx parse_state
    bpl lab_fe6f_dispatch                   ;Branch if not finished with this command

lab_fe6d_rts:
    rts

;Get the next byte of dos_patterns.  Used as a subroutine by the matching
;loops below, where the byte is always a character or zero, so it returns.
sub_fe6e_next_pattern:
    inx

lab_fe6f_dispatch:
    lda dos_patterns,x
    bpl lab_fe6d_rts

    tay
    iny
    beq lab_febb_block_channel              ;Branch if 0xff (pat_block_chan)
    iny
    beq lab_fea8_rel_channel                ;Branch if 0xfe (pat_rel_chan)
    iny
    beq lab_fe90_scan                       ;Branch if 0xfd (pat_scan)

    ;0xfc (pat_match): the character must be one of those listed.
    ;Leading spaces are skipped.

    lda #space
    cmp ieee_byte
    beq lab_fe6d_rts                        ;Skip a space, stay in this state

lab_fe84_match:
    jsr sub_fe6e_next_pattern               ;A = next character in the list
    beq lab_feb6_finished                   ;End of list: not a command we care about
    cmp ieee_byte
    beq lab_fe9f_matched
    inx                                     ;Skip the next state byte
    bne lab_fe84_match                      ;Branch always

    ;0xfd (pat_scan): wait for one of the characters listed.
    ;Anything else is skipped.

lab_fe90_scan:
    jsr sub_fe6e_next_pattern               ;A = next character in the list
    bne lab_fe96_compare
    rts                                     ;End of list: stay in this state

lab_fe96_compare:
    cmp ieee_byte
    beq lab_fe9f_matched
    inx                                     ;Skip the next state byte
    bne lab_fe90_scan                       ;Branch always
    beq lab_feb6_finished                   ;(Never taken)

    ;The byte after a matched character is the next state.  If it has bit 7
    ;set it is itself an action, and the next state is its own offset.

lab_fe9f_matched:
    inx
    lda dos_patterns,x                      ;A = next state
    bmi lab_feb8_set_state                  ;Branch if it is an action: state = its offset
    sta parse_state
    rts

    ;0xfe (pat_rel_chan): this byte of a "P" command is the channel.
    ;Bytes above 31 are ignored (the channel may also be sent with 96 added).

lab_fea8_rel_channel:
    lda #31
    cmp ieee_byte
    bcc lab_feb6_finished                   ;Branch if the byte is above 31
    lda ieee_byte
    jsr sub_fee9_drop_ra_byte             ;cur_sa = channel, discard its read-ahead byte
    jsr sub_fefd_rel_add                    ;Add the channel to rel_table

lab_feb6_finished:
    ldx #ps_done

lab_feb8_set_state:
    stx parse_state
    rts

    ;0xff (pat_block_chan): find the channel number in a block command.
    ;It is the first decimal number after the command name, one or two
    ;digits.  Two digits are assumed to be 10-15.
    ;
    ;NOTE: blk_chan_state must be 0 to start.  Nothing sets it to 0 after
    ;reset, and by the time this runs it holds the high byte of a return
    ;address (see lab_fae3_idle), so the first branch below is always taken.

lab_febb_block_channel:
    lda ieee_byte
    ldx blk_chan_state
    bmi lab_fee8_rts                        ;Branch if finished
    beq lab_fedd_first_digit                ;Branch if no digit has been seen yet

    ;The previous character was the first digit

    jsr sub_fef1_is_digit
    bcs lab_fed2_one_digit                  ;Branch if this character is not a digit

    ;Two digits

    ldx #0xff
    stx blk_chan_state                      ;Finished
    sec
    sbc #0x26                               ;A = second digit + 10
    jmp sub_fee9_drop_ra_byte             ;cur_sa = channel, discard its read-ahead byte

lab_fed2_one_digit:
    lda #0xfe
    sta blk_chan_state                      ;Finished
    lda blk_first_digit
    sbc #0x30                               ;A = first digit (carry is set)
    jmp sub_fee9_drop_ra_byte             ;cur_sa = channel, discard its read-ahead byte

lab_fedd_first_digit:
    jsr sub_fef1_is_digit
    bcs lab_fee8_rts                        ;Skip anything that is not a digit
    sta blk_first_digit                     ;Save the first digit
    lda #1
    sta blk_chan_state                      ;Look at the next character

lab_fee8_rts:
    rts

;Discard the read-ahead byte for channel A on the current device
;Also changes cur_sa to A and finishes with this DOS command.
sub_fee9_drop_ra_byte:
    sta cur_sa
    jsr sub_ff5d_rabuf_remove
    jmp lab_feb6_finished

;Test if A is an ASCII digit
;Returns carry clear if it is, carry set if not.
sub_fef1_is_digit:
    cmp #0x30
    bcc lab_fefb_no
    cmp #0x3a
    bcs lab_fefb_no
    clc
    rts
lab_fefb_no:
    sec
    rts

;==================================================================================================
;Tables of channels
;==================================================================================================

;Add the current channel (cur_sa, cur_pa) to rel_table if it is not there
sub_fefd_rel_add:
    jsr sub_ff0e_rel_find
    bcc lab_ff0d_rts                        ;Done if it is already in the table
    txa                                     ;X = a free entry, or 0xff if there is none
    bmi lab_ff57_fatal                      ;Branch if the table is full
    lda cur_pa
    sta rel_table,x
    lda cur_sa
    sta rel_table-1,x
lab_ff0d_rts:
    rts

;Find the current channel in rel_table
sub_ff0e_rel_find:
    ldx #rel_table_len
    lda #rel_table
    jmp sub_ff9e_table_find

;Remove the current channel from rel_table
sub_ff15_rel_remove:
    jsr sub_ff0e_rel_find
    bcs lab_ff1e_rts                        ;Done if it is not in the table
    ldx #0xff
    stx rel_table-1,y                       ;Mark the entry as free
lab_ff1e_rts:
    rts

;Hashes of the commands for the Interpod command channel
;
;See sub_fde5_cmd_char for the hash and sub_fd45_cmd_perform for what the
;commands do.  The position in this table is the command number.  The
;manual says commands are sent in unshifted letters, which are 0x41-0x5a.
;
;Any string with the same hash is accepted.  "BAUD=9600" happens to have
;the same hash as "BAUD=600".
;
cmd_hashes:
    .byte 0x5c              ; 0: BAUD=50
    .byte 0x4e              ; 1: BAUD=75
    .byte 0x09              ; 2: BAUD=110
    .byte 0x6b              ; 3: BAUD=134.5
    .byte 0x07              ; 4: BAUD=150
    .byte 0x3d              ; 5: BAUD=300
    .byte 0x33              ; 6: BAUD=600
    .byte 0x15              ; 7: BAUD=1200
    .byte 0x22              ; 8: BAUD=1800
    .byte 0x2a              ; 9: BAUD=2400
    .byte 0x27              ;10: BAUD=3600
    .byte hash_clear        ;11: CLEAR   (found by sub_fde5_cmd_char, not by a search
    .byte hash_change       ;12: CHANGE   of this table)
    .byte 0xc5              ;13: PARITY=NONE
    .byte 0x9e              ;14: PARITY=EVEN
    .byte 0xcd              ;15: PARITY=ODD
    .byte 0xe6              ;16: CHRSIZE=7
    .byte 0xeb              ;17: CHRSIZE=8
    .byte 0x51              ;18: STOPBITS=2
    .byte 0x4f              ;19: STOPBITS=1
    .byte 0x37              ;20: UNCONVERT
    .byte 0xef              ;21: CONVERT
    .byte 0x85              ;22: UNBREAK
    .byte 0x0d              ;23: BREAK
    .byte 0x62              ;24: CRDELAY=OFF
    .byte 0x6e              ;25: CRDELAY=ON
cmd_hashes_end:

;Patterns for sub_fe69_watch_dos_cmd
;
;Each state starts with an action byte (bit 7 set), followed for pat_match
;and pat_scan by a list of pairs ending in zero: a character, then the
;state to go to if the character matches.
;
    pat_match = 0xfc        ;Skip spaces, then the character must be in the list
    pat_scan = 0xfd         ;Skip characters until one in the list is found
    pat_rel_chan = 0xfe     ;This byte is the channel of a "P" command
    pat_block_chan = 0xff   ;Find the channel number of a block command

dos_patterns:
    .byte pat_match                         ;First character of the command:
    .byte 'B, pat_after_b-dos_patterns      ;  "B"
    .byte 'P, pat_rel_chan                  ;  "P": the next byte is the channel
    .byte 'U, pat_after_u-dos_patterns      ;  "U"
    .byte 0

pat_after_b:
    .byte pat_scan                          ;After "B", look for:
    .byte '-, pat_after_b_dash-dos_patterns ;  "-"
    .byte 0

pat_after_u:
    .byte pat_match                         ;After "U":
    .byte '1, pat_block_chan                ;  "U1": find the channel number
    .byte '2, pat_block_chan                ;  "U2"
    .byte 'A, pat_block_chan                ;  "UA"
    .byte 'B, pat_block_chan                ;  "UB"
    .byte 0

pat_after_b_dash:
    .byte pat_match                         ;After "B-":
    .byte 'R, pat_block_chan                ;  "B-R": find the channel number
    .byte 'P, pat_block_chan                ;  "B-P"
    .byte 'W, pat_block_chan                ;  "B-W"
    .byte 0

;A table is full.  Flash the LED forever.
lab_ff57_fatal:
    jsr sub_f969_delay_led                  ;Wait about 65 ms, then toggle the LED
    jmp lab_ff57_fatal

;Free the read-ahead buffer of the current channel (cur_sa, cur_pa)
sub_ff5d_rabuf_remove:
    jsr sub_ff67_rabuf_find
    bcs lab_ff66_rts                        ;Done if it does not have one
    ldx #0xff
    stx rabuf_chan-1,y                      ;Mark the read-ahead buffer as free
lab_ff66_rts:
    rts

;Find the read-ahead buffer of the current channel
sub_ff67_rabuf_find:
    lda #rabuf_chan
    ldx #rabuf_chan_len
    jmp sub_ff9e_table_find

;Load the read-ahead byte for the current channel into ra_byte and ra_status
;Returns carry clear if there is one, carry set if not.
sub_ff6e_rabuf_load:
    jsr sub_ff67_rabuf_find
    bcs lab_ff7b_rts                        ;Done if it has no read-ahead buffer
    ldx rabuf_data,y
    stx ra_status
    ldx rabuf_data-1,y
    stx ra_byte
lab_ff7b_rts:
    rts

;Save the read-ahead byte for the current channel
;
;Called when the computer asserts ATN while the Interpod is talking.  If
;there is a read-ahead byte (ra_valid), store ra_byte and the status in
;the channel's read-ahead buffer.  If not, free that read-ahead buffer.
;
sub_ff7c_rabuf_save:
    lda ra_valid
    beq sub_ff5d_rabuf_remove                ;No read-ahead byte: free the read-ahead buffer

    jsr sub_ff67_rabuf_find
    bcc lab_ff93_found                      ;Branch if the channel has a read-ahead buffer already

    txa                                     ;X = a free entry, or 0xff if there is none
    bmi lab_ff57_fatal                      ;Branch if all 5 are in use
    lda cur_pa
    sta rabuf_chan,x
    lda cur_sa
    sta rabuf_chan-1,x                      ;Claim a free read-ahead buffer
    jmp lab_ff95_store

lab_ff93_found:
    tya
    tax

lab_ff95_store:
    lda ieee_status
    sta rabuf_data,x
    lda ra_byte
    sta rabuf_data-1,x
    rts

;Find the current channel (cur_sa, cur_pa) in a table
;
;Call with the zero page address of the table in A and its length in
;bytes in X.  Each entry is 2 bytes: secondary address, primary address.
;An entry is free if its first byte is 0xff.
;
;Found:     carry clear, Y = offset of the second byte of the entry
;Not found: carry set, X = offset of the second byte of a free entry,
;           or 0xff if there is no free entry
;
sub_ff9e_table_find:
    sta tab_ptr
    stx tab_len
    ldx #0xff                               ;No free entry seen yet
    ldy #0xff

lab_ffa6_next:
    iny                                     ;Y = offset of the first byte of the next entry
    cpy tab_len
    beq lab_ffc1_rts                        ;End of table: return with carry set
    lda (tab_ptr),y                         ;A = secondary address, or 0xff if free
    iny                                     ;Y = offset of the second byte
    cmp #0xff
    bne lab_ffb6_in_use
    tya
    tax                                     ;Remember this free entry
    bne lab_ffa6_next                       ;Branch always

lab_ffb6_in_use:
    cmp cur_sa
    bne lab_ffa6_next                       ;Branch if secondary address is different
    lda (tab_ptr),y
    cmp cur_pa
    bne lab_ffa6_next                       ;Branch if primary address is different
    clc                                     ;Found

lab_ffc1_rts:
    rts

;Not used.  These bytes are not code.
    .byte 0xff, 0x00, 0x01, 0xff, 0x0d, 0x01, 0xff, 0x0d, 0x01, 0xff, 0x0d, 0x00, 0x02
    .byte 0xff, 0x00, 0x01, 0xff, 0x0d, 0x01, 0xff, 0x0d, 0x01, 0xff, 0x0d, 0x00, 0x02
    .byte 0xff, 0x00, 0x01, 0xff, 0x0d, 0x01, 0xff, 0x0d, 0x01, 0xff, 0x0d, 0x00, 0x02
    .byte 0xff, 0x00, 0x01, 0xff, 0x0d, 0x01, 0xff, 0x0d, 0x01, 0xff, 0x0d, 0x00, 0x02
    .byte 0xff, 0x00, 0x01, 0xff

vectors:
    .word lab_f97e_irq      ;NMI
    .word lab_f8f7_reset    ;RESET
    .word lab_f97e_irq      ;IRQ

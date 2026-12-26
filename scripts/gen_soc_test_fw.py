#!/usr/bin/env python3
"""
Generate self-checking RV32IMC test firmware images for Minisys-RV SoC verification:
  - build/fw_sim_imem.hex  : Mode A simulation IMEM image (tests RV32IMC cross-word fetch,
    DMEM byte/half/word, Load/Store Access Fault trap, SW/LED/7-Seg/PWM, PIC + Timer0 IRQ +
    4x4 Keypad IRQ + Runtime UART TX; decoupled from board power-on fw_boot_*.hex)
  - build/fw_sim_dmem.hex  : Mode A simulation DMEM image
  - build/fw_uart_imem.hex : Mode B live-reprogrammed firmware sent over UART Loader
    (tests DMEM reprogrammed word, arms Watchdog, verifies 4-cycle WDT CPU reset & reboot)
"""
from pathlib import Path
import struct

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "build"
BUILD.mkdir(parents=True, exist_ok=True)


def r_type(funct7: int, rs2: int, rs1: int, funct3: int, rd: int, opcode: int = 0x33) -> int:
    return ((funct7 & 0x7F) << 25) | ((rs2 & 0x1F) << 20) | ((rs1 & 0x1F) << 15) | ((funct3 & 0x7) << 12) | ((rd & 0x1F) << 7) | (opcode & 0x7F)


def i_type(imm: int, rs1: int, funct3: int, rd: int, opcode: int = 0x13) -> int:
    return ((imm & 0xFFF) << 20) | ((rs1 & 0x1F) << 15) | ((funct3 & 0x7) << 12) | ((rd & 0x1F) << 7) | (opcode & 0x7F)


def s_type(imm: int, rs2: int, rs1: int, funct3: int, opcode: int = 0x23) -> int:
    imm &= 0xFFF
    return ((imm >> 5) << 25) | ((rs2 & 0x1F) << 20) | ((rs1 & 0x1F) << 15) | ((funct3 & 0x7) << 12) | ((imm & 0x1F) << 7) | (opcode & 0x7F)


def b_type(imm: int, rs2: int, rs1: int, funct3: int, opcode: int = 0x63) -> int:
    assert imm % 2 == 0 and -4096 <= imm <= 4094
    u = imm & 0x1FFF
    b12 = (u >> 12) & 1
    b11 = (u >> 11) & 1
    b10_5 = (u >> 5) & 0x3F
    b4_1 = (u >> 1) & 0xF
    return (b12 << 31) | (b10_5 << 25) | ((rs2 & 0x1F) << 20) | ((rs1 & 0x1F) << 15) | ((funct3 & 0x7) << 12) | (b4_1 << 8) | (b11 << 7) | opcode


def u_type(imm20: int, rd: int, opcode: int) -> int:
    return ((imm20 & 0xFFFFF) << 12) | ((rd & 0x1F) << 7) | (opcode & 0x7F)


def j_type(imm: int, rd: int, opcode: int = 0x6F) -> int:
    assert imm % 2 == 0
    u = imm & 0x1FFFFF
    b20 = (u >> 20) & 1
    b19_12 = (u >> 12) & 0xFF
    b11 = (u >> 11) & 1
    b10_1 = (u >> 1) & 0x3FF
    return (b20 << 31) | (b10_1 << 21) | (b11 << 20) | (b19_12 << 12) | ((rd & 0x1F) << 7) | opcode


def c_addi(rd: int, nzimm: int) -> int:
    assert rd != 0 and -32 <= nzimm <= 31 and nzimm != 0
    u = nzimm & 0x3F
    return (0b000 << 13) | (((u >> 5) & 1) << 12) | ((rd & 0x1F) << 7) | ((u & 0x1F) << 2) | 0b01


def ADDI(rd, rs1, imm): return (4, i_type(imm, rs1, 0, rd, 0x13))
def ADD(rd, rs1, rs2):  return (4, r_type(0x00, rs2, rs1, 0, rd, 0x33))
def MUL(rd, rs1, rs2):  return (4, r_type(0x01, rs2, rs1, 0, rd, 0x33))
def DIV(rd, rs1, rs2):  return (4, r_type(0x01, rs2, rs1, 4, rd, 0x33))
def LUI(rd, imm20):     return (4, u_type(imm20, rd, 0x37))
def LB(rd, rs1, imm):   return (4, i_type(imm, rs1, 0, rd, 0x03))
def LH(rd, rs1, imm):   return (4, i_type(imm, rs1, 1, rd, 0x03))
def LW(rd, rs1, imm):   return (4, i_type(imm, rs1, 2, rd, 0x03))
def LBU(rd, rs1, imm):  return (4, i_type(imm, rs1, 4, rd, 0x03))
def LHU(rd, rs1, imm):  return (4, i_type(imm, rs1, 5, rd, 0x03))
def SB(rs2, rs1, imm):  return (4, s_type(imm, rs2, rs1, 0, 0x23))
def SH(rs2, rs1, imm):  return (4, s_type(imm, rs2, rs1, 1, 0x23))
def SW(rs2, rs1, imm):  return (4, s_type(imm, rs2, rs1, 2, 0x23))
def BEQ(rs1, rs2, off): return (4, b_type(off, rs2, rs1, 0, 0x63))
def BNE(rs1, rs2, off): return (4, b_type(off, rs2, rs1, 1, 0x63))
def JAL(rd, off):       return (4, j_type(off, rd, 0x6F))
def CSRRW(rd, csr, rs1):return (4, i_type(csr, rs1, 1, rd, 0x73))
def CSRRS(rd, csr, rs1):return (4, i_type(csr, rs1, 2, rd, 0x73))
def MRET():             return (4, 0x30200073)
def C_ADDI(rd, imm):    return (2, c_addi(rd, imm))


class Emitter:
    def __init__(self):
        self.buf = bytearray()

    @property
    def pc(self) -> int:
        return len(self.buf)

    def org(self, addr: int):
        assert addr >= len(self.buf)
        while len(self.buf) < addr:
            if (addr - len(self.buf)) >= 4 and (len(self.buf) % 4 == 0):
                self.buf += struct.pack("<I", 0x00000013)  # NOP
            else:
                self.buf += struct.pack("<H", 0x0001)      # C.NOP

    def emit(self, insn):
        size, code = insn
        if size == 2:
            self.buf += struct.pack("<H", code & 0xFFFF)
        else:
            self.buf += struct.pack("<I", code & 0xFFFFFFFF)

    def to_words(self) -> list[int]:
        if len(self.buf) % 4 != 0:
            self.buf += b"\x01\x00"  # pad halfword with C.NOP
        return [struct.unpack_from("<I", self.buf, i)[0] for i in range(0, len(self.buf), 4)]


def build_firmware_a():
    e = Emitter()
    # Registers:
    # x2 (sp), x5 (dmem base 0x100), x8 (mmio base 0xFFFFFC00 = -1024)
    e.emit(LUI(2, 0x00010))           # sp = 0x0001_0000
    e.emit(ADDI(5, 0, 0x100))         # x5 = 0x0000_0100 (also trap vector addr!)
    e.emit(CSRRW(0, 0x305, 5))        # mtvec = 0x0000_0100

    # 1. DMEM narrow loads + RV32C + Cross-word RV32M
    e.emit(LB(6, 5, 2))               # x6 = 0x0000_007F (127)
    e.emit(LBU(7, 5, 3))              # x7 = 0x0000_0080 (128)
    e.emit(LH(9, 5, 0))               # x9 = 0xFFFF_8005
    e.emit(LHU(10, 5, 0))             # x10 = 0x0000_8005
    e.emit(C_ADDI(6, 2))              # 16-bit C.ADDI! x6 = 129 (PC is now 2-byte aligned!)
    e.emit(MUL(11, 6, 7))             # Cross-word 32-bit MUL! x11 = 129 * 128 = 16512 (0x4080)
    e.emit(DIV(12, 11, 6))            # Cross-word 32-bit DIV! x12 = 16512 / 129 = 128
    e.emit(C_ADDI(12, 1))             # 16-bit C.ADDI! x12 = 129 (PC back to 4-byte aligned!)
    e.emit(SW(11, 5, 4))              # DMEM[0x104] = 0x0000_4080

    # 2. MMIO: Read 24-bit Switches -> Write 24-bit LEDs & 8-digit 7-Seg Display
    # Note: entire MMIO window 0xFFFFFC00..0xFFFFFFFF fits directly in offset(x0)!
    e.emit(ADDI(8, 0, -1024))         # x8 = 0xFFFF_FC00
    e.emit(LHU(13, 0, -912))          # x13 = $SW_LOW  (0xFFFF_FC70 = -912)
    e.emit(LHU(14, 0, -910))          # x14 = $SW_HIGH (0xFFFF_FC72 = -910)
    e.emit(SH(13, 0, -928))           # $LED_LOW  (0xFFFF_FC60 = -928) = 0x1234
    e.emit(SH(14, 0, -926))           # $LED_HIGH (0xFFFF_FC62 = -926) = 0x005A
    e.emit(SH(13, 8, 0x00))           # $DISP_LOW  (0xFFFF_FC00) = 0x1234
    e.emit(ADDI(15, 0, 0x567))
    e.emit(SH(15, 8, 0x02))           # $DISP_HIGH (0xFFFF_FC02) = 0x0567

    # 3. PWM on Buzzer: MAX=9, CMP=3, CTRL=1 (40% duty cycle)
    e.emit(ADDI(15, 0, 9))
    e.emit(SH(15, 8, 0x30))           # $PWM_MAX  = 9
    e.emit(ADDI(15, 0, 3))
    e.emit(SH(15, 8, 0x32))           # $PWM_CMP  = 3
    e.emit(ADDI(15, 0, 1))
    e.emit(SH(15, 8, 0x34))           # $PWM_CTRL = 1

    # 4. Trigger Synchronous Load Access Fault (0x2000_0000) AND Illegal MMIO Byte-Write Fault (SB to LED_LOW)
    e.emit(LUI(16, 0x20000))
    e.emit(LW(17, 16, 0))             # Load Access Fault (mcause=5) -> DMEM[0x108] += 1
    e.emit(ADDI(15, 0, 0xFF))
    e.emit(SB(15, 8, 0x60))           # Illegal SB to $LED_LOW -> Store Access Fault (mcause=7), LED_LOW stays 0x1234!

    # 5. Enable PIC via 32-bit SW/LW ({PIC_ENABLE=0x0005, PIC_PENDING}), CPU interrupts, and start Timer 0
    e.emit(LUI(15, 0x00050))          # x15 = 0x0005_0000 (high halfword = PIC_ENABLE 0x0005)
    e.emit(SW(15, 8, 0x80))           # 32-bit SW to 0xFFFF_FC80!
    e.emit(LW(17, 8, 0x80))           # 32-bit LW from 0xFFFF_FC80 -> high halfword must be 0x0005!
    e.emit(LUI(15, 0x00001))          # 0x1000
    e.emit(ADDI(15, 15, -0x780))      # 0x1000 - 0x780 = 0x0880 (MEIE | MTIE)
    e.emit(CSRRW(0, 0x304, 15))       # mie = 0x880
    e.emit(ADDI(15, 0, 0x08))         # MIE = 1
    e.emit(CSRRS(0, 0x300, 15))       # mstatus |= MIE

    e.emit(SH(0, 8, 0x20))            # $TIMER0_CSR = 0 (one-shot, 1-cycle tick)
    e.emit(ADDI(15, 0, 30))
    e.emit(SH(15, 8, 0x24))           # $TIMER0_VAL = 30 -> starts Timer 0!

    # 6. Wait loop until fault_cnt==2 (0x108), timer_irq==1 (0x10C), keypad_val==0xC (0x110)
    wait_pc = e.pc
    e.emit(LW(18, 5, 0x08))           # fault_cnt (1 Load Fault + 1 MMIO SB Store Fault = 2)
    e.emit(ADDI(19, 0, 2))
    e.emit(BNE(18, 19, wait_pc - e.pc))
    e.emit(ADDI(19, 0, 1))
    e.emit(LW(18, 5, 0x0C))           # timer_irq_cnt
    e.emit(BNE(18, 19, wait_pc - e.pc))
    e.emit(LW(18, 5, 0x10))           # keypad_key
    e.emit(ADDI(19, 0, 0x0C))
    e.emit(BNE(18, 19, wait_pc - e.pc))

    # Signal Mode A complete: set LED_HIGH = 0x00A5 -> led_out = 24'hA5_1234
    e.emit(ADDI(15, 0, 0x0A5))
    e.emit(SH(15, 8, 0x62))
    done_pc = e.pc
    e.emit(JAL(0, done_pc - e.pc))    # Infinite loop awaiting Mode B UART Loader!

    # =====================================================================
    # Trap Handler at 0x0000_0100
    # Uses x28..x31 (t3..t6) so main registers x5..x19 remain untouched
    # =====================================================================
    e.org(0x0100)
    e.emit(CSRRS(28, 0x342, 0))       # x28 = mcause
    e.emit(ADDI(29, 0, 0x100))        # x29 = DMEM 0x100
    e.emit(ADDI(30, 0, -1024))        # x30 = MMIO 0xFFFF_FC00

    # Check if synchronous Load Access Fault (mcause == 5) or Store Access Fault (mcause == 7)
    e.emit(ADDI(31, 0, 5))
    e.emit(BEQ(28, 31, 12))           # jump to fault handler if cause 5
    e.emit(ADDI(31, 0, 7))
    e.emit(BNE(28, 31, 28))           # skip 6 insns (4 + 6*4 = 28) if neither 5 nor 7
    e.emit(LW(31, 29, 0x08))
    e.emit(ADDI(31, 31, 1))
    e.emit(SW(31, 29, 0x08))          # DMEM[0x108] += 1
    e.emit(CSRRS(31, 0x341, 0))       # mepc
    e.emit(ADDI(31, 31, 4))
    e.emit(CSRRW(0, 0x341, 31))       # mepc += 4

    # Check if Timer Interrupt (mcause == 0x8000_0007)
    e.emit(LUI(31, 0x80000))
    e.emit(ADDI(31, 31, 7))
    e.emit(BNE(28, 31, 20))           # skip 5 insns if not timer irq
    e.emit(LHU(31, 30, 0x20))         # Read $TIMER0_CSR (read-to-clear!)
    e.emit(LW(31, 29, 0x0C))
    e.emit(ADDI(31, 31, 1))
    e.emit(SW(31, 29, 0x0C))          # DMEM[0x10C] += 1

    # Check if External Interrupt via PIC (mcause == 0x8000_000B -> Keypad)
    e.emit(LUI(31, 0x80000))
    e.emit(ADDI(31, 31, 11))
    e.emit(BNE(28, 31, 20))           # skip 5 insns if not external irq
    e.emit(LHU(31, 30, 0x10))         # Read $KEY_DATA (clears KEY_STATUS!)
    e.emit(SW(31, 29, 0x10))          # DMEM[0x110] = keycode (0x0C)
    e.emit(ADDI(31, 31, 0x40))        # 0x40 + 0x0C = 0x4C ('L')
    e.emit(SH(31, 30, 0x40))          # Transmit 'L' via $UART_DATA!

    e.emit(MRET())
    return e.to_words()


def build_firmware_b():
    """
    Reprogrammed over UART Loader:
      - Reads DMEM[0x0000] (loaded via UART DMEM cmd = 0xCAFE_BEEF)
      - Checks $WDT_CTRL (0xFFFF_FC52) bit 1 (timeout_flag):
        * First boot (timeout_flag == 0): sets LED = 24'h77_BEEF, pre-sets WDT & arms it
          (Note: WDT_FEED sets cnt=0xFFFF=65535 cycles; we let it count down and fire 4-cycle CPU reset!)
        * Post-WDT reboot (timeout_flag == 1): clears & disables WDT ($WDT_CTRL = 0x0002),
          sets LED = 24'hFF_BEEF!
    """
    e = Emitter()
    e.emit(ADDI(8, 0, -1024))         # x8 = 0xFFFF_FC00
    e.emit(LHU(5, 0, 0))              # x5 = low 16b of DMEM[0x0000] = 0xBEEF
    e.emit(SH(5, 8, 0x60))            # $LED_LOW = 0xBEEF
    e.emit(LHU(6, 8, 0x52))           # x6 = $WDT_CTRL (bit 1 = timeout_flag)
    e.emit(ADDI(7, 0, 2))
    # Mask bit 1: since bit 0 is 0 or 1, if x6 >= 2 then timeout_flag == 1
    # Even simpler: after WDT timeout, wdt_en==1 and timeout_flag==1 -> x6 == 3!
    e.emit(ADDI(7, 0, 3))
    e.emit(BEQ(6, 7, 20))             # skip 4 insns (4 + 4*4 = 20) to post_wdt

    # First boot: LED_HIGH = 0x77, arm WDT via $WDT_FEED
    e.emit(ADDI(9, 0, 0x77))
    e.emit(SH(9, 8, 0x62))            # led_out = 24'h77_BEEF
    e.emit(SH(9, 8, 0x50))            # $WDT_FEED -> arms 0xFFFF countdown!
    e.emit(JAL(0, 0))                 # spin without feeding -> WDT resets CPU after 65536 cycles!

    # Post-WDT reboot: disable WDT & clear flag ($WDT_CTRL = 0x0002), LED_HIGH = 0xFF
    e.emit(ADDI(9, 0, 0x02))
    e.emit(SH(9, 8, 0x52))            # $WDT_CTRL = 0x0002 (EN=0, clear TIMEOUT_FLAG)
    e.emit(ADDI(9, 0, 0xFF))
    e.emit(SH(9, 8, 0x62))            # led_out = 24'hFF_BEEF
    e.emit(JAL(0, 0))
    return e.to_words()


def main():
    words_a = build_firmware_a()
    imem_hex = BUILD / "fw_sim_imem.hex"
    with imem_hex.open("w", encoding="ascii") as f:
        for w in words_a:
            f.write(f"{w:08x}\n")
        for _ in range(len(words_a), 16384):
            f.write("00000013\n")

    dmem_hex = BUILD / "fw_sim_dmem.hex"
    with dmem_hex.open("w", encoding="ascii") as f:
        for idx in range(16384):
            if idx == 0x40:  # byte address 0x0100
                f.write("807f8005\n")
            else:
                f.write("00000000\n")

    words_b = build_firmware_b()
    fw_b_txt = BUILD / "fw_uart_imem.hex"
    with fw_b_txt.open("w", encoding="ascii") as f:
        for w in words_b:
            f.write(f"{w:08x}\n")

    print(f"Generated Firmware A ({len(words_a)} words) and Firmware B ({len(words_b)} words).")


if __name__ == "__main__":
    main()

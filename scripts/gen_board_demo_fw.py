#!/usr/bin/env python3
"""
Generate an interactive on-board hardware verification firmware for Minisys-RV:
  Output: D:/SEU-CS-Project/minisys-rv/build/board_demo_imem.bin

Interactive Features on the Physical Minisys Board (50 MHz sys_clk):
  1. Runtime UART TX (115200 8N1 on COM6):
     - Sends "Minisys-RV 50MHz READY!\\r\\n" immediately on boot.
     - Sends "KEY=X\\r\\n" whenever a 4x4 matrix keypad key is pressed.
  2. 24 Slide Switches -> 24 LEDs (SW23..0 -> RLD7..0, YLD7..0, GLD7..0):
     - Flipping any switch immediately lights the corresponding LED directly above it.
  3. 8-Digit 7-Segment Display ("TTTT.KKKK"):
     - Left 4 digits (TTTT.): 1-second BCD decimal uptime counter (0000..9999)
       driven by hardware Timer 0 (1 ms prescaler x 1000) + RV32M hardware DIV/REM!
     - Right 4 digits (KKKK): 4-digit scrolling hex calculator display for the
       4x4 Matrix Keypad (1..9, 0, A..D, *=E, #=F).
  4. Cross Push Buttons & Reset:
     - S1 (Right, R1) : Hold to play a 1 kHz PWM tone on the onboard buzzer (A19); silent on release.
     - S2 (Left,  P1) : Clear right 4-digit keypad display back to 0000.
     - S4 (Center,P4) : Reset left 4-digit second counter back to 0000.
     - S6 (White, P20): Hardware master reset (re-runs boot banner & resets to 0000.0000).
"""
from __future__ import annotations
from pathlib import Path
import struct

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "build"
BUILD.mkdir(parents=True, exist_ok=True)


def r_type(funct7: int, rs2: int, rs1: int, funct3: int, rd: int, opcode: int = 0x33) -> int:
    return (
        ((funct7 & 0x7F) << 25)
        | ((rs2 & 0x1F) << 20)
        | ((rs1 & 0x1F) << 15)
        | ((funct3 & 0x7) << 12)
        | ((rd & 0x1F) << 7)
        | (opcode & 0x7F)
    )


def i_type(imm: int, rs1: int, funct3: int, rd: int, opcode: int = 0x13) -> int:
    return ((imm & 0xFFF) << 20) | ((rs1 & 0x1F) << 15) | ((funct3 & 0x7) << 12) | ((rd & 0x1F) << 7) | (opcode & 0x7F)


def s_type(imm: int, rs2: int, rs1: int, funct3: int, opcode: int = 0x23) -> int:
    imm &= 0xFFF
    return (
        ((imm >> 5) << 25)
        | ((rs2 & 0x1F) << 20)
        | ((rs1 & 0x1F) << 15)
        | ((funct3 & 0x7) << 12)
        | ((imm & 0x1F) << 7)
        | (opcode & 0x7F)
    )


def b_type(imm: int, rs2: int, rs1: int, funct3: int, opcode: int = 0x63) -> int:
    assert imm % 2 == 0 and -4096 <= imm <= 4094, f"branch offset out of range: {imm}"
    u = imm & 0x1FFF
    b12 = (u >> 12) & 1
    b11 = (u >> 11) & 1
    b10_5 = (u >> 5) & 0x3F
    b4_1 = (u >> 1) & 0xF
    return (
        (b12 << 31)
        | (b10_5 << 25)
        | ((rs2 & 0x1F) << 20)
        | ((rs1 & 0x1F) << 15)
        | ((funct3 & 0x7) << 12)
        | (b4_1 << 8)
        | (b11 << 7)
        | opcode
    )


def u_type(imm20: int, rd: int, opcode: int = 0x37) -> int:
    return ((imm20 & 0xFFFFF) << 12) | ((rd & 0x1F) << 7) | (opcode & 0x7F)


def j_type(imm: int, rd: int, opcode: int = 0x6F) -> int:
    assert imm % 2 == 0, f"jal offset not even: {imm}"
    u = imm & 0x1FFFFF
    b20 = (u >> 20) & 1
    b19_12 = (u >> 12) & 0xFF
    b11 = (u >> 11) & 1
    b10_1 = (u >> 1) & 0x3FF
    return (b20 << 31) | (b10_1 << 21) | (b11 << 20) | (b19_12 << 12) | ((rd & 0x1F) << 7) | opcode


class Asm:
    def __init__(self) -> None:
        self.insns: list[tuple[str, tuple]] = []
        self.labels: dict[str, int] = {}

    @property
    def pc(self) -> int:
        return len(self.insns) * 4

    def label(self, name: str) -> None:
        assert name not in self.labels, f"duplicate label: {name}"
        self.labels[name] = self.pc

    def emit_word(self, word: int) -> None:
        self.insns.append(("raw", (word & 0xFFFFFFFF,)))

    def addi(self, rd: int, rs1: int, imm: int) -> None:
        self.insns.append(("raw", (i_type(imm, rs1, 0, rd, 0x13),)))

    def andi(self, rd: int, rs1: int, imm: int) -> None:
        self.insns.append(("raw", (i_type(imm, rs1, 7, rd, 0x13),)))

    def ori(self, rd: int, rs1: int, imm: int) -> None:
        self.insns.append(("raw", (i_type(imm, rs1, 6, rd, 0x13),)))

    def slli(self, rd: int, rs1: int, shamt: int) -> None:
        self.insns.append(("raw", (i_type(shamt & 0x1F, rs1, 1, rd, 0x13),)))

    def or_(self, rd: int, rs1: int, rs2: int) -> None:
        self.insns.append(("raw", (r_type(0x00, rs2, rs1, 6, rd, 0x33),)))

    def divu(self, rd: int, rs1: int, rs2: int) -> None:
        self.insns.append(("raw", (r_type(0x01, rs2, rs1, 5, rd, 0x33),)))

    def remu(self, rd: int, rs1: int, rs2: int) -> None:
        self.insns.append(("raw", (r_type(0x01, rs2, rs1, 7, rd, 0x33),)))

    def lui(self, rd: int, imm20: int) -> None:
        self.insns.append(("raw", (u_type(imm20, rd, 0x37),)))

    def li32(self, rd: int, val: int) -> None:
        val &= 0xFFFFFFFF
        lo = val & 0xFFF
        if lo >= 0x800:
            lo -= 0x1000
        hi = ((val - lo) >> 12) & 0xFFFFF
        if hi == 0:
            self.addi(rd, 0, lo)
        else:
            self.lui(rd, hi)
            if lo != 0:
                self.addi(rd, rd, lo)

    def lhu(self, rd: int, rs1: int, imm: int) -> None:
        self.insns.append(("raw", (i_type(imm, rs1, 5, rd, 0x03),)))

    def sh(self, rs2: int, rs1: int, imm: int) -> None:
        self.insns.append(("raw", (s_type(imm, rs2, rs1, 1, 0x23),)))

    def jalr(self, rd: int, rs1: int, imm: int = 0) -> None:
        self.insns.append(("raw", (i_type(imm, rs1, 0, rd, 0x67),)))

    def beq(self, rs1: int, rs2: int, target: str) -> None:
        self.insns.append(("b", (0, rs1, rs2, target)))

    def bne(self, rs1: int, rs2: int, target: str) -> None:
        self.insns.append(("b", (1, rs1, rs2, target)))

    def bltu(self, rs1: int, rs2: int, target: str) -> None:
        self.insns.append(("b", (6, rs1, rs2, target)))

    def bgeu(self, rs1: int, rs2: int, target: str) -> None:
        self.insns.append(("b", (7, rs1, rs2, target)))

    def jal(self, rd: int, target: str) -> None:
        self.insns.append(("j", (rd, target)))

    def assemble(self) -> bytes:
        out = bytearray()
        for idx, (kind, args) in enumerate(self.insns):
            cur_pc = idx * 4
            if kind == "raw":
                word = args[0]
            elif kind == "b":
                funct3, rs1, rs2, target = args
                word = b_type(self.labels[target] - cur_pc, rs2, rs1, funct3)
            elif kind == "j":
                rd, target = args
                word = j_type(self.labels[target] - cur_pc, rd)
            else:
                raise ValueError(kind)
            out += struct.pack("<I", word & 0xFFFFFFFF)
        return bytes(out)


def build_demo() -> bytes:
    a = Asm()
    # Register allocation:
    #   x1  (ra) : subroutine return address
    #   x2  (sp) : 0x0001_0000
    #   x8  (s0) : MMIO base 0xFFFF_FC00 (-1024)
    #   x9  (s1) : seconds counter (0..9999)
    #   x10 (a0) : argument (char to transmit via UART, or number to convert to BCD)
    #   x18 (s2) : 4-digit scrolling hex keypad register (0x0000..0xFFFF)
    #   x19 (s3) : constant 10
    #   x20 (s4) : constant 10000

    a.lui(2, 0x00010)          # sp = 0x0001_0000
    a.addi(8, 0, -1024)        # s0 = 0xFFFF_FC00
    a.addi(9, 0, 0)            # s1 = seconds = 0
    a.addi(18, 0, 0)           # s2 = keypad_hex = 0x0000
    a.addi(19, 0, 10)          # s3 = 10
    a.li32(20, 10000)          # s4 = 10000

    # Enable all 8 7-seg digits and light decimal point on digit 4 (0xFF10): "TTTT.KKKK"
    a.li32(5, 0xFF10)
    a.sh(5, 8, 0x04)           # $DISP_CTRL = 0xFF10
    a.sh(0, 8, 0x00)           # $DISP_LOW  = 0x0000
    a.sh(0, 8, 0x02)           # $DISP_HIGH = 0x0000

    # Configure PWM for crisp 1 kHz tone @ 50 MHz (MAX=49999, CMP=24999), initially OFF (CTRL=0)
    a.li32(5, 49999)
    a.sh(5, 8, 0x30)           # $PWM_MAX  = 49999
    a.li32(5, 24999)
    a.sh(5, 8, 0x32)           # $PWM_CMP  = 24999
    a.sh(0, 8, 0x34)           # $PWM_CTRL = 0 (silent)

    # Configure Timer 0: repeat timer mode + 1 ms prescaler (0x000A), reload = 1000 ms (1.000 s)
    a.addi(5, 0, 0x0A)
    a.sh(5, 8, 0x20)           # $TIMER0_CSR = 0x000A
    a.li32(5, 1000)
    a.sh(5, 8, 0x24)           # $TIMER0_VAL = 1000 -> starts 1 Hz tick!

    # Send boot banner over UART (115200 8N1 on COM6)
    for ch in b"Minisys-RV 50MHz READY!\r\n":
        a.addi(10, 0, ch)
        a.jal(1, "uart_putc")

    # =========================================================================
    # Main Interactive Polling Loop
    # =========================================================================
    a.label("main_loop")

    # 1. Mirror all 24 slide switches directly to the 24 LEDs above them
    a.lhu(5, 8, 0x70)          # $SW_LOW  (SW15..SW0)
    a.lhu(6, 8, 0x72)          # $SW_HIGH (SW23..SW16)
    a.sh(5, 8, 0x60)           # $LED_LOW
    a.sh(6, 8, 0x62)           # $LED_HIGH

    # 2. Push buttons ($BTN_STATUS at 0xFC74: [0]=S1, [1]=S2, [2]=S3, [3]=S4)
    a.lhu(7, 8, 0x74)
    # S1 (bit 0): hold to sound 1 kHz PWM buzzer, release to silence
    a.andi(5, 7, 0x01)
    a.sh(5, 8, 0x34)           # $PWM_CTRL = (S1 ? 1 : 0)

    # S2 (bit 1): clear keypad display (s2 = 0)
    a.andi(5, 7, 0x02)
    a.beq(5, 0, "skip_s2")
    a.addi(18, 0, 0)
    a.label("skip_s2")

    # S4 (bit 3): reset seconds counter (s1 = 0)
    a.andi(5, 7, 0x08)
    a.beq(5, 0, "skip_s4")
    a.addi(9, 0, 0)
    a.label("skip_s4")

    # 3. Poll Timer 0 1-second tick ($TIMER0_CSR bit 0, read-to-clear)
    a.lhu(5, 8, 0x20)
    a.andi(5, 5, 0x01)
    a.beq(5, 0, "skip_timer")
    a.addi(9, 9, 1)
    a.bltu(9, 20, "skip_timer")
    a.addi(9, 0, 0)            # wrap 9999 -> 0000
    a.label("skip_timer")

    # 4. Poll 4x4 Matrix Keypad ($KEY_STATUS at 0xFC12 bit 0)
    a.lhu(5, 8, 0x12)
    a.andi(5, 5, 0x01)
    a.beq(5, 0, "skip_keypad")
    a.lhu(6, 8, 0x10)          # Read $KEY_DATA (0..15, also clears key_valid!)
    a.andi(6, 6, 0x0F)
    a.slli(18, 18, 4)
    a.or_(18, 18, 6)
    a.li32(5, 0xFFFF)
    a.ori(5, 5, 0)             # mask 16 bits
    # Log "KEY=X\r\n" to UART!
    for ch in b"KEY=":
        a.addi(10, 0, ch)
        a.jal(1, "uart_putc")
    a.addi(5, 0, 10)
    a.bltu(6, 5, "key_dec")
    a.addi(10, 6, ord("A") - 10)
    a.jal(0, "key_send")
    a.label("key_dec")
    a.addi(10, 6, ord("0"))
    a.label("key_send")
    a.jal(1, "uart_putc")
    a.addi(10, 0, 13)
    a.jal(1, "uart_putc")
    a.addi(10, 0, 10)
    a.jal(1, "uart_putc")
    a.label("skip_keypad")

    # 5. Update 8-digit 7-Segment Display:
    #    DISP_LOW  = s2 (4-digit hex keypad value)
    #    DISP_HIGH = BCD(s1) computed via RV32M hardware DIVU/REMU!
    a.sh(18, 8, 0x00)          # $DISP_LOW
    a.addi(10, 9, 0)
    a.jal(1, "to_bcd16")
    a.sh(10, 8, 0x02)          # $DISP_HIGH

    a.jal(0, "main_loop")

    # =========================================================================
    # Subroutine: uart_putc(a0 = byte)
    # Waits until $UART_STATUS (0xFC42) bit 1 (tx_rdy) == 1, then writes $UART_DATA (0xFC40)
    # =========================================================================
    a.label("uart_putc")
    a.lhu(5, 8, 0x42)
    a.andi(5, 5, 0x02)
    a.beq(5, 0, "uart_putc")
    a.sh(10, 8, 0x40)
    a.jalr(0, 1, 0)

    # =========================================================================
    # Subroutine: to_bcd16(a0 = 0..9999) -> a0 = 4-digit packed BCD
    # Exercises RV32M hardware DIVU / REMU on 50 MHz FPGA fabric
    # =========================================================================
    a.label("to_bcd16")
    a.remu(11, 10, 19)         # d0 = val % 10
    a.divu(10, 10, 19)         # val /= 10
    a.remu(12, 10, 19)         # d1 = val % 10
    a.divu(10, 10, 19)         # val /= 10
    a.remu(13, 10, 19)         # d2 = val % 10
    a.divu(14, 10, 19)         # d3 = val / 10
    a.slli(12, 12, 4)
    a.slli(13, 13, 8)
    a.slli(14, 14, 12)
    a.or_(10, 11, 12)
    a.or_(10, 10, 13)
    a.or_(10, 10, 14)
    a.jalr(0, 1, 0)

    return a.assemble()


def main() -> None:
    fw = build_demo()
    out_bin = BUILD / "board_demo_imem.bin"
    out_bin.write_bytes(fw)
    print(f"Generated {out_bin} ({len(fw)} bytes, {len(fw) // 4} RV32IM instructions)")


if __name__ == "__main__":
    main()

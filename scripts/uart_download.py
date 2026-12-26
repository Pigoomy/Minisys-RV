#!/usr/bin/env python3
"""
Minisys-RV Host UART Online Program Downloader (Zero-Dependency Windows/PySerial CLI)
Implements the Mode B white-box UART Loader protocol (115200 8N1, Little-Endian):
  Magic[4B]      : 0x55 0xAA 0x52 0x56 ("U\\xAARV")
  Cmd[1B]        : 0x01 = IMEM, 0x02 = DMEM, 0x03 = BOOT
  StartWord[2B]  : Starting 32-bit word index (0..16383)
  WordCount[2B]  : Number of 32-bit words (N)
  Payload[4*N B] : Little-endian 32-bit words
  Checksum[2B]   : Unsigned 16-bit byte sum of [Cmd..Payload]
  Response[1B]   : 0x06 = ACK, 0x15 = NAK

Supports .hex (1 word per line), .coe (Vivado memory_initialization_vector), and raw .bin!
"""
from __future__ import annotations
import argparse
import ctypes
from ctypes import wintypes
from pathlib import Path
import re
import struct
import sys

MAGIC = b"\x55\xAA\x52\x56"
CMD_IMEM = 0x01
CMD_DMEM = 0x02
CMD_BOOT = 0x03
ACK = 0x06
NAK = 0x15


def load_words(path: Path, trim_trailing_val: int | None = None) -> list[int]:
    suffix = path.suffix.lower()
    if suffix == ".bin":
        raw = path.read_bytes()
        if len(raw) % 4 != 0:
            raw += b"\x00" * (4 - (len(raw) % 4))
        words = [struct.unpack_from("<I", raw, i)[0] for i in range(0, len(raw), 4)]
    elif suffix == ".coe":
        text = path.read_text(encoding="utf-8", errors="ignore")
        m = re.search(r"memory_initialization_vector\s*=\s*(.*)", text, re.I | re.S)
        body = m.group(1) if m else text
        tokens = [t for t in re.split(r"[,;\s]+", body) if t and not t.startswith("//")]
        words = [int(t, 16) & 0xFFFFFFFF for t in tokens]
    else:
        lines = path.read_text(encoding="utf-8", errors="ignore").splitlines()
        words = []
        for line in lines:
            clean = line.split("//")[0].split("#")[0].strip()
            if clean:
                words.append(int(clean, 16) & 0xFFFFFFFF)

    if len(words) > 16384:
        raise ValueError(f"{path} exceeds 64 KiB (16384 words): {len(words)} words")
    if trim_trailing_val is not None:
        while len(words) > 1 and words[-1] == trim_trailing_val:
            words.pop()
    return words


def build_frame(cmd: int, start_word: int, words: list[int]) -> bytes:
    header = struct.pack("<BHH", cmd, start_word & 0xFFFF, len(words) & 0xFFFF)
    body = b"".join(struct.pack("<I", w & 0xFFFFFFFF) for w in words)
    payload = header + body
    csum = sum(payload) & 0xFFFF
    return MAGIC + payload + struct.pack("<H", csum)


class Win32SerialPort:
    """Zero-dependency Windows Win32 COM port wrapper via ctypes."""

    GENERIC_READ = 0x80000000
    GENERIC_WRITE = 0x40000000
    OPEN_EXISTING = 3
    INVALID_HANDLE_VALUE = ctypes.c_void_p(-1).value

    class DCB(ctypes.Structure):
        _fields_ = [
            ("DCBlength", wintypes.DWORD),
            ("BaudRate", wintypes.DWORD),
            ("flags", wintypes.DWORD),
            ("wReserved", wintypes.WORD),
            ("XonLim", wintypes.WORD),
            ("XoffLim", wintypes.WORD),
            ("ByteSize", wintypes.BYTE),
            ("Parity", wintypes.BYTE),
            ("StopBits", wintypes.BYTE),
            ("XonChar", ctypes.c_char),
            ("XoffChar", ctypes.c_char),
            ("ErrorChar", ctypes.c_char),
            ("EofChar", ctypes.c_char),
            ("EvtChar", ctypes.c_char),
            ("wReserved1", wintypes.WORD),
        ]

    class COMMTIMEOUTS(ctypes.Structure):
        _fields_ = [
            ("ReadIntervalTimeout", wintypes.DWORD),
            ("ReadTotalTimeoutMultiplier", wintypes.DWORD),
            ("ReadTotalTimeoutConstant", wintypes.DWORD),
            ("WriteTotalTimeoutMultiplier", wintypes.DWORD),
            ("WriteTotalTimeoutConstant", wintypes.DWORD),
        ]

    def __init__(self, port: str, baudrate: int = 115200, timeout_ms: int = 5000):
        self.k32 = ctypes.WinDLL("kernel32", use_last_error=True)
        self.k32.CreateFileW.argtypes = [
            wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD,
            ctypes.c_void_p, wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE,
        ]
        self.k32.CreateFileW.restype = wintypes.HANDLE
        self.k32.GetCommState.argtypes = [wintypes.HANDLE, ctypes.POINTER(self.DCB)]
        self.k32.GetCommState.restype = wintypes.BOOL
        self.k32.SetCommState.argtypes = [wintypes.HANDLE, ctypes.POINTER(self.DCB)]
        self.k32.SetCommState.restype = wintypes.BOOL
        self.k32.SetCommTimeouts.argtypes = [wintypes.HANDLE, ctypes.POINTER(self.COMMTIMEOUTS)]
        self.k32.SetCommTimeouts.restype = wintypes.BOOL
        self.k32.PurgeComm.argtypes = [wintypes.HANDLE, wintypes.DWORD]
        self.k32.PurgeComm.restype = wintypes.BOOL
        self.k32.WriteFile.argtypes = [
            wintypes.HANDLE, ctypes.c_void_p, wintypes.DWORD,
            ctypes.POINTER(wintypes.DWORD), ctypes.c_void_p,
        ]
        self.k32.WriteFile.restype = wintypes.BOOL
        self.k32.ReadFile.argtypes = [
            wintypes.HANDLE, ctypes.c_void_p, wintypes.DWORD,
            ctypes.POINTER(wintypes.DWORD), ctypes.c_void_p,
        ]
        self.k32.ReadFile.restype = wintypes.BOOL
        self.k32.CloseHandle.argtypes = [wintypes.HANDLE]
        self.k32.CloseHandle.restype = wintypes.BOOL

        dev = port if port.startswith("\\\\.\\") else f"\\\\.\\{port}"
        self.handle = self.k32.CreateFileW(
            dev, self.GENERIC_READ | self.GENERIC_WRITE, 0, None, self.OPEN_EXISTING, 0, None
        )
        if self.handle == self.INVALID_HANDLE_VALUE or self.handle is None:
            err = ctypes.get_last_error()
            self.handle = None
            raise OSError(f"Failed to open serial port {port} (WinError {err})")

        dcb = self.DCB()
        dcb.DCBlength = ctypes.sizeof(self.DCB)
        if not self.k32.GetCommState(self.handle, ctypes.byref(dcb)):
            self.close()
            raise OSError("GetCommState failed")
        dcb.BaudRate = baudrate
        dcb.flags = 0x0001  # fBinary = 1, no flow control, no parity
        dcb.ByteSize = 8
        dcb.Parity = 0      # NOPARITY
        dcb.StopBits = 0    # ONESTOPBIT
        if not self.k32.SetCommState(self.handle, ctypes.byref(dcb)):
            self.close()
            raise OSError("SetCommState failed")

        to = self.COMMTIMEOUTS(50, 10, timeout_ms, 10, timeout_ms)
        self.k32.SetCommTimeouts(self.handle, ctypes.byref(to))
        self.k32.PurgeComm(self.handle, 0x000F)

    def write(self, data: bytes) -> None:
        written = wintypes.DWORD(0)
        if not self.k32.WriteFile(self.handle, data, len(data), ctypes.byref(written), None):
            raise OSError("Serial WriteFile failed")
        if written.value != len(data):
            raise OSError(f"Short serial write: {written.value}/{len(data)}")

    def read_byte(self) -> int:
        buf = ctypes.create_string_buffer(1)
        read_n = wintypes.DWORD(0)
        if not self.k32.ReadFile(self.handle, buf, 1, ctypes.byref(read_n), None) or read_n.value != 1:
            raise TimeoutError("Timed out waiting for ACK/NAK from Minisys-RV board")
        return buf.raw[0]

    def purge(self) -> None:
        if self.handle and self.handle != self.INVALID_HANDLE_VALUE:
            self.k32.PurgeComm(self.handle, 0x000F)

    def close(self) -> None:
        if self.handle and self.handle != self.INVALID_HANDLE_VALUE:
            self.k32.CloseHandle(self.handle)
            self.handle = None


def send_and_verify(port: Win32SerialPort, label: str, frame: bytes, max_retries: int = 3) -> None:
    last_err = ""
    for attempt in range(1, max_retries + 1):
        if attempt > 1:
            port.purge()
        port.write(frame)
        try:
            resp = port.read_byte()
        except TimeoutError as exc:
            last_err = str(exc)
            print(f"[WARN] {label} attempt {attempt}/{max_retries}: timeout waiting for ACK/NAK, retrying...")
            continue
        if resp == ACK:
            suffix = f" (retry {attempt}/{max_retries})" if attempt > 1 else ""
            print(f"[OK] {label} ({len(frame)} bytes) -> ACK (0x06){suffix}")
            return
        if resp == NAK:
            last_err = f"[ERR] {label} rejected with NAK (0x15): checksum mismatch (CPU safely held in reset)"
            print(f"[WARN] {label} attempt {attempt}/{max_retries}: received NAK (0x15), retransmitting...")
            continue
        last_err = f"[ERR] {label} unexpected response byte: 0x{resp:02X}"
        print(f"[WARN] {label} attempt {attempt}/{max_retries}: unexpected response 0x{resp:02X}, retrying...")
    raise RuntimeError(last_err)


def main() -> int:
    parser = argparse.ArgumentParser(description="Download IMEM/DMEM firmware to Minisys-RV over UART")
    parser.add_argument("--port", required=True, help="Serial COM port (e.g. COM3)")
    parser.add_argument("--baud", type=int, default=115200, help="Baud rate (default: 115200)")
    parser.add_argument("--imem", type=Path, required=True, help="Instruction image (.hex/.coe/.bin)")
    parser.add_argument("--dmem", type=Path, default=None, help="Optional Data image (.hex/.coe/.bin)")
    parser.add_argument("--no-trim", action="store_true", help="Send full 64KB image without trimming trailing NOP/zero")
    args = parser.parse_args()

    imem_words = load_words(args.imem, None if args.no_trim else 0x00000013)
    # Also trim trailing 0x00000000 if .coe/.bin padded with zeros
    if not args.no_trim:
        while len(imem_words) > 1 and imem_words[-1] == 0x00000000:
            imem_words.pop()

    dmem_words = load_words(args.dmem, None if args.no_trim else 0x00000000) if args.dmem else []

    ser = Win32SerialPort(args.port, args.baud)
    try:
        if dmem_words:
            send_and_verify(ser, f"DMEM ({len(dmem_words)} words)", build_frame(CMD_DMEM, 0, dmem_words))
        send_and_verify(ser, f"IMEM ({len(imem_words)} words)", build_frame(CMD_IMEM, 0, imem_words))
        send_and_verify(ser, "BOOT CPU", build_frame(CMD_BOOT, 0, []))
    finally:
        ser.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())

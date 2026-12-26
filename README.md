# Minisys-RV 哈佛架构 RISC-V SoC 硬件工程

面向东南大学《计算机系统综合课程设计》Minisys 实验板（Xilinx Artix-7 `xc7a100tfgg484-1`）的完整五级流水线哈佛架构 SoC 工程。

## 核心特性

- **五级顺序流水线处理器核（`rv_core`）**：完整支持 **RV32I + RV32M（严格 4 拍 4 路独立 `DSP48E1` 全内部流水硬件乘法 + 寄存器锁存恢复余数除法）+ RV32C（16 位压缩指令与跨字取指拼接）+ Zicsr + M 态精确异常与中断**，配备 **3 字（96 位）滑动预取与 RVC 高半字缓存**（顺序 32 位、16 位压缩对及跨字 32 位指令均可维持 1 条/拍吞吐）、**ID 级 `JAL/C.J/C.JAL` 提前重定向与 BTFN 向后分支静态预测**（预测命中损失由 3 拍降至 1 拍）与切分关键路径的 WB 级寄存器 Load 前递；全芯片统一同步复位，工作主频 **50 MHz**（`WNS = +4.628 ns`，`WHS = +0.057 ns`，`drc_route.rpt` **0 条 DRC 警告**）。
- **哈佛存储结构（100% 推断 Artix-7 Block RAM，`0` 条 DRC 警告）**：
  - `64 KiB` 连续流水读指令存储器 `rv_imem_ram`：`0x0000_0000 .. 0x0000_FFFF`（16 块 `RAMB36E1`，1 字/拍吞吐）
  - `64 KiB` 字节写使能数据存储器 `rv_dmem_ram`：`0x0000_0000 .. 0x0000_FFFF`（16 块 `RAMB36E1`，Store 单拍零停顿、Load 两拍）
- **全套板级 APB4 外设与中断控制器（`0xFFFF_FC00 .. 0xFFFF_FFFF`）**：
  - `0xFFFF_FC00`：8 位 7 段共阳数码管硬件动态扫描控制器（`rv_periph_disp7seg`）
  - `0xFFFF_FC10`：4×4 矩阵键盘自动扫描与 10 ms 硬件消抖控制器（`rv_periph_keypad`）
  - `0xFFFF_FC20`：双 16 位定时/计数器 `CNT0` / `CNT1`（`rv_periph_timer`）
  - `0xFFFF_FC30`：16 位可预分频 PWM 控制器（驱动板载蜂鸣器 `A19` 与可选呼吸灯镜像）
  - `0xFFFF_FC40`：通用 8N1 UART 异步串口控制器（默认 `115200 bps`）
  - `0xFFFF_FC50`：16 位看门狗控制器 WDT（超时触发精确 4 周期局部 CPU 复位并置标志位）
  - `0xFFFF_FC60`：24 位红/黄/绿 LED 输出控制器
  - `0xFFFF_FC70`：24 位拨码开关同步输入与 5 路十字按键硬件消抖输入控制器
  - `0xFFFF_FC80`：5 源可编程中断控制器 PIC（`rv_pic`，双通道分发至 `irq_timer` / `irq_external`）
- **双模程序加载机制**：
  - **模式 A（上电即跑）**：通过 `$readmemh` / `.coe` 将 BIOS 与默认应用直接固化入片内 BRAM；
  - **模式 B（自研白盒 RTL UART 在线热烧录）**：`rv_uart_loader` 共享板载 Type-C 串口（`Y19 / V18`），支持魔数唤醒帧（`55 AA 52 56`）或按住 `S5` 键在线改写 IMEM/DMEM、执行 16 位累加和校验回传 `ACK/NAK` 并秒级热重启 CPU。

完整的寄存器位域、地址映射、管脚分配与串口通信协议见 [Minisys-RV_SoC硬件与外设规范_v1.0.md](docs/Minisys-RV_SoC硬件与外设规范_v1.0.md)。

## 目录结构

| 路径 | 说明 |
| :--- | :--- |
| `rtl/core/` | 五级流水线 RV32IMC + Zicsr 处理器核与 APB4 主桥 |
| `rtl/soc/` | IMEM/DMEM 存储体、数据总线译码、UART 收发与在线烧录器、PIC、顶层 `minisys_rv_top.sv` |
| `rtl/periph/` | 数码管、4×4 键盘、双定时器、PWM、WDT、LED、拨码/按键及 APB4 外设互联 |
| `constraints/minisys_rv.xdc` | Minisys 实验板 `xc7a100tfgg484-1` 完整管脚、Bank 电平与时序约束 |
| `tb/tb_minisys_rv_soc.sv` | 全系统自检 Testbench（覆盖双模启动、全部外设、异常中断、在线烧录与看门狗复位） |
| `scripts/gen_soc_test_fw.py` | 生成独立的 SoC 仿真自检固件 `build/fw_sim_*.hex` 与 `fw_uart_imem.hex`（与上板固化镜像 `fw_boot_*.hex` 解耦） |
| `scripts/sim_soc.tcl` | Vivado `xvlog / xelab / xsim` 一键批处理系统仿真脚本（自动生成 `fw_sim_*.hex`） |
| `scripts/build_vivado.tcl` | Vivado 一键综合、布局布线、DRC/时序报告与 `.bit` 比特流生成脚本 |
| `scripts/create_vivado_project.tcl` | 一键生成可在 Vivado GUI 中打开的 `vivado_project/minisys_rv.xpr` 工程 |
| `scripts/uart_download.py` | 零第三方依赖的 Windows 上位机串口在线烧录命令行工具（支持 `.hex/.coe/.bin`） |

## 常用命令（PowerShell）

```powershell
$vivado = "E:\AMDDesignTools\2026.1\Vivado\bin\vivado.bat"

# 1. 生成仿真自检固件并运行 Vivado xsim 全系统回归
python scripts/gen_soc_test_fw.py
& $vivado -mode batch -nolog -nojournal -source scripts/sim_soc.tcl

# 2. 执行完整综合、布局布线、时序/DRC 签核并生成上板比特流 build/vivado/minisys_rv_top.bit
& $vivado -mode batch -nolog -nojournal -source scripts/build_vivado.tcl -tclargs bit

# 3. 生成 Vivado GUI 工程 vivado_project/minisys_rv.xpr（供图形化查看原理图与 JTAG 下载）
& $vivado -mode batch -nolog -nojournal -source scripts/create_vivado_project.tcl

# 4. 通过 Type-C 串口向已烧录比特流的实验板秒级热加载新程序
python scripts/uart_download.py --port COM3 --imem app_imem.coe --dmem app_dmem.coe
```

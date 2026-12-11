package net.gamebub.core.jaguar

import chisel3._
import chisel3.util._
import net.gamebub.framework.Core
import net.gamebub.framework.interface._
import platform.handheld.HandheldTop
import xilinx.{MMCM, BUFG}

/** Cartridge-only Jaguar integration for GameBub rev2 and rev4. */
class JaguarCore extends Module with Core {
  private val vco = 850000000.0
  // Forwarded SDRAM clock: its own MMCM output. The controller issues READ at its edge 0, the chip
  // takes it at phase p, drives the data after its edge p + T and the controller samples the pins at
  // its edge 3T, so the read needs p <= about 6.3 ns (set-up, W9825G6KH-6 at CL2: tAC 6 ns) and
  // p >= about 4.1 ns (hold, tOH 3 ns), and the write needs p >= about 3.9 ns (numbers from the first
  // routed build, gb/jaguar.xdc). 202.5 degrees = 5.29 ns at 106.25 MHz is the middle; upstream's
  // inverted clock (180 degrees = 4.71 ns) is inside the window too. The wrapper can trim the phase
  // at run time in steps of 21 ps (register 0x0000000c).
  private val sdramPhaseDegrees = 202.5
  private val period = 1.0 / (59.94 * 106250000.0 / (1170000000.0 / 11))
  private val displayDivider = (vco / ClocksV0.getClockDisplayHz(period)._1).floor.toInt
  // rev4 has the same SDRAM chip type (two on one bus: the platform holds the second off). The clock phase
  // is the rev2 one; it has not been measured on a rev4 board.
  private val boardRev = HandheldTop.argRevision.toInt
  require(boardRev == 2 || boardRev == 4, "Jaguar integration supports rev2 and rev4 only")
  HandheldTop.overlayFullDepth = false
  val io = IO(new Bundle {
    val clocks = new ClocksV0(106250000, (vco / displayDivider).toInt, 170000000)
    // One bounded NTSC raster; wide console pixels are decimated in the shell.
    val video = new VideoV0(320, 240, 6, 6, 6, period)
    val videoScaler = new VideoScalerV0(Seq(200, 224, 240).map { h =>
      VideoScalerV0.Mode(0, 0, 320, h, (4.0 / 3) * h / 320)
    })
    val audio = new AudioV0()
    val host = new HostV0()
    val input = new InputExtendedV0(numSlots = 2)
    val sdram = new SdramV0()
    val sram = new SramV0()
  })
  val pll = Module(new MMCM(50000000, 1, 17.0, Seq(
    MMCM.ClockOut(8), MMCM.ClockOut(displayDivider), MMCM.ClockOut(5),
    MMCM.ClockOut(8, phase = sdramPhaseDegrees)),
    fineShiftOutput = Some(3)))
  pll.io.clockIn := io.clocks.clockIn50M
  pll.io.powerDown := false.B
  io.clocks.clockOutSystem := BUFG(pll.io.clockOuts(0))
  io.clocks.clockOutDisplay := pll.io.clockOuts(1)
  io.clocks.clockOutSpi := BUFG(pll.io.clockOuts(2))
  io.clocks.locked := pll.io.locked

  val shell = Module(new JaguarTop)
  shell.io.clk_sys := clock
  shell.io.reset := reset.asBool
  shell.io.pll_locked := pll.io.locked
  shell.io.clk_sdram := BUFG(pll.io.clockOuts(3))
  pll.phaseShift.get.clock := clock
  pll.phaseShift.get.enable := shell.io.ps_en
  pll.phaseShift.get.increment := shell.io.ps_incdec
  shell.io.ps_done := pll.phaseShift.get.done
  shell.io.host_address := io.host.mem.address
  shell.io.host_wdata := io.host.mem.dataWrite
  shell.io.host_enable := io.host.mem.enable
  shell.io.host_write := io.host.mem.write
  io.host.mem.done := shell.io.host_done
  io.host.mem.dataRead := shell.io.host_rdata
  shell.io.host_cmd_request := io.host.commandHost.request
  io.host.commandHost.busy := shell.io.host_cmd_busy
  io.host.commandHost.done := shell.io.host_cmd_done
  io.host.commandHost.error := shell.io.host_cmd_error
  io.host.commandCore.request := false.B

  private def pad(slot: InputExtendedV0.Slot): UInt = {
    val b = slot.buttons
    val up = b.up || slot.analog.leftY < (-64).S
    val down = b.down || slot.analog.leftY > 64.S
    val left = b.left || slot.analog.leftX < (-64).S
    val right = b.right || slot.analog.leftX > 64.S
    // Select layer: Up/X/Right = 1/2/3, Left/Y/A = 4/5/6,
    // Down/B/R = 7/8/9, L/Start/L2 = 0/*/#. R2 is Option outside the layer.
    val keypad = Cat(b.l2, b.start, b.l1, b.r1, b.b, down, b.a, b.y, left, right, b.x, up)
    val normal = Cat(b.start, b.x || b.r2, b.y, b.b, b.a, up, down, left, right)
    Mux(slot.active, Mux(b.select, Cat(0.U(11.W), keypad, 0.U(9.W)),
      Cat(0.U(23.W), normal)), 0.U(32.W))
  }
  shell.io.joystick_0 := pad(io.input.slots(0))
  shell.io.joystick_1 := pad(io.input.slots(1))

  io.sdram.clock := shell.io.sdram_clk.asClock
  io.sdram.address := shell.io.sdram_a
  io.sdram.bank := shell.io.sdram_ba
  shell.io.sdram_dq_in := io.sdram.dataIn
  io.sdram.dataOut := shell.io.sdram_dq_out
  io.sdram.dataDir := shell.io.sdram_dq_oe // SdramV0 and top.sv: true drives the pins.
  io.sdram.dqm := shell.io.sdram_dqm
  io.sdram.cke := shell.io.sdram_cke.asUInt
  io.sdram.cs := 0.U // The core controller permanently selects chip 0 (the only one on rev2).
  io.sdram.ras := shell.io.sdram_ras_n
  io.sdram.cas := shell.io.sdram_cas_n
  io.sdram.we := shell.io.sdram_we_n
  io.sram.ceN := true.B
  io.sram.weN := true.B
  io.sram.oeN := true.B
  io.sram.writeMaskN := 3.U
  io.sram.address := 0.U
  io.sram.dataOut := 0.U
  io.sram.dataDir := false.B

  io.video.data.r := shell.io.video_r(7, 2)
  io.video.data.g := shell.io.video_g(7, 2)
  io.video.data.b := shell.io.video_b(7, 2)
  io.video.dataEnable := shell.io.video_de
  io.video.hblank := shell.io.video_hblank
  io.video.vblank := shell.io.video_vblank
  io.videoScaler.mode := shell.io.video_mode(1, 0)
  io.videoScaler.filter := VideoScalerV0.FilterSharpBilinear.U
  // Jerry's SCLK is programmable, usually near 44.1 kHz. There is no sample-valid
  // port. AudioV0/platform samples these held signed values at 48 kHz, as Pocket
  // does. A fixed-period AudioRateAdapter would impose the wrong source rate.
  io.audio.left := shell.io.audio_l.asSInt
  io.audio.right := shell.io.audio_r.asSInt
}

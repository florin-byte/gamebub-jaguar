package net.gamebub.core.jaguar

import chisel3._
import chisel3.util.HasExtModulePath

/** Physical Jaguar boundary; no Pocket platform sources are used. */
class JaguarTop extends ExtModule with HasExtModulePath {
  override def desiredName = "jaguar_gb_top"
  JaguarSources.files.foreach(addPath)
  val io = FlatIO(new Bundle {
    val clk_sys = Input(Clock())
    val reset = Input(Bool())
    val pll_locked = Input(Bool())
    val clk_sdram = Input(Clock())
    val ps_en = Output(Bool())
    val ps_incdec = Output(Bool())
    val ps_done = Input(Bool())
    val host_enable = Input(Bool())
    val host_write = Input(Bool())
    val host_address = Input(UInt(32.W))
    val host_wdata = Input(UInt(32.W))
    val host_rdata = Output(UInt(32.W))
    val host_done = Output(Bool())
    val host_cmd_request = Input(Bool())
    val host_cmd_busy = Output(Bool())
    val host_cmd_done = Output(Bool())
    val host_cmd_error = Output(Bool())
    val joystick_0 = Input(UInt(32.W))
    val joystick_1 = Input(UInt(32.W))
    val sdram_dq_in = Input(UInt(16.W))
    val sdram_dq_out = Output(UInt(16.W))
    val sdram_dq_oe = Output(Bool())
    val sdram_clk = Output(Bool())
    val sdram_cke = Output(Bool())
    val sdram_ras_n = Output(Bool())
    val sdram_cas_n = Output(Bool())
    val sdram_we_n = Output(Bool())
    val sdram_a = Output(UInt(13.W))
    val sdram_ba = Output(UInt(2.W))
    val sdram_dqm = Output(UInt(2.W))
    val video_r = Output(UInt(8.W))
    val video_g = Output(UInt(8.W))
    val video_b = Output(UInt(8.W))
    val video_de = Output(Bool())
    val video_hblank = Output(Bool())
    val video_vblank = Output(Bool())
    val video_mode = Output(UInt(3.W))
    val audio_l = Output(UInt(16.W))
    val audio_r = Output(UInt(16.W))
  })
}

object JaguarSources {
  private val base = "vendor/jaguar_pocket"
  val files: Seq[String] = {
    val manifest = scala.io.Source.fromFile(s"$base/xilinx/files.f")
    val entries = try manifest.getLines().map(_.trim)
      .filter(s => s.nonEmpty && !s.startsWith("//")).toVector finally manifest.close()
    val originals = entries.map(s => s"$base/$s") ++ Seq(
      s"$base/rtl/upstream/defines.vh", s"$base/gb/jaguar_gb_top.sv")
    // HasExtModulePath stages by basename. Fail rather than silently overwrite.
    require(originals.map(p => java.nio.file.Paths.get(p).getFileName.toString).distinct.size == originals.size)
    originals
  }
}

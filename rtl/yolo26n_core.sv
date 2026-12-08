`timescale 1ns/1ps

module yolo26n_core #(
  parameter int QUANT_BITS  = 8,
  parameter int PORT_MODE   = 2, // 1: single-port time-multiplexed SRAM, 2: dual-port
  parameter int WEIGHT_MODE = 1, // 0: ROM-baked weights, 1: writable weight SRAM
  parameter int SHIFT       = 2
)(
  input  logic       clk,
  input  logic       rst_n,
  // Runtime weight write port (active when WEIGHT_MODE == 1)
  input  logic       cfg_we,
  input  logic [5:0] cfg_addr,
  input  logic signed [7:0] cfg_wdata,
  // Activation load port
  input  logic       act_we,
  input  logic [3:0] act_addr,
  input  logic signed [7:0] act_wdata,
  // Inference control & streaming output
  input  logic       start_i,
  output logic       busy_o,
  output logic       done_o,
  output logic       out_valid_o,
  output logic [5:0] out_idx_o,
  output logic signed [7:0] out_data_o
);
  logic signed [7:0] act_mem [0:15];
  logic signed [7:0] wgt_mem [0:35];

  // ROM fallback table for WEIGHT_MODE == 0
  function automatic logic signed [7:0] rom_weight(input logic [5:0] idx);
    case (idx)
      6'd0:  return 8'sd1;  6'd1:  return 8'sd2;  6'd2:  return 8'sd1;
      6'd3:  return 8'sd0;  6'd4:  return 8'sd3;  6'd5:  return 8'sd0;
      6'd6:  return -8'sd1; 6'd7:  return 8'sd1;  6'd8:  return 8'sd2;
      6'd9:  return -8'sd1; 6'd10: return 8'sd1;  6'd11: return 8'sd0;
      6'd12: return 8'sd2;  6'd13: return 8'sd1;  6'd14: return -8'sd1;
      6'd15: return 8'sd0;  6'd16: return 8'sd2;  6'd17: return 8'sd1;
      6'd18: return 8'sd2;  6'd19: return 8'sd0;  6'd20: return -8'sd1;
      6'd21: return 8'sd1;  6'd22: return 8'sd2;  6'd23: return 8'sd1;
      6'd24: return 8'sd1;  6'd25: return -8'sd1; 6'd26: return 8'sd0;
      6'd27: return 8'sd0;  6'd28: return 8'sd1;  6'd29: return 8'sd2;
      6'd30: return -8'sd1; 6'd31: return 8'sd1;  6'd32: return 8'sd3;
      6'd33: return 8'sd2;  6'd34: return 8'sd0;  6'd35: return -8'sd1;
      default: return 8'sd0;
    endcase
  endfunction

  function automatic logic signed [7:0] q_weight(input logic signed [7:0] raw);
    if (QUANT_BITS == 4) begin
      if (raw > 8'sd7) return 8'sd7;
      else if (raw < -8'sd8) return -8'sd8;
      else return raw;
    end else begin
      return raw;
    end
  endfunction

  always_ff @(posedge clk) begin
    if (act_we) act_mem[act_addr] <= act_wdata;
    if (WEIGHT_MODE == 1 && cfg_we) wgt_mem[cfg_addr] <= cfg_wdata;
  end

  typedef enum logic [1:0] { S_IDLE, S_FETCH_SP, S_MAC, S_DONE } state_t;
  state_t st;
  logic [1:0] oc, y, x;
  logic [3:0] k_idx;
  logic signed [23:0] acc;
  logic signed [7:0]  sp_act_reg, sp_wgt_reg;
  logic sp_phase;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= S_IDLE;
      oc <= 2'd0; y <= 2'd0; x <= 2'd0;
      k_idx <= 4'd0;
      acc <= 24'sd0;
      sp_act_reg <= 8'sd0;
      sp_wgt_reg <= 8'sd0;
      sp_phase <= 1'b0;
      busy_o <= 1'b0;
      done_o <= 1'b0;
      out_valid_o <= 1'b0;
      out_idx_o <= 6'd0;
      out_data_o <= 8'sd0;
    end else begin
      out_valid_o <= 1'b0;
      case (st)
        S_IDLE: begin
          done_o <= 1'b0;
          if (start_i) begin
            busy_o <= 1'b1;
            oc <= 2'd0; y <= 2'd0; x <= 2'd0;
            k_idx <= 4'd0;
            acc <= 24'sd0;
            sp_phase <= 1'b0;
            st <= (PORT_MODE == 1) ? S_FETCH_SP : S_MAC;
          end
        end
        S_FETCH_SP: begin
          // Single-port SRAM time-multiplexing: phase 0 fetches activation, phase 1 fetches weight
          int ky, kx, iy, ix;
          logic signed [7:0] a_val, w_raw;
          ky = int'(k_idx) / 3;
          kx = int'(k_idx) % 3;
          iy = int'(y) + ky - 1;
          ix = int'(x) + kx - 1;
          a_val = (iy >= 0 && iy < 4 && ix >= 0 && ix < 4) ? act_mem[iy * 4 + ix] : 8'sd0;
          w_raw = (WEIGHT_MODE == 0) ? rom_weight(6'(oc) * 6'd9 + 6'(k_idx)) : wgt_mem[6'(oc) * 6'd9 + 6'(k_idx)];
          if (!sp_phase) begin
            sp_act_reg <= a_val;
            sp_phase <= 1'b1;
          end else begin
            sp_wgt_reg <= q_weight(w_raw);
            sp_phase <= 1'b0;
            st <= S_MAC;
          end
        end
        S_MAC: begin
          logic signed [7:0] a_use, w_use;
          logic signed [23:0] next_acc;
          int ky, kx, iy, ix;
          if (PORT_MODE == 2) begin
            ky = int'(k_idx) / 3;
            kx = int'(k_idx) % 3;
            iy = int'(y) + ky - 1;
            ix = int'(x) + kx - 1;
            a_use = (iy >= 0 && iy < 4 && ix >= 0 && ix < 4) ? act_mem[iy * 4 + ix] : 8'sd0;
            w_use = q_weight((WEIGHT_MODE == 0) ? rom_weight(6'(oc) * 6'd9 + 6'(k_idx)) : wgt_mem[6'(oc) * 6'd9 + 6'(k_idx)]);
          end else begin
            a_use = sp_act_reg;
            w_use = sp_wgt_reg;
          end
          next_acc = acc + (24'(a_use) * 24'(w_use));
          if (k_idx == 4'd8) begin
            logic signed [23:0] shifted;
            logic signed [7:0] act_out;
            shifted = next_acc >>> SHIFT;
            if (shifted <= 24'sd0) act_out = 8'sd0;
            else if (shifted > 24'sd127) act_out = 8'sd127;
            else act_out = shifted[7:0];
            out_valid_o <= 1'b1;
            out_idx_o <= {oc, y, x};
            out_data_o <= act_out;
            acc <= 24'sd0;
            k_idx <= 4'd0;
            if (x == 2'd3 && y == 2'd3 && oc == 2'd3) begin
              st <= S_DONE;
            end else begin
              if (x == 2'd3) begin
                x <= 2'd0;
                if (y == 2'd3) begin
                  y <= 2'd0;
                  oc <= oc + 2'd1;
                end else y <= y + 2'd1;
              end else x <= x + 2'd1;
              st <= (PORT_MODE == 1) ? S_FETCH_SP : S_MAC;
            end
          end else begin
            acc <= next_acc;
            k_idx <= k_idx + 4'd1;
            if (PORT_MODE == 1) st <= S_FETCH_SP;
          end
        end
        S_DONE: begin
          busy_o <= 1'b0;
          done_o <= 1'b1;
          st <= S_IDLE;
        end
        default: st <= S_IDLE;
      endcase
    end
  end
endmodule

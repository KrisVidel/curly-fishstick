/*
 * Timing-pipelined Stimulated Brillouin Scattering visualisation
 *
 * Pump photon:      cyan, moves right
 * Stokes photon:    red, moves left
 * Acoustic phonon:  yellow, moves right
 *
 * ui_in[0] = animation speed (0=slow, 1=fast)
 * ui_in[1] = display mode (0=all waves, 1=pump only)
 *
 * Four-stage pixel pipeline. HSync and VSync are delayed by the same
 * number of cycles as the RGB pixel data.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

module tt_um_kvw_curlyfishstick (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);

    // ============================================================
    // 1. VGA COUNTERS
    // ============================================================

    wire [9:0] hpos, vpos;
    wire display_on;
    wire hsync_from_generator, vsync_from_generator;

    hvsync_generator hvsync_gen (
        .clk(clk),
        .reset(~rst_n),
        .hsync(hsync_from_generator),
        .vsync(vsync_from_generator),
        .display_on(display_on),
        .hpos(hpos),
        .vpos(vpos)
    );

    // Generate sync directly from the current raster coordinates.
    // These are then pipelined alongside the pixel data below.
    // VGA timing matches the parameters in hvsync_generator.v.
    wire hsync_now = ~((hpos >= 10'd656) && (hpos <= 10'd751));
    wire vsync_now = ~((vpos >= 10'd490) && (vpos <= 10'd491));

    // ============================================================
    // 2. ANIMATION FRAME COUNTER
    // ============================================================

    wire speed     = ui_in[0];
    wire pump_only = ui_in[1];

    reg [8:0] frame;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            frame <= 9'd0;
        else if ((hpos == 10'd0) && (vpos == 10'd0))
            frame <= frame + (speed ? 9'd2 : 9'd1);
    end

    // ============================================================
    // 3. SINE LOOKUP TABLE
    // ============================================================

    // Six-bit signed values, range -24 to +24.
    function signed [5:0] sine16;
        input [3:0] phase;
        begin
            case (phase)
                4'h0: sine16 =  6'sd0;
                4'h1: sine16 =  6'sd9;
                4'h2: sine16 =  6'sd17;
                4'h3: sine16 =  6'sd22;
                4'h4: sine16 =  6'sd24;
                4'h5: sine16 =  6'sd22;
                4'h6: sine16 =  6'sd17;
                4'h7: sine16 =  6'sd9;
                4'h8: sine16 =  6'sd0;
                4'h9: sine16 = -6'sd9;
                4'hA: sine16 = -6'sd17;
                4'hB: sine16 = -6'sd22;
                4'hC: sine16 = -6'sd24;
                4'hD: sine16 = -6'sd22;
                4'hE: sine16 = -6'sd17;
                4'hF: sine16 = -6'sd9;
            endcase
        end
    endfunction

    function [5:0] magnitude6;
        input signed [5:0] value;
        begin
            if (value[5])
                magnitude6 = (~value) + 6'd1;
            else
                magnitude6 = value[5:0];
        end
    endfunction

    // ============================================================
    // 4. PACKET WINDOWS (STAGE 1 COMBINATIONAL INPUTS)
    // ============================================================

    // The packet width is 96 pixels (centre +/- 48). A two-level
    // envelope gives half amplitude in the outer 16 pixels at each end
    // and full amplitude in the central 64 pixels.

    // Pump centre = 64 + frame.
    wire [9:0] pump_left0   = 10'd16 + {1'b0, frame};
    wire [9:0] pump_left16  = 10'd32 + {1'b0, frame};
    wire [9:0] pump_right16 = 10'd96 + {1'b0, frame};
    wire [9:0] pump_right0  = 10'd112 + {1'b0, frame};
    wire pump_inside_now = (hpos >= pump_left0) && (hpos < pump_right0);
    wire pump_core_now = (hpos >= pump_left16) && (hpos < pump_right16);

    // Stokes centre = 576 - frame.
    wire [9:0] stokes_left0   = 10'd528 - {1'b0, frame};
    wire [9:0] stokes_left16  = 10'd544 - {1'b0, frame};
    wire [9:0] stokes_right16 = 10'd608 - {1'b0, frame};
    wire [9:0] stokes_right0  = 10'd624 - {1'b0, frame};
    wire stokes_inside_now = (hpos >= stokes_left0) && (hpos < stokes_right0);
    wire stokes_core_now = (hpos >= stokes_left16) && (hpos < stokes_right16);

    // Phonon centre = 320 + (frame - 256)/4, after frame 256.
    // For frame >= 256, (frame - 256)/4 is exactly frame[7:2].
    wire phonon_active_now = (frame >= 9'd256);
    wire [9:0] phonon_offset = {4'b0000, frame[7:2]};
    wire [9:0] phonon_left0   = 10'd272 + phonon_offset;
    wire [9:0] phonon_left16  = 10'd288 + phonon_offset;
    wire [9:0] phonon_right16 = 10'd352 + phonon_offset;
    wire [9:0] phonon_right0  = 10'd368 + phonon_offset;
    wire phonon_inside_now = phonon_active_now &&
        (hpos >= phonon_left0) && (hpos < phonon_right0);
    wire phonon_core_now = phonon_active_now &&
        (hpos >= phonon_left16) && (hpos < phonon_right16);

    // Carrier phases move with the packet centres.
    // Optical wavelength = 16 pixels; acoustic wavelength = 8 pixels.
    wire [3:0] pump_phase_now = hpos[3:0] - frame[3:0];
    wire [3:0] stokes_phase_now = hpos[3:0] + frame[3:0];
    // Since frame >= 256, the low phase bits of (frame-256) equal
    // the corresponding low bits of frame.
    wire [3:0] phonon_phase_now = {hpos[2:0], 1'b0} - frame[4:1];

    // Other pixel features, also captured in stage 1.
    wire horizontal_range_now = (hpos >= 10'd40) && (hpos <= 10'd600);

    wire pump_axis_now = horizontal_range_now &&
        (vpos >= 10'd119) && (vpos <= 10'd121);
    wire stokes_axis_now = horizontal_range_now &&
        (vpos >= 10'd239) && (vpos <= 10'd241);
    wire phonon_axis_now = horizontal_range_now &&
        (vpos >= 10'd359) && (vpos <= 10'd361);

    wire interaction_line_now =
        (hpos >= 10'd318) && (hpos <= 10'd321) &&
        (vpos >= 10'd90) && (vpos <= 10'd390) &&
        (vpos[3:0] < 4'd8);

    wire interaction_active_now =
        (frame >= 9'd208) && (frame <= 9'd304);

    // ============================================================
    // 5. PIPELINE STAGE 1: CAPTURE PHASES AND WINDOWS
    // ============================================================

    reg [3:0] s1_pump_phase, s1_stokes_phase, s1_phonon_phase;
    reg [9:0] s1_vpos;

    reg s1_pump_inside, s1_pump_core;
    reg s1_stokes_inside, s1_stokes_core;
    reg s1_phonon_inside, s1_phonon_core;

    reg s1_pump_only;
    reg s1_display;
    reg s1_hsync, s1_vsync;
    reg s1_pump_axis, s1_stokes_axis, s1_phonon_axis;
    reg s1_interaction_line, s1_interaction_active;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s1_pump_phase <= 4'd0;
            s1_stokes_phase <= 4'd0;
            s1_phonon_phase <= 4'd0;
            s1_vpos <= 10'd0;

            s1_pump_inside <= 1'b0;
            s1_pump_core <= 1'b0;
            s1_stokes_inside <= 1'b0;
            s1_stokes_core <= 1'b0;
            s1_phonon_inside <= 1'b0;
            s1_phonon_core <= 1'b0;

            s1_pump_only <= 1'b0;
            s1_display <= 1'b0;
            s1_hsync <= 1'b1;
            s1_vsync <= 1'b1;
            s1_pump_axis <= 1'b0;
            s1_stokes_axis <= 1'b0;
            s1_phonon_axis <= 1'b0;
            s1_interaction_line <= 1'b0;
            s1_interaction_active <= 1'b0;
        end else begin
            s1_pump_phase <= pump_phase_now;
            s1_stokes_phase <= stokes_phase_now;
            s1_phonon_phase <= phonon_phase_now;
            s1_vpos <= vpos;

            s1_pump_inside <= pump_inside_now;
            s1_pump_core <= pump_core_now;
            s1_stokes_inside <= stokes_inside_now;
            s1_stokes_core <= stokes_core_now;
            s1_phonon_inside <= phonon_inside_now;
            s1_phonon_core <= phonon_core_now;

            s1_pump_only <= pump_only;
            s1_display <= display_on;
            s1_hsync <= hsync_now;
            s1_vsync <= vsync_now;
            s1_pump_axis <= pump_axis_now;
            s1_stokes_axis <= stokes_axis_now;
            s1_phonon_axis <= phonon_axis_now;
            s1_interaction_line <= interaction_line_now;
            s1_interaction_active <= interaction_active_now;
        end
    end

    // ============================================================
    // 6. PIPELINE STAGE 2: SINE, ENVELOPE AND VERTICAL POSITION
    // ============================================================

    wire signed [5:0] pump_carrier_s1 = sine16(s1_pump_phase);
    wire signed [5:0] stokes_carrier_s1 = sine16(s1_stokes_phase);
    wire signed [5:0] phonon_carrier_s1 = sine16(s1_phonon_phase);

    wire [5:0] pump_abs_s1 = magnitude6(pump_carrier_s1);
    wire [5:0] stokes_abs_s1 = magnitude6(stokes_carrier_s1);
    wire [5:0] phonon_abs_s1 = magnitude6(phonon_carrier_s1);

    wire [5:0] pump_amp_s1 = s1_pump_core ? pump_abs_s1 : (pump_abs_s1 >> 1);
    wire [5:0] stokes_amp_s1 = s1_stokes_core ? stokes_abs_s1 : (stokes_abs_s1 >> 1);
    wire [5:0] phonon_amp_s1 = s1_phonon_core ? phonon_abs_s1 : (phonon_abs_s1 >> 1);

    wire [9:0] pump_y_s1 = pump_carrier_s1[5] ?
        (10'd120 + {4'd0, pump_amp_s1}) :
        (10'd120 - {4'd0, pump_amp_s1});

    wire [9:0] stokes_y_s1 = stokes_carrier_s1[5] ?
        (10'd240 + {4'd0, stokes_amp_s1}) :
        (10'd240 - {4'd0, stokes_amp_s1});

    wire [9:0] phonon_y_s1 = phonon_carrier_s1[5] ?
        (10'd360 + {4'd0, phonon_amp_s1}) :
        (10'd360 - {4'd0, phonon_amp_s1});

    reg [9:0] s2_pump_y, s2_stokes_y, s2_phonon_y;
    reg [9:0] s2_vpos;

    reg s2_pump_inside, s2_stokes_inside, s2_phonon_inside;
    reg s2_pump_only, s2_display, s2_hsync, s2_vsync;
    reg s2_pump_axis, s2_stokes_axis, s2_phonon_axis;
    reg s2_interaction_line, s2_interaction_active;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s2_pump_y <= 10'd120;
            s2_stokes_y <= 10'd240;
            s2_phonon_y <= 10'd360;
            s2_vpos <= 10'd0;

            s2_pump_inside <= 1'b0;
            s2_stokes_inside <= 1'b0;
            s2_phonon_inside <= 1'b0;
            s2_pump_only <= 1'b0;
            s2_display <= 1'b0;
            s2_hsync <= 1'b1;
            s2_vsync <= 1'b1;
            s2_pump_axis <= 1'b0;
            s2_stokes_axis <= 1'b0;
            s2_phonon_axis <= 1'b0;
            s2_interaction_line <= 1'b0;
            s2_interaction_active <= 1'b0;
        end else begin
            s2_pump_y <= pump_y_s1;
            s2_stokes_y <= stokes_y_s1;
            s2_phonon_y <= phonon_y_s1;
            s2_vpos <= s1_vpos;

            s2_pump_inside <= s1_pump_inside;
            s2_stokes_inside <= s1_stokes_inside;
            s2_phonon_inside <= s1_phonon_inside;
            s2_pump_only <= s1_pump_only;
            s2_display <= s1_display;
            s2_hsync <= s1_hsync;
            s2_vsync <= s1_vsync;
            s2_pump_axis <= s1_pump_axis;
            s2_stokes_axis <= s1_stokes_axis;
            s2_phonon_axis <= s1_phonon_axis;
            s2_interaction_line <= s1_interaction_line;
            s2_interaction_active <= s1_interaction_active;
        end
    end

    // ============================================================
    // 7. PIPELINE STAGE 3: TRACE DETECTION
    // ============================================================

    // Three-pixel-thick traces, constrained to fixed vertical lanes.
    // The bounded lane checks prevent a trace leaking into another lane.

    wire pump_trace_s2 = s2_pump_inside &&
        (s2_vpos >= 10'd96) && (s2_vpos <= 10'd144) &&
        (s2_vpos >= (s2_pump_y - 10'd1)) &&
        (s2_vpos <= (s2_pump_y + 10'd1));

    wire stokes_trace_s2 = !s2_pump_only && s2_stokes_inside &&
        (s2_vpos >= 10'd216) && (s2_vpos <= 10'd264) &&
        (s2_vpos >= (s2_stokes_y - 10'd1)) &&
        (s2_vpos <= (s2_stokes_y + 10'd1));

    wire phonon_trace_s2 = !s2_pump_only && s2_phonon_inside &&
        (s2_vpos >= 10'd336) && (s2_vpos <= 10'd384) &&
        (s2_vpos >= (s2_phonon_y - 10'd1)) &&
        (s2_vpos <= (s2_phonon_y + 10'd1));

    reg s3_pump_trace, s3_stokes_trace, s3_phonon_trace;
    reg s3_pump_only, s3_display, s3_hsync, s3_vsync;
    reg s3_pump_axis, s3_stokes_axis, s3_phonon_axis;
    reg s3_interaction_line, s3_interaction_active;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s3_pump_trace <= 1'b0;
            s3_stokes_trace <= 1'b0;
            s3_phonon_trace <= 1'b0;
            s3_pump_only <= 1'b0;
            s3_display <= 1'b0;
            s3_hsync <= 1'b1;
            s3_vsync <= 1'b1;
            s3_pump_axis <= 1'b0;
            s3_stokes_axis <= 1'b0;
            s3_phonon_axis <= 1'b0;
            s3_interaction_line <= 1'b0;
            s3_interaction_active <= 1'b0;
        end else begin
            s3_pump_trace <= pump_trace_s2;
            s3_stokes_trace <= stokes_trace_s2;
            s3_phonon_trace <= phonon_trace_s2;
            s3_pump_only <= s2_pump_only;
            s3_display <= s2_display;
            s3_hsync <= s2_hsync;
            s3_vsync <= s2_vsync;
            s3_pump_axis <= s2_pump_axis;
            s3_stokes_axis <= s2_stokes_axis;
            s3_phonon_axis <= s2_phonon_axis;
            s3_interaction_line <= s2_interaction_line;
            s3_interaction_active <= s2_interaction_active;
        end
    end

    // ============================================================
    // 8. PIPELINE STAGE 4: REGISTER RGB AND SYNC OUTPUTS
    // ============================================================

    reg [1:0] r_out, g_out, b_out;
    reg hsync_out, vsync_out;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            r_out <= 2'b00;
            g_out <= 2'b00;
            b_out <= 2'b00;
            hsync_out <= 1'b1;
            vsync_out <= 1'b1;
        end else begin
            hsync_out <= s3_hsync;
            vsync_out <= s3_vsync;

            // Outside the active raster, blank RGB.
            if (!s3_display) begin
                r_out <= 2'b00;
                g_out <= 2'b00;
                b_out <= 2'b00;
            end else begin
                // Dark navy background.
                r_out <= 2'b00;
                g_out <= 2'b00;
                b_out <= 2'b01;

                // Reference axes: dark teal.
                if (s3_pump_axis || s3_stokes_axis || s3_phonon_axis) begin
                    r_out <= 2'b00;
                    g_out <= 2'b01;
                    b_out <= 2'b01;
                end

                // Dashed interaction marker.
                if (s3_interaction_line) begin
                    if (s3_interaction_active && !s3_pump_only) begin
                        r_out <= 2'b10;
                        g_out <= 2'b10;
                        b_out <= 2'b10;
                    end else begin
                        r_out <= 2'b01;
                        g_out <= 2'b01;
                        b_out <= 2'b01;
                    end
                end

                // Pump photon: cyan.
                if (s3_pump_trace) begin
                    r_out <= 2'b00;
                    g_out <= 2'b11;
                    b_out <= 2'b11;
                end

                if (!s3_pump_only) begin
                    // Stokes photon: red.
                    if (s3_stokes_trace) begin
                        r_out <= 2'b11;
                        g_out <= 2'b00;
                        b_out <= 2'b00;
                    end

                    // Acoustic phonon: yellow.
                    if (s3_phonon_trace) begin
                        r_out <= 2'b11;
                        g_out <= 2'b10;
                        b_out <= 2'b00;
                    end
                end
            end
        end
    end

    // ============================================================
    // 9. TINY VGA PMOD OUTPUT MAPPING (RGB222)
    // ============================================================

    assign uo_out[0] = r_out[1];
    assign uo_out[4] = r_out[0];
    assign uo_out[1] = g_out[1];
    assign uo_out[5] = g_out[0];
    assign uo_out[2] = b_out[1];
    assign uo_out[6] = b_out[0];
    assign uo_out[3] = vsync_out;
    assign uo_out[7] = hsync_out;

    assign uio_out = 8'b0;
    assign uio_oe  = 8'b0;

    // The generator's registered sync outputs are intentionally not used:
    // sync is regenerated from hpos/vpos and pipelined with RGB.
    wire _unused = &{ena, uio_in, ui_in[7:2],
                     hsync_from_generator, vsync_from_generator, 1'b0};

endmodule

`default_nettype wire

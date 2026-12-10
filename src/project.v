
/*
 * Stimulated Brillouin Scattering Visualisation
 *
 * Pump photon:      cyan, moves right
 * Stokes photon:    red, moves left
 * Acoustic phonon:  yellow, moves right
 *
 * ui_in[0] = animation speed (0=slow, 1=fast)
 * ui_in[1] = display mode (0=all waves, 1=pump only)
 *
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

module tt_um_kvw_curly-fishstick (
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
    // 1. VGA SYNCHRONISATION
    // ============================================================

    wire hsync, vsync, display_on;
    wire [9:0] hpos, vpos;

    hvsync_generator hvsync_gen (
        .clk(clk),
        .reset(~rst_n),
        .hsync(hsync),
        .vsync(vsync),
        .display_on(display_on),
        .hpos(hpos),
        .vpos(vpos)
    );

    // ============================================================
    // 2. CONTROLS AND FRAME COUNTER
    // ============================================================

    wire speed     = ui_in[0];
    wire pump_only = ui_in[1];

    reg [8:0] frame;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            frame <= 9'd0;
        else if (hpos == 10'd0 && vpos == 10'd0)
            frame <= frame + (speed ? 9'd2 : 9'd1);
    end

    // ============================================================
    // 3. SINE LOOKUP TABLE
    // ============================================================

    // 16-point sine approximation.
    // Amplitude range: -24 to +24.

    function signed [7:0] sine16;
        input [3:0] phase;
        begin
            case (phase)
                4'h0: sine16 =  8'sd0;
                4'h1: sine16 =  8'sd9;
                4'h2: sine16 =  8'sd17;
                4'h3: sine16 =  8'sd22;
                4'h4: sine16 =  8'sd24;
                4'h5: sine16 =  8'sd22;
                4'h6: sine16 =  8'sd17;
                4'h7: sine16 =  8'sd9;
                4'h8: sine16 =  8'sd0;
                4'h9: sine16 = -8'sd9;
                4'hA: sine16 = -8'sd17;
                4'hB: sine16 = -8'sd22;
                4'hC: sine16 = -8'sd24;
                4'hD: sine16 = -8'sd22;
                4'hE: sine16 = -8'sd17;
                4'hF: sine16 = -8'sd9;
            endcase
        end
    endfunction

    // ============================================================
    // 4. UNSIGNED AMPLITUDE EXTRACTION
    // ============================================================

    // Convert signed sine output into an unsigned magnitude.
    // This avoids relying on signed arithmetic for pixel positions.

    function [5:0] sine_magnitude;
        input signed [7:0] carrier;
        begin
            if (carrier[7])
                sine_magnitude = (~carrier[5:0]) + 6'd1;
            else
                sine_magnitude = carrier[5:0];
        end
    endfunction

    // ============================================================
    // 5. PACKET ENVELOPES
    // ============================================================

    // Gradually attenuate the carrier near packet boundaries.

    function [5:0] envelope_magnitude;
        input [5:0] magnitude;
        input [9:0] dx;
        begin
            if      (dx >= 10'd44)
                envelope_magnitude = magnitude >> 3;
            else if (dx >= 10'd36)
                envelope_magnitude = magnitude >> 2;
            else if (dx >= 10'd28)
                envelope_magnitude = magnitude >> 1;
            else
                envelope_magnitude = magnitude;
        end
    endfunction

    // ============================================================
    // 6. OPTICAL PACKET CENTRES
    // ============================================================

    // Pump travels right.
    // Stokes travels left.
    //
    // Both meet at x = 320 when frame = 256.

    wire [9:0] pump_centre =
        10'd64 + {1'b0, frame};

    wire [9:0] stokes_centre =
        10'd576 - {1'b0, frame};

    // Horizontal distances from packet centres.

    wire [9:0] pump_dx =
        (hpos >= pump_centre) ?
        (hpos - pump_centre) :
        (pump_centre - hpos);

    wire [9:0] stokes_dx =
        (hpos >= stokes_centre) ?
        (hpos - stokes_centre) :
        (stokes_centre - hpos);

    wire pump_inside   = pump_dx < 10'd48;
    wire stokes_inside = stokes_dx < 10'd48;

    // ============================================================
    // 7. PHONON GENERATION
    // ============================================================

    // Phonon is generated at the optical interaction point.

    wire phonon_active = frame >= 9'd256;

    wire [8:0] acoustic_age =
        phonon_active ? frame - 9'd256 : 9'd0;

    // Acoustic packet moves at one-quarter optical packet speed.

    wire [9:0] phonon_centre =
        10'd320 + {3'b000, acoustic_age[8:2]};

    wire [9:0] phonon_dx =
        (hpos >= phonon_centre) ?
        (hpos - phonon_centre) :
        (phonon_centre - hpos);

    wire phonon_inside = phonon_dx < 10'd48;

    // ============================================================
    // 8. CARRIER PHASES
    // ============================================================

    // Optical spatial wavelength = 16 pixels.

    wire [3:0] pump_phase =
        hpos[3:0] - frame[3:0];

    wire [3:0] stokes_phase =
        hpos[3:0] + frame[3:0];

    // Acoustic spatial wavelength = 8 pixels.
    // Temporal phase evolves at half the optical phase rate.

    wire [3:0] phonon_phase =
        {hpos[2:0], 1'b0} - acoustic_age[4:1];

    // ============================================================
    // 9. CARRIER VALUES
    // ============================================================

    wire signed [7:0] pump_carrier =
        sine16(pump_phase);

    wire signed [7:0] stokes_carrier =
        sine16(stokes_phase);

    wire signed [7:0] phonon_carrier =
        sine16(phonon_phase);

    // ============================================================
    // 10. ENVELOPED AMPLITUDES
    // ============================================================

    wire [5:0] pump_mag =
        envelope_magnitude(
            sine_magnitude(pump_carrier), pump_dx
        );

    wire [5:0] stokes_mag =
        envelope_magnitude(
            sine_magnitude(stokes_carrier), stokes_dx
        );

    wire [5:0] phonon_mag =
        envelope_magnitude(
            sine_magnitude(phonon_carrier), phonon_dx
        );

    // ============================================================
    // 11. GUARDED VERTICAL POSITIONS
    // ============================================================

    // Three fixed vertical lanes:
    //
    // Pump:    y = 120 +/- 24
    // Stokes:  y = 240 +/- 24
    // Phonon:  y = 360 +/- 24

    wire [9:0] pump_y =
        pump_carrier[7] ?
        (10'd120 + {4'd0, pump_mag}) :
        (10'd120 - {4'd0, pump_mag});

    wire [9:0] stokes_y =
        stokes_carrier[7] ?
        (10'd240 + {4'd0, stokes_mag}) :
        (10'd240 - {4'd0, stokes_mag});

    wire [9:0] phonon_y =
        phonon_carrier[7] ?
        (10'd360 + {4'd0, phonon_mag}) :
        (10'd360 - {4'd0, phonon_mag});

    // Explicit vertical distances.

    wire [9:0] pump_dy =
        (vpos >= pump_y) ?
        (vpos - pump_y) :
        (pump_y - vpos);

    wire [9:0] stokes_dy =
        (vpos >= stokes_y) ?
        (vpos - stokes_y) :
        (stokes_y - vpos);

    wire [9:0] phonon_dy =
        (vpos >= phonon_y) ?
        (vpos - phonon_y) :
        (phonon_y - vpos);

    // ============================================================
    // 12. HARD VERTICAL DRAWING BOUNDARIES
    // ============================================================

    // These bounds ensure that a waveform cannot draw outside
    // its designated lane.

    wire pump_lane =
        (vpos >= 10'd96) &&
        (vpos <= 10'd144);

    wire stokes_lane =
        (vpos >= 10'd216) &&
        (vpos <= 10'd264);

    wire phonon_lane =
        (vpos >= 10'd336) &&
        (vpos <= 10'd384);

    // Waveform traces.

    wire pump_trace =
        pump_inside &&
        pump_lane &&
        (pump_dy <= 10'd1);

    wire stokes_trace =
        !pump_only &&
        stokes_inside &&
        stokes_lane &&
        (stokes_dy <= 10'd1);

    wire phonon_trace =
        !pump_only &&
        phonon_active &&
        phonon_inside &&
        phonon_lane &&
        (phonon_dy <= 10'd1);

    // ============================================================
    // 13. INTERACTION REGION
    // ============================================================

    // Optical packets overlap approximately between
    // frames 208 and 304.

    wire interaction_active =
        (frame >= 9'd208) &&
        (frame <= 9'd304);

    wire interaction_line =
        (hpos >= 10'd318 && hpos <= 10'd321) &&
        (vpos >= 10'd90 && vpos <= 10'd390) &&
        (vpos[3:0] < 4'd8);

    // ============================================================
    // 14. REFERENCE AXES
    // ============================================================

    wire horizontal_range =
        (hpos >= 10'd40) &&
        (hpos <= 10'd600);

    wire pump_axis =
        horizontal_range &&
        (vpos >= 10'd119 && vpos <= 10'd121);

    wire stokes_axis =
        horizontal_range &&
        (vpos >= 10'd239 && vpos <= 10'd241);

    wire phonon_axis =
        horizontal_range &&
        (vpos >= 10'd359 && vpos <= 10'd361);

    // ============================================================
    // 15. PIXEL COLOUR GENERATION
    // ============================================================

    reg [1:0] r_out;
    reg [1:0] g_out;
    reg [1:0] b_out;

    always @(*) begin

        // Background: dark navy.
        r_out = 2'b00;
        g_out = 2'b00;
        b_out = 2'b01;

        if (display_on) begin

            // Reference axes: dark teal.
            if (pump_axis || stokes_axis || phonon_axis) begin
                r_out = 2'b00;
                g_out = 2'b01;
                b_out = 2'b01;
            end

            // Interaction marker.
            if (interaction_line) begin
                if (interaction_active && !pump_only) begin
                    r_out = 2'b10;
                    g_out = 2'b10;
                    b_out = 2'b10;
                end
                else begin
                    r_out = 2'b01;
                    g_out = 2'b01;
                    b_out = 2'b01;
                end
            end

            // Pump photon: cyan.
            if (pump_trace) begin
                r_out = 2'b00;
                g_out = 2'b11;
                b_out = 2'b11;
            end

            if (!pump_only) begin

                // Stokes photon: red.
                if (stokes_trace) begin
                    r_out = 2'b11;
                    g_out = 2'b00;
                    b_out = 2'b00;
                end

                // Acoustic phonon: yellow.
                if (phonon_trace) begin
                    r_out = 2'b11;
                    g_out = 2'b10;
                    b_out = 2'b00;
                end

            end
        end
    end

    // ============================================================
    // 16. VGA OUTPUT MAPPING (RGB222)
    // ============================================================

    assign uo_out[0] = r_out[1];
    assign uo_out[4] = r_out[0];

    assign uo_out[1] = g_out[1];
    assign uo_out[5] = g_out[0];

    assign uo_out[2] = b_out[1];
    assign uo_out[6] = b_out[0];

    assign uo_out[3] = vsync;
    assign uo_out[7] = hsync;

    // ============================================================
    // 17. UNUSED PINS
    // ============================================================

    assign uio_out = 8'b0;
    assign uio_oe  = 8'b0;

    wire _unused = &{ena, uio_in, ui_in[7:2], 1'b0};

endmodule

`default_nettype wire

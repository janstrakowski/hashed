#version 450

layout(push_constant) uniform HudPush {
    vec4 screen; // x = width, y = height, z = fps, w = reserved
} pc;

layout(location = 0) in vec2 vUV;
layout(location = 0) out vec4 outColor;

// 5x7 bitmap font encoded as 7 rows of 5-bit masks (packed into 2 uints).
// Top 4 rows in g.x (row 0 at bits 24..28), bottom 3 rows in g.y (row 4 at bits 16..20).
uvec2 glyph(int ch) {
    // Digits 0..9 = 48..57
    if (ch == 48) return uvec2(0x0E111315u, 0x0019110Eu); // 0
    if (ch == 49) return uvec2(0x040C0404u, 0x0004040Eu); // 1
    if (ch == 50) return uvec2(0x0E110102u, 0x0004081Fu); // 2
    if (ch == 51) return uvec2(0x1F020402u, 0x0001110Eu); // 3
    if (ch == 52) return uvec2(0x02060A12u, 0x001F0202u); // 4
    if (ch == 53) return uvec2(0x1F101E01u, 0x0001110Eu); // 5
    if (ch == 54) return uvec2(0x0608101Eu, 0x0011110Eu); // 6
    if (ch == 55) return uvec2(0x1F010204u, 0x00080808u); // 7
    if (ch == 56) return uvec2(0x0E11110Eu, 0x0011110Eu); // 8
    if (ch == 57) return uvec2(0x0E11110Fu, 0x0001020Cu); // 9
    // Letters & symbols
    if (ch == 65) return uvec2(0x0E11111Fu, 0x00111111u); // A
    if (ch == 67) return uvec2(0x0E111010u, 0x0010110Eu); // C
    if (ch == 68) return uvec2(0x1E111111u, 0x0011111Eu); // D
    if (ch == 69) return uvec2(0x1F10101Eu, 0x0010101Fu); // E
    if (ch == 70) return uvec2(0x1F10101Eu, 0x00101010u); // F
    if (ch == 71) return uvec2(0x0E111017u, 0x0011110Fu); // G
    if (ch == 72) return uvec2(0x1111111Fu, 0x00111111u); // H
    if (ch == 73) return uvec2(0x0E040404u, 0x0004040Eu); // I
    if (ch == 75) return uvec2(0x11121418u, 0x00141211u); // K
    if (ch == 76) return uvec2(0x10101010u, 0x0010101Fu); // L
    if (ch == 79) return uvec2(0x0E111111u, 0x0011110Eu); // O
    if (ch == 80) return uvec2(0x1E11111Eu, 0x00101010u); // P
    if (ch == 82) return uvec2(0x1E11111Eu, 0x00141211u); // R
    if (ch == 83) return uvec2(0x0F10100Eu, 0x0001011Eu); // S
    if (ch == 84) return uvec2(0x1F040404u, 0x00040404u); // T
    if (ch == 58) return uvec2(0x000C0C00u, 0x000C0C00u); // :
    if (ch == 38) return uvec2(0x0C121408u, 0x0015120Du); // &
    return uvec2(0u, 0u);
}

int line1_char(int i) {
    // "LEFT CLICK: DROP & ROLL DICE" (28 chars)
    const int chars[28] = int[28](
        76,69,70,84,32,67,76,73,67,75,58,32,68,82,79,80,32,38,32,82,79,76,76,32,68,73,67,69
    );
    if (i < 0 || i >= 28) return 32;
    return chars[i];
}

int line2_char(int i) {
    // "RIGHT CLICK: RESET" (18 chars)
    const int chars[18] = int[18](
        82,73,71,72,84,32,67,76,73,67,75,58,32,82,69,83,69,84
    );
    if (i < 0 || i >= 18) return 32;
    return chars[i];
}

int fps_char(int i, int fps) {
    // "FPS: NNNN" (9 chars)
    if (i == 0) return 70; // F
    if (i == 1) return 80; // P
    if (i == 2) return 83; // S
    if (i == 3) return 58; // :
    if (i == 4) return 32; // space
    if (fps > 9999) fps = 9999;
    int d3 = (fps / 1000) % 10;
    int d2 = (fps / 100) % 10;
    int d1 = (fps / 10) % 10;
    int d0 = fps % 10;
    if (i == 5) return (fps >= 1000) ? (48 + d3) : 32;
    if (i == 6) return (fps >= 100) ? (48 + d2) : 32;
    if (i == 7) return (fps >= 10) ? (48 + d1) : 32;
    if (i == 8) return 48 + d0;
    return 32;
}

float sample_glyph(int ch, int px, int py) {
    if (px < 0 || px >= 5 || py < 0 || py >= 7) return 0.0;
    uvec2 g = glyph(ch);
    uint row;
    if (py < 4) row = (g.x >> uint((3 - py) * 8)) & 0x1Fu;
    else        row = (g.y >> uint((6 - py) * 8)) & 0x1Fu;
    return float((row >> uint(4 - px)) & 1u);
}

void main() {
    vec2 frag = vec2(gl_FragCoord.x, gl_FragCoord.y);
    float scale = 2.0;
    float ox = 28.0;
    float oy1 = 26.0;
    float oy2 = 52.0;

    float a = 0.0;

    // Line 1 (top-left)
    int lx1 = int(floor((frag.x - ox) / scale));
    int ly1 = int(floor((frag.y - oy1) / scale));
    if (ly1 >= 0 && ly1 < 7 && lx1 >= 0) {
        int ci = lx1 / 6;
        int px = lx1 % 6;
        if (ci < 28 && px < 5) a = max(a, sample_glyph(line1_char(ci), px, ly1));
    }

    // Line 2 (top-left)
    int lx2 = int(floor((frag.x - ox) / scale));
    int ly2 = int(floor((frag.y - oy2) / scale));
    if (ly2 >= 0 && ly2 < 7 && lx2 >= 0) {
        int ci = lx2 / 6;
        int px = lx2 % 6;
        if (ci < 18 && px < 5) a = max(a, sample_glyph(line2_char(ci), px, ly2));
    }

    // FPS counter (top-right)
    float fps_w = 9.0 * 6.0 * scale;
    float fox = pc.screen.x - fps_w - 28.0;
    int lxf = int(floor((frag.x - fox) / scale));
    int lyf = int(floor((frag.y - oy1) / scale));
    if (lyf >= 0 && lyf < 7 && lxf >= 0) {
        int ci = lxf / 6;
        int px = lxf % 6;
        if (ci < 9 && px < 5) a = max(a, sample_glyph(fps_char(ci, int(pc.screen.z + 0.5)), px, lyf));
    }

    if (a < 0.1) discard;
    outColor = vec4(0.86, 0.89, 0.94, a * 0.92);
}

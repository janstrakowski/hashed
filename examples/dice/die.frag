#version 450

layout(push_constant) uniform Push {
    mat4 mvp;
    mat4 model;
    vec4 params; // x = is_reflection, y = alpha, z = time, w = 0
} pc;

layout(location = 0) in vec3 vLocalPos;
layout(location = 1) in vec3 vLocalNormal;
layout(location = 2) in vec3 vWorldPos;
layout(location = 3) in vec3 vWorldNormal;

layout(location = 0) out vec4 outColor;

float pip_circle(vec2 uv, vec2 c, float r) {
    float d = length(uv - c);
    float aa = max(fwidth(d) * 1.25, 0.004);
    return 1.0 - smoothstep(r - aa, r + aa, d);
}

float pip_mask(int face, vec2 uv) {
    float r = 0.095;
    float o = 0.24;
    float m = 0.0;
    if (face == 1) {
        m = pip_circle(uv, vec2(0.0, 0.0), r * 1.25);
    } else if (face == 2) {
        m = max(pip_circle(uv, vec2(-o, -o), r), pip_circle(uv, vec2(o, o), r));
    } else if (face == 3) {
        m = max(pip_circle(uv, vec2(-o, -o), r),
            max(pip_circle(uv, vec2(0.0, 0.0), r), pip_circle(uv, vec2(o, o), r)));
    } else if (face == 4) {
        m = max(max(pip_circle(uv, vec2(-o, -o), r), pip_circle(uv, vec2(o, -o), r)),
                max(pip_circle(uv, vec2(-o, o), r), pip_circle(uv, vec2(o, o), r)));
    } else if (face == 5) {
        m = max(max(pip_circle(uv, vec2(-o, -o), r), pip_circle(uv, vec2(o, -o), r)),
            max(max(pip_circle(uv, vec2(-o, o), r), pip_circle(uv, vec2(o, o), r)),
                pip_circle(uv, vec2(0.0, 0.0), r)));
    } else if (face == 6) {
        m = max(max(pip_circle(uv, vec2(-o, -o), r), pip_circle(uv, vec2(-o, 0.0), r)),
            max(max(pip_circle(uv, vec2(-o, o), r), pip_circle(uv, vec2(o, -o), r)),
                max(pip_circle(uv, vec2(o, 0.0), r), pip_circle(uv, vec2(o, o), r))));
    }
    return m;
}

void main() {
    vec3 an = abs(vLocalNormal);
    int face = 1;
    vec2 uv = vec2(0.0);
    float face_flat = 0.0;

    // Opposite faces sum to 7: +Y=1, -Y=6, +X=2, -X=5, +Z=3, -Z=4
    if (an.y >= an.x && an.y >= an.z) {
        face_flat = an.y;
        if (vLocalNormal.y > 0.0) { face = 1; uv = vLocalPos.xz; }
        else                      { face = 6; uv = vec2(vLocalPos.x, -vLocalPos.z); }
    } else if (an.x >= an.y && an.x >= an.z) {
        face_flat = an.x;
        if (vLocalNormal.x > 0.0) { face = 2; uv = vec2(-vLocalPos.z, vLocalPos.y); }
        else                      { face = 5; uv = vec2(vLocalPos.z, vLocalPos.y); }
    } else {
        face_flat = an.z;
        if (vLocalNormal.z > 0.0) { face = 3; uv = vec2(vLocalPos.x, vLocalPos.y); }
        else                      { face = 4; uv = vec2(-vLocalPos.x, vLocalPos.y); }
    }

    // Only draw pips on flat faces (not rounded bevels)
    float bevel_mask = smoothstep(0.88, 0.96, face_flat);
    float pip = pip_mask(face, uv) * bevel_mask;

    // Ivory die body with recessed dark pips (red center pip for 1 looks classic)
    vec3 ivory = vec3(0.92, 0.89, 0.83);
    vec3 pip_col = (face == 1) ? vec3(0.72, 0.12, 0.12) : vec3(0.06, 0.06, 0.07);
    vec3 albedo = mix(ivory, pip_col, pip);

    // Overhead spotlight in a very dark room
    vec3 N = normalize(vWorldNormal);
    if (pc.params.x > 0.5) N = -N;
    vec3 spot_pos = vec3(0.0, 5.2, 0.3);
    vec3 L_vec = spot_pos - vWorldPos;
    float dist = length(L_vec);
    vec3 L = L_vec / max(dist, 0.001);
    vec3 cam_pos = vec3(0.0, 3.1, 6.2);
    vec3 V = normalize(cam_pos - vWorldPos);
    vec3 H = normalize(L + V);

    float spot_cos = dot(-L, normalize(vec3(0.0, -1.0, -0.05)));
    float cone = smoothstep(0.68, 0.94, spot_cos);
    float atten = 1.0 / (1.0 + 0.055 * dist * dist);
    float light_int = cone * atten * 3.1;

    float ndl = max(dot(N, L), 0.0);
    float spec_pow = mix(48.0, 12.0, pip);
    float spec = pow(max(dot(N, H), 0.0), spec_pow) * mix(0.65, 0.12, pip);
    float fresnel = pow(1.0 - max(dot(N, V), 0.0), 4.0) * 0.25;

    vec3 ambient = albedo * vec3(0.015, 0.016, 0.024);
    vec3 spot_col = vec3(1.0, 0.96, 0.90);
    vec3 color = ambient + (albedo * ndl + spot_col * spec) * spot_col * light_int + vec3(0.55, 0.60, 0.72) * fresnel * (0.25 + light_int * 0.5);

    // Simple tone mapping + gamma
    color = color / (color + vec3(1.0));
    color = pow(max(color, vec3(0.0)), vec3(1.0 / 2.2));

    // If this is the planar reflection pass, fade cleanly with height above y=0 and matte tint
    float alpha = pc.params.y;
    if (pc.params.x > 0.5) {
        float height_fade = clamp(1.0 - abs(vWorldPos.y) * 0.42, 0.0, 1.0);
        alpha *= height_fade * height_fade * 0.24;
        color *= vec3(0.75, 0.78, 0.86);
    }

    outColor = vec4(color, alpha);
}

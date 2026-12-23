#version 450

layout(push_constant) uniform Push {
    mat4 mvp;
    mat4 model;
    vec4 params; // x = die_x, y = die_y, z = die_z, w = die_visible (0 or 1)
} pc;

layout(location = 0) in vec3 vWorldPos;
layout(location = 1) in vec3 vWorldNormal;

layout(location = 0) out vec4 outColor;

void main() {
    vec3 N = vec3(0.0, 1.0, 0.0);
    vec3 spot_pos = vec3(0.0, 5.2, 0.3);
    vec3 L_vec = spot_pos - vWorldPos;
    float dist = length(L_vec);
    vec3 L = L_vec / max(dist, 0.001);
    vec3 cam_pos = vec3(0.0, 3.1, 6.2);
    vec3 V = normalize(cam_pos - vWorldPos);
    vec3 H = normalize(L + V);

    float spot_cos = dot(-L, normalize(vec3(0.0, -1.0, -0.05)));
    float cone = smoothstep(0.60, 0.96, spot_cos);
    float atten = 1.0 / (1.0 + 0.06 * dist * dist);
    float light_int = cone * atten * 3.0;

    // Soft contact shadow directly under the die (only when die is visible)
    float shadow = 1.0;
    if (pc.params.w > 0.5) {
        vec2 dd = vWorldPos.xz - pc.params.xz;
        float h = max(pc.params.y - 0.5, 0.0);
        float shadow_r = 0.62 + h * 0.28;
        float s = mix(1.0, smoothstep(0.22, shadow_r, length(dd)), clamp(1.0 - h * 0.16, 0.0, 1.0));
        shadow = mix(0.16, 1.0, s);
    }

    // Subtle matte black grain so the plane reads as dark matte (not mirror-glossy)
    float grain = fract(sin(dot(floor(vWorldPos.xz * 180.0), vec2(12.9898, 78.233))) * 43758.5453);
    vec3 albedo = vec3(0.032, 0.033, 0.038) + (grain - 0.5) * 0.003;

    // Fade plane seamlessly into dark room in the distance
    float edge_fade = 1.0 - smoothstep(10.0, 28.0, length(vWorldPos.xz));

    float ndl = max(dot(N, L), 0.0);
    // Broad soft matte specular sheen
    float spec = pow(max(dot(N, H), 0.0), 12.0) * 0.16;
    vec3 spot_col = vec3(1.0, 0.96, 0.90);

    vec3 color = albedo * vec3(0.015, 0.015, 0.022) + (albedo * ndl + spot_col * spec * 0.35) * spot_col * light_int * shadow * edge_fade;
    color = color / (color + vec3(1.0));
    color = pow(max(color, vec3(0.0)), vec3(1.0 / 2.2));

    // Plane alpha slightly below 1 so the planar mirrored die shows subtly through the matte finish
    outColor = vec4(color, 0.80);
}

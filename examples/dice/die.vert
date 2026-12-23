#version 450

layout(push_constant) uniform Push {
    mat4 mvp;
    mat4 model;
    vec4 params; // x = is_reflection (0 or 1), y = alpha, z = time, w = 0
} pc;

layout(location = 0) in vec3 inPos;
layout(location = 1) in vec3 inNormal;

layout(location = 0) out vec3 vLocalPos;
layout(location = 1) out vec3 vLocalNormal;
layout(location = 2) out vec3 vWorldPos;
layout(location = 3) out vec3 vWorldNormal;

void main() {
    vec4 wp = pc.model * vec4(inPos, 1.0);
    vLocalPos = inPos;
    vLocalNormal = inNormal;
    vWorldPos = wp.xyz;
    vWorldNormal = normalize(mat3(pc.model) * inNormal);
    gl_Position = pc.mvp * vec4(inPos, 1.0);
}

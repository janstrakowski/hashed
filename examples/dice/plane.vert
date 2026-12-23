#version 450

layout(push_constant) uniform Push {
    mat4 mvp;
    mat4 model;
    vec4 params;
} pc;

layout(location = 0) in vec3 inPos;
layout(location = 1) in vec3 inNormal;

layout(location = 0) out vec3 vWorldPos;
layout(location = 1) out vec3 vWorldNormal;

void main() {
    vec4 wp = pc.model * vec4(inPos, 1.0);
    vWorldPos = wp.xyz;
    vWorldNormal = vec3(0.0, 1.0, 0.0);
    gl_Position = pc.mvp * vec4(inPos, 1.0);
}

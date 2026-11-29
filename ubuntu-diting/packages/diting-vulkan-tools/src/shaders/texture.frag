#version 450
// A frame from a texture of the same size through a sampler, nearest: pixel
// (x, y) takes texel (x, y).
layout(binding = 0) uniform sampler2D tex;
layout(push_constant) uniform Size { float width; float height; } size;
layout(location = 0) in vec2 v_uv;
layout(location = 0) out vec4 o;

void main() {
	o = texture(tex, gl_FragCoord.xy / vec2(size.width, size.height));
}

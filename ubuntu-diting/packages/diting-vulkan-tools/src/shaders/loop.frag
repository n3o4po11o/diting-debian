#version 450
// The load: a chaotic map of the pixel's place, ITER turns of the loop for
// every pixel. ITER is given when this is compiled (10, 100, 1000, 10000):
// as diting-gpu-bench has it, written into the shader, since with the count
// a uniform the compiler folded the loop away there (OpenGL ES, Mesa).
#ifndef ITER
#define ITER 1000
#endif
layout(push_constant) uniform Frame { float frame; } f;
layout(location = 0) in vec2 v_uv;
layout(location = 0) out vec4 o;

void main() {
	vec2 c = v_uv * 4.0 - 2.0 + f.frame * 0.001;
	for (int i = 0; i < ITER; i++) {
		c = vec2(fract(c.x * 1.7 - c.y * 1.3 + 0.001 * sin(float(i) + f.frame * 0.01)),
			 fract(c.x * 1.3 + c.y * 1.7));
	}
	o = vec4(c, f.frame * 0.00001, 1.0);
}

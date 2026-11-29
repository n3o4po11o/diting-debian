/*
 * Put load on the GPU (the Adreno) from Linux, without a window: an
 * offscreen frame is drawn with a fragment shader that does arithmetic over
 * and over, and the GPU's own timer (GL_EXT_disjoint_timer_query) says what
 * each frame cost it.
 *
 *     diting-gpu-bench [-h] [seconds] [width] [height] [iterations]
 *
 * seconds: how long to draw for (10; 0 for one frame). width x height: the
 * frame, 1280 x 720. iterations: turns of the shader's loop for every pixel
 * (1000), the bulk of the work: a frame costs width x height x iterations.
 * The shader is compiled at the start with that count in it.
 * One line a second: the frames, the rate, the GPU's time per frame, and a
 * checksum of the frame - sixteen small blocks of it, read back and hashed
 * - so that a run that drew nothing is seen. The GPU's clock rises with the load
 * and falls after it; watch it with nvtop or diting-gpu-metrics.
 *
 * The context is EGL's surfaceless platform (EGL_MESA_platform_surfaceless,
 * with EGL_KHR_surfaceless_context): no window, so nothing appears and no
 * compositor is in the way; the user has to be allowed the render node
 * (/dev/dri/renderD*: the render group, or the logged-in user's seat).
 * A context of OpenGL ES 3, the shaders in GLSL ES 3.00.
 */
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl3.h>
#include <GLES2/gl2ext.h>	/* the timer query's types; after gl3.h, which defines what it uses */
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

/* the fullscreen triangle by vertex id: no vertex array, no buffer */
static const char *vertex_shader = "#version 300 es\n"
				   "out vec2 v_uv;\n"
				   "void main() {\n"
				   "  vec2 p = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2));\n"
				   "  v_uv = p;\n"
				   "  gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0);\n"
				   "}\n";

/* the work: a chaotic map of the pixel's place, one turn of the loop after
 * another, N turns (N is written into the source before compiling: with the
 * bound a uniform, Mesa's shader compiler folded the loop away, whatever N
 * was set to, 2026-11-29; written as a constant it does the work). A frame
 * costs width x height x N turns. */
static const char fragment_shader_head[] = "#version 300 es\n"
					   "precision highp float;\n"
					   "in vec2 v_uv;\n"
					   "out vec4 o;\n"
					   "uniform float u_frame;\n"
					   "void main() {\n"
					   "  vec2 c = v_uv * 4.0 - 2.0 + u_frame * 0.001;\n"
					   "  for (int i = 0; i < ";
static const char fragment_shader_tail[] = "; i++) {\n"
					   "    c = vec2(fract(c.x * 1.7 - c.y * 1.3 + 0.001 * sin(float(i) + u_frame * 0.01)),\n"
					   "             fract(c.x * 1.3 + c.y * 1.7));\n"
					   "  }\n"
					   "  o = vec4(c, u_frame * 0.00001, 1.0);\n"
					   "}\n";

/*
 * The checksum: sixteen blocks of 8 x 8 pixels of the frame, read back and
 * hashed (FNV-1a) on the CPU, so that a run that drew nothing, or the same
 * thing whatever the frame, is seen. The read waits for the frame too.
 */
#define BLOCK 8
#define BLOCKS 16
static const int places[BLOCKS][2] = {
	{ 3, 5 }, { 77, 31 }, { 200, 5 }, { 311, 97 }, { 5, 233 }, { 150, 177 }, { 401, 289 }, { 611, 3 },
	{ 9, 401 }, { 233, 355 }, { 503, 433 }, { 800, 111 }, { 1, 601 }, { 333, 517 }, { 677, 701 }, { 1, 1 },
};
static unsigned char pixels[BLOCKS][BLOCK * BLOCK * 4];

static uint32_t checksum(int width, int height)
{
	uint32_t hash = 2166136261u;
	const unsigned char *q = (const unsigned char *)pixels;
	size_t i, n = 0;

	for (i = 0; i < BLOCKS; i++) {
		/* the place of the block in this frame, the same from frame to frame */
		int x = places[i][0] * (width - BLOCK) / 1024, y = places[i][1] * (height - BLOCK) / 1024;

		glReadPixels(x, y, BLOCK, BLOCK, GL_RGBA, GL_UNSIGNED_BYTE, pixels[i]);
		n += BLOCK * BLOCK * 4;
	}
	for (i = 0; i < n; i++) {
		hash ^= q[i];
		hash *= 16777619u;
	}
	(void)height;
	return hash;
}

static double now(void)
{
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec + ts.tv_nsec / 1e9;
}

static GLuint compile(GLenum type, const char *source)
{
	GLuint shader = glCreateShader(type);
	char log[2048];
	GLint ok;

	glShaderSource(shader, 1, &source, NULL);
	glCompileShader(shader);
	glGetShaderiv(shader, GL_COMPILE_STATUS, &ok);
	if (!ok) {
		glGetShaderInfoLog(shader, sizeof(log), NULL, log);
		fprintf(stderr, "the shader does not compile: %s\n", log);
		return 0;
	}
	return shader;
}

static GLuint program(const char *vs, const char *fs)
{
	GLuint v = compile(GL_VERTEX_SHADER, vs), f = compile(GL_FRAGMENT_SHADER, fs), p;
	char log[2048];
	GLint ok;

	if (!v || !f)
		return 0;
	p = glCreateProgram();
	glAttachShader(p, v);
	glAttachShader(p, f);
	glLinkProgram(p);
	glDeleteShader(v);
	glDeleteShader(f);
	glGetProgramiv(p, GL_LINK_STATUS, &ok);
	if (!ok) {
		glGetProgramInfoLog(p, sizeof(log), NULL, log);
		fprintf(stderr, "the program does not link: %s\n", log);
		return 0;
	}
	return p;
}

/* a texture of the given size as a frame buffer's color */
static GLuint target(GLuint *fbo, int width, int height)
{
	GLuint tex;

	glGenTextures(1, &tex);
	glBindTexture(GL_TEXTURE_2D, tex);
	glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, width, height, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
	glGenFramebuffers(1, fbo);
	glBindFramebuffer(GL_FRAMEBUFFER, *fbo);
	glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, tex, 0);
	if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) {
		fprintf(stderr, "the frame buffer of %d x %d is not complete\n", width, height);
		return 0;
	}
	return tex;
}

static const char help[] = ""
	"Usage: diting-gpu-bench [-h] [seconds] [width] [height] [iterations]\n"
	"\n"
	"Put load on the GPU (the Adreno) without a window: offscreen frames with a\n"
	"fragment shader that does arithmetic, and the GPU's own time a frame.\n"
	"\n"
	"  seconds      how long to draw for (10; 0: one frame)\n"
	"  width        of the frame (1280)\n"
	"  height       of the frame (720)\n"
	"  iterations   turns of the shader's loop for every pixel (1000): a frame\n"
	"               costs width x height x iterations\n"
	"\n"
	"Examples:\n"
	"  diting-gpu-bench 20\n"
	"      20 s of the default load: about 21 ms a frame on the GPU, 35-44 frames/s\n"
	"  diting-gpu-bench 0\n"
	"      one frame: its GPU time and checksum\n"
	"  diting-gpu-bench 10 1920 1080 2000\n"
	"      10 s, heavier: about 94 ms a frame, 9 frames/s\n"
	"  diting-gpu-bench 20 & diting-gpu-metrics 10 1\n"
	"      the load, with the GPU's busy time, clock and temperature beside it\n"
	"\n"
	"Watch it with nvtop or diting-gpu-metrics. Under the load the GPU's clock\n"
	"goes from 220 to 900 MHz and it warms within seconds.\n";

int main(int argc, char **argv)
{
	double seconds;

	if (argc > 1 && (!strcmp(argv[1], "-h") || !strcmp(argv[1], "--help"))) {
		fputs(help, stdout);
		return 0;
	}
	seconds = argc > 1 ? atof(argv[1]) : 10;
	int width = argc > 2 ? atoi(argv[2]) : 1280;
	int height = argc > 3 ? atoi(argv[3]) : 720;
	int iterations = argc > 4 ? atoi(argv[4]) : 1000;
	EGLDisplay display;
	EGLContext context;
	EGLint major, minor;
	const EGLint attribs[] = { EGL_CONTEXT_CLIENT_VERSION, 3, EGL_NONE };
	PFNEGLGETPLATFORMDISPLAYEXTPROC get_platform_display;
	PFNGLGENQUERIESEXTPROC gen_queries;
	PFNGLBEGINQUERYEXTPROC begin_query;
	PFNGLENDQUERYEXTPROC end_query;
	PFNGLGETQUERYOBJECTIVEXTPROC query_result_iv;
	PFNGLGETQUERYOBJECTUI64VEXTPROC query_result_ui64v;
	GLuint prog, tex, fbo, query;
	GLint u_frame;
	char fragment_shader[sizeof(fragment_shader_head) + (sizeof(fragment_shader_tail) + 32) * 2];
	const char *extensions;
	uint32_t hash = 0;
	double t0, t1;
	long frames = 0, frames_then = 0;
	uint64_t gpu_ns = 0, gpu_ns_then = 0;

	if (argc > 5 || seconds < 0 || width < 1 || height < 1 || iterations < 1 || iterations > 100000) {
		fprintf(stderr, "usage: diting-gpu-bench [-h] [seconds >= 0] [width > 0] [height > 0] [iterations, 1 to 100000]\n");
		return 2;
	}
	get_platform_display = (PFNEGLGETPLATFORMDISPLAYEXTPROC)eglGetProcAddress("eglGetPlatformDisplayEXT");
	if (!get_platform_display) {
		fprintf(stderr, "EGL has no eglGetPlatformDisplayEXT: the surfaceless platform cannot be had\n");
		return 1;
	}
	display = get_platform_display(EGL_PLATFORM_SURFACELESS_MESA, EGL_DEFAULT_DISPLAY, NULL);
	if (display == EGL_NO_DISPLAY || !eglInitialize(display, &major, &minor)) {
		fprintf(stderr, "cannot start EGL on the surfaceless platform: 0x%x (is the GPU's driver there, "
			"and is this user allowed /dev/dri/renderD*?)\n", eglGetError());
		return 1;
	}
	eglBindAPI(EGL_OPENGL_ES_API);
	context = eglCreateContext(display, EGL_NO_CONFIG_KHR, EGL_NO_CONTEXT, attribs);
	if (context == EGL_NO_CONTEXT || !eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, context)) {
		fprintf(stderr, "cannot make an OpenGL ES 3 context current: 0x%x\n", eglGetError());
		return 1;
	}
	extensions = (const char *)glGetString(GL_EXTENSIONS);
	if (!extensions || !strstr(extensions, "GL_EXT_disjoint_timer_query")) {
		fprintf(stderr, "this GPU has no GL_EXT_disjoint_timer_query: no time of the GPU's own\n");
		return 1;
	}
	gen_queries = (PFNGLGENQUERIESEXTPROC)eglGetProcAddress("glGenQueriesEXT");
	begin_query = (PFNGLBEGINQUERYEXTPROC)eglGetProcAddress("glBeginQueryEXT");
	end_query = (PFNGLENDQUERYEXTPROC)eglGetProcAddress("glEndQueryEXT");
	query_result_iv = (PFNGLGETQUERYOBJECTIVEXTPROC)eglGetProcAddress("glGetQueryObjectivEXT");
	query_result_ui64v = (PFNGLGETQUERYOBJECTUI64VEXTPROC)eglGetProcAddress("glGetQueryObjectui64vEXT");
	if (!gen_queries || !begin_query || !end_query || !query_result_iv || !query_result_ui64v) {
		fprintf(stderr, "the timer query's functions are not to be had\n");
		return 1;
	}
	printf("GPU: %s\n    %s\n", glGetString(GL_RENDERER), glGetString(GL_VERSION));
	printf("    %d x %d, %d turns a pixel\n", width, height, iterations);

	/* the loop of the shader with its count in the source: that is what makes it work */
	snprintf(fragment_shader, sizeof(fragment_shader), "%s%d%s", fragment_shader_head, iterations, fragment_shader_tail);
	prog = program(vertex_shader, fragment_shader);
	if (!prog)
		return 1;
	if (!(tex = target(&fbo, width, height)))
		return 1;
	u_frame = glGetUniformLocation(prog, "u_frame");
	/* were the uniform gone, the compiler would have made the frame a constant again */
	if (u_frame < 0) {
		fprintf(stderr, "the shader's uniform is gone: the shader was folded away\n");
		return 1;
	}
	gen_queries(1, &query);

	t0 = t1 = now();
	do {
		GLuint64 ns = 0;
		GLint available = 0;
		uint32_t hash;
		double t;

		/* the frame, timed by the GPU */
		glBindFramebuffer(GL_FRAMEBUFFER, fbo);
		glViewport(0, 0, width, height);
		glUseProgram(prog);
		glUniform1f(u_frame, (GLfloat)(frames % 100000));
		begin_query(GL_TIME_ELAPSED_EXT, query);
		glDrawArrays(GL_TRIANGLES, 0, 3);
		end_query(GL_TIME_ELAPSED_EXT);
		/* the checksum of it, read back: this waits for the frame */
		hash = checksum(width, height);
		while (!available)
			/* the results are read with the extension's own functions, had like the rest of it */
			query_result_iv(query, GL_QUERY_RESULT_AVAILABLE_EXT, &available);
		query_result_ui64v(query, GL_QUERY_RESULT_EXT, &ns);
		gpu_ns += ns;
		frames++;
		t = now();
		if (t - t1 >= 1.0) {
			printf("%4.0fs: %5.1f frames/s (%ld frames), GPU %6.2f ms a frame, checksum %08x\n",
			       t - t0, (frames - frames_then) / (t - t1), frames - frames_then,
			       (double)(gpu_ns - gpu_ns_then) / 1e6 / (frames - frames_then), hash);
			fflush(stdout);
			frames_then = frames;
			gpu_ns_then = gpu_ns;
			t1 = t;
		}
	} while (seconds > 0 && now() - t0 < seconds);
	if (seconds <= 0)
		printf("one frame: GPU %.2f ms, checksum %08x\n", (double)gpu_ns / 1e6, hash);
	else
		printf("%ld frames in %.1f s, the GPU busy %.1f s (%.0f%%), %.2f ms a frame\n", frames, now() - t0, gpu_ns / 1e9,
		       gpu_ns / 1e9 / (now() - t0) * 100, (double)gpu_ns / 1e6 / frames);
	eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
	eglDestroyContext(display, context);
	eglTerminate(display);
	return 0;
}

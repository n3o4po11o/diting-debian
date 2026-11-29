/*
 * Put load on the compute DSP (the NPU) from Linux: Qualcomm's own
 * benchmark services in the DSP's firmware (libbenchmark_skel.so, in
 * firmware-xiaomi-diting) over FastRPC.
 *
 *     diting-npu-bench [seconds] [kernel] [a] [b] [c]
 *
 * kernel is one of (all integer or vector work on the Hexagon cores):
 *   dhrystone (the default)  a: dhrystones per call (100000), b: loops (10)
 *   convdw_hmx_hvx           a: HMX units, b: HVX units, c: loops (1000)
 *   convdw_hmx, convdw_hmx_hvx_int, convdw_hmx_int, hvxdw, hvx3x3: as above
 * It calls until the time is up and prints what each call returned: the
 * time and the cycles the DSP counted. Watch the NPU in nvtop meanwhile, or
 * read it with `nvtop -s`. With no time given it makes one call.
 *
 * As the user only, never with sudo: as root the FastRPC library would take
 * its buffers from /dev/dma_heap/system, whose contents the DSP reads stale
 * (70-diting-cdsp.rules of the device package keeps the user from it), and
 * the call never returns: the program hangs, and with it the DSP's process,
 * so every other client of the NPU (nvtop's readings) hangs too, until the
 * compute DSP is restarted (echo stop, then echo start, into the state file
 * of the cdsp remoteproc under /sys/class/remoteproc). 2026-11-29: seen once. The
 * program refuses to start as root for that reason.
 *
 * The interface of that service is not published; this was read from the
 * DSP binary's debug information and code (2026-11-29, see
 * ubuntu-diting/docs/DEBUGGING.md):
 *   - the handle is the interface's own URI with &_dom=cdsp, opened with
 *     remote_handle64_open after attaching the unsigned user PD on the
 *     compute DSP. Its method 0, benchmark_open, is not needed: called the
 *     way its code suggests (the length of the URI, the URI, 8 bytes out)
 *     it answers 78, ENOTCONN;
 *   - every method takes one 16-byte input buffer of four 32-bit words and
 *     returns 8 bytes (microseconds and cycles on the DSP, as int32, so
 *     the cycles wrap on long calls);
 *   - methods 25 to 30 are the convolutions (convdw_hmx, convdw_hmx_hvx,
 *     convdw_hmx_hvx_int, convdw_hmx_int, mb_hvx_conv3x3_v68,
 *     mb_hvx_convdw_v69) with the words HMX units, HVX units, loops and
 *     "wakeup only" (0);
 *   - method 31 is mb_hmx_conv3x3 with five words, and the service's
 *     dhrystone is behind a first word of 0x20: the words are then the
 *     selector, dhrystones per call, loops per call and "wakeup only".
 */
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include <sys/types.h>

#include "AEEstd.h"
#include "remote.h"

/* the domain is part of the URI: without &_dom=cdsp the open fails with
 * EFAULT (14), for every service of that DSP */
#define URI "file:///libbenchmark_skel.so?benchmark_skel_handle_invoke&_dom=cdsp&_modver=1.0"

static double now(void)
{
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec + ts.tv_nsec / 1e9;
}

static int open_interface(remote_handle64 *h)
{
	remote_handle64 pd;
	int err;

	/* the unsigned PD the library of the interface loads in */
	err = remote_handle64_open(ITRANSPORT_PREFIX "attachuserpd&_dom=cdsp", &pd);
	if (err) {
		fprintf(stderr, "cannot attach the user PD of the compute DSP: %d (%s)\n", err, strerror(err));
		return err;
	}
	err = remote_handle64_open(URI, h);
	if (err)
		fprintf(stderr, "cannot open the benchmark service of the compute DSP (%s): %d (%s)\n"
			"is the service still there, and is the DSP answering?\n", URI, err, strerror(err));
	return err;
}

struct kernel {
	const char *name;
	uint32_t method;	/* REMOTE_SCALARS method bits */
	int32_t words[4];	/* the input words, in order */
	const char *what[2];	/* what a and b are */
	int def_a, def_b, def_c;
};

static const struct kernel kernels[] = {
	{ "dhrystone", 31 << 24, { 0x20, 0, 0, 0 }, { "dhrystones per call", "loops per call" }, 100000, 10, 0 },
	{ "convdw_hmx", 25 << 24, { 0, 0, 0, 0 }, { "HMX units", "HVX units" }, 0, 4, 1000 },
	{ "convdw_hmx_hvx", 26 << 24, { 0, 0, 0, 0 }, { "HMX units", "HVX units" }, 0, 4, 1000 },
	{ "convdw_hmx_hvx_int", 27 << 24, { 0, 0, 0, 0 }, { "HMX units", "HVX units" }, 0, 4, 1000 },
	{ "convdw_hmx_int", 28 << 24, { 0, 0, 0, 0 }, { "HMX units", "HVX units" }, 0, 4, 1000 },
	{ "hvx3x3", 29 << 24, { 0, 0, 0, 0 }, { "HMX units", "HVX units" }, 0, 4, 1000 },
	{ "hvxdw", 30 << 24, { 0, 0, 0, 0 }, { "HMX units", "HVX units" }, 0, 4, 1000 },
};

static const char help[] = ""
	"Usage: diting-npu-bench [-h] [seconds] [kernel] [a] [b] [c]\n"
	"\n"
	"Put load on the NPU (the compute DSP) through the benchmark service of its\n"
	"firmware, over FastRPC, and print what each call returned.\n"
	"\n"
	"  seconds  how long to keep calling (default 0: one call)\n"
	"  kernel   dhrystone (the default): integer work on the cores\n"
	"             a: dhrystones a call (100000), b: loops a call (10)\n"
	"           convdw_hmx_hvx, convdw_hmx, convdw_hmx_hvx_int, convdw_hmx_int,\n"
	"           hvxdw, hvx3x3: HVX convolutions\n"
	"             a: HMX units (0), b: HVX units (4), c: loops a call (1000)\n"
	"\n"
	"Examples:\n"
	"  diting-npu-bench 20 dhrystone 2000000 1\n"
	"      20 s of integer work: the NPU at 100%, its clock at 1497 MHz\n"
	"  diting-npu-bench 20 convdw_hmx_hvx 0 4 30000\n"
	"      20 s of an HVX convolution with four HVX units: the NPU at about 38%\n"
	"  diting-npu-bench 0 dhrystone 10000 1\n"
	"      one short call\n"
	"  diting-npu-bench 20 dhrystone 2000000 1 & diting-npu-metrics 10 1\n"
	"      the load, with the NPU's counters printed beside it\n"
	"\n"
	"Watch it with nvtop or diting-npu-metrics, as the user.\n"
	"As the user only, never with sudo: as root the call never returns, and\n"
	"the DSP's process hangs for every client until the DSP is restarted.\n";

int main(int argc, char **argv)
{
	double seconds = argc > 1 ? atof(argv[1]) : 0;
	const struct kernel *k = &kernels[0];

	if (argc > 1 && (!strcmp(argv[1], "-h") || !strcmp(argv[1], "--help"))) {
		fputs(help, stdout);
		return 0;
	}
	remote_handle64 h;
	int32_t in[4], out[2];
	remote_arg pra[2];
	double t0, t1;
	long calls = 0;
	uint32_t sc;
	int i, err;

	if (argc > 2) {
		for (i = 0; i < (int)(sizeof(kernels) / sizeof(kernels[0])); i++)
			if (!strcmp(argv[2], kernels[i].name))
				break;
		if (i == (int)(sizeof(kernels) / sizeof(kernels[0]))) {
			fprintf(stderr, "unknown kernel %s; -h lists them\n", argv[2]);
			return 2;
		}
		k = &kernels[i];
	}
	memcpy(in, k->words, sizeof(in));
	/* dhrystone takes its two numbers in the words after the selector */
	i = !strcmp(k->name, "dhrystone");
	in[i] = argc > 3 ? atoi(argv[3]) : k->def_a;
	in[i + 1] = argc > 4 ? atoi(argv[4]) : k->def_b;
	if (argc > 5)
		in[2] = atoi(argv[5]);
	else if (!i)
		in[2] = k->def_c;
	if (geteuid() == 0) {
		fprintf(stderr, "not as root: the call into the compute DSP would never return, and the DSP's process\n"
			"would hang for every client until the DSP is restarted. Run it as the user.\n");
		return 3;
	}
	if (in[0] < 0 || in[1] < 0 || in[2] < 1 || (i && in[1] < 1)) {
		fprintf(stderr, "diting-npu-bench: %s needs %s >= 0 and %s > 0, and loops > 0\n"
			"usage: diting-npu-bench [-h] [seconds] [kernel] [a] [b] [c]\n", k->name, k->what[0], k->what[1]);
		return 2;
	}
	err = open_interface(&h);
	if (err)
		return 1;
	pra[0].buf.pv = in;
	pra[0].buf.nLen = sizeof(in);
	pra[1].buf.pv = out;
	pra[1].buf.nLen = sizeof(out);
	sc = REMOTE_SCALARS_MAKEX(0, 0, 1, 1, 0, 0) | k->method;

	printf("%s\n", k->name);
	t0 = now();
	do {
		/* said before the call: a long one prints nothing for seconds */
		printf("call %ld: %d, %d, %d, %d ... ", calls + 1, in[0], in[1], in[2], in[3]);
		fflush(stdout);
		t1 = now();
		err = remote_handle64_invoke(h, sc, pra);
		if (err) {
			fprintf(stderr, "\ncall %ld: %d (%s)\n", calls + 1, err, err < 0 ? "an error of the DSP" : strerror(err));
			return 1;
		}
		calls++;
		printf("%.3f s; the DSP reports %d us, %d cycles\n", now() - t1, out[0], out[1]);
		fflush(stdout);
	} while (seconds > 0 && now() - t0 < seconds);
	remote_handle64_close(h);
	printf("%ld calls\n", calls);
	return 0;
}

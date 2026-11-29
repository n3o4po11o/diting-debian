/*
 * The NPU's counters from libqcnpuperf, one line a sample: what nvtop shows
 * for the NPU, as numbers.
 *
 *     diting-npu-metrics [-h] [samples] [seconds between them]
 *
 * As the user only, for the reason diting-npu-bench gives.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/types.h>

#include "qcom_dsp.h"

static const char help[] = ""
	"Usage: diting-npu-metrics [-h] [samples] [seconds between them]\n"
	"\n"
	"The NPU's counters from libqcnpuperf, one line a sample: the cores' busy\n"
	"time (what nvtop shows as NPU0 %), the HVX and HMX ones (0 on this DSP:\n"
	"it does not return them) and the clock.\n"
	"\n"
	"  samples                lines to print (5)\n"
	"  seconds between them   (1)\n"
	"\n"
	"Examples:\n"
	"  diting-npu-metrics             5 lines, a second apart\n"
	"  diting-npu-metrics 10 1        while diting-npu-bench runs:\n"
	"  diting-npu-bench 20 dhrystone 2000000 1 & diting-npu-metrics 10 1\n"
	"\n"
	"Run it as the user, never with sudo (-h of diting-npu-bench says why).\n";

int main(int argc, char **argv)
{
	struct qcom_dsp_ctx *ctx;
	int n, i;

	if (argc > 1 && (!strcmp(argv[1], "-h") || !strcmp(argv[1], "--help"))) {
		fputs(help, stdout);
		return 0;
	}
	n = argc > 1 ? atoi(argv[1]) : 5;
	if (argc > 3 || n < 1 || (argc > 2 && atoi(argv[2]) < 1)) {
		fprintf(stderr, "usage: diting-npu-metrics [-h] [samples > 0] [seconds >= 0]\n");
		return 2;
	}
	if (geteuid() == 0) {
		fprintf(stderr, "not as root: the call into the compute DSP would never return. Run it as the user.\n");
		return 3;
	}
	ctx = qcom_dsp_open(DSP_NPU0);
	if (!ctx) {
		fprintf(stderr, "cannot open the NPU metrics service of the compute DSP\n");
		return 1;
	}
	for (i = 0; i < n; i++) {
		int no = 0;
		struct sysmon_query_prof_data *d = qcom_dsp_get_prof_data(ctx, &no);

		if (!d) {
			fprintf(stderr, "no data\n");
			return 1;
		}
		printf("cores %5.1f%%  HVX %5.1f%%  HMX %5.1f%%  clock %4u MHz  (%d metrics)\n", qcom_dsp_prof_get_q6_utilization(d),
		       qcom_dsp_prof_get_hvx_utilization(d), qcom_dsp_prof_get_hmx_utilization(d), qcom_dsp_prof_get_q6_clock(d) / 1000, no);
		fflush(stdout);
		if (i + 1 < n)
			sleep(argc > 2 ? atoi(argv[2]) : 1);
	}
	qcom_dsp_close(ctx);
	return 0;
}

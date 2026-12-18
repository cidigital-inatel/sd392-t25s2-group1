// SPDX-License-Identifier: Apache-2.0
/* Compile outside the kernel. Pass --device /dev/npu_tile to also run on ZCU102. */
#include <errno.h>
#include <fcntl.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#include "npu_tile_ioctl.h"

_Static_assert(sizeof(struct npu_tile_job) == 24, "tile ABI changed");
_Static_assert(NPU_TILE_RUN == 0x40184e20, "tile ioctl changed");
_Static_assert(sizeof(struct npu_gemm_job) == 32, "GEMM ABI size");
_Static_assert(offsetof(struct npu_gemm_job, k) == 16, "GEMM ABI offsets");
_Static_assert(offsetof(struct npu_gemm_job, reserved) == 28, "GEMM ABI offsets");
_Static_assert(NPU_GEMM_RUN == 0x40204e21, "GEMM ioctl encoding");

static void check_limits(int fd)
{
	struct npu_gemm_job bad[] = {
		{0, 0, 0, 1, 1, 0}, {0, 0, 4097, 1, 1, 0},
		{0, 0, 13, 0, 1, 0}, {0, 0, 13, 1, 0, 0},
		{0, 0, 1, UINT32_MAX, 1, 0}, {0, 0, 1, 1, UINT32_MAX, 0},
		{0, 0, 4096, 3, 1, 0}, {0, 0, 4096, 1, 3, 0},
		{0, 0, 32, 16, 17, 0}, {0, 0, 1, 1, 1, 1},
	};

	for (size_t i = 0; i < sizeof(bad) / sizeof(bad[0]); ++i) {
		if (npu_gemm_valid(&bad[i]) ||
		    (fd >= 0 && (ioctl(fd, NPU_GEMM_RUN, &bad[i]) != -1 || errno != EINVAL))) {
			fprintf(stderr, "Expected EINVAL for invalid case %zu\n", i);
			exit(1);
		}
	}
}

static void check_case(int fd, unsigned k, unsigned m, unsigned n)
{
	struct npu_gemm_job job = {0, 0, k, m, n, 0};
	unsigned in_bytes = (m + n) * k * 16;
	unsigned out_bytes = m * n * 16 * 16 * sizeof(int32_t);

	if (!npu_gemm_valid(&job) || npu_gemm_input_bytes(&job) != in_bytes ||
	    npu_gemm_output_bytes(&job) != out_bytes) {
		fprintf(stderr, "Invalid layout K=%u m=%u n=%u\n", k, m, n);
		exit(1);
	}
	if (fd < 0)
		return;

	int8_t *a = malloc(in_bytes);
	int32_t *c = malloc(out_bytes);

	if (!a || !c) {
		perror("malloc");
		exit(1);
	}
	int8_t *b = a + m * k * 16;
	uint32_t seed = 392;

	for (unsigned i = 0; i < in_bytes; ++i) {
		seed = seed * 1664525u + 1013904223u;
		a[i] = (int)(seed >> 24) - 128;
	}
	/* The first output exercises the largest positive signed accumulator. */
	for (unsigned t = 0; t < k; ++t)
		a[t * 16] = b[t * 16] = -128;
	memset(c, 0xa5, out_bytes);
	job.input = (uintptr_t)a;
	job.output = (uintptr_t)c;
	if (ioctl(fd, NPU_GEMM_RUN, &job) < 0) {
		perror("NPU_GEMM_RUN");
		exit(1);
	}

	for (unsigned p = 0; p < out_bytes / sizeof(*c); ++p) {
		unsigned block = p / 256;
		unsigned row = p / 16 % 16, col = p % 16;
		int32_t expected = 0;

		for (unsigned t = 0; t < k; ++t)
			expected += a[((block / n) * k + t) * 16 + row] *
				    b[((block % n) * k + t) * 16 + col];
		if (c[p] != expected) {
			fprintf(stderr, "K=%u m=%u n=%u C[%u]=%d, expected %d\n",
				k, m, n, p, c[p], expected);
			exit(1);
		}
	}
	printf("GEMM16 K=%u m=%u n=%u TX=%u RX=%u PASS\n",
	       k, m, n, in_bytes + 8, out_bytes + 4);
	free(c);
	free(a);
}

int main(int argc, char **argv)
{
	int fd = -1;

	if (argc == 3 && !strcmp(argv[1], "--device")) {
		fd = open(argv[2], O_RDWR);
		if (fd < 0) {
			perror(argv[2]);
			return 1;
		}
	} else if (argc != 1) {
		fprintf(stderr, "Usage: %s [--device /dev/npu_tile]\n", argv[0]);
		return 2;
	}
	check_limits(fd);
	check_case(fd, 1, 1, 1);
	check_case(fd, 13, 2, 3);
	check_case(fd, 32, 256, 1);
	check_case(fd, 32, 1, 256);
	check_case(fd, 512, 16, 16);
	check_case(fd, 4096, 2, 2);
	if (fd >= 0)
		close(fd);
	else
		puts("PASS: host ABI and bounds only (no DMA or FPGA)");
	return 0;
}

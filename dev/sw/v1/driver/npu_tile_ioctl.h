/* SPDX-License-Identifier: GPL-2.0-only WITH Linux-syscall-note */
#ifndef CIDIGITAL_NPU_TILE_IOCTL_H
#define CIDIGITAL_NPU_TILE_IOCTL_H

#include <linux/ioctl.h>
#include <linux/types.h>

#define NPU_TILE_MAX_K 4096
#define NPU_TILE_BEAT_BYTES 8
#define NPU_TILE_REPLY_BYTES 68

struct npu_tile_job {
	__aligned_u64 input;
	__aligned_u64 output;
	__u32 k;
	__u32 reserved;
};

#define NPU_TILE_RUN _IOW('N', 0x20, struct npu_tile_job)

/* GEMM16 packs input as signed int8 A[m_blocks,k,16], B[n_blocks,k,16].
 * Output is little-endian signed int32 C[m_blocks,n_blocks,16,16].
 * The driver adds the input header and strips the output status.
 */
#define NPU_GEMM_LANES 16
#define NPU_GEMM_BANK_ROWS 8192
#define NPU_GEMM_MAX_BLOCKS 256
#define NPU_GEMM_BLOCK_BYTES (NPU_GEMM_LANES * NPU_GEMM_LANES * 4)

struct npu_gemm_job {
	__aligned_u64 input;
	__aligned_u64 output;
	__u32 k;
	__u32 m_blocks;
	__u32 n_blocks;
	__u32 reserved;
};

#define NPU_GEMM_RUN _IOW('N', 0x21, struct npu_gemm_job)

static inline int npu_gemm_valid(const struct npu_gemm_job *job)
{
	/* Check individual limits before products to avoid unsigned wrap. */
	return !job->reserved && job->k && job->k <= NPU_TILE_MAX_K &&
		job->m_blocks && job->m_blocks <= NPU_GEMM_MAX_BLOCKS &&
		job->n_blocks && job->n_blocks <= NPU_GEMM_MAX_BLOCKS &&
		job->k * job->m_blocks <= NPU_GEMM_BANK_ROWS &&
		job->k * job->n_blocks <= NPU_GEMM_BANK_ROWS &&
		job->m_blocks * job->n_blocks <= NPU_GEMM_MAX_BLOCKS;
}

/* Sizes exclude the DMA header/status. Only use with a validated job. */
static inline __u32 npu_gemm_input_bytes(const struct npu_gemm_job *job)
{
	return (job->m_blocks + job->n_blocks) * job->k * NPU_GEMM_LANES;
}

static inline __u32 npu_gemm_output_bytes(const struct npu_gemm_job *job)
{
	return job->m_blocks * job->n_blocks * NPU_GEMM_BLOCK_BYTES;
}

#endif
